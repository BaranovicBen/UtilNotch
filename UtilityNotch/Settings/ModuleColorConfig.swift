import SwiftUI

/// User-customizable colors per module. Hex strings ("RRGGBB"); empty string = use the built-in
/// default. Persisted via `PersistenceManager` under `.moduleColors`.
struct ModuleColorConfig: Codable, Equatable {

    // MARK: Music
    /// Overall module accent / glow. Empty = use the album-derived `waveColor`.
    var musicGlowHex: String
    /// Visualizer zone colors (low/green, mid/amber, high/red).
    var musicVizLowHex: String
    var musicVizMidHex: String
    var musicVizHighHex: String

    /// Generic per-module accent tint, keyed by module id. Missing = module default.
    var moduleAccentHex: [String: String]

    // MARK: Active Apps (memory-pressure zone colors)
    // Optional so older persisted configs (written before these existed) still decode — a missing
    // key decodes to nil and falls back to the default below.
    var activeAppsNormalHex: String?
    var activeAppsHeavyHex: String?
    var activeAppsCriticalHex: String?

    // MARK: Quick Notes
    /// Note hover halo color. Optional/empty = built-in blue default.
    var notesGlowHex: String?

    // MARK: Network (throughput colors)
    /// Upload / download rate colors. Optional/empty = built-in defaults.
    var networkUploadHex: String?
    var networkDownloadHex: String?
    /// Connection status up / down colors. Optional/empty = built-in defaults.
    var networkStatusUpHex: String?
    var networkStatusDownHex: String?

    // MARK: System Overview (gauge + accent colors)
    /// GPU gauge, CPU gauge, battery accent, storage accent. Optional/empty = built-in defaults.
    var systemGPUHex: String?
    var systemCPUHex: String?
    var systemBatteryHex: String?
    var systemStorageHex: String?

    // MARK: Defaults (match the current UNConstants palette)
    static let defaultGlow = ""                 // "" → album waveColor
    static let defaultVizLow  = "34C759"        // successGreen
    static let defaultVizMid  = "FF9F0A"        // amber
    static let defaultVizHigh = "FF453A"        // destructiveRed

    static let defaultAANormal   = "34C759"     // successGreen
    static let defaultAAHeavy    = "FF9F0A"     // amber
    static let defaultAACritical = "FF453A"     // destructiveRed

    static let defaultNotesGlow  = "0A84FF"     // accentBlue

    static let defaultNetUpload     = "64D2FF"    // cyan
    static let defaultNetDownload   = "5E9BC1"    // steel blue
    static let defaultNetStatusUp   = "30D158"    // green
    static let defaultNetStatusDown = "FF453A"    // red

    static let defaultSysGPU     = "5E5CE6"       // purple gauge
    static let defaultSysCPU     = "FF9E0A"       // orange gauge
    static let defaultSysBattery = "30D159"       // green charge/health accent
    static let defaultSysStorage = "0A85FF"       // blue storage accent

    static let `default` = ModuleColorConfig(
        musicGlowHex: defaultGlow,
        musicVizLowHex: defaultVizLow,
        musicVizMidHex: defaultVizMid,
        musicVizHighHex: defaultVizHigh,
        moduleAccentHex: [:],
        activeAppsNormalHex: nil,
        activeAppsHeavyHex: nil,
        activeAppsCriticalHex: nil,
        notesGlowHex: nil,
        networkUploadHex: nil,
        networkDownloadHex: nil,
        networkStatusUpHex: nil,
        networkStatusDownHex: nil,
        systemGPUHex: nil,
        systemCPUHex: nil,
        systemBatteryHex: nil,
        systemStorageHex: nil
    )

    // MARK: Resolved colors

    /// Custom music glow/accent, or nil to fall back to the album color.
    var musicGlowColor: Color? {
        musicGlowHex.isEmpty ? nil : Color(hex: musicGlowHex)
    }
    var musicVizLow:  Color { Color(hex: musicVizLowHex.isEmpty  ? Self.defaultVizLow  : musicVizLowHex) }
    var musicVizMid:  Color { Color(hex: musicVizMidHex.isEmpty  ? Self.defaultVizMid  : musicVizMidHex) }
    var musicVizHigh: Color { Color(hex: musicVizHighHex.isEmpty ? Self.defaultVizHigh : musicVizHighHex) }

    /// Active Apps pressure-zone colors — custom hex, or the built-in default when unset/empty.
    var activeAppsNormal: Color {
        Color(hex: Self.resolvedHex(activeAppsNormalHex, fallback: Self.defaultAANormal))
    }
    var activeAppsHeavy: Color {
        Color(hex: Self.resolvedHex(activeAppsHeavyHex, fallback: Self.defaultAAHeavy))
    }
    var activeAppsCritical: Color {
        Color(hex: Self.resolvedHex(activeAppsCriticalHex, fallback: Self.defaultAACritical))
    }

    /// Quick Notes hover halo color — custom hex, or the built-in blue default.
    var notesGlowColor: Color {
        Color(hex: Self.resolvedHex(notesGlowHex, fallback: Self.defaultNotesGlow))
    }

    /// Network upload / download colors — custom hex, or the built-in defaults.
    var networkUpload: Color {
        Color(hex: Self.resolvedHex(networkUploadHex, fallback: Self.defaultNetUpload))
    }
    var networkDownload: Color {
        Color(hex: Self.resolvedHex(networkDownloadHex, fallback: Self.defaultNetDownload))
    }
    var networkStatusUp: Color {
        Color(hex: Self.resolvedHex(networkStatusUpHex, fallback: Self.defaultNetStatusUp))
    }
    var networkStatusDown: Color {
        Color(hex: Self.resolvedHex(networkStatusDownHex, fallback: Self.defaultNetStatusDown))
    }

    /// System Overview gauge / accent colors — custom hex, or the built-in defaults.
    var systemGPU: Color {
        Color(hex: Self.resolvedHex(systemGPUHex, fallback: Self.defaultSysGPU))
    }
    var systemCPU: Color {
        Color(hex: Self.resolvedHex(systemCPUHex, fallback: Self.defaultSysCPU))
    }
    var systemBattery: Color {
        Color(hex: Self.resolvedHex(systemBatteryHex, fallback: Self.defaultSysBattery))
    }
    var systemStorage: Color {
        Color(hex: Self.resolvedHex(systemStorageHex, fallback: Self.defaultSysStorage))
    }

    /// Per-module accent, or nil to use that module's built-in tint.
    func accentColor(for moduleID: String) -> Color? {
        guard let hex = Self.normalizedHex(moduleAccentHex[moduleID]) else { return nil }
        return Color(hex: hex)
    }

    private static func resolvedHex(_ hex: String?, fallback: String) -> String {
        normalizedHex(hex) ?? fallback
    }

    private static func normalizedHex(_ hex: String?) -> String? {
        guard let hex else { return nil }
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .unicodeScalars
            .filter { CharacterSet(charactersIn: "0123456789ABCDEF").contains($0) }
        guard cleaned.count == 6 else { return nil }
        return String(String.UnicodeScalarView(cleaned))
    }
}
