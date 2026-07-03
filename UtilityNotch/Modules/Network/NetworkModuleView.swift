import AppKit
import SwiftUI

/// Network module UI — mirrored throughput graph, rate cards, connectivity history,
/// and interface/IP detail cards. All data comes from the always-on `NetworkStore`.
struct NetworkModuleView: View {
    @Environment(AppState.self) private var appState

    /// App-wide store — always running, so history is already populated on open.
    private var store: NetworkStore { .shared }

    private var upColor: Color { appState.moduleColors.networkUpload }
    private var downColor: Color { appState.moduleColors.networkDownload }
    private var statusUp: Color { appState.moduleColors.networkStatusUp }
    private var statusDown: Color { appState.moduleColors.networkStatusDown }
    private var statusColor: Color { store.isUp ? statusUp : statusDown }

    var body: some View {
        ModuleShellView(
            moduleTitle: "Network",
            moduleIcon: "network",
            modules: shellNavItems(appState: appState),
            activeModuleID: appState.activeModuleID,
            onModuleSelect: { id in
                withAnimation(UNMotion.moduleSwitch) { appState.selectModule(id) }
            },
            statusDotColor: statusColor,
            statusLeft: footerLeft,
            statusRight: store.interfaceKind.uppercased(),
            actionButton: {
                AnyView(
                    Button { NetworkStore.openActivityMonitorNetwork() } label: {
                        makeAddActionButton(icon: "arrow.up.forward.square", label: "OPEN ACTIVITY")
                    }
                    .buttonStyle(.plain)
                )
            }
        ) {
            VStack(spacing: 8) {
                metaLine
                HStack(alignment: .top, spacing: 10) {
                    leftColumn.frame(width: 196).frame(maxHeight: .infinity)
                    detailGrid.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { store.start() }   // idempotent; store is already running app-wide
    }

    // MARK: - Meta line

    private var metaLine: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Text(metaText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(UNConstants.textSecondary)
                .lineLimit(1)
            Spacer()
            Button { store.reset() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9, weight: .semibold))
                    Text("RESET")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .tracking(0.4)
                }
                .foregroundStyle(UNConstants.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(UNConstants.controlSurface))
            }
            .buttonStyle(.plain)
            .help("Reset collected totals, graph, and history")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metaText: String {
        var parts = ["\(store.interfaceKind.lowercased()) · \(store.interfaceName)"]
        if let ssid = store.ssid, !ssid.isEmpty { parts.append(ssid) }
        if let cc = store.countryCode { parts.append(cc) }
        return parts.joined(separator: "  ·  ")
    }

    private var footerLeft: String {
        let status = store.isUp ? "UP" : "DOWN"
        let lat = store.latencyMs.map { "\(Int($0.rounded())) MS" } ?? "— MS"
        return "\(status) · \(lat) · \(store.interfaceName.uppercased())"
    }

    // MARK: - Left column

    private var leftColumn: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                rateCard(title: "Download", color: downColor, rate: store.downRate,
                         total: store.totalDown, arrow: "↓")
                rateCard(title: "Upload", color: upColor, rate: store.upRate,
                         total: store.totalUp, arrow: "↑")
            }
            graphCard            // flexible — absorbs slack so the column never overflows
            connectivityCard
        }
        .frame(maxHeight: .infinity)
    }

    private func rateCard(title: String, color: Color, rate: Double, total: UInt64, arrow: String) -> some View {
        let (value, unit) = Self.rateString(rate)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: 7, height: 7)
                Text(title.uppercased())
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(UNConstants.textTertiary)
                    .tracking(0.3)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(UNConstants.textPrimary)
                    .contentTransition(.numericText())
                Text(unit)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(UNConstants.textTertiary)
            }
            Text("\(arrow) \(Self.totalString(total))")
                .font(.system(size: 8, design: .monospaced))
                .foregroundStyle(UNConstants.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: UNConstants.tileCornerRadius, style: .continuous)
                .fill(UNConstants.insetSurface)
        )
    }

    private var graphCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("USAGE · 5 MIN")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(UNConstants.textTertiary)
                    .tracking(0.4)
                Spacer()
                let (v, u) = Self.rateString(graphScale)
                Text("\(v) \(u)")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(UNConstants.textMuted)
            }
            ThroughputGraph(samples: store.samples, scale: graphScale,
                            upColor: upColor, downColor: downColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: UNConstants.tileCornerRadius, style: .continuous)
                .fill(UNConstants.insetSurface)
        )
    }

    /// Graph scale = peak up/down rate across the visible window (min 1 KB/s floor).
    private var graphScale: Double {
        let peak = store.samples.reduce(0.0) { max($0, max($1.up, $1.down)) }
        return max(peak, 1024)
    }

    private var connectivityCard: some View {
        let count = 72                       // last ~1.2 minutes, one dot per second
        let recent = Array(store.connectivity.suffix(count))
        let upCount = recent.filter { $0 }.count
        let downCount = recent.count - upCount
        let perRow = 24
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("CONNECTIVITY")
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(UNConstants.textTertiary)
                    .tracking(0.4)
                Spacer()
                Text("\(upCount) up · \(downCount) down")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(UNConstants.textTertiary)
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(0..<(count / perRow), id: \.self) { row in
                    HStack(spacing: 3) {
                        ForEach(0..<perRow, id: \.self) { col in
                            let idx = row * perRow + col
                            let offset = idx - (count - recent.count)
                            Circle()
                                .fill(dotColor(offset: offset, recent: recent))
                                .frame(width: 4, height: 4)
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: UNConstants.tileCornerRadius, style: .continuous)
                .fill(UNConstants.insetSurface)
        )
    }

    private func dotColor(offset: Int, recent: [Bool]) -> Color {
        guard offset >= 0, offset < recent.count else { return Color.white.opacity(0.10) }
        return recent[offset] ? statusUp : statusDown
    }

    // MARK: - Detail grid

    private var detailGrid: some View {
        VStack(spacing: 8) {
            interfaceTile
            detailsTile
            addressTile
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // Interface: type, name/phy/signal, and hardware (MAC) address.
    private var interfaceTile: some View {
        tile() {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.interfaceKind)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(UNConstants.textPrimary)
                    Text(interfaceSub)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(UNConstants.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("MAC")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(UNConstants.textMuted)
                    Text(store.macAddress ?? "—")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(UNConstants.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
    }

    // Details: labeled status / latency / jitter, evenly spread inline.
    private var detailsTile: some View {
        tile() {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                detailMetric(label: "STATUS") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(store.isUp ? "UP" : "DOWN")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(store.isUp ? UNConstants.textPrimary : statusDown)
                    }
                }
                Spacer(minLength: 0)
                detailMetric(label: "LATENCY") {
                    Text(store.latencyMs.map { String(format: "%.1f ms", $0) } ?? "—")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(UNConstants.textPrimary)
                }
                Spacer(minLength: 0)
                detailMetric(label: "JITTER") {
                    Text(store.jitterMs.map { String(format: "%.1f ms", $0) } ?? "—")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(UNConstants.textSecondary)
                }
            }
        }
    }

    private func detailMetric<Content: View>(label: String, @ViewBuilder value: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(UNConstants.textMuted)
            value()
        }
    }

    // Address: local + public IPs aligned in a grid so v4/v6 rows sit inline.
    private var addressTile: some View {
        tile() {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    addrHeader("LOCAL", flag: nil)
                    addrHeader("PUBLIC", flag: Self.flagEmoji(store.countryCode))
                }
                GridRow {
                    addrCell(fam: "v4", addr: store.localIPv4, big: true)
                    addrCell(fam: "v4", addr: store.publicIPv4, big: true)
                }
                GridRow {
                    addrCell(fam: "v6", addr: store.localIPv6, big: false)
                    addrCell(fam: "v6", addr: store.publicIPv6, big: false)
                }
                GridRow {
                    addrSub(store.subnetMask)
                    addrSub(publicSub)
                }
            }
        }
    }

    private func addrHeader(_ title: String, flag: String?) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(UNConstants.textMuted)
            if let flag { Text(flag).font(.system(size: 11)) }
        }
    }

    private func addrCell(fam: String, addr: String?, big: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(fam)
                .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(UNConstants.textMuted)
            // v4 (big) uses a fixed size with no auto-shrink → public and private
            // v4 addresses always render identically. v6 may scale to fit.
            Text(addr ?? "—")
                .font(.system(size: big ? 13 : 10, weight: big ? .medium : .regular, design: .monospaced))
                .foregroundStyle(big ? UNConstants.textPrimary : UNConstants.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(big ? 1.0 : 0.55)
        }
    }

    private func addrSub(_ text: String?) -> some View {
        Text(text ?? "—")
            .font(.system(size: 8, design: .monospaced))
            .foregroundStyle(UNConstants.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func tile<Content: View>(fill: Bool = true,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if fill { Spacer(minLength: 0) }
            content()
            if fill { Spacer(minLength: 0) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: UNConstants.tileCornerRadius, style: .continuous)
                .fill(UNConstants.insetSurface)
        )
    }

    /// Regional-indicator flag emoji for a 2-letter ISO country code.
    static func flagEmoji(_ code: String?) -> String? {
        guard let code, code.count == 2 else { return nil }
        let base: UInt32 = 0x1F1E6
        var s = ""
        for scalar in code.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90,
                  let u = Unicode.Scalar(base + (scalar.value - 65)) else { return nil }
            s.unicodeScalars.append(u)
        }
        return s
    }

    private var interfaceSub: String {
        var parts = [store.interfaceName]
        if let phy = store.phyMode { parts.append(phy) }
        if let rssi = store.rssi, rssi != 0 { parts.append("\(rssi) dBm") }
        return parts.joined(separator: " · ")
    }

    /// Location of the public IP as "City, Country" (drops empties).
    private var publicSub: String? {
        var parts: [String] = []
        if let city = store.city, !city.isEmpty { parts.append(city) }
        if let country = countryName(store.countryCode) { parts.append(country) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func countryName(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return Locale.current.localizedString(forRegionCode: code) ?? code
    }

    // MARK: - Formatting

    static func rateString(_ bytesPerSec: Double) -> (String, String) {
        let kb = bytesPerSec / 1024
        if kb < 1000 {
            return ("\(Int(kb.rounded()))", "KB/s")
        }
        return (String(format: "%.1f", kb / 1024), "MB/s")
    }

    static func totalString(_ bytes: UInt64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: Int64(bytes)) + " total"
    }
}

// MARK: - Mirrored Throughput Graph

/// Upload fills upward from a center baseline, download fills downward.
/// Samples span the full 5-minute window (up to 300 points) across the width.
private struct ThroughputGraph: View {
    let samples: [NetworkSample]
    let scale: Double
    let upColor: Color
    let downColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let mid = h / 2
            let n = samples.count

            ZStack {
                // Center baseline
                Path { p in
                    p.move(to: CGPoint(x: 0, y: mid))
                    p.addLine(to: CGPoint(x: w, y: mid))
                }
                .stroke(Color.white.opacity(0.22), lineWidth: 1)

                if n >= 2 {
                    area(width: w, mid: mid, upward: true)
                        .fill(LinearGradient(colors: [upColor.opacity(0.5), upColor.opacity(0)],
                                             startPoint: .top, endPoint: .bottom))
                    line(width: w, mid: mid, upward: true)
                        .stroke(upColor, lineWidth: 1.2)

                    area(width: w, mid: mid, upward: false)
                        .fill(LinearGradient(colors: [downColor.opacity(0), downColor.opacity(0.5)],
                                             startPoint: .top, endPoint: .bottom))
                    line(width: w, mid: mid, upward: false)
                        .stroke(downColor, lineWidth: 1.2)
                }
            }
        }
    }

    private func x(_ i: Int, _ w: CGFloat) -> CGFloat {
        guard samples.count > 1 else { return 0 }
        return w * CGFloat(i) / CGFloat(samples.count - 1)
    }

    private func y(_ value: Double, mid: CGFloat, upward: Bool) -> CGFloat {
        let frac = min(value / scale, 1)
        let offset = CGFloat(frac) * (mid - 2)
        return upward ? mid - offset : mid + offset
    }

    private func line(width w: CGFloat, mid: CGFloat, upward: Bool) -> Path {
        Path { p in
            for (i, s) in samples.enumerated() {
                let pt = CGPoint(x: x(i, w), y: y(upward ? s.up : s.down, mid: mid, upward: upward))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
    }

    private func area(width w: CGFloat, mid: CGFloat, upward: Bool) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: mid))
            for (i, s) in samples.enumerated() {
                p.addLine(to: CGPoint(x: x(i, w), y: y(upward ? s.up : s.down, mid: mid, upward: upward)))
            }
            p.addLine(to: CGPoint(x: w, y: mid))
            p.closeSubpath()
        }
    }
}
