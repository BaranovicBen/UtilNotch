import SwiftUI

// MARK: - SystemOverviewModuleView (shell wrapper)

struct SystemOverviewModuleView: View {
    @Environment(AppState.self) private var appState
    @State private var store = SystemOverviewStore()

    private let refreshTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        ModuleShellView(
            moduleTitle: "System Overview",
            moduleIcon: "gauge.with.dots.needle.67percent",
            modules: shellNavItems(appState: appState),
            activeModuleID: appState.activeModuleID,
            onModuleSelect: { id in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    appState.selectModule(id)
                }
            },
            statusDotColor: Color.white.opacity(0.2),
            statusLeft: "SYSTEM",
            statusRight: store.system.uptimeText.isEmpty ? "OVERVIEW" : "UP \(store.system.uptimeText)".uppercased(),
            actionButton: nil
        ) {
            SystemOverviewContent(store: store)
        }
        .onAppear {
            store.loadStatic()
            store.refresh()
        }
        .onReceive(refreshTimer) { _ in store.refresh() }
    }
}

// MARK: - Content

private struct SystemOverviewContent: View {
    @Environment(AppState.self) private var appState
    @Bindable var store: SystemOverviewStore

    // Configurable in Settings → Colors → System Overview.
    private var purple: Color { appState.moduleColors.systemGPU }
    private var orange: Color { appState.moduleColors.systemCPU }
    private var green:  Color { appState.moduleColors.systemBattery }
    private var blue:   Color { appState.moduleColors.systemStorage }

    private var battery: BatteryInfo { store.battery }
    private var system:  SystemInfo  { store.system }
    private var storage: StorageInfo { store.storage }
    private var usage:   GPUCPUUsage { store.usage }

    var body: some View {
        VStack(spacing: 8) {
            batteryBanner
            middleSection
            storageBanner
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Battery Banner (top)

    private var batteryBanner: some View {
        HStack(spacing: 16) {
            batteryGlyph

            // Charge + source
            HStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(battery.percent)")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.93))
                    Text("%")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.35))
                }
                HStack(spacing: 4) {
                    Image(systemName: battery.isPlugged ? "powerplug.fill" : "battery.100")
                        .font(.system(size: 9))
                    Text(chargeLabel)
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(green)
                .padding(.vertical, 3)
                .padding(.horizontal, 8)
                .background(green.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 0.5)
                .padding(.horizontal, 4)

            // Stats
            HStack {
                batteryStat("\(battery.health)%",                        "Health")
                Spacer()
                batteryStat("\(battery.cycles)",                          "Cycles")
                Spacer()
                batteryStat("\(Int(battery.temperature))°C",             "Temp")
                Spacer()
                batteryStat(String(format: "%.1f W", battery.powerWatts), "Power")
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(bannerBackground)
    }

    private var batteryGlyph: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.white.opacity(0.3), lineWidth: 2)
                    .frame(width: 46, height: 20)
                    .overlay(
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(batteryColor)
                                .frame(width: max(4, (geo.size.width - 5) * CGFloat(battery.percent) / 100))
                                .padding(2.5)
                                .overlay(
                                    Group {
                                        if battery.isCharging {
                                            Image(systemName: "bolt.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(Color(red: 0.05, green: 0.24, blue: 0.1))
                                        }
                                    }
                                )
                        }
                    )
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(0.3))
                    .frame(width: 3, height: 8)
            }
        }
    }

    private func batteryStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.82))
            Text(label.uppercased())
                .font(.system(size: 8, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.22))
                .tracking(0.4)
        }
    }

    // MARK: - Middle Section (meters + system info)

    private var middleSection: some View {
        HStack(spacing: 8) {
            VStack(spacing: 8) {
                meterBanner(title: "GPU", pct: usage.gpuPct, color: purple)
                meterBanner(title: "CPU", pct: usage.cpuPct, color: orange)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            systemInfoBanner
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    /// CPU / GPU meter. Small subtitle line removed; the title label is
    /// vertically centered alongside the gauge.
    private func meterBanner(title: String, pct: Double, color: Color) -> some View {
        HStack(spacing: 12) {
            SemicircleGauge(pct: pct, color: color)
                .frame(width: 70, height: 38)
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 5, height: 5)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.82))
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(bannerBackground)
    }

    private var systemInfoBanner: some View {
        VStack(alignment: .leading, spacing: 0) {
            infoBlock(primary: "\(system.osName) \(system.osCodename)".trimmingCharacters(in: .whitespaces),
                      sub: "Version \(system.osVersion)",
                      mono: false)
            infoBlock(primary: system.chip.isEmpty ? "—" : system.chip,
                      sub: "\(system.coreSummary) · \(system.memoryGB) GB",
                      mono: false)
            infoBlock(primary: system.serial,
                      sub: "up \(system.uptimeText)",
                      mono: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(bannerBackground)
        .layoutPriority(1)      // give system info the larger share (≈1.5)
    }

    private func infoBlock(primary: String, sub: String, mono: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(primary)
                .font(mono
                      ? .system(size: 12, design: .monospaced)
                      : .system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white.opacity(mono ? 0.6 : 0.88))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(sub)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.42))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // MARK: - Storage Banner (bottom)

    private var storageBanner: some View {
        HStack(spacing: 16) {
            ZStack {
                StorageRing(pct: storage.usedPct, color: blue)
                    .frame(width: 42, height: 42)
                Text("\(Int(storage.usedPct.rounded()))%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.85))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(storage.volumeName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                    Spacer()
                    Text(storage.fileSystem)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.25))
                        .tracking(0.4)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(blue)
                            .frame(width: geo.size.width * CGFloat(storage.usedPct / 100))
                    }
                }
                .frame(height: 6)

                HStack(spacing: 16) {
                    storageLegend(color: blue, label: "Used", value: formatBytes(storage.usedBytes))
                    storageLegend(color: Color.white.opacity(0.2), label: "Free", value: formatBytes(storage.freeBytes))
                }
            }

            Text(formatBytes(storage.totalBytes))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.25))
                .frame(alignment: .bottomTrailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(bannerBackground)
    }

    private func storageLegend(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label)
                .foregroundStyle(Color.white.opacity(0.4))
            Text(value)
                .foregroundStyle(Color.white.opacity(0.7))
                .fontWeight(.semibold)
        }
        .font(.system(size: 10, design: .monospaced))
    }

    // MARK: - Shared

    private var bannerBackground: some View {
        RoundedRectangle(cornerRadius: 11)
            .fill(Color.white.opacity(0.03))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(Color.white.opacity(0.05), lineWidth: 0.5)
            )
    }

    private var batteryColor: Color {
        battery.percent <= 20 ? Color(red: 1, green: 0.27, blue: 0.23) : green
    }

    private var chargeLabel: String {
        if !battery.hasBattery { return "AC Power" }
        return battery.isCharging ? "Charging · \(battery.source)"
             : battery.isPlugged ? "Plugged In · \(battery.source)"
             : "On Battery"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        return String(format: "%.1f GB", gb)
    }
}

// MARK: - Semicircle Gauge

struct SemicircleGauge: View {
    let pct: Double
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let cy = size.height - 5
            let R  = min(cx, cy) - 3
            let sw: CGFloat = 6

            var bg = Path()
            bg.addArc(center: CGPoint(x: cx, y: cy), radius: R,
                      startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            ctx.stroke(bg, with: .color(.white.opacity(0.08)),
                       style: StrokeStyle(lineWidth: sw, lineCap: .round))

            let frac = min(1, max(0, pct / 100))
            if frac > 0.005 {
                var fill = Path()
                fill.addArc(center: CGPoint(x: cx, y: cy), radius: R,
                            startAngle: .degrees(180),
                            endAngle: .degrees(180 + frac * 180), clockwise: false)
                ctx.stroke(fill, with: .color(color),
                           style: StrokeStyle(lineWidth: sw, lineCap: .round))
            }

            ctx.draw(
                Text("\(Int(pct.rounded()))%")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.9)),
                at: CGPoint(x: cx, y: cy - 9)
            )
        }
    }
}

// MARK: - Storage Ring

struct StorageRing: View {
    let pct: Double
    var color: Color = Color(red: 0.04, green: 0.52, blue: 1)

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let cy = size.height / 2
            let r  = min(cx, cy) - 3
            let sw: CGFloat = 5.5

            var track = Path()
            track.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                         startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
            ctx.stroke(track, with: .color(.white.opacity(0.1)), lineWidth: sw)

            let frac = min(1, max(0, pct / 100))
            var used = Path()
            used.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + frac * 360), clockwise: false)
            ctx.stroke(used, with: .color(color),
                       style: StrokeStyle(lineWidth: sw, lineCap: .round))
        }
    }
}
