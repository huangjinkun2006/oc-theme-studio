import AppKit

// MARK: - macOS 26 Liquid Glass bridge
//
// Wraps an existing view in Apple's official NSGlassEffectView (macOS 26+),
// keeping the wrapped view — and every control/outlet/action inside it — fully
// intact. On older systems (or the Aero theme) the wrapper is a plain NSView
// so the caller's frame math is identical in both cases.

/// Layout-stable container: callers set `frame`, and it forwards the exact
/// bounds to the official glass view and its content. This lets entire app
/// sections (sidebar / columns / status bar) sit in AppKit's liquid glass
/// without changing any of the existing frame math.
final class LiquidGlassHost: NSView {
    let content: NSView
    private let glass: NSView?

    init(content: NSView, cornerRadius: CGFloat) {
        self.content = content
        var glassView: NSView?
        if LiquidGlass.isActive {
            if #available(macOS 26.0, *) {
                let g = NSGlassEffectView()
                g.contentView = content
                g.cornerRadius = cornerRadius
                g.style = .regular
                g.tintColor = NSColor.controlAccentColor.withAlphaComponent(0.06)
                glassView = g
            }
        }
        self.glass = glassView
        super.init(frame: .zero)
        addSubview(glassView ?? content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        if let g = glass {
            g.frame = bounds
            content.frame = g.bounds
        } else {
            content.frame = bounds
        }
    }
}

enum LiquidGlass {
    /// Returns the view that should be placed in the layout slot: a glass
    /// effect view on macOS 26 when the macOS26 theme is active, otherwise the
    /// original view itself.
    static func host(for content: NSView, cornerRadius: CGFloat) -> NSView {
        guard AppTheme.shared.current == .macOS26 else { return content }
        if #available(macOS 26.0, *) {
            return LiquidGlassHost(content: content, cornerRadius: cornerRadius)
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
