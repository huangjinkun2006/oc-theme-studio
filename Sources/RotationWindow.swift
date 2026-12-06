import AppKit

// MARK: - Rotation settings panel

/// Native-settings-style panel for the optional boot theme rotation.
/// The view is deliberately plain: flat grouped cards, system controls and
/// no gradients/shadows — matching the rest of the 2.9.9.x UI.
final class RotationRootView: NSView {
    override var isFlipped: Bool { true }

    let form = FormScroll()

    let mainGroup = PanelGroupView(title: "开机主题轮放")
    let enableChk = UI.checkbox("启用开机主题轮放", on: false)
    let intro = UI.label("", size: Design.Font.caption, color: .secondaryLabelColor)
    let launchStatus = UI.label("", size: Design.Font.caption, color: .secondaryLabelColor)

    let targetGroup = PanelGroupView(title: "目标 EFI 分区")
    let partitionInfo = UI.statusPanel("未设置", size: Design.Font.smallStrong,
                                       color: .secondaryLabelColor)
    let pickPartitionBtn = UI.button("使用当前选中的 EFI 分区", height: 28)

    let themeGroup = PanelGroupView(title: "参与轮放的主题")
    let themeScroll = NSScrollView()
    let themeTable = NSTableView()
    let themeHint = UI.label("勾选要轮流写入 EFI 的主题；顺序按列表自上而下，取消勾选不会删除主题。",
                             size: Design.Font.caption, color: .secondaryLabelColor)

    let stateGroup = PanelGroupView(title: "状态")
    let stateInfo = UI.statusPanel("", size: Design.Font.smallStrong,
                                   color: .secondaryLabelColor)

    let rotateNowBtn = UI.button("立即轮换一次…", height: 30)
    let saveBtn = UI.primaryButton("保存设置", height: 32)
    let footer = UI.label("", size: Design.Font.caption, color: .secondaryLabelColor)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(form)

        intro.lineBreakMode = .byWordWrapping
        intro.maximumNumberOfLines = 4
        launchStatus.lineBreakMode = .byWordWrapping
        launchStatus.maximumNumberOfLines = 2
        partitionInfo.lineBreakMode = .byWordWrapping
        partitionInfo.maximumNumberOfLines = 3
        stateInfo.lineBreakMode = .byWordWrapping
        stateInfo.maximumNumberOfLines = 6
        themeHint.lineBreakMode = .byWordWrapping
        themeHint.maximumNumberOfLines = 3
        footer.lineBreakMode = .byWordWrapping
        footer.maximumNumberOfLines = 3

        themeScroll.documentView = themeTable
        themeScroll.hasVerticalScroller = true
        themeScroll.hasHorizontalScroller = false
        themeScroll.drawsBackground = false
        themeScroll.wantsLayer = true
        themeScroll.layer?.cornerRadius = Design.Radius.table
        themeScroll.layer?.borderWidth = 1
        themeScroll.layer?.borderColor = Design.Color.glassEdge.cgColor
        themeScroll.layer?.backgroundColor = Design.Color.surface.cgColor

        let flag = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("flag"))
        flag.title = ""
        flag.width = 34
        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        name.title = L("主题")
        themeTable.addTableColumn(flag)
        themeTable.addTableColumn(name)
        themeTable.rowHeight = 30
        themeTable.headerView = nil
        themeTable.allowsMultipleSelection = false
        themeTable.target = nil
        themeTable.action = nil

        for b in [pickPartitionBtn, rotateNowBtn] { UI.soften(b, fontSize: Design.Font.small) }

        // PanelGroupView stacks bottom-up: add in reverse visual order.
        mainGroup.add(launchStatus, height: 20)
        mainGroup.add(intro, height: 58)
        mainGroup.add(enableChk, height: 24)
        targetGroup.add(pickPartitionBtn, height: 28)
        targetGroup.add(partitionInfo, height: 62)
        themeGroup.add(themeScroll, height: 190)
        themeGroup.add(themeHint, height: 32)
        stateGroup.add(stateInfo, height: 104)

        let d = form.doc
        d.spacing = 12
        d.padding = 18
        d.add(mainGroup, height: 152)
        d.add(targetGroup, height: 150)
        d.add(themeGroup, height: 276)
        d.add(stateGroup, height: 156)
        d.add(rotateNowBtn, height: 30)
        d.add(saveBtn, height: 32)
        d.add(footer, height: 34)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        form.frame = bounds
    }
}

final class RotationWindowController: NSWindowController, EmbeddablePanel,
        NSTableViewDataSource, NSTableViewDelegate {

    var onDismissRequest: (() -> Void)?
    var embeddedMode = false
    var onClose: (() -> Void)?
    /// Returns the partition currently selected in the main window.
    var currentPartition: (() -> EFIPartition?)?
    /// Returns the full theme library (already reloaded by the main window).
    var themesProvider: (() -> [Theme])?
    /// Ask the main window to perform the actual EFI write with confirmations.
    var onRotateNow: ((Theme) -> Void)?

    private var cachedRoot: RotationRootView?
    private var root: RotationRootView {
        if let r = cachedRoot { return r }
        let r = window!.contentView as! RotationRootView
        cachedRoot = r
        return r
    }

    private var themes: [Theme] = []
    private var checked: Set<String> = []

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = L("开机主题轮放")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = (AppTheme.shared.current == .aero)
            ? AeroPaint.skyMid : NSColor.windowBackgroundColor
        window.minSize = NSSize(width: 560, height: 640)
        window.center()
        window.setFrameAutosaveName("OCThemeStudioSwiftRotation")
        self.init(window: window)
        let size = window.contentRect(forFrameRect: window.frame).size
        window.contentView = RotationRootView(frame: NSRect(origin: .zero, size: size))
        setup()
    }

    func detachContentView() -> NSView? {
        let r = root
        if window?.contentView === r { window?.contentView = NSView(frame: .zero) }
        return r
    }

    private func setup() {
        let r = root
        themes = themesProvider?() ?? ThemeLibrary.shared.themes
        r.themeTable.dataSource = self
        r.themeTable.delegate = self

        r.intro.stringValue = """
        开启后会在每次开机时自动把下一个主题写入 EFI，重启后生效。\
        需要管理员授权，并且会先自动备份现有 Resources 与 config.plist。
        """
        r.footer.stringValue = """
        同一开机周期内只会轮放一次；关闭开关会同时移除登录项，不再自动启动。\
        写入失败不会推进顺序，下次开机仍会重试同一个主题。
        """

        r.enableChk.target = self
        r.enableChk.action = #selector(enableToggled)
        r.pickPartitionBtn.target = self
        r.pickPartitionBtn.action = #selector(pickPartition)
        r.rotateNowBtn.target = self
        r.rotateNowBtn.action = #selector(rotateNow)
        r.saveBtn.target = self
        r.saveBtn.action = #selector(saveTapped)

        loadSettings()
    }

    // MARK: Data

    private func loadSettings() {
        let s = RotationStore.shared.settings
        checked = Set(s.themeIds)
        root.enableChk.state = s.enabled ? .on : .off
        if s.device.isEmpty {
            root.partitionInfo.stringValue = L("未设置 · 请先在 EFI 分区列表选中并挂载目标分区，再点下方按钮。")
        } else {
            root.partitionInfo.stringValue = "\(s.device)\n\(s.mountPoint.isEmpty ? "（挂载点待更新）" : s.mountPoint)"
        }
        root.launchStatus.stringValue = "登录项：\(RotationLaunchAgent.statusText())"
        root.themeTable.reloadData()
        refreshState()
    }

    private func refreshState() {
        let s = RotationStore.shared.settings
        let total = s.themeIds.count
        let next = RotationEngine.nextThemeName(in: themes)
        var lines: [String] = []
        lines.append("轮放主题：\(total) 套")
        lines.append("下一个主题：\(next)")
        if s.lastAppliedAt.isEmpty {
            lines.append("上次轮放：尚未执行")
        } else {
            let name = themes.first { $0.id == s.lastAppliedThemeId }?.name ?? s.lastAppliedThemeId
            lines.append("上次轮放：\(s.lastAppliedAt) · \(name)")
        }
        lines.append("登录项：\(RotationLaunchAgent.statusText())")
        root.stateInfo.stringValue = lines.joined(separator: "\n")
    }

    private func selectedThemeIDs() -> [String] {
        themes.filter { checked.contains($0.id) }.map { $0.id }
    }

    // MARK: Actions

    @objc private func enableToggled() {
        let on = root.enableChk.state == .on
        guard on else {
            // Disable immediately: settings save happens below, login item goes away now.
            let r = RotationLaunchAgent.remove()
            root.launchStatus.stringValue = r.message
            refreshState()
            return
        }
        guard !selectedThemeIDs().isEmpty else {
            root.enableChk.state = .off
            showNote("请先在列表里至少勾选一套主题，再启用开机轮放。")
            return
        }
        guard let p = currentPartition?(), p.mounted else {
            root.enableChk.state = .off
            showNote("请先在 EFI 分区列表里选中并挂载目标分区，再启用开机轮放。")
            return
        }
        saveSettings(forceEnable: true)
    }

    @objc private func pickPartition() {
        guard let p = currentPartition?(), p.mounted else {
            showNote("还没有挂载的 EFI 分区。请先在右侧「EFI 分区」里选中并点「挂载」。")
            return
        }
        RotationStore.shared.update {
            $0.device = p.device
            $0.mountPoint = p.mountPoint
        }
        root.partitionInfo.stringValue = "\(p.device)\n\(p.mountPoint)"
        showNote("已记录目标分区：\(p.device)")
    }

    @objc private func saveTapped() { saveSettings(forceEnable: nil) }

    /// - Parameter forceEnable: nil = follow the checkbox, true = enable now.
    private func saveSettings(forceEnable: Bool?) {
        let wantEnable = forceEnable ?? (root.enableChk.state == .on)
        let ids = selectedThemeIDs()
        if wantEnable && ids.isEmpty {
            root.enableChk.state = .off
            showNote("请至少勾选一套主题。")
            return
        }
        let store = RotationStore.shared
        store.reload()
        var s = store.settings
        s.enabled = wantEnable
        s.themeIds = ids
        // Keep the index in range after the user removes themes.
        if s.index >= ids.count { s.index = 0 }
        let p = currentPartition?()
        if let p = p, p.mounted {
            s.device = p.device
            s.mountPoint = p.mountPoint
        }
        store.replace(s)

        if wantEnable {
            let r = RotationLaunchAgent.install()
            root.launchStatus.stringValue = r.message
            if !r.ok {
                showNote("设置已保存，但登录项启用失败：\(r.message)\n开机自动轮放不会生效。")
            }
        } else {
            let r = RotationLaunchAgent.remove()
            root.launchStatus.stringValue = r.message
        }
        root.enableChk.state = wantEnable ? .on : .off
        refreshState()
        if wantEnable && RotationLaunchAgent.isLoaded() {
            showNote("已保存并启用。下次开机后会自动轮放到「\(RotationEngine.nextThemeName(in: themes))」。")
        }
    }

    @objc private func rotateNow() {
        guard !selectedThemeIDs().isEmpty else {
            showNote("请先勾选至少一套主题并保存设置。")
            return
        }
        guard let p = currentPartition?(), p.mounted else {
            showNote("请先选中并挂载 EFI 分区。")
            return
        }
        // Persist the current list so "next" matches what is shown in 状态.
        saveSettings(forceEnable: nil)
        guard let theme = RotationEngine.nextTheme(in: themes) else { return }
        onRotateNow?(theme)
    }

    private func showNote(_ text: String) {
        let a = NSAlert()
        a.messageText = L("开机主题轮放")
        a.informativeText = text
        a.alertStyle = .informational
        a.addButton(withTitle: L("好"))
        if let w = root.window ?? window { a.beginSheetModal(for: w, completionHandler: nil) }
        else { a.runModal() }
    }

    @objc private func closeTapped() { requestDismiss() }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { themes.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard row >= 0, row < themes.count else { return nil }
        let t = themes[row]
        let id = tableColumn?.identifier.rawValue ?? ""
        if id == "flag" {
            let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(flagTapped(_:)))
            b.tag = row
            b.state = checked.contains(t.id) ? .on : .off
            b.controlSize = .small
            return b
        }
        let cell = NSTextField(labelWithString: "\(t.name)  ·  \(t.id)")
        cell.font = Design.Font.regular(Design.Font.small)
        cell.textColor = Design.Color.text
        cell.lineBreakMode = .byTruncatingTail
        return cell
    }

    @objc private func flagTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < themes.count else { return }
        let id = themes[sender.tag].id
        if sender.state == .on { checked.insert(id) } else { checked.remove(id) }
        refreshState()
    }
}
