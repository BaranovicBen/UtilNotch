import SwiftUI
import IOKit
import IOKit.ps

// MARK: - Data Models

struct BatteryInfo {
    var percent: Int          = 100
    var isCharging: Bool      = false
    var isPlugged: Bool       = true
    var source: String        = "AC Power"
    var health: Int           = 100      // %
    var cycles: Int           = 0
    var temperature: Double   = 0        // °C
    var powerWatts: Double    = 0
    var hasBattery: Bool      = true
}

struct SystemInfo {
    var osName: String          = "macOS"
    var osVersion: String       = ""
    var osCodename: String      = ""
    var modelIdentifier: String = ""
    var chip: String            = ""
    var coreSummary: String     = ""     // "11 cores · 6E / 5P"
    var memoryGB: Int           = 0
    var serial: String          = "—"
    var uptimeText: String      = ""
}

struct StorageInfo {
    var volumeName: String    = "Macintosh HD"
    var fileSystem: String    = "APFS"
    var usedBytes: Int64      = 0
    var freeBytes: Int64      = 0
    var totalBytes: Int64     = 0

    var usedPct: Double { totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) * 100 : 0 }
}

struct GPUCPUUsage {
    var gpuPct: Double = 0
    var cpuPct: Double = 0
}

// MARK: - SystemOverviewStore
//
// Data layer for the System Overview module. Owns all IOKit / sysctl / metric
// sampling; the view reads these values and never touches IOKit directly.

@MainActor
@Observable
final class SystemOverviewStore {
    var battery = BatteryInfo()
    var system  = SystemInfo()
    var storage = StorageInfo()
    var usage   = GPUCPUUsage()

    /// One-time static values (system + storage). Cheap, load on appear.
    func loadStatic() {
        loadSystem()
        loadStorage()
        loadBattery()
    }

    /// Frequently-changing values, driven by the view's refresh timer.
    func refresh() {
        loadUsage()
        loadBattery()
    }

    // MARK: Battery

    private func loadBattery() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources  = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { battery.hasBattery = false; return }

        battery.hasBattery = !sources.isEmpty
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
            else { continue }

            let cur = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            battery.percent    = max > 0 ? Int(Double(cur) / Double(max) * 100) : cur
            let state          = desc[kIOPSPowerSourceStateKey] as? String
            battery.isPlugged  = (state == kIOPSACPowerValue)
            battery.isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
            battery.source     = battery.isPlugged ? "AC Power" : "Battery"
        }

        loadSmartBattery()
    }

    private func loadSmartBattery() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        func intProp(_ key: String) -> Int? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Int
        }

        let designCap = intProp("DesignCapacity") ?? 1
        let maxCap    = intProp("AppleRawMaxCapacity") ?? intProp("MaxCapacity") ?? designCap
        battery.health = designCap > 0 ? Int(Double(maxCap) / Double(designCap) * 100) : 100
        battery.cycles = intProp("CycleCount") ?? 0
        if let tempRaw = intProp("Temperature") {
            battery.temperature = Double(tempRaw) / 100.0   // centi-°C
        }
        if let amps = intProp("Amperage"), let volts = intProp("Voltage") {
            battery.powerWatts = abs(Double(amps) * Double(volts)) / 1_000_000.0
        }
    }

    // MARK: System

    private func loadSystem() {
        let pi = ProcessInfo.processInfo
        let v  = pi.operatingSystemVersion
        system.osName     = "macOS"
        system.osVersion  = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        system.osCodename = Self.codename(for: v.majorVersion)
        system.memoryGB   = Int((Double(pi.physicalMemory) / 1_073_741_824).rounded())

        system.modelIdentifier = sysctlString("hw.model")
        system.chip            = sysctlString("machdep.cpu.brand_string")

        let pCores = sysctlInt("hw.perflevel0.physicalcpu") ?? 0
        let eCores = sysctlInt("hw.perflevel1.physicalcpu") ?? 0
        let total  = sysctlInt("hw.physicalcpu") ?? (pCores + eCores)
        if eCores > 0 || pCores > 0 {
            system.coreSummary = "\(total) cores · \(eCores)E / \(pCores)P"
        } else {
            system.coreSummary = "\(total) cores"
        }

        system.serial = fetchSerial()

        let up    = pi.systemUptime
        let days  = Int(up) / 86_400
        let hours = (Int(up) % 86_400) / 3600
        system.uptimeText = "\(days)d \(hours)h"
    }

    private static func codename(for major: Int) -> String {
        switch major {
        case 26:      return "Tahoe"
        case 15:      return "Sequoia"
        case 14:      return "Sonoma"
        case 13:      return "Ventura"
        case 12:      return "Monterey"
        case 11:      return "Big Sur"
        default:      return ""
        }
    }

    // MARK: Storage

    private func loadStorage() {
        let url = URL(fileURLWithPath: "/")
        if let vals = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeNameKey
        ]) {
            let total = Int64(vals.volumeTotalCapacity ?? 0)
            let free  = vals.volumeAvailableCapacityForImportantUsage ?? 0
            storage.totalBytes = total
            storage.freeBytes  = free
            storage.usedBytes  = total - free
            storage.volumeName = vals.volumeName ?? "Macintosh HD"
        }
    }

    // MARK: Usage

    private func loadUsage() {
        usage.cpuPct = SystemMetrics.cpuUsagePercent()
        usage.gpuPct = SystemMetrics.gpuUsagePercent()
    }

    // MARK: sysctl helpers

    private func sysctlString(_ key: String) -> String {
        var size = 0
        sysctlbyname(key, nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname(key, &buf, &size, nil, 0)
        return String(cString: buf)
    }

    private func sysctlInt(_ key: String) -> Int? {
        var value = 0
        var size = MemoryLayout<Int>.size
        return sysctlbyname(key, &value, &size, nil, 0) == 0 ? value : nil
    }

    private func fetchSerial() -> String {
        let platform = IOServiceGetMatchingService(kIOMainPortDefault,
                                                   IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(platform) }
        guard platform != 0,
              let serial = IORegistryEntryCreateCFProperty(platform,
                            kIOPlatformSerialNumberKey as CFString, kCFAllocatorDefault, 0)?
                            .takeRetainedValue() as? String
        else { return "—" }
        return serial
    }
}

// MARK: - System Metrics (CPU / GPU sampling)

enum SystemMetrics {
    /// Previous CPU tick snapshot for delta calculation. Single-threaded use
    /// (called only from the main-actor store), hence nonisolated(unsafe).
    nonisolated(unsafe) private static var previousLoad:
        (user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)?

    /// System-wide CPU usage % via host_processor_info deltas.
    static func cpuUsagePercent() -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var info  = host_cpu_load_info()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let user = UInt64(info.cpu_ticks.0)
        let sys  = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2)
        let nice = UInt64(info.cpu_ticks.3)

        defer { previousLoad = (user, sys, idle, nice) }
        guard let prev = previousLoad else { return 0 }

        let du = Double(user - prev.user)
        let ds = Double(sys  - prev.sys)
        let dn = Double(nice - prev.nice)
        let di = Double(idle - prev.idle)
        let total = du + ds + dn + di
        return total > 0 ? (du + ds + dn) / total * 100 : 0
    }

    /// GPU usage % via IOAccelerator PerformanceStatistics ("Device Utilization %").
    static func gpuUsagePercent() -> Double {
        var iterator = io_iterator_t()
        let match = IOServiceMatching("IOAccelerator")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS
        else { return 0 }
        defer { IOObjectRelease(iterator) }

        var util: Double = 0
        var svc = IOIteratorNext(iterator)
        while svc != 0 {
            defer { IOObjectRelease(svc); svc = IOIteratorNext(iterator) }
            guard let stats = IORegistryEntryCreateCFProperty(svc,
                    "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any]
            else { continue }
            if let devUtil = stats["Device Utilization %"] as? Int {
                util = Double(devUtil)
                break
            }
        }
        return util
    }
}
