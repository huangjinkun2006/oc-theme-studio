import AppKit

// MARK: - Frutiger Aero visual engine
//
// Central paint + cell helpers for the optional "Aero" chrome. Nothing here
// touches data/logic: it only draws gradients, glass and glossy controls.
// All app chrome that wants the Aero look routes through these types.

enum AeroPaint {
    // Sky / water palette
    static let skyTop = NSColor(calibratedRed: 0.36, green: 0.70, blue: 0.93, alpha: 1)
    static let skyMid = NSColor(calibratedRed: 0.60, green: 0.85, blue: 0.98, alpha: 1)
    static let skyBottom = NSColor(calibratedRed: 0.86, green: 0.95, blue: 1.00, alpha: 1)

    static let aqua = NSColor(calibratedRed: 0.16, green: 0.62, blue: 0.86, alpha: 1)
    static let blue = NSColor(calibratedRed: 0.06, green: 0.44, blue: 0.80, alpha: 1)
    static let blueLight = NSColor(calibratedRed: 0.40, green: 0.80, blue: 0.99, alpha: 1)

    static let ink = NSColor(calibratedRed: 0.10, green: 0.27, blue: 0.44, alpha: 1)
    static let inkSoft = NSColor(calibratedRed: 0.28, green: 0.45, blue: 0.60, alpha: 1)

    static let glassTop = NSColor.white.withAlphaComponent(0.90)
    static let glassBottom = NSColor.white.withAlphaComponent(0.66)
    static let glassEdge = NSColor.white.withAlphaComponent(0.85)

    static var windowGradient = NSGradient(colors: [skyBottom, skyMid, skyTop])!
    static var glassGradient = NSGradient(colors: [glassBottom, glassTop])!
    static var primaryGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.04, green: 0.40, blue: 0.78, alpha: 1),
        NSColor(calibratedRed: 0.10, green: 0.56, blue: 0.92, alpha: 1),
        NSColor(calibratedRed: 0.38, green: 0.82, blue: 0.99, alpha: 1),
    ])!
    static var secondaryGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.86, green: 0.93, blue: 0.99, alpha: 1),
        NSColor.white.withAlphaComponent(0.98),
    ])!

    /// Top-to-bottom sky wash used as the window backdrop.
    static func drawSky(_ rect: NSRect) {
        windowGradient.draw(in: rect, angle: 90)
    }

    /// Translucent white glass with a bright top hairline and soft rim.
    static func drawGlass(_ rect: NSRect, radius: CGFloat) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        glassGradient.draw(in: path, angle: 90)
        glassEdge.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    /// Glossy button: vertical gradient, rounded body, top highlight band,
    /// inner light rim and a soft drop shadow. Frutiger Aero signature look.
    static func drawGloss(_ rect: NSRect, radius: CGFloat, primary: Bool,
                          pressed: Bool, disabled: Bool) {
        let inset: CGFloat = 1.5
        let body = rect.insetBy(dx: inset, dy: inset + 1)
        let path = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        NSShadow().set() // reset any inherited shadow
        let sh = NSShadow()
        sh.shadowColor = NSColor(calibratedWhite: 0.18, alpha: disabled ? 0.05 : 0.28)
        sh.shadowOffset = NSSize(width: 0, height: -1.5)
        sh.shadowBlurRadius = pressed ? 2 : 5
        sh.set()
        (primary ? blue : NSColor(calibratedWhite: 0.45, alpha: 1)).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        if disabled {
            NSColor(calibratedWhite: 0.78, alpha: 0.85).setFill()
            path.fill()
        } else if pressed {
            (primary ? blue : aqua).setFill()
            path.fill()
        } else if primary {
            primaryGradient.draw(in: path, angle: 90)
        } else {
            secondaryGradient.draw(in: path, angle: 90)
        }

        // Glossy highlight across the upper half.
        let hiH = body.height * 0.46
        let hi = NSRect(x: body.minX + 1.5, y: body.maxY - hiH - 1,
                        width: body.width - 3, height: hiH)
        let hiPath = NSBezierPath(roundedRect: hi,
                                  xRadius: max(1, radius - 2),
                                  yRadius: max(1, radius - 2))
        NSGradient(colors: [
            NSColor.white.withAlphaComponent(primary ? 0.34 : 0.46),
            NSColor.white.withAlphaComponent(0.01),
        ])?.draw(in: hiPath, angle: 90)

        // Thin bright rim, darker bottom edge for depth.
        glassEdge.withAlphaComponent(primary ? 0.65 : 0.95).setStroke()
        path.lineWidth = 1
        path.stroke()
        NSColor(calibratedWhite: 0.25, alpha: primary ? 0.18 : 0.12).setStroke()
        let bottom = NSBezierPath()
        bottom.move(to: NSPoint(x: body.minX + radius, y: body.minY + 0.5))
        bottom.line(to: NSPoint(x: body.maxX - radius, y: body.minY + 0.5))
        bottom.lineWidth = 1
        bottom.stroke()
    }
}

/// Sky-gradient backdrop inserted behind a window's content. Draws the Aero
/// wash so translucent glass columns reveal blue depth underneath.
final class AeroSkyView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }
    override func draw(_ dirtyRect: NSRect) {
        if AppTheme.shared.current == .aero {
            AeroPaint.drawSky(bounds)
        } else {
            MacOS26Paint.drawBackdrop(bounds)
        }
    }
}

/// Soft, colourful wallpaper-like backdrop for the macOS 26 theme. Liquid
/// glass needs something behind it to refract; a flat fill shows no effect.
enum MacOS26Paint {
    static func drawBackdrop(_ rect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        rect.fill()

        guard #available(macOS 26.0, *) else { return }
        // Large, very soft colour blooms in system accent hues. Radial
        // gradients give the glass surfaces something to bend and tint.
        let blooms: [(NSPoint, CGFloat, NSColor)] = [
            (NSPoint(x: rect.width * 0.12, y: rect.height * 0.10), rect.width * 0.55,
             NSColor.systemBlue.withAlphaComponent(0.20)),
            (NSPoint(x: rect.width * 0.92, y: rect.height * 0.32), rect.width * 0.50,
             NSColor.systemPurple.withAlphaComponent(0.16)),
            (NSPoint(x: rect.width * 0.45, y: rect.height * 0.92), rect.width * 0.60,
             NSColor.systemTeal.withAlphaComponent(0.16)),
        ]
        for (center, radius, color) in blooms {
            let g = NSGradient(colors: [color, color.withAlphaComponent(0)])!
            g.draw(fromCenter: center, radius: 0,
                   toCenter: center, radius: radius, options: [])
        }
    }
}

/// Glossy button cell used by UI.button / UI.primaryButton. Draws everything
/// itself so the Aero look is identical in every window, while keeping the
/// NSButton target/action/state machinery untouched.
final class AeroButtonCell: NSButtonCell {
    var aeroPrimary = false

    override init(textCell aString: String) {
        super.init(textCell: aString)
        isBordered = false
    }
    required init(coder: NSCoder) {
        super.init(coder: coder)
        isBordered = false
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let radius = min(9, cellFrame.height / 2)
        AeroPaint.drawGloss(cellFrame, radius: radius,
                            primary: aeroPrimary,
                            pressed: isHighlighted,
                            disabled: !isEnabled)

        let titleColor: NSColor = {
            if !isEnabled { return NSColor(calibratedWhite: 0.45, alpha: 1) }
            return aeroPrimary ? .white : AeroPaint.ink
        }()
        let font = font ?? NSFont.systemFont(ofSize: 12, weight: .semibold)
        // Subtle shadow behind label text keeps it legible over the gloss
        // highlight band without changing the control's target/action.
        let shadow = NSShadow()
        shadow.shadowColor = aeroPrimary
            ? NSColor(calibratedWhite: 0.05, alpha: 0.55)
            : NSColor.white.withAlphaComponent(0.75)
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.shadowBlurRadius = aeroPrimary ? 1.2 : 0.6
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: titleColor,
            .shadow: shadow,
        ]

        if let img = image {
            let side: CGFloat = min(15, cellFrame.height - 8)
            let gap: CGFloat = 5
            let text = title as NSString
            let tw = text.size(withAttributes: attrs).width
            let total = side + gap + tw
            var x = cellFrame.minX + (cellFrame.width - total) / 2
            let y = cellFrame.midY - side / 2
            let imgRect = NSRect(x: x, y: y, width: side, height: side)
            img.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1)
            x += side + gap
            text.draw(at: NSPoint(x: x, y: cellFrame.midY - font.pointSize * 0.36),
                      withAttributes: attrs)
        } else {
            let str = NSAttributedString(string: title, attributes: attrs)
            let sz = str.size()
            let x = cellFrame.minX + (cellFrame.width - sz.width) / 2
            let y = cellFrame.minY + (cellFrame.height - sz.height) / 2
            str.draw(at: NSPoint(x: x, y: y))
        }
    }
}
