import AppKit

// MARK: - App-wide visual theme switching
//
// Two chrome themes share the exact same controls/outlets/actions:
//   .aero      Frutiger Aero — sky gradient, glass, self-drawn glossy buttons
//   .macOS26   macOS 26 (Tahoe) — native AppKit controls, system accent,
//              fluent "Liquid Glass" style surfaces
// Only colours / control factories branch on the theme; no data or EFI logic
// reads this state.

enum AppThemeKind: String, CaseIterable {
    case aero = "aero"
    case macOS26 = "macos26"

    var label: String {
        switch self {
        case .aero: return "Frutiger Aero（天蓝玻璃）"
        case .macOS26: return "macOS 26（原生液态玻璃）"
        }
    }

    var shortLabel: String {
        switch self {
        case .aero: return "Frutiger Aero"
        case .macOS26: return "macOS 26"
        }
    }
}

final class AppTheme {
    static let shared = AppTheme()
    static let changedNotification = Notification.Name("OCAppThemeChanged")

    private(set) var current: AppThemeKind

    private init() {
        // OCTHEME_UI is a debug override so both themes can be snapshotted
        // without driving the GUI; normal launches read from state.json.
        let env = ProcessInfo.processInfo.environment["OCTHEME_UI"] ?? ""
        let raw = env.isEmpty
            ? ((jsonRead(Paths.state)?["appTheme"] as? String) ?? "")
            : env
        self.current = AppThemeKind(rawValue: raw) ?? .aero
    }

    func set(_ kind: AppThemeKind, notify: Bool = true) {
        guard kind != current else { return }
        current = kind
        var s = jsonRead(Paths.state) ?? [:]
        s["appTheme"] = kind.rawValue
        try? jsonWrite(s, to: Paths.state)
        if notify {
            NotificationCenter.default.post(name: AppTheme.changedNotification, object: kind)
        }
    }

    // MARK: Palette per theme. Design.Color forwards to these.

    struct Palette {
        let text: NSColor
        let textSecondary: NSColor
        let textTertiary: NSColor
        let background: NSColor
        let surface: NSColor
        let glassEdge: NSColor
        let separator: NSColor
        let accent: NSColor
        let brand: NSColor
        let rail: NSColor
        let railIcon: NSColor
        let railDivider: NSColor
        let railHover: NSColor
        let railSelected: NSColor
    }

    var palette: Palette {
        switch current {
        case .aero:
            return Palette(
                text: AeroPaint.ink,
                textSecondary: AeroPaint.inkSoft,
                textTertiary: NSColor(calibratedRed: 0.45, green: 0.58, blue: 0.70, alpha: 1),
                background: AeroPaint.skyMid,
                surface: NSColor.white.withAlphaComponent(0.82),
                glassEdge: AeroPaint.glassEdge,
                separator: NSColor(calibratedRed: 0.55, green: 0.72, blue: 0.86, alpha: 0.45),
                accent: AeroPaint.blue,
                brand: AeroPaint.blue,
                rail: AeroPaint.skyTop.withAlphaComponent(0.55),
                railIcon: AeroPaint.ink,
                railDivider: NSColor.white.withAlphaComponent(0.5),
                railHover: NSColor.white.withAlphaComponent(0.28),
                railSelected: AeroPaint.aqua.withAlphaComponent(0.32)
            )
        case .macOS26:
            // Native system colours: dynamic (light/dark), system accent,
            // standard materials. No hand-picked hues — "official controls".
            return Palette(
                text: .labelColor,
                textSecondary: .secondaryLabelColor,
                textTertiary: .tertiaryLabelColor,
                background: .windowBackgroundColor,
                surface: .controlBackgroundColor,
                glassEdge: NSColor.separatorColor.withAlphaComponent(0.6),
                separator: .separatorColor,
                accent: .controlAccentColor,
                brand: .controlAccentColor,
                rail: .controlBackgroundColor,
                railIcon: .secondaryLabelColor,
                railDivider: NSColor.separatorColor.withAlphaComponent(0.6),
                railHover: NSColor.controlAccentColor.withAlphaComponent(0.08),
                railSelected: NSColor.controlAccentColor.withAlphaComponent(0.14)
            )
        }
    }
}
