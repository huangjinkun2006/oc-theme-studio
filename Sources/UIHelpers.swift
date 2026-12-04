import AppKit
import ImageIO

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
        let f = NSTextField(labelWithString: text)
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

    static func button(_ title: String, height: CGFloat = 30,
                       accent: Bool = false) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .rounded
        b.controlSize = .regular
        b.font = .systemFont(ofSize: Design.Font.body, weight: accent ? .semibold : .medium)
        b.frame.size.height = height
        if accent {
            b.bezelColor = Design.Color.accent
            b.contentTintColor = .white
            b.keyEquivalent = "\r"
        }
        return b
    }

    static func checkbox(_ title: String, on: Bool = true) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        b.font = Design.Font.regular(Design.Font.small)
        b.frame.size.height = 22
        return b
    }

    static func field(_ placeholder: String, value: String = "") -> NSTextField {
        let f = NSTextField(string: value)
        f.placeholderString = placeholder
        f.font = Design.Font.regular()
        f.bezelStyle = .roundedBezel
        f.frame.size.height = 28
        return f
    }

    static func card(title: String? = nil) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.fillColor = Design.Color.surface
        box.borderColor = Design.Color.separator
        box.borderWidth = 1
        box.cornerRadius = Design.Radius.card
        box.title = title ?? ""
        box.titlePosition = .noTitle
        return box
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
        let stat = "\(t.icons.count) 个图标 · \(t.fileCount) 文件 · \(t.sizeText)"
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
                           (p.mounted ? " · 已挂载" : " · 未挂载")
        var tags: [String] = []
        if p.sameDisk { tags.append("系统盘") }
        if p.hasConfig { tags.append("含 OC 配置") }
        else if p.hasOC { tags.append("含 OC") }
        if p.mounted { tags.append("已挂载") }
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
