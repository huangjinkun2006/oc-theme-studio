import AppKit
import UniformTypeIdentifiers

// MARK: - Design tokens
//
// Single source of truth for the app's native (non-store, non-boot-preview)
// chrome. The store keeps its own bright `StorePalette` on purpose, and boot
// previews keep their fixed artwork colours; neither is overridden here.
// This file only centralises values that were previously scattered as magic
// numbers across the UI factories and window builders.

enum Design {

    /// Typography scale. Refreshed to a calmer, more legible tool-like scale:
    /// small text is no longer microscopic and headings have real hierarchy.
    enum Font {
        static let micro: CGFloat = 10
        static let caption: CGFloat = 11
        static let captionStrong: CGFloat = 11.5
        static let small: CGFloat = 12
        static let smallStrong: CGFloat = 12.5
        static let body: CGFloat = 13
        static let bodyStrong: CGFloat = 13.5
        static let title: CGFloat = 15
        static let headline: CGFloat = 19

        static func regular(_ size: CGFloat = body) -> NSFont {
            .systemFont(ofSize: size)
        }
        static func medium(_ size: CGFloat = body) -> NSFont {
            .systemFont(ofSize: size, weight: .medium)
        }
        static func semibold(_ size: CGFloat = body) -> NSFont {
            .systemFont(ofSize: size, weight: .semibold)
        }
        static func mono(_ size: CGFloat = body) -> NSFont {
            .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    /// Spacing scale used by form/card/toolbar layouts. More generous than the
    /// original 4pt rhythm so panels no longer feel compressed.
    enum Space {
        static let xs: CGFloat = 6
        static let sm: CGFloat = 10
        static let md: CGFloat = 14
        static let lg: CGFloat = 18
        static let xl: CGFloat = 22
        static let xxl: CGFloat = 28
    }

    /// Corner radii. Slightly rounder, still restrained and native-looking.
    enum Radius {
        static let badge: CGFloat = 8
        static let thumb: CGFloat = 9
        static let control: CGFloat = 10
        static let table: CGFloat = 12
        static let card: CGFloat = 14
        static let panel: CGFloat = 18
    }

    /// Semantic colours. Forwarded to the active AppTheme palette so every
    /// control follows the selected chrome theme (Aero / macOS 26) without
    /// any caller knowing which one is active. Status colours stay system.
    enum Color {
        private static var p: AppTheme.Palette { AppTheme.shared.palette }

        static var text: NSColor { p.text }
        static var textSecondary: NSColor { p.textSecondary }
        static var textTertiary: NSColor { p.textTertiary }
        static var background: NSColor { p.background }
        static var surface: NSColor { p.surface }
        /// Background for the large section containers that sit inside the
        /// macOS 26 glass. Must be transparent there or it hides the glass;
        /// other themes keep their normal opaque surface.
        static var sectionSurface: NSColor {
            AppTheme.shared.current == .macOS26 ? .clear : p.surface
        }
        static var glassEdge: NSColor { p.glassEdge }
        static let canvas = NSColor(calibratedWhite: 0.14, alpha: 1)
        static var separator: NSColor { p.separator }
        static var accent: NSColor { p.accent }
        static var accentSoft: NSColor { p.accent.withAlphaComponent(0.14) }

        static var brand: NSColor { p.brand }
        static var brandDeep: NSColor { p.brand }
        static var brandSoft: NSColor { p.brand.withAlphaComponent(0.13) }

        static var rail: NSColor { p.rail }
        static var railIcon: NSColor { p.railIcon }
        static var railDivider: NSColor { p.railDivider }
        static var railHover: NSColor { p.railHover }
        static var railSelected: NSColor { p.railSelected }

        static let success = NSColor.systemGreen
        static let warning = NSColor.systemOrange
        static let danger = NSColor.systemRed
        static let info = NSColor.systemBlue

        /// 语义化语气，供状态文字统一取色（normal / success / danger）。
        enum Tone { case normal, success, danger }
    }

    /// Creates a fixed calibrated colour from a 6-digit hex string, so the
    /// store's light palette can be written exactly like the web CSS tokens.
    static func hex(_ rgb: String, alpha: CGFloat = 1) -> NSColor {
        guard rgb.count == 6, let v = UInt32(rgb, radix: 16) else {
            return .controlBackgroundColor
        }
        return NSColor(calibratedRed: CGFloat((v >> 16) & 0xff) / 255,
                       green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: alpha)
    }

    /// Utility types used by the app's file panels. Centralised so every
    /// panel uses the same modern `allowedContentTypes` path (no deprecated
    /// `allowedFileTypes`).
    enum FileType {
        static func contentTypes(_ extensions: [String]) -> [UTType] {
            extensions.compactMap { UTType(filenameExtension: $0) }
        }

        /// Applies a set of allowed extensions to a panel using the modern API.
        /// Unknown extensions still produce a dynamic UTType on macOS 11+.
        static func allow(_ extensions: [String], on panel: NSSavePanel) {
            let types = contentTypes(extensions)
            if !types.isEmpty { panel.allowedContentTypes = types }
        }
    }
}
