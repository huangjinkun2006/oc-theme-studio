import AppKit

// MARK: - macOS 26 Liquid Glass bridge
//
// Wraps an existing view in Apple's official NSGlassEffectView (macOS 26+),
// keeping the wrapped view — and every control/outlet/action inside it — fully
// intact. On older systems (or the Aero theme) the wrapper is a plain NSView
// so the caller's frame math is identical in both cases.
//
// Key rule from Apple's "Adopting Liquid Glass" guidance: the content placed
// inside glass must NOT paint an opaque background, or it hides the effect.
// `LiquidGlass.clearOpaqueBackground(in:)` is called by the host to strip the
// big section backgrounds under the macOS 26 theme so the glass shows through.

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
                // Strip opaque section backgrounds so the glass can actually
                // be seen through the content (Apple's adoption guidance).
                LiquidGlass.clearOpaqueBackground(in: content)

                let g = NSGlassEffectView()
                g.contentView = content
                g.cornerRadius = cornerRadius
                g.style = .regular
                // Neutral tint: let the wallpaper/content infuse the glass.
                g.tintColor = NSColor.controlAccentColor.withAlphaComponent(0.05)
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

    /// Clears layer backgrounds that would otherwise hide the glass effect.
    /// Only the known large section background colours are cleared; control
    /// accents (dividers, selected rows, status dots) are left untouched.
    static func clearOpaqueBackground(in root: NSView) {
        guard isActive else { return }
        let opaque = {
            (AppTheme.shared.palette.rail, AppTheme.shared.palette.surface)
        }()
        func clear(_ v: NSView) {
            if v.wantsLayer, let bg = v.layer?.backgroundColor {
                if bg ~= opaque.0.cgColor || bg ~= opaque.1.cgColor {
                    v.layer?.backgroundColor = NSColor.clear.cgColor
                }
            }
            for s in v.subviews { clear(s) }
        }
        clear(root)
    }
}

private func ~= (a: CGColor, b: CGColor) -> Bool {
    guard a.numberOfComponents == b.numberOfComponents,
          let ac = a.components, let bc = b.components else { return false }
    for i in 0..<ac.count {
        if abs(ac[i] - bc[i]) > 0.01 { return false }
    }
    return true
}
