import AppKit

/// 批量删除主题的弹窗（sheet）：搜索 + 勾选 + 全选，确认后交给主窗口执行移除。
/// 独立成 sheet 而不是内嵌面板，是因为它是"一次性决定"，需要明确的开/关边界。
final class BatchDeleteSheet: NSWindowController, NSSearchFieldDelegate {

    private let all: [Theme]
    private let onConfirm: ([Theme]) -> Void
    /// 勾选状态按主题 id 记，搜索过滤重建列表时不会丢。
    private var checked: Set<String> = []
    private var shown: [Theme] = []

    private let view = BatchDeleteView()

    init(themes: [Theme], onConfirm: @escaping ([Theme]) -> Void) {
        self.all = themes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.onConfirm = onConfirm
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 580),
                           styleMask: [.titled], backing: .buffered, defer: false)
        win.title = L("批量删除主题")
        win.contentView = view
        super.init(window: win)

        view.search.delegate = self
        view.search.target = self
        view.search.action = #selector(searchChanged)
        view.search.placeholderString = L("搜索主题名…")
        view.selectAllBtn.target = self
        view.selectAllBtn.action = #selector(markAll)
        view.selectNoneBtn.target = self
        view.selectNoneBtn.action = #selector(markNone)
        view.cancelBtn.target = self
        view.cancelBtn.action = #selector(cancel)
        view.cancelBtn.keyEquivalent = "\u{1b}"
        view.confirmBtn.target = self
        view.confirmBtn.action = #selector(confirmDelete)
        view.confirmBtn.bezelColor = .systemRed
        view.confirmBtn.contentTintColor = .white
        view.confirmBtn.hasDestructiveAction = true
        view.list.onToggle = { [weak self] in self?.syncCount() }

        rebuild()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    // MARK: 列表

    private func rebuild() {
        let q = view.search.stringValue.trimmingCharacters(in: .whitespaces)
        shown = q.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(q) }
        view.list.setThemes(shown, checked: checked)
        view.emptyF.isHidden = !shown.isEmpty
        syncCount()
    }

    private func syncCount() {
        // 只同步"当前可见"这一批行的勾选状态，被搜索过滤掉的行保持原勾选。
        let visible = Set(shown.map(\.id))
        checked.subtract(visible)
        checked.formUnion(view.list.checkedIds)
        let picked = all.filter { checked.contains($0.id) }
        let bytes = picked.reduce(0) { $0 + $1.sizeBytes }
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        view.countF.stringValue = picked.isEmpty
            ? "未选择主题 · 共 \(shown.count) 套"
            : "已选 \(picked.count) 套 · 共 \(sizeText)"
        view.confirmBtn.isEnabled = !picked.isEmpty
    }

    // MARK: 动作

    @objc private func searchChanged() { rebuild() }

    func controlTextDidChange(_ obj: Notification) { rebuild() }

    @objc private func markAll() {
        view.list.setAll(on: true)
        syncCount()
    }

    @objc private func markNone() {
        view.list.setAll(on: false)
        syncCount()
    }

    @objc private func cancel() { finish(nil) }

    @objc private func confirmDelete() {
        let picked = all.filter { checked.contains($0.id) }
        guard !picked.isEmpty else { return }
        finish(picked)
    }

    private func finish(_ picked: [Theme]?) {
        guard let win = window else { return }
        if let parent = win.sheetParent {
            parent.endSheet(win)
        } else {
            win.close()
        }
        guard let picked = picked, !picked.isEmpty else { return }
        // 等 sheet 收起动画结束再弹确认/结果，避免两个弹窗叠在一起。
        DispatchQueue.main.async { self.onConfirm(picked) }
    }

    // MARK: 调试（--batchsheet）

    /// 按当前显示顺序勾选前 N 行，用于自动化快照验证。
    func debugCheck(_ idx: [Int]) {
        view.list.debugCheck(idx)
        syncCount()
    }

    /// 设置搜索词并重建列表，验证过滤 + 勾选保留。
    func debugSetQuery(_ q: String) {
        view.search.stringValue = q
        rebuild()
    }

    var debugCheckedCount: Int { checked.count }
    var debugShownCount: Int { shown.count }
    var debugCountText: String { view.countF.stringValue }
    var debugConfirmEnabled: Bool { view.confirmBtn.isEnabled }
}

// MARK: - 内容视图

final class BatchDeleteView: NSView {
    override var isFlipped: Bool { true }

    let titleF = UI.label("批量删除主题", size: Design.Font.headline, weight: .bold)
    let subtitle = UI.label("勾选要移除的主题，确认后统一移到废纸篓（可恢复）。EFI 中已应用的主题不受影响。",
                            size: Design.Font.small, color: Design.Color.textSecondary)
    let search = NSSearchField()
    let selectAllBtn = UI.button("全选", height: 24)
    let selectNoneBtn = UI.button("全不选", height: 24)
    let scroll = NSScrollView()
    let list = BatchDeleteListView()
    let emptyF = UI.label("没有匹配的主题", size: Design.Font.small,
                          color: Design.Color.textTertiary, align: .center)
    let countF = UI.label("", size: Design.Font.small, color: Design.Color.textSecondary)
    let cancelBtn = UI.button("取消", height: 28)
    let confirmBtn = UI.button("删除选中", height: 28, accent: true)
    private let sep = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Design.Color.background.cgColor
        subtitle.lineBreakMode = .byWordWrapping
        subtitle.maximumNumberOfLines = 2
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = Design.Radius.table
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = Design.Color.separator.cgColor
        scroll.documentView = list
        sep.wantsLayer = true
        sep.layer?.backgroundColor = Design.Color.separator.cgColor
        for v in [titleF, subtitle, search, selectAllBtn, selectNoneBtn, scroll, emptyF,
                  sep, countF, cancelBtn, confirmBtn] as [NSView] {
            addSubview(v)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        let pad: CGFloat = 20
        let w = bounds.width - pad * 2
        titleF.frame = NSRect(x: pad, y: 18, width: w, height: 22)
        subtitle.frame = NSRect(x: pad, y: 44, width: w, height: 30)
        search.frame = NSRect(x: pad, y: 82, width: 260, height: 24)
        selectNoneBtn.frame = NSRect(x: bounds.width - pad - 68, y: 82, width: 68, height: 24)
        selectAllBtn.frame = NSRect(x: bounds.width - pad - 68 - 6 - 68, y: 82, width: 68, height: 24)

        let footerH: CGFloat = 56
        let listTop: CGFloat = 118
        let listH = max(80, bounds.height - listTop - footerH)
        scroll.frame = NSRect(x: pad, y: listTop, width: w, height: listH)
        let inner = scroll.contentSize
        list.frame = NSRect(x: 0, y: 0, width: inner.width,
                            height: max(inner.height, list.idealHeight))
        emptyF.frame = NSRect(x: pad, y: listTop + listH / 2 - 8, width: w, height: 16)

        sep.frame = NSRect(x: pad, y: bounds.height - footerH + 8, width: w, height: 1)
        countF.frame = NSRect(x: pad, y: bounds.height - 34, width: w - 200, height: 16)
        confirmBtn.frame = NSRect(x: bounds.width - pad - 96, y: bounds.height - 40, width: 96, height: 28)
        cancelBtn.frame = NSRect(x: bounds.width - pad - 96 - 8 - 76, y: bounds.height - 40, width: 76, height: 28)
    }
}

// MARK: - 勾选列表

final class BatchDeleteListView: NSView {
    override var isFlipped: Bool { true }

    static let rowH: CGFloat = 52
    private var rows: [BatchDeleteRow] = []
    var onToggle: (() -> Void)?

    var idealHeight: CGFloat { CGFloat(rows.count) * Self.rowH + 8 }

    /// 当前勾选的主题 id（供控制器汇总）。
    var checkedIds: Set<String> {
        Set(rows.filter { $0.isOn }.compactMap { $0.themeId })
    }

    func setThemes(_ themes: [Theme], checked: Set<String>) {
        for r in rows { r.removeFromSuperview() }
        rows = themes.map { t in
            let r = BatchDeleteRow(theme: t)
            r.setOn(checked.contains(t.id))
            r.onToggle = { [weak self] in self?.onToggle?() }
            addSubview(r)
            return r
        }
        needsLayout = true
        superview?.needsLayout = true
    }

    func setAll(on: Bool) {
        for r in rows { r.setOn(on) }
    }

    /// 调试用：按索引勾选。
    func debugCheck(_ idx: [Int]) {
        for i in idx where i >= 0 && i < rows.count { rows[i].setOn(true) }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 0, y: 4 + CGFloat(i) * Self.rowH,
                             width: w, height: Self.rowH)
        }
    }
}

final class BatchDeleteRow: NSView {
    override var isFlipped: Bool { true }

    private let chk = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let thumb = NSImageView()
    private let nameF = UI.label("", size: Design.Font.body)
    private let metaF = UI.label("", size: Design.Font.caption,
                                 color: Design.Color.textTertiary)
    private let sizeF = UI.label("", size: Design.Font.caption,
                                 color: Design.Color.textTertiary, align: .right)
    private let theme: Theme
    private var thumbKey = ""
    var themeId: String { theme.id }
    var onToggle: (() -> Void)?
    var isOn: Bool { chk.state == .on }

    /// 没有背景图 / 图标时用一块浅色占位，避免行高跳动。
    private static let placeholder: NSImage = {
        let img = NSImage(size: NSSize(width: 48, height: 30))
        img.lockFocus()
        Design.Color.surface.setFill()
        NSRect(x: 0, y: 0, width: 48, height: 30).fill()
        img.unlockFocus()
        return img
    }()

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
        nameF.stringValue = theme.name
        nameF.lineBreakMode = .byTruncatingTail
        // 主题可能重名（多次从同一 EFI 导入），第二行给出目录 id 才分得清。
        metaF.stringValue = theme.id + " · \(theme.icons.count) 个图标"
        sizeF.stringValue = theme.sizeText
        chk.target = self
        chk.action = #selector(toggle)
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = Design.Radius.thumb
        thumb.layer?.masksToBounds = true
        thumb.layer?.borderWidth = 1
        thumb.layer?.borderColor = Design.Color.separator.cgColor
        thumb.layer?.backgroundColor = Design.Color.surface.cgColor
        loadThumb()
        addSubview(chk)
        addSubview(thumb)
        addSubview(nameF)
        addSubview(metaF)
        addSubview(sizeF)
        toolTip = theme.name + " · " + theme.id
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    /// 背景图优先，退回第一个图标；解码走后台，和主题库共用同一份缓存。
    private func loadThumb() {
        let rel = theme.background ?? theme.icons.first?.path ?? ""
        guard let u = theme.url(rel) else {
            thumb.image = Self.placeholder
            return
        }
        let key = u.path
        thumbKey = key
        if let hit = ThemeRowThumbCache.shared.image(key) {
            thumb.image = hit
            return
        }
        thumb.image = Self.placeholder
        DispatchQueue.global(qos: .userInitiated).async {
            guard let small = ThemeRowThumbCache.shared.decode(u, key: key, maxPx: 120)
            else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.thumbKey == key else { return }
                self.thumb.image = small
            }
        }
    }

    func setOn(_ on: Bool) { chk.state = on ? .on : .off }

    @objc private func toggle() { onToggle?() }

    /// 点行内空白处也能勾选，不用精确点到小方框。
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if chk.frame.contains(p) { super.mouseDown(with: event); return }
        chk.state = chk.state == .on ? .off : .on
        onToggle?()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        chk.frame = NSRect(x: 8, y: (h - 18) / 2, width: 18, height: 18)
        // 主题背景是 16:10，缩略图按同比例给，方形框里不会剩白边。
        thumb.frame = NSRect(x: 32, y: (h - 30) / 2, width: 48, height: 30)
        let tx: CGFloat = 32 + 48 + 10
        sizeF.frame = NSRect(x: w - 84, y: (h - 15) / 2, width: 74, height: 15)
        let tw = max(60, w - tx - 96)
        nameF.frame = NSRect(x: tx, y: h / 2 - 18, width: tw, height: 17)
        metaF.frame = NSRect(x: tx, y: h / 2 + 1, width: tw, height: 14)
    }
}
