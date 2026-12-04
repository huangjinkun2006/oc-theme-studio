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
        static let badge: CGFloat = 6
        static let thumb: CGFloat = 8
        static let control: CGFloat = 8
        static let table: CGFloat = 10
        static let card: CGFloat = 12
        static let panel: CGFloat = 16
    }

    /// Semantic colours for native chrome. Dynamic colours follow the system
    /// appearance; status colours use the system palette for the same reason.
    enum Color {
        static let text = NSColor.labelColor
        static let textSecondary = NSColor.secondaryLabelColor
        static let textTertiary = NSColor.tertiaryLabelColor
        static let background = NSColor.windowBackgroundColor
        static let surface = NSColor.controlBackgroundColor
        static let canvas = NSColor(calibratedWhite: 0.14, alpha: 1)
        static let separator = NSColor.separatorColor
        static let accent = NSColor.controlAccentColor
        static var accentSoft: NSColor { NSColor.controlAccentColor.withAlphaComponent(0.14) }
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
