import AppKit

// MARK: - 启动项编辑（名字 + Logo）
//
// 预览按「启动项」显示（bootEntries：名字 + Logo 的策展列表），素材页仍显示
// 全部图标。这里直接编辑启动项：改名、更换 Logo、增删条目。更换 Logo 时只从
// 当前主题的 Logo（icons）里选，弹出的选取列表是紧凑单列，不把全部 Logo
// 平铺出来。

final class BootEntryRowView: NSTableCellView {
    override var isFlipped: Bool { true }
    let thumb = NSImageView()
    let nameField = NSTextField()
    let logoBtn = UI.button("更换 Logo…", height: 22)
    let removeBtn = UI.button("✕", height: 22)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        thumb.imageScaling = .scaleProportionallyUpOrDown
        nameField.bezelStyle = .roundedBezel
        nameField.font = NSFont.systemFont(ofSize: 12)
        nameField.placeholderString = L("启动项名称（留空用图标默认名）")
        logoBtn.font = NSFont.systemFont(ofSize: 11)
        for v in [thumb, nameField, logoBtn, removeBtn] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func configure(_ item: IconItem, image: NSImage?, row: Int,
                   target: AnyObject?, nameAction: Selector,
                   logoAction: Selector, removeAction: Selector) {
        thumb.image = image
        nameField.stringValue = item.label
        nameField.tag = row
        nameField.delegate = target as? NSTextFieldDelegate
        nameField.target = target
        nameField.action = nameAction
        logoBtn.tag = row
        logoBtn.target = target
        logoBtn.action = logoAction
        removeBtn.tag = row
        removeBtn.target = target
        removeBtn.action = removeAction
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        thumb.frame = NSRect(x: 8, y: 5, width: 30, height: 30)
        removeBtn.frame = NSRect(x: w - 34, y: 9, width: 26, height: 22)
        logoBtn.frame = NSRect(x: w - 34 - 6 - 100, y: 9, width: 100, height: 22)
        nameField.frame = NSRect(x: 46, y: 8, width: w - 46 - 150, height: 24)
    }
}

/// Logo 选取行：当前主题的一个图标。
final class BootLogoRowView: NSTableCellView {
    override var isFlipped: Bool { true }
    private let thumb = NSImageView()
    private let nameF = UI.label("", size: 12, weight: .medium)
    private let subF = UI.label("", size: 10, color: .secondaryLabelColor)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        thumb.imageScaling = .scaleProportionallyUpOrDown
        for v in [thumb, nameF, subF] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func configure(_ item: IconItem, image: NSImage?) {
        thumb.image = image
        nameF.stringValue = item.name
        subF.stringValue = item.label
    }

    override func layout() {
        super.layout()
        thumb.frame = NSRect(x: 8, y: 5, width: 30, height: 30)
        nameF.frame = NSRect(x: 46, y: 5, width: bounds.width - 54, height: 16)
        subF.frame = NSRect(x: 46, y: 22, width: bounds.width - 54, height: 13)
    }
}

/// 从当前主题的 Logo（icons）里挑一个作为启动项图标。
final class BootEntryLogoPicker: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    var onPick: ((IconItem) -> Void)?
    var onClose: (() -> Void)?
    private let icons: [IconItem]
    private let themeDir: URL
    private let rowID = NSUserInterfaceItemIdentifier("BootLogoRow")
    private let table: NSTableView
    private let scroll: NSScrollView
    private var cache: [String: NSImage] = [:]

    init(themeDir: URL, icons: [IconItem], title: String) {
        self.themeDir = themeDir
        self.icons = icons
        let p = makeTable(rowHeight: 40)
        scroll = p.0
        table = p.1
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 420),
                           styleMask: [.titled], backing: .buffered, defer: false)
        win.title = title
        super.init(window: win)
        buildUI()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let header = UI.label("选择该启动项的 Logo（来自当前主题的图标）",
                              size: 11, color: .secondaryLabelColor)
        let useBtn = UI.button("使用该 Logo", height: 28, accent: true)
        let cancelBtn = UI.button("取消", height: 28)
        for v in [header, scroll, useBtn, cancelBtn] as [NSView] { content.addSubview(v) }
        header.frame = NSRect(x: 16, y: 386, width: 388, height: 16)
        scroll.frame = NSRect(x: 12, y: 52, width: 396, height: 326)
        useBtn.frame = NSRect(x: 314, y: 12, width: 90, height: 28)
        cancelBtn.frame = NSRect(x: 214, y: 12, width: 90, height: 28)
        useBtn.target = self
        useBtn.action = #selector(useSelected)
        cancelBtn.target = self
        cancelBtn.action = #selector(cancel)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(useSelected)
    }

    private func image(_ item: IconItem) -> NSImage? {
        if let c = cache[item.path] { return c }
        let u = themeDir.appendingPathComponent(item.path)
        let img = NSImage(contentsOf: u)
        cache[item.path] = img
        return img
    }

    func numberOfRows(in tableView: NSTableView) -> Int { icons.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let v = (tableView.makeView(withIdentifier: rowID, owner: self) as? BootLogoRowView)
            ?? BootLogoRowView()
        v.identifier = rowID
        v.configure(icons[row], image: image(icons[row]))
        return v
    }

    @objc private func useSelected() {
        let row = table.selectedRow
        guard row >= 0 && row < icons.count else { return }
        let icon = icons[row]
        let pick = onPick
        dismiss()
        pick?(icon)
    }

    @objc private func cancel() { dismiss() }

    func showSheet(on parent: NSWindow) {
        parent.beginSheet(window!) { [weak self] _ in
            self?.onClose?()
        }
    }

    private func dismiss() {
        if let w = window, let p = w.sheetParent {
            p.endSheet(w)
        }
        window?.close()
    }
}

/// 启动项编辑面板：改名、更换 Logo（从当前主题 logo 选）、增删条目。
final class BootEntrySheetController: NSWindowController, NSTableViewDataSource,
        NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    var onChanged: (() -> Void)?
    var onClose: (() -> Void)?

    private let themeDir: URL
    private var entries: [IconItem] = []
    private var cache: [String: NSImage] = [:]
    private let rowID = NSUserInterfaceItemIdentifier("BootEntryRow")
    private let table: NSTableView
    private let scroll: NSScrollView
    private let header = UI.label("", size: 11, color: .secondaryLabelColor)
    private let addBtn = UI.button("＋ 从主题 Logo 添加…", height: 26)
    private let resetBtn = UI.button("恢复默认", height: 26)
    private let writeBtn = UI.button("写入名字到 EFI…", height: 26)
    private let doneBtn = UI.button("完成", height: 28, accent: true)
    private var logoPicker: BootEntryLogoPicker?
    private var closing = false

    init(themeDir: URL, onChanged: @escaping () -> Void) {
        self.themeDir = themeDir
        self.onChanged = onChanged
        let p = makeTable(rowHeight: 40)
        scroll = p.0
        table = p.1
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 460),
                           styleMask: [.titled], backing: .buffered, defer: false)
        win.title = L("编辑启动项")
        super.init(window: win)
        win.delegate = self
        buildUI()
        reload()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        header.stringValue = L("预览只显示下列启动项（素材页仍显示全部图标）。名字与 Logo 都可直接改。")
        for v in [header, scroll, addBtn, resetBtn, writeBtn, doneBtn] as [NSView] { content.addSubview(v) }
        let w = content.bounds.width, h = content.bounds.height
        header.frame = NSRect(x: 16, y: h - 30, width: w - 32, height: 16)
        scroll.frame = NSRect(x: 12, y: 52, width: w - 24, height: h - 52 - 38)
        addBtn.frame = NSRect(x: 16, y: 14, width: 170, height: 26)
        resetBtn.frame = NSRect(x: 194, y: 14, width: 96, height: 26)
        writeBtn.frame = NSRect(x: 298, y: 14, width: 152, height: 26)
        doneBtn.frame = NSRect(x: w - 16 - 96, y: 12, width: 96, height: 28)

        table.dataSource = self
        table.delegate = self
        addBtn.target = self
        addBtn.action = #selector(addEntry)
        resetBtn.target = self
        resetBtn.action = #selector(resetEntries)
        writeBtn.target = self
        writeBtn.action = #selector(writeNamesToEFI)
        doneBtn.target = self
        doneBtn.action = #selector(finish)
    }

    private func manifestFile() -> URL { themeDir.appendingPathComponent("manifest.json") }

    private func reload() {
        entries = Theme(dir: themeDir)?.bootEntries ?? []
        cache.removeAll()
        table.reloadData()
    }

    private func image(_ item: IconItem) -> NSImage? {
        guard !item.path.isEmpty else { return nil }
        if let c = cache[item.path] { return c }
        let img = NSImage(contentsOf: themeDir.appendingPathComponent(item.path))
        cache[item.path] = img
        return img
    }

    private func fail(_ title: String, _ error: Error) {
        guard let w = window else { return }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = error.localizedDescription
        a.alertStyle = .critical
        a.addButton(withTitle: L("好"))
        a.beginSheetModal(for: w, completionHandler: nil)
    }

    /// 改动后：刷新列表、把自动布局同步到新的启动项、通知编辑器已修改。
    private func afterMutation(relabelOnly: Bool = false) {
        syncLayout(relabelOnly: relabelOnly)
        reload()
        onChanged?()
    }

    private func syncLayout(relabelOnly: Bool) {
        guard let t = Theme(dir: themeDir), let l = ThemeLayout.load(from: t.raw) else { return }
        if relabelOnly {
            // 只刷新 label 文本，保留用户拖动过的坐标。
            var layout = l
            var byStem: [String: String] = [:]
            for e in t.bootEntries { byStem[e.name] = e.label }
            var changed = false
            for i in layout.elements.indices {
                let e = layout.elements[i]
                guard e.kind == .text, e.id.hasPrefix("label-") else { continue }
                let rest = e.id.dropFirst("label-".count)
                guard let dash = rest.firstIndex(of: "-") else { continue }
                let stem = String(rest[rest.index(after: dash)...])
                if let label = byStem[stem], label != e.text {
                    layout.elements[i].text = label
                    changed = true
                }
            }
            if changed { try? ThemeLayout.save(layout, to: themeDir) }
        } else if l.isAutoGenerated {
            try? ThemeLayout.save(ThemeLayout.defaults(for: t, aspect: l.aspect), to: themeDir)
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let v = (tableView.makeView(withIdentifier: rowID, owner: self) as? BootEntryRowView)
            ?? BootEntryRowView()
        v.identifier = rowID
        v.configure(entries[row], image: image(entries[row]), row: row,
                    target: self,
                    nameAction: #selector(nameCommitted(_:)),
                    logoAction: #selector(changeLogo(_:)),
                    removeAction: #selector(removeEntry(_:)))
        return v
    }

    // MARK: Editing

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, f.tag >= 0, f.tag < entries.count else { return }
        applyName(row: f.tag, name: f.stringValue)
    }

    @objc private func nameCommitted(_ sender: NSTextField) {
        let row = sender.tag
        guard row >= 0, row < entries.count else { return }
        applyName(row: row, name: sender.stringValue)
    }

    private func applyName(row: Int, name: String) {
        do {
            try setThemeBootEntryName(themeDir, index: row, name: name)
            afterMutation(relabelOnly: true)
        } catch {
            fail(L("修改启动项名字失败"), error)
        }
    }

    @objc private func changeLogo(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0, row < entries.count else { return }
        guard let t = Theme(dir: themeDir), !t.icons.isEmpty else { return }
        let picker = BootEntryLogoPicker(themeDir: themeDir, icons: t.icons,
                                         title: "更换 Logo · \(entries[row].label)")
        picker.onPick = { [weak self] icon in
            guard let self = self else { return }
            do {
                try setThemeBootEntryLogo(self.themeDir, index: row, stem: icon.name)
                self.afterMutation()
            } catch {
                self.fail(L("更换 Logo 失败"), error)
            }
        }
        picker.onClose = { [weak self] in self?.logoPicker = nil }
        logoPicker = picker
        if let w = window { picker.showSheet(on: w) }
    }

    @objc private func removeEntry(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0, row < entries.count else { return }
        do {
            try removeThemeBootEntry(themeDir, index: row)
            afterMutation()
        } catch {
            fail(L("删除启动项失败"), error)
        }
    }

    @objc private func addEntry() {
        guard let t = Theme(dir: themeDir), !t.icons.isEmpty else { return }
        let picker = BootEntryLogoPicker(themeDir: themeDir, icons: t.icons,
                                         title: L("添加启动项 · 选择 Logo"))
        picker.onPick = { [weak self] icon in
            guard let self = self else { return }
            do {
                try addThemeBootEntry(self.themeDir, stem: icon.name)
                self.afterMutation()
            } catch {
                self.fail(L("添加启动项失败"), error)
            }
        }
        picker.onClose = { [weak self] in self?.logoPicker = nil }
        logoPicker = picker
        if let w = window { picker.showSheet(on: w) }
    }

    @objc private func resetEntries() {
        do {
            try resetThemeBootEntries(themeDir)
            afterMutation()
        } catch {
            fail(L("恢复默认失败"), error)
        }
    }

    // MARK: 写入真实 OC 名字（.contentDetails）

    /// 把启动项名字写进真实 OpenCore：每个 loader 目录一份 `.contentDetails`，
    /// 开机菜单（含 OpenCanopy）即显示自定义名字。一次管理员授权完成全部写入。
    @objc private func writeNamesToEFI() {
        guard let w = window else { return }
        let plan = planBootNameWrites(themeDir: themeDir)
        guard !plan.items.isEmpty else {
            let a = NSAlert()
            a.messageText = L("没有可写入的启动项")
            a.informativeText = plan.skips.isEmpty
                ? L("主题里没有匹配到真实磁盘启动项。")
                : plan.skips.joined(separator: "\n")
            a.alertStyle = .warning
            a.addButton(withTitle: L("好"))
            a.beginSheetModal(for: w, completionHandler: nil)
            return
        }
        var lines: [String] = []
        lines.append("将把下列名字写入对应 loader 目录的 .contentDetails（OpenCore 开机菜单显示名）：\n")
        for it in plan.items {
            if it.dirs.isEmpty {
                lines.append("• \(it.name) → 自动在各 EFI 分区查找 Microsoft\\Boot")
            } else {
                for d in it.dirs { lines.append("• \(it.name) → \(d)") }
            }
        }
        if !plan.skips.isEmpty {
            lines.append("\n跳过：")
            for s in plan.skips { lines.append("· \(s)") }
        }
        lines.append("\n已有 .contentDetails 会先备份为 .contentDetails.bak-octheme。写入需要一次管理员授权。")
        if plan.nonASCII {
            lines.append("⚠️ 含中文等非 ASCII 字符：OpenCore 按 ASCII 读取该文件，开机菜单可能乱码，建议用英文/数字名字。")
        }
        let a = NSAlert()
        a.messageText = L("写入名字到真实 OpenCore？")
        a.informativeText = lines.joined(separator: "\n")
        a.alertStyle = .warning
        a.addButton(withTitle: L("写入"))
        a.addButton(withTitle: L("取消"))
        a.beginSheetModal(for: w) { [weak self] resp in
            guard resp == .alertFirstButtonReturn, let self = self else { return }
            self.runWrite(plan)
        }
    }

    private func runWrite(_ plan: BootNamePlan) {
        guard let w = window else { return }
        writeBtn.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = executeBootNameWrites(plan)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.writeBtn.isEnabled = true
                let a = NSAlert()
                a.messageText = r.ok ? L("写入完成") : L("写入未完成")
                a.informativeText = r.message
                a.alertStyle = r.ok ? .informational : .critical
                a.addButton(withTitle: L("好"))
                a.beginSheetModal(for: w, completionHandler: nil)
            }
        }
    }

    @objc private func finish() {
        closing = true
        if let w = window, let p = w.sheetParent {
            p.endSheet(w)
        }
        window?.close()
    }

    /// Debug hook: open the logo picker for one row (build validation).
    func debugOpenLogoPicker(row: Int) {
        let b = NSButton()
        b.tag = row
        changeLogo(b)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    func showSheet(on parent: NSWindow) {
        parent.beginSheet(window!, completionHandler: nil)
    }
}
