import AppKit

// MARK: - macOS 26 Liquid Glass bridge
//
// Wraps an existing view in Apple's official NSGlassEffectView (macOS 26+),
// keeping the wrapped view — and every control/outlet/action inside it — fully
// intact. On older systems (or the Aero theme) the wrapper is a plain NSView
// so the caller's frame math is identical in both cases.

enum LiquidGlass {
    /// Returns the view that should be placed in the layout slot: a glass
    /// effect view on macOS 26 when the macOS26 theme is active, otherwise the
    /// original view itself.
    static func host(for content: NSView, cornerRadius: CGFloat) -> NSView {
        guard AppTheme.shared.current == .macOS26 else { return content }
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.contentView = content
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            // A subtle neutral tint; the system supplies blur + refraction.
            glass.tintColor = NSColor.controlAccentColor.withAlphaComponent(0.06)
            return glass
        }
        return content
    }

    /// True when an official glass effect is actually active.
    static var isActive: Bool {
        guard AppTheme.shared.current == .macOS26 else { return false }
        if #available(macOS 26.0, *) { return true }
        return false
    }
}
