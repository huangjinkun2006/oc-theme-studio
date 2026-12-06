import AppKit
import ImageIO
import QuartzCore

// MARK: - Small factory helpers

/// Bounded, thread-safe thumbnail cache shared by every theme row. Decoding a
/// full 1920×1080 background just to draw a 46×46 table cell was the biggest
/// main-thread cost while scrolling the theme list; rows now ask for a small
/// CGImageSource thumbnail, decode it off the main thread and keep the result
/// here so reloads / scroll-backs are free.
final class ThemeRowThumbCache {
    static let shared = ThemeRowThumbCache()
    private let lock = NSLock()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 320
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func image(_ key: String) -> NSImage? {
        guard !key.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        return cache.object(forKey: key as NSString)
    }

    /// Safe to call from any queue: CGImageSource is thread-safe and the small
    /// NSImage is only handed to the main thread afterwards.
    func decode(_ url: URL, key: String, maxPx: Int = 96) -> NSImage? {
        if let hit = image(key) { return hit }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPx,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        lock.lock()
        cache.setObject(img, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
        lock.unlock()
        return img
    }

    func remove(_ key: String) {
        guard !key.isEmpty else { return }
        lock.lock(); cache.removeObject(forKey: key as NSString); lock.unlock()
    }
}


enum UI {
    static func label(_ text: String, size: CGFloat = Design.Font.body,
                      weight: NSFont.Weight = .regular,
                      color: NSColor = Design.Color.text,
                      align: NSTextAlignment = .left) -> NSTextField {
        // Every factory funnels its caption through L() so the whole UI
        // follows the language picker without touching 250+ call sites.
        let f = NSTextField(labelWithString: L(text))
        f.font = .systemFont(ofSize: size, weight: weight)
        f.textColor = color
        f.alignment = align
        f.lineBreakMode = .byTruncatingTail
        f.isSelectable = false
        return f
    }

    static func section(_ text: String) -> NSTextField {
        label(text, size: Design.Font.captionStrong,
              weight: .semibold, color: Design.Color.textSecondary)
    }

    /// Group heading in the right-hand panel. System Settings uses plain
    /// secondary-label headings — no coloured bar, no accent hue.
    static func panelSection(_ text: String) -> NSTextField {
        let f = label(text, size: Design.Font.smallStrong,
                      weight: .semibold, color: Design.Color.textSecondary)
        return f
    }

    /// Status block for the right-hand EFI column. The rounded surface and
    /// padding are drawn by StatusPanelLabel; callers can still use the
    /// standard NSTextField API (`stringValue`, lineBreakMode, …).
    static func statusPanel(_ text: String, size: CGFloat = Design.Font.smallStrong,
                            color: NSColor = Design.Color.textSecondary) -> NSTextField {
        let f = StatusPanelLabel(L(text))
        f.font = Design.Font.regular(size)
        f.textColor = color
        f.lineBreakMode = .byWordWrapping
        f.maximumNumberOfLines = 0
        f.isSelectable = false
        return f
    }

    static func button(_ title: String, height: CGFloat = 30,
                       accent: Bool = false) -> NSButton {
        let t = L(title)
        let b = NSButton(title: t, target: nil, action: nil)
        b.controlSize = .regular
        b.frame.size.height = height
        if AppTheme.shared.current == .aero {
            let cell = AeroButtonCell(textCell: t)
            cell.aeroPrimary = accent
            cell.font = .systemFont(ofSize: Design.Font.body,
                                    weight: accent ? .semibold : .medium)
            b.cell = cell
        } else {
            // macOS 26: official AppKit rounded bezel + system accent tint.
            b.bezelStyle = .rounded
            b.isBordered = true
            b.font = .systemFont(ofSize: Design.Font.body,
                                 weight: accent ? .semibold : .medium)
            if accent {
                b.bezelColor = Design.Color.accent
                b.contentTintColor = .white
            } else {
                b.contentTintColor = Design.Color.text
            }
        }
        if accent { b.keyEquivalent = "\r" }
        return b
    }

    /// Primary action. Aero = self-drawn glossy; macOS 26 = native rounded
    /// bezel tinted with the system accent colour (no custom drawing).
    static func primaryButton(_ title: String, height: CGFloat = 30) -> NSButton {
        let t = L(title)
        let b = NSButton(title: t, target: nil, action: nil)
        b.controlSize = .regular
        b.frame.size.height = height
        if AppTheme.shared.current == .aero {
            let cell = AeroButtonCell(textCell: t)
            cell.aeroPrimary = true
            cell.font = Design.Font.semibold(Design.Font.body)
            b.cell = cell
        } else {
            b.bezelStyle = .rounded
            b.isBordered = true
            b.font = Design.Font.semibold(Design.Font.body)
            b.bezelColor = Design.Color.accent
            b.contentTintColor = .white
        }
        return b
    }

    /// Soften a secondary button's font. Aero buttons draw themselves via the
    /// cell; macOS 26 buttons keep the native bezel and only normalise font.
    static func soften(_ b: NSButton, fontSize: CGFloat = Design.Font.small) {
        if b.cell is AeroButtonCell {
            b.cell?.font = .systemFont(ofSize: fontSize, weight: .medium)
            return
        }
        b.isBordered = true
        b.bezelStyle = .rounded
        b.controlSize = .regular
        b.contentTintColor = Design.Color.text
        b.font = .systemFont(ofSize: fontSize, weight: .regular)
    }

    static func checkbox(_ title: String, on: Bool = true) -> NSButton {
        let b = NSButton(checkboxWithTitle: L(title), target: nil, action: nil)
        b.state = on ? .on : .off
        b.font = Design.Font.regular(Design.Font.small)
        b.frame.size.height = 22
        return b
    }

    static func field(_ placeholder: String, value: String = "") -> NSTextField {
        let f = NSTextField(string: value)
        f.placeholderString = L(placeholder)
        f.font = Design.Font.regular()
        f.bezelStyle = .roundedBezel
        f.frame.size.height = 28
        return f
    }

    static func card(title: String? = nil) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.fillColor = Design.Color.surface
        box.borderColor = Design.Color.glassEdge
        box.borderWidth = 1
        box.cornerRadius = Design.Radius.card
        box.title = title ?? ""
        box.titlePosition = .noTitle
        return box
    }

    /// Shared surface treatment. Aero = translucent glass with bright rim and
    /// soft shadow; macOS 26 = flat native surface with a hairline edge.
    static func surface(_ view: NSView, radius: CGFloat = Design.Radius.card) {
        view.wantsLayer = true
        view.layer?.backgroundColor = Design.Color.surface.cgColor
        view.layer?.cornerRadius = radius
        view.layer?.borderWidth = 1
        view.layer?.borderColor = Design.Color.glassEdge.cgColor
        view.layer?.masksToBounds = false
        if AppTheme.shared.current == .aero {
            view.layer?.shadowColor = NSColor(calibratedWhite: 0.25, alpha: 1).cgColor
            view.layer?.shadowOpacity = 0.12
            view.layer?.shadowOffset = NSSize(width: 0, height: -2)
            view.layer?.shadowRadius = 6
        } else {
            view.layer?.shadowOpacity = 0
        }
    }

    /// Adds an SF Symbol to a button without changing its target/action. Used
    /// for the two primary actions where an icon actually clarifies the label.
    static func symbol(_ name: String, on button: NSButton, size: CGFloat = 14) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        else { return }
        image.size = NSSize(width: size, height: size)
        button.image = image
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyUpOrDown
    }

    static func hLine() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = Design.Color.separator.cgColor
        v.frame.size.height = 1
        return v
    }

    static func badge(_ text: String, color: NSColor) -> NSTextField {
        let f = label(text, size: Design.Font.caption, weight: .semibold,
                      color: color, align: .center)
        f.wantsLayer = true
        f.layer?.backgroundColor = color.withAlphaComponent(0.14).cgColor
        f.layer?.cornerRadius = Design.Radius.badge
        return f
    }
}

/// Text cell with real inner padding, so status paragraphs do not touch the
/// rounded panel edge.
final class InsetTextFieldCell: NSTextFieldCell {
    var inset = NSSize(width: 10, height: 7)
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        rect.insetBy(dx: inset.width, dy: inset.height)
    }
    override func titleRect(forBounds rect: NSRect) -> NSRect {
        drawingRect(forBounds: rect)
    }
}

/// Status text with a subtle rounded surface and padding. Kept as an
/// NSTextField subclass so existing `.stringValue` call sites keep working.
final class StatusPanelLabel: NSTextField {
    convenience init(_ text: String) {
        self.init(frame: .zero)
        stringValue = text
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        isBezeled = false
        wantsLayer = true
        layer?.backgroundColor = Design.Color.surface.cgColor
        layer?.cornerRadius = Design.Radius.card
        layer?.borderWidth = 1
        layer?.borderColor = Design.Color.glassEdge.cgColor
        cell = InsetTextFieldCell(textCell: "")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }
}

/// Plain container with top-down coordinate math, matching FormDocView.
final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}

/// One titled card inside a scrolling column. Replaces the old "bare label +
/// divider" rhythm in the right column with a consistent grouped layout; the
/// callers still hand in their existing controls, so targets/actions are
/// untouched.
final class PanelGroupView: NSView {
    override var isFlipped: Bool { true }

    let titleF: NSTextField
    private let surface = NSView()
    /// Layout slot: the surface itself (Aero / old macOS) or an official
    /// NSGlassEffectView wrapping the surface (macOS 26 theme).
    private var surfaceHost: NSView!
    private var rows: [(view: NSView, height: CGFloat)] = []

    var spacing: CGFloat = 8
    var inset: CGFloat = 10
    var headerHeight: CGFloat = 24

    init(title: String) {
        titleF = UI.panelSection(title)
        super.init(frame: .zero)
        commonInit()
    }

    /// Lets a caller keep its own label reference (used by the backup counter).
    init(titleView: NSTextField) {
        titleF = titleView
        super.init(frame: .zero)
        commonInit()
    }

    private func commonInit() {
        if LiquidGlass.isActive {
            // macOS 26: let the system draw the glass; clear our custom fill so
            // the effect can show the window backdrop through the card.
            surface.wantsLayer = true
            surface.layer?.backgroundColor = NSColor.clear.cgColor
            surface.layer?.borderWidth = 0
            surface.layer?.shadowOpacity = 0
        } else {
            UI.surface(surface)
        }
        surfaceHost = LiquidGlass.host(for: surface, cornerRadius: Design.Radius.card)
        addSubview(titleF)
        addSubview(surfaceHost)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func add(_ view: NSView, height: CGFloat) {
        rows.append((view, height))
        surface.addSubview(view)
    }

    override func layout() {
        super.layout()
        titleF.frame = NSRect(x: inset, y: 2,
                              width: max(10, bounds.width - inset * 2), height: 18)
        let top = headerHeight
        let hostFrame = NSRect(x: 0, y: top, width: bounds.width,
                               height: max(0, bounds.height - top))
        surfaceHost.frame = hostFrame
        // In both cases the surface fills its host (glass view places its
        // contentView as a subview; we still give it explicit geometry).
        surface.frame = (surfaceHost === surface) ? hostFrame : surfaceHost.bounds
        var y = inset
        for row in rows where !row.view.isHidden {
            row.view.frame = NSRect(x: inset, y: y,
                                    width: max(10, surface.bounds.width - inset * 2),
                                    height: row.height)
            y += row.height + spacing
        }
    }
}

// MARK: - A simple top-down document view for scrollable forms

final class FormDocView: NSView {
    override var isFlipped: Bool { true }
    var spacing: CGFloat = 8
    var padding: CGFloat = 14
    private var laying = false

    /// Register a subview with an explicit height.
    func add(_ view: NSView, height: CGFloat) {
        view.frame = NSRect(x: 0, y: 0, width: 100, height: height)
        addSubview(view)
    }

    override func layout() {
        super.layout()
        guard !laying else { return }
        laying = true
        defer { laying = false }
        let w = bounds.width
        var y = padding
        for v in subviews where !v.isHidden {
            let h = v.frame.height
            v.frame = NSRect(x: padding, y: y, width: max(10, w - padding * 2), height: h)
            y += h + spacing
        }
        let minH = enclosingScrollView?.contentSize.height ?? 0
        let needed = max(y + padding, minH)
        if abs(frame.height - needed) > 0.5 {
            setFrameSize(NSSize(width: frame.width, height: needed))
        }
    }
}

/// NSScrollView whose document view is a FormDocView with a fixed width.
final class FormScroll: NSScrollView {
    let doc = FormDocView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = false
        automaticallyAdjustsContentInsets = false
        contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        documentView = doc
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        let w = contentSize.width
        if abs(doc.frame.width - w) > 0.5 {
            doc.setFrameSize(NSSize(width: w, height: doc.frame.height))
        }
        doc.needsLayout = true
    }
}

// MARK: - Table rows

final class ThemeRowView: NSTableCellView {
    override var isFlipped: Bool { true }
    private let thumb = NSImageView()
    private let nameF = UI.label("", size: Design.Font.bodyStrong, weight: .semibold)
    private let metaF = UI.label("", size: Design.Font.captionStrong,
                                 color: Design.Color.textSecondary)
    private let tagF = UI.label("", size: Design.Font.micro, weight: .semibold)
    private var thumbKey = ""

    private static let placeholder: NSImage = {
        let img = NSImage(size: NSSize(width: 52, height: 52))
        img.lockFocus()
        Design.Color.surface.setFill()
        NSRect(x: 0, y: 0, width: 52, height: 52).fill()
        img.unlockFocus()
        return img
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(thumb)
        addSubview(nameF)
        addSubview(metaF)
        addSubview(tagF)
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = Design.Radius.thumb
        thumb.layer?.masksToBounds = true
        tagF.wantsLayer = true
        tagF.layer?.cornerRadius = Design.Radius.badge
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func configure(_ t: Theme) {
        // Never decode a full-size wallpaper synchronously in viewFor.
        let rel = t.background ?? t.icons.first?.path ?? ""
        let u = t.url(rel)
        let key = u?.path ?? ""
        thumbKey = key
        if let cached = ThemeRowThumbCache.shared.image(key) {
            thumb.image = cached
        } else if let u {
            thumb.image = Self.placeholder
            DispatchQueue.global(qos: .userInitiated).async {
                guard let small = ThemeRowThumbCache.shared.decode(u, key: key) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.thumbKey == key else { return }
                    self.thumb.image = small
                }
            }
        } else {
            thumb.image = nil
        }
        nameF.stringValue = t.name
        let stat = LF("%d 个图标 · %d 文件 · %@", t.icons.count, t.fileCount, t.sizeText)
        metaF.stringValue = stat
        if !t.tag.isEmpty {
            tagF.isHidden = false
            tagF.stringValue = " " + t.tag + " "
            let c: NSColor = t.fromEfi ? Design.Color.warning : t.real ? Design.Color.success : .systemGray
            tagF.textColor = c
            tagF.layer?.backgroundColor = c.withAlphaComponent(0.16).cgColor
        } else {
            tagF.isHidden = true
        }
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 12
        thumb.frame = NSRect(x: pad, y: 8, width: 52, height: 52)
        let x = pad + 52 + 12
        let w = bounds.width - x - pad
        nameF.frame = NSRect(x: x, y: 10, width: w, height: 19)
        tagF.frame = NSRect(x: x, y: 31, width: min(84, w), height: 16)
        metaF.frame = NSRect(x: x, y: 49, width: w, height: 15)
    }
}

final class EFIRowView: NSTableCellView {
    override var isFlipped: Bool { true }
    private let nameF = UI.label("", size: Design.Font.body, weight: .semibold)
    private let subF = UI.label("", size: Design.Font.captionStrong,
                                color: Design.Color.textSecondary)
    private let badgesF = UI.label("", size: Design.Font.caption, weight: .medium)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(nameF); addSubview(subF); addSubview(badgesF)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func configure(_ p: EFIPartition) {
        nameF.stringValue = p.device + (p.current ? "  ★" : "")
        nameF.textColor = p.current ? .controlAccentColor : .labelColor
        subF.stringValue = "\(p.volumeName.isEmpty ? "EFI 分区" : p.volumeName) · \(p.sizeText)" +
                           (p.mounted ? L(" · 已挂载") : L(" · 未挂载"))
        var tags: [String] = []
        if p.sameDisk { tags.append(L("系统盘")) }
        if p.hasConfig { tags.append(L("含 OC 配置")) }
        else if p.hasOC { tags.append("含 OC") }
        if p.mounted { tags.append(L("已挂载")) }
        badgesF.stringValue = tags.joined(separator: "  ·  ")
        badgesF.textColor = p.hasConfig ? Design.Color.success : Design.Color.textSecondary
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 12
        let w = bounds.width - pad * 2
        nameF.frame = NSRect(x: pad, y: 6, width: w, height: 18)
        subF.frame = NSRect(x: pad, y: 26, width: w, height: 15)
        badgesF.frame = NSRect(x: pad, y: 43, width: w, height: 14)
    }
}

final class BackupRowView: NSTableCellView {
    override var isFlipped: Bool { true }
    private let nameF = UI.label("", size: Design.Font.smallStrong, weight: .medium)
    private let subF = UI.label("", size: Design.Font.caption,
                                color: Design.Color.textSecondary)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(nameF); addSubview(subF)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func configure(_ b: BackupItem) {
        nameF.stringValue = b.theme
        subF.stringValue = "\(b.time) · \(b.device) · \(b.sizeText)"
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 12
        let w = bounds.width - pad * 2
        nameF.frame = NSRect(x: pad, y: 6, width: w, height: 17)
        subF.frame = NSRect(x: pad, y: 25, width: w, height: 15)
    }
}

// MARK: - Table construction

func makeTable(rowHeight: CGFloat) -> (NSScrollView, NSTableView) {
    let table = NSTableView()
    let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
    col.isEditable = false
    table.addTableColumn(col)
    table.headerView = nil
    table.rowHeight = rowHeight
    table.backgroundColor = .clear
    table.selectionHighlightStyle = .regular
    table.style = .plain
    table.intercellSpacing = NSSize(width: 0, height: 0)
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.documentView = table
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = Design.Radius.table
    return (scroll, table)
}
