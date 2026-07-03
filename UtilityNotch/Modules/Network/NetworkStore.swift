import AppKit
import SwiftUI
import Network
import SystemConfiguration
import CoreWLAN
import QuartzCore
import Darwin

/// One throughput sample (bytes/second) for the mirrored usage graph.
struct NetworkSample: Identifiable {
    let id = UUID()
    let up: Double
    let down: Double
}

/// Data layer for the Network module. Everything the view shows is gathered here:
/// live throughput (sysctl interface counters), reachability, latency/jitter,
/// interface + Wi-Fi details, local + public IP, and rolling history buffers.
///
/// Outward-facing note: public IP + geo/ISP is fetched from `ipapi.co` (and IPv6 from
/// `api6.ipify.org`). Those requests reveal this machine's IP to those services. Swap
/// the endpoints in `fetchPublicIP()` if you prefer a different provider or none.
@MainActor
@Observable
final class NetworkStore {

    /// App-wide instance. Started once at launch so it's always listening and the
    /// panel can show full history the moment it opens.
    static let shared = NetworkStore()

    // Live throughput
    private(set) var downRate: Double = 0      // bytes/sec
    private(set) var upRate: Double = 0        // bytes/sec
    private(set) var totalDown: UInt64 = 0     // cumulative bytes (since boot)
    private(set) var totalUp: UInt64 = 0

    // Graph + connectivity history
    private(set) var samples: [NetworkSample] = []
    private(set) var connectivity: [Bool] = []   // true = up, one per second
    private let maxSamples = 300                  // 5 minutes at 1 sample/sec
    private let maxConnCells = 180                // 3 minutes of connectivity dots

    // Reachability + latency
    private(set) var isUp: Bool = false
    private(set) var latencyMs: Double?
    private(set) var jitterMs: Double?
    private var latencyHistory: [Double] = []

    // Interface + Wi-Fi
    private(set) var interfaceName: String = "—"
    private(set) var interfaceKind: String = "Unknown"   // "Wi-Fi" / "Ethernet"
    private(set) var ssid: String?
    private(set) var phyMode: String?
    private(set) var rssi: Int?
    private(set) var macAddress: String?

    // Addresses
    private(set) var localIPv4: String?
    private(set) var localIPv6: String?
    private(set) var subnetMask: String?     // e.g. 255.255.255.0
    private(set) var publicIPv4: String?
    private(set) var publicIPv6: String?
    private(set) var isp: String?
    private(set) var city: String?
    private(set) var countryCode: String?

    // Peak rate seen (for the graph scale label)
    private(set) var peakRate: Double = 0

    // MARK: - Private state
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "un.network.path")
    private let probeQueue = DispatchQueue(label: "un.network.probe")
    private var tickTask: Task<Void, Never>?
    private var latencyTask: Task<Void, Never>?
    private var lastIn: UInt64?
    private var lastOut: UInt64?
    private var baselineIn: UInt64?
    private var baselineOut: UInt64?
    private var lastSampleTime: CFTimeInterval = 0

    // MARK: - Lifecycle

    func start() {
        guard tickTask == nil else { return }

        startPathMonitor()
        refreshStaticInfo()
        Task { await fetchPublicIP() }

        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        latencyTask = Task { [weak self] in
            var cycles = 0
            while !Task.isCancelled {
                await self?.measureLatency()
                cycles += 1
                if cycles % 120 == 0 { await self?.fetchPublicIP() }   // refresh geo ~every 6 min
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    func stop() {
        tickTask?.cancel(); tickTask = nil
        latencyTask?.cancel(); latencyTask = nil
        pathMonitor?.cancel(); pathMonitor = nil
    }

    /// Clear all collected history and re-baseline totals to zero.
    func reset() {
        samples.removeAll()
        connectivity.removeAll()
        latencyHistory.removeAll()
        jitterMs = nil
        peakRate = 0
        downRate = 0
        upRate = 0
        lastIn = nil
        lastOut = nil
        baselineIn = nil
        baselineOut = nil
        totalDown = 0
        totalUp = 0
    }

    // MARK: - Per-second tick (throughput)

    private func tick() {
        guard let counters = Self.interfaceCounters(for: interfaceName) else { return }
        let now = CACurrentMediaTime()

        // Totals are measured from a baseline (launch, or the last reset) so "reset"
        // zeroes them. Re-baseline if the OS counter went backwards (wrap / iface change).
        if baselineIn == nil || counters.inBytes < baselineIn! { baselineIn = counters.inBytes }
        if baselineOut == nil || counters.outBytes < baselineOut! { baselineOut = counters.outBytes }
        totalDown = counters.inBytes - (baselineIn ?? counters.inBytes)
        totalUp = counters.outBytes - (baselineOut ?? counters.outBytes)

        defer {
            lastIn = counters.inBytes
            lastOut = counters.outBytes
            lastSampleTime = now
        }

        guard let pin = lastIn, let pout = lastOut, lastSampleTime > 0 else { return }
        let dt = now - lastSampleTime
        guard dt > 0 else { return }

        // Guard against counter wrap / interface change (negative delta).
        let dDown = counters.inBytes >= pin ? Double(counters.inBytes - pin) : 0
        let dUp = counters.outBytes >= pout ? Double(counters.outBytes - pout) : 0
        downRate = dDown / dt
        upRate = dUp / dt
        peakRate = max(peakRate * 0.98, max(downRate, upRate))   // slow decay so the scale breathes

        samples.append(NetworkSample(up: upRate, down: downRate))
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }

        connectivity.append(isUp)
        if connectivity.count > maxConnCells { connectivity.removeFirst(connectivity.count - maxConnCells) }
    }

    // MARK: - Reachability

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in
                self?.isUp = up
                if !up { self?.latencyMs = nil }
                self?.refreshStaticInfo()
            }
        }
        monitor.start(queue: pathQueue)
        pathMonitor = monitor
    }

    // MARK: - Latency (TCP connect time to 1.1.1.1:443)

    private func measureLatency() async {
        let ms: Double? = await withCheckedContinuation { cont in
            let conn = NWConnection(host: "1.1.1.1", port: 443, using: .tcp)
            let start = DispatchTime.now().uptimeNanoseconds
            var done = false
            let finish: (Double?) -> Void = { value in
                if done { return }
                done = true
                conn.cancel()
                cont.resume(returning: value)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                case .failed, .cancelled:
                    finish(nil)
                default: break
                }
            }
            conn.start(queue: probeQueue)
            // Safety timeout
            probeQueue.asyncAfter(deadline: .now() + 2) { finish(nil) }
        }

        guard let ms else { latencyMs = isUp ? latencyMs : nil; return }
        latencyMs = ms
        latencyHistory.append(ms)
        if latencyHistory.count > 20 { latencyHistory.removeFirst() }
        if latencyHistory.count >= 2 {
            let diffs = zip(latencyHistory.dropFirst(), latencyHistory).map { abs($0 - $1) }
            jitterMs = diffs.reduce(0, +) / Double(diffs.count)
        }
    }

    // MARK: - Static interface info (name, type, Wi-Fi, MAC, local IPs)

    private func refreshStaticInfo() {
        interfaceName = Self.primaryInterface() ?? interfaceName

        let addrs = Self.localAddresses(for: interfaceName)
        localIPv4 = addrs.v4
        localIPv6 = addrs.v6
        subnetMask = addrs.mask
        macAddress = Self.macAddress(for: interfaceName)

        // Wi-Fi specifics
        let client = CWWiFiClient.shared()
        if let iface = client.interface(withName: interfaceName), iface.interfaceMode() != .none || iface.rssiValue() != 0 {
            interfaceKind = "Wi-Fi"
            ssid = iface.ssid()
            rssi = iface.rssiValue()
            phyMode = Self.phyString(iface.activePHYMode())
        } else if CWWiFiClient.interfaceNames()?.contains(interfaceName) == true {
            interfaceKind = "Wi-Fi"
        } else {
            interfaceKind = "Ethernet"
            ssid = nil; rssi = nil; phyMode = nil
        }
    }

    // MARK: - Public IP + geo

    private struct IPAPIResponse: Decodable {
        let ip: String?
        let city: String?
        let country_code: String?
        let org: String?
    }
    private struct IPifyResponse: Decodable { let ip: String }

    private func fetchPublicIP() async {
        // Primary: ipapi.co gives IP + city + country + ISP over HTTPS.
        if let url = URL(string: "https://ipapi.co/json/"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let r = try? JSONDecoder().decode(IPAPIResponse.self, from: data) {
            if let ip = r.ip {
                if ip.contains(":") { publicIPv6 = ip } else { publicIPv4 = ip }
            }
            city = r.city
            countryCode = r.country_code
            isp = r.org
        }
        // IPv6 best-effort.
        if let url = URL(string: "https://api6.ipify.org?format=json"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let r = try? JSONDecoder().decode(IPifyResponse.self, from: data),
           r.ip.contains(":") {
            publicIPv6 = r.ip
        }
    }

    // MARK: - Low-level helpers

    /// The system's primary network interface (matches Finder/menu-bar routing).
    private static func primaryInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "UtilityNotch.Network" as CFString, nil, nil),
              let info = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else { return nil }
        return info["PrimaryInterface"] as? String
    }

    /// 64-bit in/out byte counters for an interface via `sysctl(NET_RT_IFLIST2)`.
    private static func interfaceCounters(for name: String) -> (inBytes: UInt64, outBytes: UInt64)? {
        let index = if_nametoindex(name)
        guard index != 0 else { return nil }

        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return nil }

        return buf.withUnsafeBytes { raw -> (UInt64, UInt64)? in
            guard let base = raw.baseAddress else { return nil }
            var offset = 0
            while offset < len {
                let hdr = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr.self).pointee
                if Int32(hdr.ifm_type) == RTM_IFINFO2 {
                    let hdr2 = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr2.self).pointee
                    if UInt32(hdr2.ifm_index) == index {
                        return (hdr2.ifm_data.ifi_ibytes, hdr2.ifm_data.ifi_obytes)
                    }
                }
                let step = Int(hdr.ifm_msglen)
                if step <= 0 { break }
                offset += step
            }
            return nil
        }
    }

    /// First IPv4 (+ its netmask) and IPv6 address bound to the interface.
    private static func localAddresses(for name: String) -> (v4: String?, v6: String?, mask: String?) {
        var v4: String?
        var v6: String?
        var mask: String?
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return (nil, nil, nil) }
        defer { freeifaddrs(head) }

        var ptr = head
        while let cur = ptr {
            let ifa = cur.pointee
            defer { ptr = ifa.ifa_next }
            guard String(cString: ifa.ifa_name) == name, let sa = ifa.ifa_addr else { continue }
            let family = sa.pointee.sa_family
            if family == UInt8(AF_INET), v4 == nil {
                v4 = stringFromSockaddr(sa, family: AF_INET)
                if let nm = ifa.ifa_netmask { mask = stringFromSockaddr(nm, family: AF_INET) }
            } else if family == UInt8(AF_INET6), v6 == nil {
                v6 = stringFromSockaddr(sa, family: AF_INET6)
            }
        }
        return (v4, v6, mask)
    }

    private static func stringFromSockaddr(_ sa: UnsafeMutablePointer<sockaddr>, family: Int32) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let len = family == AF_INET ? socklen_t(MemoryLayout<sockaddr_in>.size)
                                    : socklen_t(MemoryLayout<sockaddr_in6>.size)
        guard getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        var s = String(cString: host)
        if let pct = s.firstIndex(of: "%") { s = String(s[..<pct]) }   // strip zone id
        return s
    }

    /// Hardware (MAC) address for the interface via `getifaddrs` AF_LINK entry.
    private static func macAddress(for name: String) -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return nil }
        defer { freeifaddrs(head) }

        var ptr = head
        while let cur = ptr {
            let ifa = cur.pointee
            defer { ptr = ifa.ifa_next }
            guard String(cString: ifa.ifa_name) == name,
                  let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK) else { continue }
            let dl = sa.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { $0.pointee }
            let addrLen = Int(dl.sdl_alen)
            guard addrLen == 6 else { continue }
            let base = Int(dl.sdl_nlen)
            var bytes = [UInt8](repeating: 0, count: 6)
            let ok = withUnsafeBytes(of: dl.sdl_data) { raw -> Bool in
                guard base + 6 <= raw.count else { return false }
                for i in 0..<6 { bytes[i] = raw[base + i] }
                return true
            }
            guard ok else { continue }
            return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
        }
        return nil
    }

    private static func phyString(_ mode: CWPHYMode) -> String {
        switch mode {
        case .mode11a: return "802.11a"
        case .mode11b: return "802.11b"
        case .mode11g: return "802.11g"
        case .mode11n: return "802.11n"
        case .mode11ac: return "802.11ac"
        case .mode11ax: return "802.11ax"
        case .modeNone: return "—"
        @unknown default: return "—"
        }
    }

    // MARK: - Activity Monitor

    /// Open Activity Monitor focused on the Network tab. The tab order in Activity
    /// Monitor is CPU, Memory, Energy, Disk, Network → index 4. Setting the pref
    /// before launch selects it on a cold start.
    static func openActivityMonitorNetwork() {
        let defaults = UserDefaults(suiteName: "com.apple.ActivityMonitor")
        defaults?.set(4, forKey: "SelectedTab")
        defaults?.synchronize()

        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
    }
}
