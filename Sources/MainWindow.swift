import AppKit

private let themeRowID = NSUserInterfaceItemIdentifier("ThemeRow")
private let efiRowID = NSUserInterfaceItemIdentifier("EFIRow")
private let backupRowID = NSUserInterfaceItemIdentifier("BackupRow")

// MARK: - Column views

final class ButtonRow: NSView {
    override var isFlipped: Bool { true }
    private let a: NSButton
    private let b: NSButton
    init(_ a: NSButton, _ b: NSButton) {
        self.a = a; self.b = b
        super.init(frame: .zero)
        addSubview(a); addSubview(b)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }
    override func layout() {
        super.layout()
        let gap: CGFloat = 10
        let w = (bounds.width - gap) / 2
        let h = bounds.height
        a.frame = NSRect(x: 0, y: 0, width: w, height: h)
        b.frame = NSRect(x: w + gap, y: 0, width: w, height: h)
    }
}

/// Evenly spaced row of 2-4 buttons.
final class ButtonRowN: NSView {
    override var isFlipped: Bool { true }
    private let buttons: [NSButton]
    init(_ buttons: [NSButton]) {
        self.buttons = buttons
        super.init(frame: .zero)
        for b in buttons { addSubview(b) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }
    override func layout() {
        super.layout()
        guard !buttons.isEmpty else { return }
        let gap: CGFloat = 8
        let w = (bounds.width - gap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count)
        for (i, b) in buttons.enumerated() {
            b.frame = NSRect(x: CGFloat(i) * (w + gap), y: 0,
                             width: w, height: bounds.height)
        }
    }
}

/// Slim global navigation rail on the far left. Every item reuses an existing
/// window-controller action — this is purely a new entry point, not a new
/// navigation model, so the old independent windows keep working unchanged.
final class SidebarView: NSView {
    override var isFlipped: Bool { true }

    private let brand = NSImageView()
    private let titleF = UI.label("工作台", size: Design.Font.caption,
                                  weight: .semibold,
                                  color: Design.Color.textSecondary, align: .center)
    private let railDivider = NSView()

    let assetsBtn = SidebarButton(symbol: "photo.on.rectangle", title: "素材库")
    let bootSimBtn = SidebarButton(symbol: "play.rectangle", title: "QEMU",
                                   tooltip: "真实 QEMU 引导")
    let storeBtn = SidebarButton(symbol: "bag", title: "主题商店")
    let aiBtn = SidebarButton(symbol: "sparkles", title: "AI 生成")
    let batchDelBtn = SidebarButton(symbol: "trash", title: "批量删除",
                                    tooltip: "勾选后一次移除多套主题")
    let helpBtn = SidebarButton(symbol: "questionmark.circle", title: "使用说明")

    private let buttons: [SidebarButton]

    override init(frame frameRect: NSRect) {
        buttons = [assetsBtn, bootSimBtn, storeBtn, aiBtn, batchDelBtn, helpBtn]
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Design.Color.surface.cgColor
        brand.image = NSApp.applicationIconImage
        brand.imageScaling = .scaleProportionallyUpOrDown
        brand.wantsLayer = true
        brand.layer?.cornerRadius = Design.Radius.control
        brand.layer?.masksToBounds = true
        railDivider.wantsLayer = true
        railDivider.layer?.backgroundColor = Design.Color.separator.cgColor
        for v in [brand, titleF, railDivider] as [NSView] { addSubview(v) }
        for b in buttons { addSubview(b) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    /// 高亮正在内嵌显示的面板（nil = 回到主界面，无高亮）。
    func setActive(_ id: String?) {
        for (key, b) in [("assets", assetsBtn), ("qemu", bootSimBtn),
                         ("store", storeBtn), ("ai", aiBtn)] {
            b.isActive = (key == id)
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        brand.frame = NSRect(x: (w - 32) / 2, y: 18, width: 32, height: 32)
        titleF.frame = NSRect(x: 4, y: 58, width: w - 8, height: 16)
        railDivider.frame = NSRect(x: 10, y: 81, width: w - 20, height: 1)
        // isFlipped, so y grows downwards; buttons stack from the title down.
        let bw: CGFloat = w - 16
        let bh: CGFloat = 54
        let gap: CGFloat = 8
        for (i, b) in buttons.enumerated() {
            b.frame = NSRect(x: 8, y: 84 + CGFloat(i) * (bh + gap),
                             width: bw, height: bh)
        }
    }
}

/// Icon-over-label button used by the sidebar rail. A plain NSControl is used
/// instead of NSButton because NSButton's built-in title/image layout breaks
/// down at this width (labels get clipped and drift off-centre).
final class SidebarButton: NSControl {
    override var isFlipped: Bool { true }

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var hovered = false
    private var tracking: NSTrackingArea?

    /// 该入口对应的面板正在主窗口内嵌显示。
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            iconView.contentTintColor = isActive ? Design.Color.accent : Design.Color.textSecondary
            label.textColor = isActive ? Design.Color.accent : Design.Color.textSecondary
            refresh(active: hovered || isActive)
        }
    }

    init(symbol: String, title: String, tooltip: String? = nil) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.control
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        glyph?.size = NSSize(width: 24, height: 24)
        iconView.image = glyph
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = Design.Color.textSecondary
        label.stringValue = title
        label.font = Design.Font.regular(Design.Font.caption)
        label.textColor = Design.Color.textSecondary
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.isSelectable = false
        addSubview(iconView)
        addSubview(label)
        toolTip = tooltip ?? title
        setAccessibilityLabel(tooltip ?? title)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        let w = bounds.width
        let iconSide: CGFloat = 24
        let labelH: CGFloat = 15
        let gap: CGFloat = 4
        let total = iconSide + gap + labelH
        let top = max(4, (bounds.height - total) / 2)
        iconView.frame = NSRect(x: (w - iconSide) / 2, y: top,
                                width: iconSide, height: iconSide)
        label.frame = NSRect(x: 2, y: top + iconSide + gap,
                             width: w - 4, height: labelH)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseEnteredAndExited, .activeInKeyWindow],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    private func refresh(active: Bool) {
        layer?.backgroundColor = active
            ? (isActive ? Design.Color.accentSoft : Design.Color.accent.withAlphaComponent(0.10)).cgColor
            : NSColor.clear.cgColor
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; refresh(active: true) }
    override func mouseExited(with event: NSEvent) { hovered = false; refresh(active: isActive) }
    override func mouseDown(with event: NSEvent) { refresh(active: true) }
    override func mouseUp(with event: NSEvent) {
        refresh(active: hovered || isActive)
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            sendAction(action, to: target)
        }
    }
}

final class LibraryColumnView: NSView {
    override var isFlipped: Bool { true }
    let header = UI.panelSection("主题库")
    let importBtn = UI.button("导入主题包", height: 28, accent: true)
    let deleteBtn = UI.button("删除", height: 26)
    let editBtn = UI.button("编辑", height: 26)
    let newBtn = UI.button("新建", height: 26)
    let renameBtn = UI.button("重命名", height: 26)
    let repairBtn = UI.button("修复目录", height: 26)
    let bootBtn = UI.button("识别启动项", height: 26)
    let icnsBtn = UI.button("转 ICNS", height: 26)
    let storeBtn = UI.button("上传到商店", height: 28)
    let moreBtn = UI.button("更多", height: 28)
    let aiBtn = UI.button("AI 一键生成主题", height: 30)
    /// Flipped so the top-down frame math in `layout()` matches the column.
    private let toolCard = FlippedContainerView()
    let scroll: NSScrollView
    let table: NSTableView
    let foot = UI.label("", size: Design.Font.caption, color: .secondaryLabelColor)
    private let dropOverlay = DropHintView()
    private lazy var buttonsRow: ButtonRowN = ButtonRowN([deleteBtn, editBtn, newBtn])
    private lazy var buttonsRow2: ButtonRowN = ButtonRowN([renameBtn, repairBtn, bootBtn])
    private lazy var buttonsRow3: ButtonRowN = ButtonRowN([icnsBtn, storeBtn])
    private lazy var buttonsRow4: ButtonRowN = ButtonRowN([moreBtn])

    override init(frame frameRect: NSRect) {
        let pair = makeTable(rowHeight: 68)
        scroll = pair.0; table = pair.1
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        dropOverlay.isHidden = true
        aiBtn.bezelColor = Design.Color.accent
        aiBtn.contentTintColor = .white
        aiBtn.font = Design.Font.semibold(Design.Font.body)
        UI.symbol("plus", on: importBtn)
        UI.symbol("sparkles", on: aiBtn)
        for b in [deleteBtn, editBtn, newBtn, renameBtn, repairBtn,
                  bootBtn, icnsBtn, storeBtn, moreBtn] {
            UI.soften(b)
        }
        UI.surface(toolCard)
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = Design.Radius.table
        scroll.layer?.borderWidth = 1
        scroll.layer?.borderColor = Design.Color.separator.withAlphaComponent(0.8).cgColor
        scroll.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        for v in [toolCard, scroll, foot, dropOverlay] as [NSView] { addSubview(v) }
        for v in [header, importBtn, buttonsRow, buttonsRow2, buttonsRow3,
                  buttonsRow4, aiBtn] as [NSView] { toolCard.addSubview(v) }
        foot.lineBreakMode = .byWordWrapping
        foot.maximumNumberOfLines = 3
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func setDropHighlight(_ on: Bool) { dropOverlay.isHidden = !on }

    override func layout() {
        super.layout()
        let pad: CGFloat = 16
        let w = bounds.width - pad * 2
        let cardH: CGFloat = 246
        toolCard.frame = NSRect(x: pad, y: 14, width: w, height: cardH)
        let innerW = max(10, toolCard.bounds.width - 24)
        header.frame = NSRect(x: 12, y: 10, width: innerW, height: 18)
        importBtn.frame = NSRect(x: 12, y: 34, width: innerW, height: 30)
        buttonsRow.frame = NSRect(x: 12, y: 70, width: innerW, height: 28)
        buttonsRow2.frame = NSRect(x: 12, y: 104, width: innerW, height: 28)
        buttonsRow3.frame = NSRect(x: 12, y: 138, width: innerW, height: 28)
        buttonsRow4.frame = NSRect(x: 12, y: 172, width: innerW, height: 28)
        aiBtn.frame = NSRect(x: 12, y: 206, width: innerW, height: 30)
        foot.frame = NSRect(x: pad, y: bounds.height - 62, width: w, height: 48)
        let tableTop: CGFloat = 270
        let tableBottom = bounds.height - 72
        scroll.frame = NSRect(x: pad, y: tableTop, width: w,
                              height: max(60, tableBottom - tableTop))
        dropOverlay.frame = bounds
    }
}

final class PreviewColumnView: NSView {
    override var isFlipped: Bool { true }
    let header = UI.panelSection("BOOT PICKER 预览")
    let aspectCtrl = NSSegmentedControl(labels: ["16:9", "16:10", "4:3"],
                                        trackingMode: .selectOne,
                                        target: nil, action: nil)
    let labelsChk = UI.checkbox("显示标签", on: true)
    let selectChk = UI.checkbox("选中框", on: true)
    let designBtn = UI.button("可视化设计", height: 24)
    let picker = BootPickerView()
    let titleF = UI.label("", size: 15, weight: .semibold)
    let statsF = UI.label("", size: 11, color: .secondaryLabelColor)
    /// Flipped so controls stack from the top, like the rest of the column.
    private let toolbar = FlippedContainerView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        UI.surface(toolbar, radius: Design.Radius.table)
        for v in [header, toolbar, picker, titleF, statsF] as [NSView] { addSubview(v) }
        for v in [designBtn, aspectCtrl, labelsChk, selectChk] as [NSView] {
            toolbar.addSubview(v)
        }
        aspectCtrl.selectedSegment = 0
        aspectCtrl.segmentStyle = .rounded
        aspectCtrl.font = Design.Font.regular(Design.Font.caption)
        UI.soften(designBtn, fontSize: Design.Font.small)
        labelsChk.font = Design.Font.regular(Design.Font.small)
        selectChk.font = Design.Font.regular(Design.Font.small)
        titleF.font = Design.Font.semibold(Design.Font.title + 2)
        picker.wantsLayer = true
        picker.layer?.cornerRadius = Design.Radius.panel
        picker.layer?.borderWidth = 1
        picker.layer?.borderColor = Design.Color.separator.cgColor
        picker.layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        let pad: CGFloat = 20
        let w = bounds.width - pad * 2
        titleF.frame = NSRect(x: pad, y: 12, width: w * 0.54, height: 24)
        header.frame = NSRect(x: pad, y: 40, width: w * 0.54, height: 16)
        toolbar.frame = NSRect(x: pad, y: 66, width: w, height: 64)
        let innerW = toolbar.bounds.width
        designBtn.frame = NSRect(x: 12, y: 8, width: 148, height: 26)
        aspectCtrl.frame = NSRect(x: innerW - 188, y: 8, width: 176, height: 26)
        labelsChk.frame = NSRect(x: 12, y: 38, width: 130, height: 22)
        selectChk.frame = NSRect(x: 148, y: 38, width: 130, height: 22)
        statsF.frame = NSRect(x: pad, y: bounds.height - 30, width: w, height: 18)
        let top: CGFloat = 142
        picker.frame = NSRect(x: 12, y: top, width: bounds.width - 24,
                              height: max(120, bounds.height - top - 40))
    }
}

final class EFIColumnView: NSView {
    override var isFlipped: Bool { true }
    let form = FormScroll()

    let efiGroup = PanelGroupView(title: "EFI 分区")
    let scanBtn = UI.button("重新扫描", height: 30)
    let efiScroll: NSScrollView
    let efiTable: NSTableView
    let mountBtn = UI.button("挂载")
    let unmountBtn = UI.button("卸载")
    let finderBtn = UI.button("在 Finder 打开")
    let loadCurrentBtn = UI.button("载入当前 OC 主题")

    let ocGroup = PanelGroupView(title: "OpenCore 状态")
    let ocInfo = UI.statusPanel("", size: Design.Font.smallStrong, color: Design.Color.textSecondary)
    let canopyBtn = UI.button("安装 / 更新 OpenCanopy.efi 驱动", height: 30)
    let canopyHint = UI.label("从 OpenCore 同版本 RELEASE 包里选 X64/EFI/OC/Drivers/OpenCanopy.efi；会自动校验架构、启用驱动并备份。",
                              size: Design.Font.caption, color: .secondaryLabelColor)

    let chimeGroup = PanelGroupView(title: "开机音效")
    let chimeState = UI.statusPanel("未选择 EFI 分区", size: Design.Font.smallStrong, color: Design.Color.textSecondary)
    let chimeOnBtn = UI.button("开启 · 每次响")
    let chimeAutoBtn = UI.button("跟随系统")
    let chimeOffBtn = UI.button("关闭")
    let chimeReplaceBtn = UI.button("更换音效…")
    let chimePreviewBtn = UI.button("试听当前")
    let chimeResetBtn = UI.button("恢复默认音效")

    let applyGroup = PanelGroupView(title: "应用选项")
    let replaceChk = UI.checkbox("清空目标变体目录（保留其他主题）", on: true)
    let pickerChk = UI.checkbox("启用 OpenCanopy（PickerMode = External）", on: true)
    let variantField = UI.field("PickerVariant（如 Acidanthera\\GoldenGate，留空自动）")
    let applyBtn = UI.button("应用主题到 EFI", height: 36, accent: true)
    let applyProgress = NSProgressIndicator()
    let applyHint = UI.label("写入前自动备份 Resources 与 config.plist，可一键精确恢复。",
                             size: Design.Font.caption, color: .secondaryLabelColor)

    let backupSection = UI.panelSection("备份 / 恢复")
    let backupGroup: PanelGroupView
    let backupScroll: NSScrollView
    let backupTable: NSTableView
    let backupHint = UI.label("暂无备份 · 应用主题后会自动生成",
                              size: Design.Font.caption, color: .secondaryLabelColor)
    let restoreBtn = UI.button("恢复选中备份", height: 30)

    override init(frame frameRect: NSRect) {
        let e = makeTable(rowHeight: 58); efiScroll = e.0; efiTable = e.1
        let b = makeTable(rowHeight: 44); backupScroll = b.0; backupTable = b.1
        backupGroup = PanelGroupView(titleView: backupSection)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        addSubview(form)

        // Subtle containers for the two lists; the table cells keep their own
        // selection colours, this only adds a quiet rounded edge.
        for s in [efiScroll, backupScroll] {
            s.wantsLayer = true
            s.layer?.cornerRadius = Design.Radius.table
            s.layer?.borderWidth = 1
            s.layer?.borderColor = Design.Color.separator.withAlphaComponent(0.8).cgColor
            s.layer?.backgroundColor = Design.Color.surface.withAlphaComponent(0.55).cgColor
        }

        ocInfo.lineBreakMode = .byWordWrapping
        ocInfo.maximumNumberOfLines = 11
        canopyHint.lineBreakMode = .byWordWrapping
        canopyHint.maximumNumberOfLines = 3
        chimeState.lineBreakMode = .byWordWrapping
        chimeState.maximumNumberOfLines = 4
        applyHint.lineBreakMode = .byWordWrapping
        applyHint.maximumNumberOfLines = 3
        applyProgress.style = .bar
        applyProgress.controlSize = .small
        applyProgress.isIndeterminate = false
        applyProgress.minValue = 0
        applyProgress.maxValue = 1
        applyProgress.doubleValue = 0
        applyProgress.isHidden = true

        // The right column is narrow; slightly smaller button labels keep every
        // title on one line without sacrificing readability.
        for b in [scanBtn, mountBtn, unmountBtn, finderBtn, loadCurrentBtn,
                  canopyBtn, chimeOnBtn, chimeAutoBtn, chimeOffBtn,
                  chimeReplaceBtn, chimePreviewBtn, chimeResetBtn, restoreBtn] {
            UI.soften(b, fontSize: Design.Font.small)
        }

        // Grouped cards: same controls and actions, clearer visual rhythm.
        efiGroup.add(scanBtn, height: 30)
        // Exact row-height multiples keep the last visible table row from
        // being clipped halfway through its badge line.
        efiGroup.add(efiScroll, height: 174)   // 3 x 58
        efiGroup.add(ButtonRow(mountBtn, unmountBtn), height: 30)
        efiGroup.add(ButtonRow(finderBtn, loadCurrentBtn), height: 30)

        ocGroup.add(ocInfo, height: 214)
        ocGroup.add(canopyBtn, height: 30)
        ocGroup.add(canopyHint, height: 34)

        chimeGroup.add(chimeState, height: 72)
        chimeGroup.add(ButtonRowN([chimeOnBtn, chimeAutoBtn, chimeOffBtn]), height: 30)
        chimeGroup.add(ButtonRowN([chimeReplaceBtn, chimePreviewBtn, chimeResetBtn]), height: 30)

        applyGroup.add(replaceChk, height: 22)
        applyGroup.add(pickerChk, height: 22)
        applyGroup.add(variantField, height: 28)
        applyGroup.add(applyBtn, height: 38)
        applyGroup.add(applyProgress, height: 8)
        applyGroup.add(applyHint, height: 32)

        backupGroup.add(backupScroll, height: 132)  // 3 x 44
        backupGroup.add(backupHint, height: 20)
        backupGroup.add(restoreBtn, height: 30)
        backupGroup.add(UI.label("提示：写入 EFI 会弹出 macOS 管理员密码。",
                                 size: Design.Font.caption,
                                 color: .secondaryLabelColor), height: 18)

        let d = form.doc
        d.spacing = 12
        d.padding = 14
        d.add(efiGroup, height: 332)
        d.add(ocGroup, height: 338)
        d.add(chimeGroup, height: 192)
        d.add(applyGroup, height: 234)
        d.add(backupGroup, height: 268)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        form.frame = bounds
    }
}

final class StatusBarView: NSView {
    private let topLine = NSView()
    let status = UI.label("就绪", size: Design.Font.smallStrong, color: .secondaryLabelColor)
    let spinner = NSProgressIndicator()
    let version = UI.label("OC Theme Studio \(AppUpdater.currentVersion)",
                           size: Design.Font.caption, color: .tertiaryLabelColor)
    /// 内嵌面板打开时出现的「返回主界面」按钮。
    let backBtn = UI.button("返回主界面", height: 26)
    private var backShown = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Design.Color.surface.cgColor
        topLine.wantsLayer = true
        topLine.layer?.backgroundColor = Design.Color.separator.cgColor
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        backBtn.isHidden = true
        UI.soften(backBtn, fontSize: Design.Font.small)
        for v in [topLine, status, spinner, version, backBtn] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    /// 内嵌面板显示/隐藏时切换返回入口。
    func showBack(_ on: Bool) {
        backShown = on
        backBtn.isHidden = !on
        // Esc 等同点返回；隐藏时清掉，避免在主界面误触发。
        backBtn.keyEquivalent = on ? "\u{1b}" : ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        topLine.frame = NSRect(x: 0, y: 0, width: w, height: 1)
        let backW: CGFloat = 112
        let sx: CGFloat = backShown ? (16 + backW + 10 + 24) : 38
        spinner.frame = NSRect(x: sx - 24, y: (h - 16) / 2, width: 16, height: 16)
        status.frame = NSRect(x: sx, y: (h - 18) / 2, width: max(60, w - sx - 184), height: 18)
        version.frame = NSRect(x: w - 174, y: (h - 16) / 2, width: 160, height: 16)
        if backShown {
            backBtn.frame = NSRect(x: 16, y: (h - 26) / 2, width: backW, height: 26)
        }
    }
    func set(_ text: String, busy: Bool) {
        status.stringValue = text
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }
}

/// 可内嵌进主窗口的功能面板。窗口控制器照旧构建内容视图，但可以被主窗口
/// 「摘走」视图直接内嵌显示，不再需要自己的窗口。
protocol EmbeddablePanel: AnyObject {
    /// 内嵌状态下用户点了面板内的关闭入口时，交回主窗口处理。
    var onDismissRequest: (() -> Void)? { get set }
    /// 是否处于内嵌模式（内嵌时不再把自己窗口提到前面）。
    var embeddedMode: Bool { get set }
    /// 把内容视图从自身窗口摘下来交给主窗口。控制器继续持有该视图。
    func detachContentView() -> NSView?
    /// 用户主动关闭：内嵌时请求主窗口收起，独立显示时才关窗口。
    func requestDismiss()
}

extension EmbeddablePanel where Self: NSWindowController {
    func requestDismiss() {
        if let h = onDismissRequest { h(); return }
        window?.close()
    }
}

/// 主窗口内的功能面板容器：把素材库 / 主题商店 / AI 生成器 / QEMU 的
/// 内容视图直接搬进来显示，不再各自弹独立窗口。
final class EmbeddedHostView: NSView {
    override var isFlipped: Bool { true }
    private(set) var content: NSView?
    /// 面板天然尺寸（如 QEMU 控制面板 620×410）。给了就居中显示，否则铺满。
    private var preferred: NSSize?

    func setContent(_ v: NSView?, preferredSize: NSSize? = nil) {
        content?.removeFromSuperview()
        content = v
        preferred = preferredSize
        if let v = v {
            // 固定尺寸的小面板（如 QEMU 控制面板）自带窗口背景，搬进主窗口后
            // 会显得"浮在空白上"，这里补一层卡片底与描边。
            v.wantsLayer = true
            if let _ = preferredSize {
                v.layer?.backgroundColor = Design.Color.surface.cgColor
                v.layer?.cornerRadius = Design.Radius.panel
                v.layer?.borderWidth = 1
                v.layer?.borderColor = Design.Color.separator.cgColor
            } else {
                v.layer?.backgroundColor = NSColor.clear.cgColor
                v.layer?.cornerRadius = 0
                v.layer?.borderWidth = 0
            }
            addSubview(v)
            v.autoresizingMask = []
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let v = content else { return }
        if let p = preferred, p.width > 0, p.height > 0 {
            let w = min(p.width, bounds.width - 40)
            let h = min(p.height, bounds.height - 40)
            v.frame = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2,
                             width: w, height: h)
        } else {
            v.frame = bounds
        }
    }
}

final class RootView: NSView {
    let sidebar = SidebarView()
    let library = LibraryColumnView()
    let preview = PreviewColumnView()
    let efi = EFIColumnView()
    let statusBar = StatusBarView()
    /// 功能面板内嵌容器（覆盖侧边栏右侧的全部主体区域）。
    let host = EmbeddedHostView()
    private let dividerRail = NSView()
    private let dividerA = NSView()
    private let dividerB = NSView()
    /// Called with the accepted ZIP / folder URLs when the user drops files.
    var onDropFiles: (([URL]) -> Void)?
    /// 内嵌面板打开时按 Esc → 回到主界面。
    var onEscape: (() -> Void)?
    private(set) var embedded = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for v in [dividerRail, dividerA, dividerB] {
            v.wantsLayer = true
            v.layer?.backgroundColor = Design.Color.separator.cgColor
            addSubview(v)
        }
        host.isHidden = true
        for v in [sidebar, library, preview, efi, host, statusBar] as [NSView] { addSubview(v) }
        // Accept drops anywhere in the window, not just on the small library column.
        registerForDraggedTypes(themeDragTypes)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    /// 切换「三栏主界面」与「内嵌功能面板」两种形态。
    func showEmbedded(_ on: Bool) {
        guard embedded != on else { return }
        embedded = on
        host.isHidden = !on
        for v in [library, preview, efi, dividerA, dividerB] as [NSView] { v.isHidden = on }
        needsLayout = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // keyCode 53 = Esc：内嵌面板时退回主界面。
        if embedded, event.keyCode == 53 {
            onEscape?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func accepted(_ sender: NSDraggingInfo) -> [URL] {
        themeInstallDrops(draggedFileURLs(sender.draggingPasteboard))
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !accepted(sender).isEmpty else { return [] }
        library.setDropHighlight(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepted(sender).isEmpty ? [] : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { library.setDropHighlight(false) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !accepted(sender).isEmpty
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        library.setDropHighlight(false)
        let urls = accepted(sender)
        guard !urls.isEmpty else { return false }
        onDropFiles?(urls)
        return true
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        library.setDropHighlight(false)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let barH: CGFloat = 38
        // .fullSizeContentView puts content under the title bar; keep the
        // three columns below the ~28pt title-bar strip (same as AssetLibrary).
        let top: CGFloat = 30
        let railW: CGFloat = 76
        let leftW: CGFloat = 272
        let rightW: CGFloat = min(344, max(300, w * 0.27))
        let bodyH = h - barH - top
        sidebar.frame = NSRect(x: 0, y: barH, width: railW, height: bodyH)
        library.frame = NSRect(x: railW, y: barH, width: leftW, height: bodyH)
        preview.frame = NSRect(x: railW + leftW, y: barH,
                               width: w - railW - leftW - rightW, height: bodyH)
        efi.frame = NSRect(x: w - rightW, y: barH, width: rightW, height: bodyH)
        dividerRail.frame = NSRect(x: railW, y: barH, width: 1, height: bodyH)
        dividerA.frame = NSRect(x: railW + leftW, y: barH, width: 1, height: bodyH)
        dividerB.frame = NSRect(x: w - rightW, y: barH, width: 1, height: bodyH)
        host.frame = NSRect(x: railW, y: barH, width: w - railW, height: bodyH)
        statusBar.frame = NSRect(x: 0, y: 0, width: w, height: barH)
    }
}

// MARK: - Window controller

final class MainWindowController: NSWindowController, NSTableViewDataSource,
        NSTableViewDelegate, NSMenuDelegate {

    private var root: RootView { window!.contentView as! RootView }
    private var themes: [Theme] = []
    private var scanResult = EFIScanResult()
    private var backups: [BackupItem] = []
    private var selectedTheme: Theme?
    /// 上一次同步到界面的多选数量，用于判断是否需要清掉状态栏提示。
    private var multiSelectCount = 0
    private var selectedPartition: EFIPartition?
    private var selectedBackup: BackupItem?
    private var autoVariant = ""
    private var busy = false
    private var previewSound: NSSound?
    private var editor: ThemeEditorWindowController?
    private var icnsWindow: ICNSWindowController?
    private var designWindow: DesignWindowController?
    private var bootWindow: BootScanWindowController?
    private var storeWindow: StoreWindowController?
    private var storeUpload: StoreUploadWindowController?
    private var bootSimWindow: QEMUBootWindowController?
    private var assetWindow: AssetLibraryWindowController?
    private var aiWindow: AIThemeWindowController?
    /// Row the context menu was opened on (‑1 = use the selected row).
    private var contextRow = -1

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "OC Theme Studio"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = Design.Color.background
        window.minSize = NSSize(width: 1220, height: 720)
        window.center()
        window.setFrameAutosaveName("OCThemeStudioSwiftMainWindow")
        self.init(window: window)
        let size = window.contentRect(forFrameRect: window.frame).size
        window.contentView = RootView(frame: NSRect(origin: .zero, size: size))
        setup()
    }

    private func setup() {
        Paths.ensure()
        ThemeLibrary.shared.reload()
        themes = ThemeLibrary.shared.themes

        let r = root
        r.library.table.dataSource = self
        r.library.table.delegate = self
        r.library.table.target = self
        r.library.table.action = #selector(themeTableClicked)
        // 支持 ⇧ 连选 / ⌘ 点选 / ⌘A 全选，配合「－ 删除」做批量移除。
        r.library.table.allowsMultipleSelection = true
        r.efi.efiTable.dataSource = self
        r.efi.efiTable.delegate = self
        r.efi.efiTable.target = self
        r.efi.efiTable.action = #selector(efiTableClicked)
        r.efi.backupTable.dataSource = self
        r.efi.backupTable.delegate = self
        r.efi.backupTable.target = self
        r.efi.backupTable.action = #selector(backupTableClicked)

        r.library.importBtn.target = self
        r.library.importBtn.action = #selector(chooseZip)
        r.library.deleteBtn.target = self
        r.library.deleteBtn.action = #selector(removeSelectedTheme)
        r.library.editBtn.target = self
        r.library.editBtn.action = #selector(editSelectedTheme)
        r.library.newBtn.target = self
        r.library.newBtn.action = #selector(makeNewTheme)
        r.library.icnsBtn.target = self
        r.library.icnsBtn.action = #selector(convertImage)
        r.library.storeBtn.target = self
        r.library.storeBtn.action = #selector(uploadSelectedThemeToStore)
        r.library.renameBtn.target = self
        r.library.renameBtn.action = #selector(renameSelectedTheme)
        r.library.repairBtn.target = self
        r.library.repairBtn.action = #selector(repairSelectedTheme)
        r.library.bootBtn.target = self
        r.library.bootBtn.action = #selector(scanBootEntries)
        r.library.moreBtn.target = self
        r.library.moreBtn.action = #selector(showMoreMenu(_:))
        r.library.aiBtn.target = self
        r.library.aiBtn.action = #selector(openAIThemeGenerator)
        r.library.table.menu = makeThemeMenu()
        r.preview.designBtn.target = self
        r.preview.designBtn.action = #selector(openDesignEditor)
        r.onDropFiles = { [weak self] urls in self?.importURLs(urls) }
        r.preview.aspectCtrl.target = self
        r.preview.aspectCtrl.action = #selector(aspectChanged)
        r.preview.labelsChk.target = self
        r.preview.labelsChk.action = #selector(previewOptionChanged)
        r.preview.selectChk.target = self
        r.preview.selectChk.action = #selector(previewOptionChanged)
        // Global entries now live in the left rail; all reuse existing actions.
        let s = r.sidebar
        for (b, sel) in [(s.assetsBtn, #selector(openAssetLibrary)),
                         (s.bootSimBtn, #selector(openBootSim)),
                         (s.storeBtn, #selector(openStore)),
                         (s.aiBtn, #selector(openAIThemeGenerator)),
                         (s.batchDelBtn, #selector(openBatchDelete)),
                         (s.helpBtn, #selector(showHelp))] as [(NSControl, Selector)] {
            b.target = self; b.action = sel
        }

        // 内嵌面板的返回入口：状态栏按钮 + Esc。
        r.statusBar.backBtn.target = self
        r.statusBar.backBtn.action = #selector(backToMain)
        r.onEscape = { [weak self] in self?.closeEmbeddedPanel() }

        let e = r.efi
        for (b, sel) in [(e.scanBtn, #selector(scanEFI)),
                         (e.mountBtn, #selector(mountEFI)),
                         (e.unmountBtn, #selector(unmountEFI)),
                         (e.finderBtn, #selector(openFinder)),
                         (e.loadCurrentBtn, #selector(loadCurrentTheme)),
                         (e.canopyBtn, #selector(installCanopyDriver)),
                         (e.applyBtn, #selector(confirmApply)),
                         (e.restoreBtn, #selector(confirmRestore)),
                         (e.chimeOnBtn, #selector(setChimeOn)),
                         (e.chimeAutoBtn, #selector(setChimeAuto)),
                         (e.chimeOffBtn, #selector(setChimeOff)),
                         (e.chimeReplaceBtn, #selector(replaceBootChime)),
                         (e.chimePreviewBtn, #selector(previewBootChime)),
                         (e.chimeResetBtn, #selector(resetBootChime))] as [(NSButton, Selector)] {
            b.target = self; b.action = sel
        }

        restoreState()
        reloadLibrary(selectId: jsonRead(Paths.state)?["themeId"] as? String)
        reloadBackups()
        updateApplyButton()
        scanEFINow(silent: true)

        NotificationCenter.default.addObserver(self,
            selector: #selector(appWillTerminate),
            name: NSApplication.willTerminateNotification, object: nil)
        // 后台 U 盘检测完成：重载当前主题让启动项预览包含/移除 U 盘项。
        NotificationCenter.default.addObserver(self,
            selector: #selector(bootEntriesRefreshed),
            name: .ocBootEntriesRefreshed, object: nil)
    }

    @objc private func bootEntriesRefreshed() {
        guard let t = selectedTheme else { return }
        selectTheme(t)
    }

    /// Used only by the build-validation `--debug ... --editor` mode.
    func debugOpenEditor() { editSelectedTheme() }
    func debugSelectEditorAsset(_ row: Int) { editor?.debugSelectAsset(row) }
    func debugOpenEditorConverter(_ image: URL? = nil) { editor?.debugOpenConverter(image) }
    func debugOpenBootEntries() { editor?.debugOpenBootEntries() }
    func debugOpenLogoPicker(row: Int) { editor?.debugOpenLogoPicker(row: row) }
    func debugOpenDesign() { openDesignEditor() }
    func debugDesignAddText(_ s: String) { designWindow?.debugAddText(s) }
    func debugDesignMove(dx: Double, dy: Double) { designWindow?.debugMoveSelected(dx: dx, dy: dy) }
    func debugDesignResize(dw: Double, dh: Double) { designWindow?.debugResizeSelected(dw: dw, dh: dh) }
    func debugDesignFont(_ family: String, size: Double) {
        designWindow?.debugFontSelected(family, size: size)
    }
    func debugDesignDump() -> String { designWindow?.debugLayoutDump() ?? "" }
    func debugDesignExportPNG(to path: String) { designWindow?.debugExportPNG(to: path) }
    func debugDesignPersist() { designWindow?.debugPersist() }
    func debugOpenBootScan() { scanBootEntries() }

    /// Used only by the build-validation `--debug ... --select N` mode.
    func debugSelect(_ row: Int) {
        guard row >= 0 && row < themes.count else { return }
        root.library.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        syncThemeSelection()
    }

    /// 多选验证用：一次性选中若干行。
    func debugSelectRows(_ rows: [Int]) {
        let idx = IndexSet(rows.filter { $0 >= 0 && $0 < themes.count })
        guard !idx.isEmpty else { return }
        root.library.table.selectRowIndexes(idx, byExtendingSelection: false)
        syncThemeSelection()
    }

    /// 批量移除验证用：跳过确认弹窗，直接按名字移除（只用于 --debug 通道）。
    func debugBatchRemove(_ names: [String]) -> [String] {
        let targets = themes.filter { names.contains($0.name) }
        guard !targets.isEmpty else { return [] }
        performRemoval(targets)
        return targets.map(\.name)
    }

    /// Single source of truth for "which theme is being previewed".
    private func syncThemeSelection() {
        let table = root.library.table
        let rows = table.selectedRowIndexes
        let row = rows.first ?? -1
        guard row >= 0 && row < themes.count else { return }
        if ProcessInfo.processInfo.environment["OCTHEME_DEBUG"] == "1" {
            appLog("syncThemeSelection row=\(row) theme=\(themes[row].name) count=\(rows.count)")
        }
        selectTheme(themes[row])
        updateMultiSelectHint(rows.count)
    }

    /// 多选时在状态栏提示可批量移除，并把按钮文字带上数量；退回单选时还原。
    private func updateMultiSelectHint(_ count: Int) {
        root.library.deleteBtn.title = count > 1 ? "－ 删除 \(count)" : "－ 删除"
        if count > 1 {
            root.statusBar.set("已选中 \(count) 套主题 · 点「－ 删除」可批量移除", busy: false)
        } else if multiSelectCount > 1 && !busy {
            root.statusBar.set("就绪", busy: false)
        }
        multiSelectCount = count
    }

    // MARK: Table data source

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === root.library.table { return themes.count }
        if tableView === root.efi.efiTable { return scanResult.partitions.count }
        if tableView === root.efi.backupTable { return backups.count }
        return 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === root.library.table {
            let v = (tableView.makeView(withIdentifier: themeRowID, owner: self) as? ThemeRowView)
                ?? ThemeRowView()
            v.identifier = themeRowID
            v.configure(themes[row])
            return v
        }
        if tableView === root.efi.efiTable {
            let v = (tableView.makeView(withIdentifier: efiRowID, owner: self) as? EFIRowView)
                ?? EFIRowView()
            v.identifier = efiRowID
            v.configure(scanResult.partitions[row])
            return v
        }
        if tableView === root.efi.backupTable {
            let v = (tableView.makeView(withIdentifier: backupRowID, owner: self) as? BackupRowView)
                ?? BackupRowView()
            v.identifier = backupRowID
            v.configure(backups[row])
            return v
        }
        return nil
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let t = notification.object as? NSTableView else { return }
        if t === root.library.table {
            syncThemeSelection()
        } else if t === root.efi.efiTable {
            let row = t.selectedRow
            selectedPartition = (row >= 0 && row < scanResult.partitions.count)
                ? scanResult.partitions[row] : nil
            refreshInspect()
        } else if t === root.efi.backupTable {
            let row = t.selectedRow
            selectedBackup = (row >= 0 && row < backups.count) ? backups[row] : nil
            root.efi.restoreBtn.isEnabled = selectedBackup != nil && !busy
        }
    }

    @objc private func themeTableClicked() { syncThemeSelection() }
    @objc private func efiTableClicked() { /* selection handled by delegate */ }
    @objc private func backupTableClicked() { /* selection handled by delegate */ }

    // MARK: Library / preview

    private func reloadLibrary(selectId: String? = nil) {
        ThemeLibrary.shared.reload()
        themes = ThemeLibrary.shared.themes
        root.library.table.reloadData()
        root.library.foot.stringValue =
            "共 \(themes.count) 套主题 · 拖入 ZIP / 文件夹即可安装\n"
            + "⇧/⌘ 多选后点「－ 删除」可批量移除\n"
            + "右键主题：设计 / 重命名 / 修复目录 / 识别启动项"
        if let id = selectId, let t = themes.first(where: { $0.id == id }) {
            selectTheme(t)
            let row = themes.firstIndex { $0.id == id } ?? 0
            root.library.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else if let first = themes.first {
            selectTheme(first)
            root.library.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    private func selectTheme(_ t: Theme) {
        selectedTheme = t
        let p = root.preview
        p.picker.theme = t
        p.picker.designLayout = t.layout
        p.titleF.stringValue = t.name
        let (bw, bh) = t.backgroundSize
        let sizeText = bw > 0 ? " · 背景 \(bw)×\(bh)" : ""
        let designNote = t.layout == nil ? "" : " · ✎ 可视化设计"
        p.statsF.stringValue = "\(t.bootEntries.count) 个启动项 · \(t.fileCount) 个文件 · \(t.sizeText)"
            + " · 字体 \(t.fontCount) · 标签 \(t.labelCount) · 声音 \(t.soundCount)"
            + sizeText + designNote

        // Auto-fill PickerVariant, but never overwrite a manual edit.
        let vf = root.efi.variantField
        if vf.stringValue == autoVariant { vf.stringValue = "" }
        // OpenCore uses a UEFI-style backslash path; show that form in the UI.
        autoVariant = t.pickerVariant.replacingOccurrences(of: "/", with: "\\")
        if !autoVariant.isEmpty && vf.stringValue.isEmpty { vf.stringValue = autoVariant }

        updateApplyButton()
        saveState()

        // The picker draws full-resolution wallpapers / icons. Decode them on
        // a background queue so selecting a theme in the list never blocks
        // the main thread; the next redraw picks up the warmed cache.
        DispatchQueue.global(qos: .utility).async { [weak t] in
            t?.prewarmImages()
        }
    }

    @objc private func aspectChanged() {
        let aspects: [CGFloat] = [16.0 / 9.0, 16.0 / 10.0, 4.0 / 3.0]
        let i = root.preview.aspectCtrl.selectedSegment
        if i >= 0 && i < aspects.count { root.preview.picker.aspect = aspects[i] }
        saveState()
    }

    @objc private func previewOptionChanged() {
        root.preview.picker.showLabels = root.preview.labelsChk.state == .on
        root.preview.picker.selectionVisible = root.preview.selectChk.state == .on
        saveState()
    }

    // MARK: State

    private func restoreState() {
        let s = jsonRead(Paths.state) ?? [:]
        let aspect = s["aspect"] as? String ?? "16/9"
        let idx: Int = aspect == "4/3" ? 2 : aspect == "16/10" ? 1 : 0
        root.preview.aspectCtrl.selectedSegment = idx
        if idx < 3 {
            root.preview.picker.aspect = [16.0 / 9.0, 16.0 / 10.0, 4.0 / 3.0][idx]
        }
        let show = s["showLabels"] as? Bool ?? true
        root.preview.labelsChk.state = show ? .on : .off
        root.preview.picker.showLabels = show
        if let r = s["replace"] as? Bool { root.efi.replaceChk.state = r ? .on : .off }
        if let p = s["enablePicker"] as? Bool { root.efi.pickerChk.state = p ? .on : .off }
    }

    private func saveState() {
        let aspects = ["16/9", "16/10", "4/3"]
        let i = max(0, min(2, root.preview.aspectCtrl.selectedSegment))
        let obj: [String: Any] = [
            "themeId": selectedTheme?.id ?? "",
            "aspect": aspects[i],
            "showLabels": root.preview.labelsChk.state == .on,
            "replace": root.efi.replaceChk.state == .on,
            "enablePicker": root.efi.pickerChk.state == .on,
        ]
        try? jsonWrite(obj, to: Paths.state)
    }

    @objc private func appWillTerminate() { saveState() }

    // MARK: Busy / status

    private func setBusy(_ on: Bool, _ text: String? = nil) {
        busy = on
        root.statusBar.set(text ?? (on ? "处理中…" : "就绪"), busy: on)
        let e = root.efi
        let l = root.library
        let controls: [NSControl] = [e.scanBtn, e.mountBtn, e.unmountBtn, e.finderBtn,
                                     e.loadCurrentBtn, e.applyBtn, e.restoreBtn,
                                     l.importBtn, l.deleteBtn, l.editBtn, l.newBtn,
                                     l.renameBtn, l.repairBtn, l.bootBtn,
                                     l.icnsBtn, l.storeBtn, l.moreBtn]
        for c in controls { c.isEnabled = !on && controlShouldEnable(c) }
        if !on { updateApplyButton() }
    }

    private func controlShouldEnable(_ c: NSControl) -> Bool {
        let e = root.efi
        let l = root.library
        switch c {
        case e.mountBtn: return selectedPartition?.mounted == false
        case e.unmountBtn, e.finderBtn, e.loadCurrentBtn: return selectedPartition?.mounted == true
        case e.restoreBtn: return selectedBackup != nil
        case l.deleteBtn, l.editBtn, l.storeBtn: return selectedTheme != nil
        default: return true
        }
    }

    private func runBusy<T>(_ title: String,
                            _ work: @escaping () -> T,
                            _ finish: @escaping (T) -> Void) {
        setBusy(true, title)
        DispatchQueue.global(qos: .userInitiated).async {
            let value = work()
            DispatchQueue.main.async {
                self.setBusy(false)
                finish(value)
            }
        }
    }

    /// 应用主题专用的带进度后台执行。进度回调可能来自 EFI 写入线程，
    /// 这里统一切回主线程更新 AppKit 控件。
    private func runApplyBusy<T>(_ title: String,
                                 _ work: @escaping (_ report: @escaping (Double, String) -> Void) -> T,
                                 _ finish: @escaping (T) -> Void) {
        setBusy(true, title)
        setApplyProgress(0.01, "准备写入…")
        DispatchQueue.global(qos: .userInitiated).async {
            let value = work { value, text in
                DispatchQueue.main.async { [weak self] in
                    self?.setApplyProgress(value, text)
                }
            }
            DispatchQueue.main.async {
                self.resetApplyProgress()
                self.setBusy(false)
                finish(value)
            }
        }
    }

    private func setApplyProgress(_ value: Double, _ text: String) {
        let v = min(1, max(0, value))
        let pct = Int((v * 100).rounded())
        let e = root.efi
        e.applyProgress.isHidden = false
        e.applyProgress.doubleValue = v
        e.applyHint.stringValue = "\(pct)% · \(text)"
        root.statusBar.set("\(pct)% · \(text)", busy: true)
    }

    private func resetApplyProgress() {
        let e = root.efi
        e.applyProgress.isHidden = true
        e.applyProgress.doubleValue = 0
        e.applyHint.stringValue = "写入前自动备份 Resources 与 config.plist，可一键精确恢复。"
    }

    private func notify(_ title: String, _ text: String, critical: Bool = false) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.alertStyle = critical ? .critical : .informational
        a.addButton(withTitle: "好")
        if let w = window { a.beginSheetModal(for: w, completionHandler: nil) }
        else { a.runModal() }
    }

    private func confirm(_ title: String, _ text: String, ok: String = "继续",
                         danger: Bool = false, _ action: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.alertStyle = danger ? .critical : .warning
        a.addButton(withTitle: ok)
        a.addButton(withTitle: "取消")
        guard let w = window else { return }
        a.beginSheetModal(for: w) { resp in
            if resp == .alertFirstButtonReturn { action() }
        }
    }

    // MARK: Import

    @objc func chooseZip() {
        let p = NSOpenPanel()
        p.message = "选择 OpenCore 主题 ZIP 包（支持 EFI/OC/Resources 结构与多变体主题）"
        Design.FileType.allow(["zip"], on: p)
        p.canChooseDirectories = false
        p.allowsMultipleSelection = false
        p.beginSheetModal(for: window!) { [weak self] resp in
            guard resp == .OK, let url = p.url else { return }
            self?.importURLs([url])
        }
    }

    @objc func chooseFolder() {
        let p = NSOpenPanel()
        p.message = "选择包含主题资源的文件夹"
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.allowsMultipleSelection = false
        p.beginSheetModal(for: window!) { [weak self] resp in
            guard resp == .OK, let url = p.url else { return }
            self?.importURLs([url])
        }
    }

    /// Single entry point for panel imports, drag-and-drop and "open with".
    /// Multiple packages are imported sequentially in one busy operation.
    func importURLs(_ urls: [URL]) {
        guard !busy else {
            notify("正在处理", "请等待当前操作结束后再安装主题。")
            return
        }
        let accepted = themeInstallDrops(urls)
        guard !accepted.isEmpty else {
            notify("无法安装主题", "请拖入 .zip 主题包，或包含主题资源的文件夹。", critical: true)
            return
        }
        runBusy("正在安装 \(accepted.count) 个主题包…", {
            () -> (created: [Theme], errors: [String]) in
            var created: [Theme] = []
            var errors: [String] = []
            for u in accepted {
                do {
                    created += try ThemeLibrary.shared.importPackage(u, name: nil)
                } catch {
                    errors.append("\(u.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            return (created, errors)
        }) { (result: (created: [Theme], errors: [String])) in
            let keep = self.selectedTheme?.id
            self.reloadLibrary(selectId: result.created.first?.id ?? keep)
            let names = result.created.map(\.name).joined(separator: "、")
            var text = result.created.isEmpty ? "" : "已导入 \(result.created.count) 套主题：\(names)"
            if !result.errors.isEmpty {
                text += (text.isEmpty ? "" : "\n\n") + "失败 \(result.errors.count) 项：\n"
                    + result.errors.joined(separator: "\n")
            }
            self.notify(result.errors.isEmpty ? "导入完成" : "部分导入完成",
                        text.isEmpty ? "没有识别到可用主题。" : text,
                        critical: result.created.isEmpty)
        }
    }

    @objc func removeSelectedTheme() {
        // 多选（⇧ / ⌘ / ⌘A）时按选区批量移除；右键菜单只针对右键那一行。
        let rows = root.library.table.selectedRowIndexes
        var targets: [Theme] = rows.compactMap { ($0 >= 0 && $0 < themes.count) ? themes[$0] : nil }
        if targets.isEmpty, let t = contextTheme() ?? selectedTheme { targets = [t] }
        guard !targets.isEmpty else { return }

        if targets.count == 1 {
            let t = targets[0]
            confirm("移除主题", "确定从主题库移除「\(t.name)」？主题副本会移到废纸篓，EFI 里的主题不受影响。",
                    ok: "移除", danger: true) {
                self.performRemoval([t])
            }
            return
        }

        // 批量：列出前几个名字 + 总数 + 占用空间，避免"删了什么都不知道"。
        let names = targets.prefix(6).map { "· \($0.name)" }.joined(separator: "\n")
        let more = targets.count > 6 ? "\n… 等共 \(targets.count) 套" : ""
        let total = targets.reduce(0) { $0 + $1.sizeBytes }
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
        confirm("批量移除 \(targets.count) 套主题",
                "以下主题会移到废纸篓（可从废纸篓恢复），共占用 \(sizeText)：\n\n\(names)\(more)\n\nEFI 中已应用的主题不受影响。",
                ok: "全部移除", danger: true) {
            self.performRemoval(targets)
        }
    }

    /// 批量删除弹窗（sheet）；同一时间只允许一个。
    private var batchSheet: BatchDeleteSheet?

    /// 侧边栏「批量删除」：弹出勾选列表，确认后统一移除。
    @objc func openBatchDelete() {
        guard batchSheet == nil, let w = window else { return }
        guard !themes.isEmpty else {
            notify("主题库是空的", "先导入主题，再用批量删除。")
            return
        }
        let s = BatchDeleteSheet(themes: themes) { [weak self] picked in
            self?.performRemoval(picked)
        }
        batchSheet = s
        guard let sheet = s.window else { batchSheet = nil; return }
        w.beginSheet(sheet) { [weak self] _ in self?.batchSheet = nil }
    }

    // MARK: 批量删除弹窗的调试入口（--batchsheet）

    /// 返回 nil 表示弹窗没起来；否则给出勾选/总数/按钮状态的摘要。
    func debugBatchSheet(check idx: [Int], query: String) -> String? {
        guard let s = batchSheet else { return nil }
        if !query.isEmpty { s.debugSetQuery(query) }
        if !idx.isEmpty { s.debugCheck(idx) }
        let parts = ["checked=\(s.debugCheckedCount)",
                     "shown=\(s.debugShownCount)",
                     "confirmEnabled=\(s.debugConfirmEnabled)",
                     "text=\(s.debugCountText)"]
        return parts.joined(separator: " ")
    }

    /// 执行移除：先关掉引用了这些主题的编辑器窗口，再统一从主题库移除。
    private func performRemoval(_ targets: [Theme]) {
        let ids = Set(targets.map(\.id))
        if let e = editor, ids.contains(e.themeId) { e.window?.close(); editor = nil }
        if let d = designWindow, ids.contains(d.themeId) { d.window?.close(); designWindow = nil }
        if let t = selectedTheme, ids.contains(t.id) { selectedTheme = nil }

        let result = ThemeLibrary.shared.remove(targets)
        multiSelectCount = 0
        reloadLibrary()
        updateApplyButton()

        if result.failed.isEmpty {
            let what = targets.count == 1 ? "「\(targets[0].name)」" : "\(result.removed) 套主题"
            notify("已移除", "\(what)已从主题库移除，可在废纸篓恢复。")
            root.statusBar.set("已移除 \(result.removed) 套主题", busy: false)
        } else {
            notify("部分移除失败",
                   "成功 \(result.removed) 套，失败 \(result.failed.count) 套：\n"
                   + result.failed.joined(separator: "、"),
                   critical: true)
        }
    }

    /// Open the native theme editor for the selected theme.
    @objc func editSelectedTheme() {
        guard let t = contextTheme() ?? selectedTheme else { return }
        if let e = editor, e.themeId == t.id, e.window?.isVisible == true {
            e.showWindow(nil)
            e.window?.makeKeyAndOrderFront(nil)
            return
        }
        let e = ThemeEditorWindowController(theme: t) { [weak self] savedId in
            self?.reloadLibrary(selectId: savedId)
        }
        editor = e
        e.showWindow(nil)
        e.window?.makeKeyAndOrderFront(nil)
    }

    /// Open the visual design editor for the selected theme: free drag / snap,
    /// eight-handle resize, right-click replace, inline text edit, font swap.
    @objc func openDesignEditor() {
        guard let t = contextTheme() ?? selectedTheme else {
            notify("先选一个主题", "在左侧主题库里选中一个主题，再打开可视化设计。")
            return
        }
        if let d = designWindow, d.themeId == t.id, d.window?.isVisible == true {
            d.showWindow(nil)
            d.window?.makeKeyAndOrderFront(nil)
            return
        }
        let d = DesignWindowController(theme: t) { [weak self] savedId in
            self?.reloadLibrary(selectId: savedId)
        }
        d.onLayoutChange = { [weak self] tid, layout in
            guard let self = self, self.selectedTheme?.id == tid else { return }
            self.root.preview.picker.designLayout = layout
            let s = self.root.preview.statsF.stringValue
            if !s.contains("✎ 可视化设计") {
                self.root.preview.statsF.stringValue = s + " · ✎ 可视化设计"
            }
        }
        d.onClosed = { [weak self] in self?.designWindow = nil }
        designWindow = d
        d.showWindow(nil)
        d.window?.makeKeyAndOrderFront(nil)
    }

    /// Create a theme. A preset pre-fills real boot icons + a background so the
    /// user does not have to drag each file in by hand.
    @objc func makeNewTheme() {
        let presets = ThemePreset.all()
        let a = NSAlert()
        a.messageText = "新建主题"
        a.informativeText = "输入名称并选择一个起始图标集。预设会直接生成图标文件与默认排版；选「空白」则自己拖入。"
        a.alertStyle = .informational
        let acc = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 104))
        let nameField = NSTextField(frame: NSRect(x: 0, y: 72, width: 360, height: 24))
        nameField.stringValue = "我的主题"
        nameField.placeholderString = "主题名称"
        nameField.bezelStyle = .roundedBezel
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 40, width: 360, height: 26))
        pop.addItem(withTitle: "空白主题 · 自己拖入图标")
        for p in presets { pop.addItem(withTitle: "\(p.name) · \(p.desc)") }
        let note = UI.label("预设图标随应用内置，创建后仍可在编辑器里增删替换。",
                            size: Design.Font.caption, color: .secondaryLabelColor)
        note.frame = NSRect(x: 0, y: 6, width: 360, height: 26)
        note.maximumNumberOfLines = 2
        for v in [nameField, pop, note] as [NSView] { acc.addSubview(v) }
        a.accessoryView = acc
        a.addButton(withTitle: "创建并编辑")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        let idx = pop.indexOfSelectedItem
        let preset = (idx > 0 && idx - 1 < presets.count) ? presets[idx - 1] : nil
        do {
            // Seed the new theme from the EFI partition currently selected in
            // the right-hand list (if mounted) so it inherits the working
            // picker assets; falls back to bundled defaults otherwise.
            let t = try makeTheme(name: nameField.stringValue, preset: preset,
                                  efiMount: selectedPartition?.mountPoint)
            self.reloadLibrary(selectId: t.id)
            self.editSelectedTheme()
            self.root.statusBar.set(preset == nil
                ? "已新建「\(t.name)」· 拖入资源即可开始"
                : "已新建「\(t.name)」· 已应用预设「\(preset!.name)」", busy: false)
        } catch {
            self.notify("新建失败", error.localizedDescription, critical: true)
        }
    }

    // MARK: Store & boot simulation

    /// The theme currently shown in the preview (exposed for the boot-sim
    /// fallback and the store's "apply" hand-off).
    var currentTheme: Theme? { selectedTheme }

    /// Open the theme store window (list / detail / download / upload).
    @objc func openStore() {
        if let s = storeWindow { embedPanel("store", title: "主题商店", controller: s); return }
        let s = StoreWindowController()
        storeWindow = s
        embedPanel("store", title: "主题商店", controller: s)
    }

    /// AI theme generator: prompt -> design -> locally rendered full theme.
    @objc func openAIThemeGenerator() {
        if let a = aiWindow { embedPanel("ai", title: "AI 主题生成器", controller: a); return }
        let a = AIThemeWindowController()
        aiWindow = a
        a.onClose = { [weak self] in self?.aiWindow = nil }
        a.onSaved = { [weak self] id in
            guard let self = self else { return }
            self.reloadLibrary(selectId: id)
            self.updateApplyButton()
            self.root.statusBar.set("已生成并选中新主题 · 可直接应用到 EFI", busy: false)
        }
        embedPanel("ai", title: "AI 主题生成器", controller: a)
    }

    /// Browse / maintain the bundled + user-imported wallpaper & icon pool.
    @objc func openAssetLibrary() {
        if let a = assetWindow { embedPanel("assets", title: "素材库 · 图标与壁纸", controller: a); return }
        let a = AssetLibraryWindowController(mode: .browse)
        assetWindow = a
        a.onClose = { [weak self] in self?.assetWindow = nil }
        embedPanel("assets", title: "素材库 · 图标与壁纸", controller: a)
    }

    /// Launch the selected theme inside a real OpenCore boot in QEMU. The VM
    /// uses a temporary EFI copy, so the mounted host EFI is never changed.
    @objc func openBootSim() {
        if let b = bootSimWindow {
            // 面板控制器会一直存活；换主题后再次打开必须同步当前选中主题，
            // 否则 QEMU 仍会叠加第一次打开时缓存的旧主题。
            b.updateTheme(selectedTheme)
            embedPanel("qemu", title: "真实 QEMU 引导", controller: b)
            return
        }
        let b = QEMUBootWindowController(theme: selectedTheme)
        bootSimWindow = b
        b.onClosed = { [weak self] in self?.bootSimWindow = nil }
        b.embeddedMode = true
        // 内嵌时不自动开跑：QEMU 的虚拟机画面由 QEMU 自己开 Cocoa 窗口，
        // 点一下侧边栏就弹一个虚拟机窗口太唐突，改为由用户按「▶ 启动」。
        embedPanel("qemu", title: "真实 QEMU 引导", controller: b)
    }

    // MARK: - 内嵌功能面板

    /// 当前内嵌显示的面板 id（nil = 三栏主界面）。
    private var embeddedId: String?

    /// 把功能面板的内容视图搬进主窗口显示。再点同一个入口 = 收起回主界面。
    private func embedPanel(_ id: String, title: String,
                            controller: NSWindowController & EmbeddablePanel) {
        if embeddedId == id { closeEmbeddedPanel(); return }
        controller.embeddedMode = true
        controller.onDismissRequest = { [weak self] in self?.closeEmbeddedPanel() }
        guard let v = controller.detachContentView() else { return }
        embeddedId = id
        // QEMU 控制面板是固定尺寸的小面板，居中显示；其余面板铺满。
        let preferred: NSSize? = (id == "qemu") ? NSSize(width: 620, height: 410) : nil
        root.host.setContent(v, preferredSize: preferred)
        root.showEmbedded(true)
        root.statusBar.showBack(true)
        root.sidebar.setActive(id)
        root.statusBar.set(title, busy: false)
        window?.makeKeyAndOrderFront(nil)
    }

    /// 状态栏「← 返回主界面」按钮。
    @objc func backToMain() { closeEmbeddedPanel() }

    /// 收起内嵌面板，回到三栏主界面。面板控制器与其视图保持存活，状态不丢。
    private func closeEmbeddedPanel() {
        guard embeddedId != nil else { return }
        embeddedId = nil
        root.host.setContent(nil)
        root.showEmbedded(false)
        root.statusBar.showBack(false)
        root.sidebar.setActive(nil)
        root.statusBar.set("就绪", busy: false)
    }

    /// Apply a theme that came from the store: select it, scan for a mounted EFI
    /// partition, and run the exact same apply flow as the main window.
    func applyThemeFromStore(_ theme: Theme) {
        selectedTheme = theme
        let scan = EFIScanResult.scan()
        if let p = scan.best ?? scan.partitions.first(where: { $0.mounted }),
           p.mounted {
            selectedPartition = p
            refreshInspect()
            showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            confirmApply()
        } else {
            showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            notify("未挂载 EFI 分区",
                   "主题「\(theme.name)」已加入本机主题库。请先在右侧 EFI 分区「挂载」一个分区，再点「应用主题到 EFI」。")
        }
    }

    // MARK: EFI 配置包（商店上传 / 安装）

    /// 从主窗口当前选中的已挂载 EFI 分区生成脱敏配置包，供商店上传。
    func exportEFIConfigPackageForStore() throws -> URL {
        guard let p = selectedPartition, p.mounted else {
            throw AppError.message("请先在右侧「EFI 分区」选择并挂载一个分区")
        }
        Paths.ensure()
        let dest = Paths.scratch.appendingPathComponent(
            "efi_config_" + UUID().uuidString + ".zip")
        return try EFIActions.makeConfigPackage(device: p.device,
                                                mount: p.mountPoint, to: dest)
    }

    /// 下载 EFI 配置包后，按主窗口当前选中的 EFI 分区安装。
    func installEFIConfigPackage(_ zip: URL) {
        guard let p = selectedPartition, p.mounted else {
            showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            notify("未挂载 EFI 分区",
                   "EFI 配置包已下载到本机。请先在右侧 EFI 分区「挂载」一个分区，再重新下载安装。")
            return
        }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        let text = """
        即将把下载的 EFI 配置包写入 \(p.device)（\(p.mountPoint)）的 EFI/OC/Resources。

        只会安装包内的主题资源，并把 PickerMode / PickerVariant 合并进本机现有的 config.plist；
        不会覆盖 PlatformInfo / NVRAM / Kexts / Drivers 等机器相关配置。
        写入前会自动备份现有 Resources 与 config.plist；此操作需要管理员密码并会修改引导分区。
        """
        confirm("确认写入 EFI 配置包", text, ok: "写入配置包", danger: true) {
            self.runBusy("正在写入 EFI 配置包（可能需要管理员授权）…", {
                var exp = EFIWriteExpectation()
                exp.files = ["Resources"]
                return EFIWriteCoordinator.perform(operation: .installConfigPackage,
                                                   device: p.device, mount: p.mountPoint,
                                                   expectation: exp) {
                    EFIActions.installConfigPackage(zip: zip, device: p.device,
                                                    mount: p.mountPoint)
                }
            }) { (r: ActionResult) in
                self.reloadBackups()
                self.refreshInspect()
                if r.ok {
                    self.notify("安装成功", r.message + "\n备份编号：" + r.backupId)
                } else {
                    self.notify("安装失败", r.message +
                        (r.backupId.isEmpty ? "" : "\n已保留备份：" + r.backupId),
                                critical: true)
                }
            }
        }
    }

    // MARK: Library actions / context menu

    /// Theme a context-menu action should target. A right-click selects the row
    /// first, so the selected row is always the right one.
    private func contextTheme() -> Theme? {
        let r = contextRow >= 0 ? contextRow : root.library.table.selectedRow
        guard r >= 0 && r < themes.count else { return nil }
        return themes[r]
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === root.library.table.menu else { return }
        let r = root.library.table.clickedRow
        if r >= 0 {
            root.library.table.selectRowIndexes(IndexSet(integer: r),
                                                byExtendingSelection: false)
        }
        contextRow = r
    }

    func menuDidClose(_ menu: NSMenu) { contextRow = -1 }

    private func makeThemeMenu() -> NSMenu {
        let m = NSMenu(title: "主题操作")
        m.delegate = self
        func item(_ title: String, _ sel: Selector) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.target = self
            m.addItem(i)
        }
        item("可视化设计…", #selector(openDesignEditor))
        item("主题编辑器…", #selector(editSelectedTheme))
        item("重命名…", #selector(renameSelectedTheme))
        m.addItem(.separator())
        item("修复主题目录", #selector(repairSelectedTheme))
        item("识别系统启动项…", #selector(scanBootEntries))
        m.addItem(.separator())
        item("导出 ZIP…", #selector(exportSelectedTheme))
        item("上传到主题商店…", #selector(uploadSelectedThemeToStore))
        item("在 Finder 显示", #selector(revealSelectedTheme))
        m.addItem(.separator())
        item("删除主题", #selector(removeSelectedTheme))
        return m
    }

    @objc private func showMoreMenu(_ sender: NSButton) {
        let m = makeThemeMenu()
        m.popUp(positioning: nil,
                at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc func renameSelectedTheme() {
        guard let t = contextTheme() else {
            notify("先选一个主题", "在左侧主题库里选中一个主题再重命名。")
            return
        }
        askForThemeName("重命名主题",
                        "只改显示名称，不会改变主题目录，也不会改动已写入 EFI 的内容。",
                        t.name, "保存") { [weak self] name in
            guard let self = self else { return }
            do {
                let clean = try renameTheme(t, to: name)
                self.reloadLibrary(selectId: t.id)
                self.root.statusBar.set("已重命名为「\(clean)」", busy: false)
            } catch {
                self.notify("重命名失败", error.localizedDescription, critical: true)
            }
        }
    }

    @objc func repairSelectedTheme() {
        guard let t = contextTheme() else {
            notify("先选一个主题", "在左侧主题库里选中一个主题再修复。")
            return
        }
        do {
            let r = try repairTheme(t)
            self.reloadLibrary(selectId: t.id)
            self.notify("修复完成", r.summary)
            self.root.statusBar.set(r.changed
                ? "已修复「\(t.name)」" : "「\(t.name)」目录正常", busy: false)
        } catch {
            self.notify("修复失败", error.localizedDescription, critical: true)
        }
    }

    @objc func scanBootEntries() {
        guard let t = contextTheme() ?? selectedTheme else {
            notify("先选一个主题", "在左侧主题库里选中一个主题，再把识别到的启动项加入它。")
            return
        }
        if let w = bootWindow, w.window?.isVisible == true {
            w.showWindow(nil)
            w.window?.makeKeyAndOrderFront(nil)
            return
        }
        let w = BootScanWindowController(theme: t) { [weak self] themeId in
            self?.reloadLibrary(selectId: themeId)
        }
        bootWindow = w
        w.onClose = { [weak self] in self?.bootWindow = nil }
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
    }

    @objc func exportSelectedTheme() {
        guard let t = contextTheme() else { return }
        let p = NSSavePanel()
        p.title = "导出主题 ZIP"
        p.nameFieldStringValue = t.name + ".zip"
        Design.FileType.allow(["zip"], on: p)
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            try exportTheme(t, to: url)
            self.root.statusBar.set("已导出 \(url.lastPathComponent)", busy: false)
        } catch {
            notify("导出失败", error.localizedDescription, critical: true)
        }
    }

    // MARK: 上传到主题商店

    /// 把主题库选中的主题打包并打开商店上传面板（预填名称 / 简介 / zip / 预览图）。
    /// 预览图由 App 用真实 Boot Picker 渲染自动生成，用户仍可在面板里更换。
    @objc func uploadSelectedThemeToStore() {
        guard let t = contextTheme() ?? selectedTheme else {
            notify("先选一个主题", "在左侧主题库里选中一个主题，再上传到主题商店。")
            return
        }
        guard StoreClient.baseURL != nil else {
            notify("未配置商店地址", "请先在「🛒 主题商店」窗口填写可用的服务器地址。", critical: true)
            return
        }
        let name = t.name
        runBusy("正在打包「\(name)」…", {
            () -> Result<(zip: URL, desc: String), Error> in
            do {
                Paths.ensure()
                let zip = Paths.scratch.appendingPathComponent(
                    "store_upload_\(UUID().uuidString).zip")
                try exportTheme(t, to: zip)
                var bits = ["\(t.bootEntries.count) 个启动项", "\(t.fileCount) 个文件"]
                if !t.sizeText.isEmpty { bits.append(t.sizeText) }
                if !t.pickerVariant.isEmpty { bits.append("PickerVariant: \(t.pickerVariant)") }
                let desc = "由 OC Theme Studio 主题库上传。\n" + bits.joined(separator: " · ")
                return .success((zip, desc))
            } catch {
                return .failure(error)
            }
        }) { (result: Result<(zip: URL, desc: String), Error>) in
            switch result {
            case .failure(let err):
                self.notify("打包失败", err.localizedDescription, critical: true)
            case .success(let packed):
                let previews = self.renderStorePreviews(t)
                let u = StoreUploadWindowController()
                u.applyPrefill(name: name, description: packed.desc,
                               package: packed.zip, previews: previews)
                u.onSubmitted = { [weak self] in
                    self?.storeUpload = nil
                    self?.notify("上传成功", "「\(name)」已发布到主题商店。")
                    self?.root.statusBar.set("已上传「\(name)」到主题商店", busy: false)
                }
                u.onCancel = { [weak self] in self?.storeUpload = nil }
                self.storeUpload = u
                u.showSheet(on: self.window!)
            }
        }
    }

    /// 用真实 Boot Picker 渲染 1-3 张预览图 PNG（不同选中项），写到 scratch。
    /// 必须在主线程调用（AppKit 视图渲染）。
    private func renderStorePreviews(_ t: Theme) -> [URL] {
        let count = t.bootEntries.count
        var picks = [0]
        if count > 2 { picks.append(count / 2) }
        if count > 1 { picks.append(count - 1) }
        var seen = Set<Int>()
        picks = picks.filter { seen.insert($0).inserted }

        let screenW = 1280, screenH = 800        // 16:10
        let pad: CGFloat = 18
        let frame = NSRect(x: 0, y: 0,
                           width: CGFloat(screenW) + pad * 2,
                           height: CGFloat(screenH) + pad * 2)
        var urls: [URL] = []
        Paths.ensure()
        for (i, sel) in picks.enumerated() {
            let v = BootPickerView(frame: frame)
            v.theme = t
            v.designLayout = t.layout
            v.aspect = CGFloat(screenW) / CGFloat(screenH)
            v.showLabels = true
            v.selectionVisible = true
            v.selectedIndex = sel
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            // 裁掉四周 18pt 的舞台边距，只留纯屏幕画面。
            // bitmapImageRep 是像素尺寸（Retina 下可能是 2x），必须按 scale 换算，
            // 否则会只截到左上角四分之一。
            let pngData: Data?
            let scale = v.bounds.width > 0
                ? CGFloat(rep.pixelsWide) / v.bounds.width : 1
            let crop = CGRect(x: pad * scale, y: pad * scale,
                              width: CGFloat(screenW) * scale,
                              height: CGFloat(screenH) * scale)
            if let cg = rep.cgImage,
               crop.maxX <= CGFloat(cg.width), crop.maxY <= CGFloat(cg.height),
               let cropped = cg.cropping(to: crop) {
                pngData = NSBitmapImageRep(cgImage: cropped)
                    .representation(using: .png, properties: [:])
            } else {
                pngData = rep.representation(using: .png, properties: [:])
            }
            guard let data = pngData else { continue }
            let out = Paths.scratch.appendingPathComponent(
                "store_preview_\(t.id)_\(i).png")
            do {
                try data.write(to: out)
                urls.append(out)
            } catch { continue }
        }
        return urls
    }

    @objc func revealSelectedTheme() {
        guard let t = contextTheme() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([t.dir])
    }

    /// Standalone converter: no theme attached, output is saved to a file.
    /// `initialFile` is used when a picture is dropped on the Dock / Finder icon.
    func openICNSConverter(initialFile: URL? = nil) {
        if let c = icnsWindow, c.window?.isVisible == true {
            if let u = initialFile { c.debugLoad(u) }
            c.showWindow(nil)
            c.window?.makeKeyAndOrderFront(nil)
            return
        }
        let c = ICNSWindowController(initialFile: initialFile)
        icnsWindow = c
        c.onClose = { [weak self] in self?.icnsWindow = nil }
        c.showWindow(nil)
        c.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func convertImage() { openICNSConverter() }

    /// Debug hook used by the build-validation snapshot mode.
    func debugOpenConverter(_ image: URL? = nil) { openICNSConverter(initialFile: image) }

    // MARK: EFI

    @objc func scanEFI() { scanEFINow(silent: true) }

    /// A scan only reads diskutil data: taking ~5 s (measured) while every
    /// button is disabled looked exactly like a frozen app. Run it in the
    /// background with only the status spinner active so the UI stays usable.
    private func scanEFINow(silent: Bool = false) {
        let work = { EFIScanResult.scan() }
        let finish: (EFIScanResult) -> Void = { (scan: EFIScanResult) in
            let pinned = self.selectedPartition?.device
            self.scanResult = scan
            self.root.efi.efiTable.reloadData()
            var row = scan.partitions.firstIndex { $0.current } ?? 0
            if let dev = pinned, let i = scan.partitions.firstIndex(where: { $0.device == dev }) {
                row = i
            }
            if !scan.partitions.isEmpty {
                self.root.efi.efiTable.selectRowIndexes(IndexSet(integer: row),
                                                        byExtendingSelection: false)
                self.selectedPartition = scan.partitions[row]
            } else {
                self.selectedPartition = nil
            }
            self.refreshInspect()
            let note = scan.ambiguous
                ? "检测到 \(scan.systemDiskEfiCount) 个同盘 EFI 分区，请确认含 OC 配置的那一个"
                : "扫描完成：\(scan.partitions.count) 个 EFI 分区 · 系统盘 \(scan.physicalDisk)"
            self.root.statusBar.set(note, busy: false)
        }
        if silent {
            root.statusBar.set("正在后台扫描 EFI…", busy: true)
            DispatchQueue.global(qos: .utility).async {
                let value = work()
                DispatchQueue.main.async { finish(value) }
            }
        } else {
            runBusy("正在扫描 EFI 分区…", work, finish)
        }
    }

    private func refreshInspect() {
        let e = root.efi
        guard let p = selectedPartition else {
            e.ocInfo.stringValue = "未选择 EFI 分区。\n点击「重新扫描」列出本机 EFI 分区。"
            e.chimeState.stringValue = "未选择 EFI 分区"
            updateApplyButton()
            return
        }
        var lines: [String] = [
            "设备：\(p.device)   \(p.sizeText)",
            "卷标：\(p.volumeName.isEmpty ? "—" : p.volumeName)",
            "状态：\(p.mounted ? "已挂载 \(p.mountPoint)" : "未挂载")",
        ]
        if p.mounted {
            if let i = try? EFIInspect.inspect(mount: p.mountPoint) {
                lines += [
                    "EFI/OC：\(i.hasOC ? "存在" : "不存在")   config.plist：\(i.hasConfig ? "存在" : "不存在")",
                    "PickerMode：\(i.pickerMode.isEmpty ? "—" : i.pickerMode)",
                    "PickerVariant：\(i.pickerVariant.isEmpty ? "—" : i.pickerVariant)",
                    "主题目录：\(i.imageVariantPresent ? "存在" : "缺失 ← 会显示文字菜单")",
                    "OpenCanopy：\(i.canopyInConfig ? "已启用" : "未启用") · \(i.canopyDriverFile ? "驱动存在" : "驱动缺失")"
                        + (i.canopyDriverFile ? " · 架构 \(i.canopyArch.display)" : ""),
                    "Resources：Image \(i.resources["Image"] ?? 0) · Font \(i.resources["Font"] ?? 0)" +
                        " · Label \(i.resources["Label"] ?? 0) · Audio \(i.resources["Audio"] ?? 0)",
                    "图形菜单：\(i.graphicalReady ? "配置就绪" : "配置不完整")",
                ]
                if !i.canopyAdvice.isEmpty {
                    lines.append("图形引导：\(i.canopyAdvice)")
                }
                if i.audioPresent {
                    let policy = i.audioSupport
                        ? (i.chimePolicy == "Enabled" ? "每次启动必响"
                           : (i.chimePolicy == "Auto" ? "跟随系统设置" : "禁用"))
                        : "关闭（AudioSupport=false）"
                    let dxe = i.audioDxeDriverFile
                        ? (i.audioDxeInConfig ? "AudioDxe 就绪" : "AudioDxe 未启用")
                        : "AudioDxe 缺失"
                    let asset = i.chimeAsset
                    let fileLine = asset.selectedName.isEmpty
                        ? "音效文件：缺失"
                        : "音效文件：\(asset.shortState)\(asset.ok && !asset.detail.isEmpty ? " · \(asset.detail)" : "")"
                    e.chimeState.stringValue =
                        "开机音效：\(policy) · \(dxe) · 声卡 \(i.audioDevice.isEmpty ? "未配置" : i.audioDevice)\n"
                        + fileLine
                    if !i.audioAdvice.isEmpty {
                        lines.append("音效引导：\(i.audioAdvice)")
                    }
                } else {
                    e.chimeState.stringValue = "开机音效：config.plist 无 UEFI → Audio 配置\n"
                        + "音效文件：\(i.chimeAsset.shortState)"
                }
            } else {
                lines.append("无法读取 OpenCore 配置")
                e.chimeState.stringValue = "开机音效：config.plist 无法解析"
            }
        } else {
            lines.append("挂载后可查看 OpenCore 配置与当前主题。")
            e.chimeState.stringValue = "开机音效：挂载 EFI 分区后可设置"
        }
        e.ocInfo.stringValue = lines.joined(separator: "\n")
        updateApplyButton()
    }

    private func updateApplyButton() {
        let e = root.efi
        let ready = !busy && selectedTheme != nil && selectedPartition?.mounted == true
        e.applyBtn.isEnabled = ready
        for (b, sel) in [(e.mountBtn, #selector(mountEFI)),
                         (e.unmountBtn, #selector(unmountEFI)),
                         (e.finderBtn, #selector(openFinder)),
                         (e.loadCurrentBtn, #selector(loadCurrentTheme))] as [(NSButton, Selector)] {
            _ = sel
            b.isEnabled = !busy && controlShouldEnable(b)
        }
        e.restoreBtn.isEnabled = !busy && selectedBackup != nil
        let chimeReady = !busy && selectedPartition?.mounted == true
        e.chimeOnBtn.isEnabled = chimeReady
        e.chimeAutoBtn.isEnabled = chimeReady
        e.chimeOffBtn.isEnabled = chimeReady
        e.chimeReplaceBtn.isEnabled = chimeReady
        e.chimePreviewBtn.isEnabled = chimeReady
        e.chimeResetBtn.isEnabled = chimeReady
        let l = root.library
        l.deleteBtn.isEnabled = !busy && selectedTheme != nil
        l.editBtn.isEnabled = !busy && selectedTheme != nil
        l.storeBtn.isEnabled = !busy && selectedTheme != nil
        l.newBtn.isEnabled = !busy
        l.importBtn.isEnabled = !busy
    }

    // MARK: Boot chime toggle

    @objc private func installCanopyDriver() {
        guard let p = selectedPartition, p.mounted else {
            notify("未选择 EFI 分区", "请先在 EFI 分区列表里选中并挂载目标分区。", critical: true)
            return
        }
        let panel = NSOpenPanel()
        panel.message = "选择 OpenCanopy.efi（从与你 OpenCore 同版本的 RELEASE 包里解压）"
        Design.FileType.allow(["efi"], on: panel)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window!) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            guard let self = self else { return }
            let arch = efiBinaryArch(url)
            guard arch == .x64 || arch == .ia32 || arch == .arm64 else {
                self.notify("文件无效", "选中的不是合法的 EFI 驱动（架构无法识别）。\n请从 OpenCore 官方 RELEASE 包里解压 X64/EFI/OC/Drivers/OpenCanopy.efi，不要用文本编辑器另存或改扩展名。", critical: true)
                return
            }
            self.confirm("安装 OpenCanopy 驱动",
                         "将把选中的 OpenCanopy.efi（\(arch.display)）写入 \(p.device) 的 EFI/OC/Drivers，并在 config.plist 的 UEFI → Drivers 中启用它。\n\n驱动必须与 OpenCore 同版本、同架构，否则图形菜单不会加载。写入前会自动备份，可在备份列表一键恢复。\n此操作需要管理员密码。",
                         ok: "安装驱动", danger: true) {
                self.runBusy("正在安装 OpenCanopy.efi 驱动…", {
                    var exp = EFIWriteExpectation()
                    exp.files = ["Drivers/OpenCanopy.efi"]
                    exp.driver = "OpenCanopy.efi"
                    return EFIWriteCoordinator.perform(operation: .canopyDriver,
                                                       device: p.device, mount: p.mountPoint,
                                                       expectation: exp) {
                        EFIActions.installCanopyDriver(source: url, device: p.device,
                                                       mount: p.mountPoint)
                    }
                }) { (r: ActionResult) in
                    if r.ok {
                        self.notify("驱动已安装", r.message)
                        self.reloadBackups()
                    } else {
                        self.notify("安装失败", r.message, critical: true)
                    }
                    self.refreshInspect()
                    self.root.statusBar.set(r.ok ? "OpenCanopy 驱动已安装" : r.message, busy: false)
                }
            }
        }
    }

    private func applyChime(mode: String, label: String) {
        guard let p = selectedPartition else { return }
        confirm("设置开机音效", "将把 \(p.device) 的 config.plist 中 UEFI → Audio 改为「\(label)」。\n写入前会自动备份 config.plist，可在备份列表一键恢复。", ok: "写入") {
            self.runBusy("正在设置开机音效…", {
                var exp = EFIWriteExpectation()
                exp.plist["UEFI.Audio.AudioSupport"] = (mode == "off") ? "false" : "true"
                if mode == "on" { exp.plist["UEFI.Audio.PlayChime"] = "Enabled" }
                if mode == "auto" { exp.plist["UEFI.Audio.PlayChime"] = "Auto" }
                return EFIWriteCoordinator.perform(operation: .bootChime,
                                                   device: p.device, mount: p.mountPoint,
                                                   expectation: exp) {
                    EFIActions.setBootChime(mode: mode, device: p.device, mount: p.mountPoint)
                }
            }) { (r: ActionResult) in
                if r.ok {
                    self.notify("开机音效已更新", r.message)
                    self.reloadBackups()
                } else {
                    self.notify("设置失败", r.message, critical: true)
                }
                self.refreshInspect()
                self.root.statusBar.set(r.ok ? "开机音效：\(label)" : r.message, busy: false)
            }
        }
    }

    @objc private func setChimeOn() { applyChime(mode: "on", label: "开启 · 每次启动必响") }
    @objc private func setChimeAuto() { applyChime(mode: "auto", label: "跟随系统设置") }
    @objc private func setChimeOff() { applyChime(mode: "off", label: "关闭") }

    /// Audition a local audio file without touching the EFI partition. The
    /// sound is kept in a property so it is not deallocated mid-playback.
    private func playPreview(_ url: URL, label: String) {
        previewSound?.stop()
        previewSound = nil
        guard let sound = NSSound(contentsOfFile: url.path, byReference: false) else {
            notify("试听失败", "无法播放「\(label)」，文件可能不是系统支持的音频格式。", critical: true)
            return
        }
        sound.volume = 1.0
        previewSound = sound
        if sound.play() {
            root.statusBar.set("正在试听：\(label)", busy: false)
        } else {
            notify("试听失败", "「\(label)」无法开始播放。", critical: true)
        }
    }

    @objc private func previewBootChime() {
        guard let p = selectedPartition, p.mounted else {
            notify("未选择 EFI 分区", "请先在 EFI 分区列表里选中并挂载目标分区。", critical: true)
            return
        }
        let oc = URL(fileURLWithPath: p.mountPoint).appendingPathComponent("EFI/OC", isDirectory: true)
        let audio = oc.appendingPathComponent("Resources/Audio", isDirectory: true)
        let names = ["OCEFIAudio_VoiceOver_Boot.mp3", "OCEFIAudio_VoiceOver_Boot.wav"]
        let found = names.map { audio.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        if let url = found {
            playPreview(url, label: "当前 EFI 音效（\(url.lastPathComponent)）")
        } else if let url = EFIActions.defaultBootChimeURL() {
            playPreview(url, label: "内置默认音效（当前 EFI 未找到音效文件）")
        } else {
            notify("没有可试听的音效", "当前 EFI 的 Resources/Audio 中没有音效文件，且 App 内置默认音效缺失。", critical: true)
        }
    }

    @objc private func replaceBootChime() {
        guard let p = selectedPartition, p.mounted else {
            notify("未选择 EFI 分区", "请先在 EFI 分区列表里选中并挂载目标分区。", critical: true)
            return
        }
        let panel = NSOpenPanel()
        panel.message = "选择开机音效文件（WAV / MP3 / AIFF / M4A 等，会统一转成 44.1kHz 16-bit PCM WAV）"
        Design.FileType.allow(["wav", "mp3", "aiff", "aif", "m4a", "caf", "flac"], on: panel)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window!) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            guard let self = self else { return }
            self.playPreview(url, label: "待安装音效：\(url.lastPathComponent)")
            self.confirmBootChimeFile(url, on: p)
        }
    }

    @objc private func resetBootChime() {
        guard let p = selectedPartition, p.mounted else {
            notify("未选择 EFI 分区", "请先在 EFI 分区列表里选中并挂载目标分区。", critical: true)
            return
        }
        guard let url = EFIActions.defaultBootChimeURL() else {
            notify("找不到默认音效", "App 内置的默认开机音效资源缺失。你可以用「更换音效…」选择自己的 WAV 文件。", critical: true)
            return
        }
        playPreview(url, label: "内置默认音效")
        confirmBootChimeFile(url, on: p, isDefault: true)
    }

    private func confirmBootChimeFile(_ source: URL, on p: EFIPartition, isDefault: Bool = false) {
        let name = isDefault ? "内置默认音效" : "「\(source.lastPathComponent)」"
        confirm(isDefault ? "恢复默认开机音效" : "更换开机音效",
                "将把\(name)写入 \(p.device) 的 EFI/OC/Resources/Audio/OCEFIAudio_VoiceOver_Boot.wav，并开启 AudioSupport / PlayChime。\n原有的 mp3 与旧目录 Sound 里的同名音效会被清掉，避免 OpenCore 仍播放旧声音。\n写入前会自动备份 Resources 与 config.plist，可在备份列表一键恢复。此操作需要管理员密码。",
                ok: isDefault ? "恢复默认" : "更换音效", danger: true) {
            self.runBusy("正在写入开机音效…", {
                var exp = EFIWriteExpectation()
                exp.files = ["Resources/Audio/OCEFIAudio_VoiceOver_Boot.wav"]
                exp.plist["UEFI.Audio.AudioSupport"] = "true"
                exp.plist["UEFI.Audio.PlayChime"] = "Enabled"
                return EFIWriteCoordinator.perform(operation: .bootChime,
                                                   device: p.device, mount: p.mountPoint,
                                                   expectation: exp) {
                    EFIActions.installBootChime(from: source, device: p.device,
                                                mount: p.mountPoint)
                }
            }) { (r: ActionResult) in
                if r.ok {
                    self.notify(isDefault ? "默认音效已恢复" : "开机音效已更换", r.message)
                    self.reloadBackups()
                } else {
                    self.notify("写入失败", r.message, critical: true)
                }
                self.refreshInspect()
                self.root.statusBar.set(r.ok ? "开机音效已写入" : r.message, busy: false)
            }
        }
    }

    @objc private func mountEFI() {
        guard let p = selectedPartition else { return }
        runBusy("正在挂载 \(p.device)…", {
            EFIActions.mount(device: p.device)
        }) { (r: ActionResult) in
            if !r.ok { self.notify("挂载失败", r.message, critical: true) }
            if let s = r.scan { self.scanResult = s; self.root.efi.efiTable.reloadData() }
            self.selectDevice(p.device)
            self.root.statusBar.set(r.ok ? "已挂载 \(p.device)" : r.message, busy: false)
        }
    }

    @objc private func unmountEFI() {
        guard let p = selectedPartition else { return }
        runBusy("正在卸载 \(p.device)…", {
            EFIActions.unmount(device: p.device)
        }) { (r: ActionResult) in
            if !r.ok { self.notify("卸载失败", r.message, critical: true) }
            if let s = r.scan { self.scanResult = s; self.root.efi.efiTable.reloadData() }
            self.selectDevice(p.device)
            self.root.statusBar.set(r.ok ? "已卸载 \(p.device)" : r.message, busy: false)
        }
    }

    private func selectDevice(_ dev: String) {
        if let i = scanResult.partitions.firstIndex(where: { $0.device == dev }) {
            root.efi.efiTable.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
            selectedPartition = scanResult.partitions[i]
        }
        refreshInspect()
    }

    @objc private func openFinder() {
        guard let p = selectedPartition, p.mounted else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: p.mountPoint))
    }

    @objc private func loadCurrentTheme() {
        guard let p = selectedPartition, p.mounted else { return }
        let mount = p.mountPoint, dev = p.device
        let text = "从 EFI 读取一份只读副本到主题库，方便查看/取用当前 OC 上正在用的图标和背景；不会修改 EFI。\n\n"
            + "会按 config.plist 里的 PickerVariant 只读取开机菜单真正在用的那套图标，不会把 EFI 上并存的其他变体混进来。\n\n"
            + "EFI 内容没变时复用已有副本（你的编辑保留）；EFI 内容变了会新建快照，不会拿旧副本冒充当前主题。\n\n"
            + "注意：这里改的元素只保存在本机主题库，要让它们在开机菜单生效，需要点「应用主题到 EFI」。"
        confirm("载入当前 OC 主题", text, ok: "读取") {
            self.runBusy("正在读取 EFI 上的当前主题…", {
                Result { try ThemeLibrary.shared.importCurrentTheme(mount: mount,
                                                                    device: dev, name: nil,
                                                                    reuseExisting: true) }
            }) { (result: Result<Theme, Error>) in
                switch result {
                case .success(let t):
                    self.reloadLibrary(selectId: t.id)
                    let fe = t.raw["fromEfi"] as? [String: Any] ?? [:]
                    let variant = fe["variant"] as? String ?? ""
                    let origin = fe["variantOrigin"] as? String ?? ""
                    var bits = ["「\(t.name)」已在主题库中（只读复制，未修改 EFI）"]
                    if !variant.isEmpty { bits.append("PickerVariant: \(variant)") }
                    if origin == "all-variants" {
                        bits.append("⚠️ config.plist 没有可用的 PickerVariant，已导入全部变体，请核对")
                    } else if origin == "image-root" || origin == "single-variant" {
                        bits.append("config.plist 未指定变体，已按 \(origin) 回退")
                    }
                    self.notify("已载入当前 OC 主题", bits.joined(separator: "\n"))
                case .failure(let err):
                    self.notify("读取失败", err.localizedDescription, critical: true)
                }
            }
        }
    }

    // MARK: Apply / restore

    @objc private func confirmApply() {
        guard let t = selectedTheme, let p = selectedPartition, p.mounted else { return }
        guard !t.installList("image").isEmpty else {
            notify("主题还没有图片资源",
                   "「\(t.name)」是空白主题，写入后会清空目标变体目录却没有任何图标。\n请先用「✎ 编辑」添加背景图与启动项图标，再应用主题。",
                   critical: true)
            return
        }
        let variant = root.efi.variantField.stringValue.trimmingCharacters(in: .whitespaces)
        var notes: [String] = []
        if let i = try? EFIInspect.inspect(mount: p.mountPoint) {
            if !i.canopyAdvice.isEmpty {
                notes.append("⚠️ \(i.canopyAdvice)")
            }
            if !i.imageVariantPresent {
                notes.append("⚠️ 当前 PickerVariant 指向的目录不存在——这正是文字菜单的原因，本次写入会重建它。")
            }
        }
        let diag = notes.isEmpty ? "" : "\n\n体检提示：\n" + notes.joined(separator: "\n")
        let text = """
        即将把「\(t.name)」写入 \(p.device)（\(p.mountPoint)）的 EFI/OC/Resources。

        写入前会先自动「修复目录」（摊平嵌套结构、重建 manifest 索引、清理失效元素），
        再用修复后的资源写入，确保 EFI 拿到的是最新、最完整的一份。
        图标会放进 PickerVariant 对应的变体目录，并同步写入 config.plist（反斜杠 UEFI 路径）。
        写入前会自动备份现有 Resources 与 config.plist；如出现问题可在「备份 / 恢复」中精确还原。
        此操作需要 macOS 管理员密码，并会修改引导分区。
        """ + diag
        confirm("确认写入 EFI", text, ok: "修复并写入", danger: true) {
            self.runApplyBusy("正在修复目录并写入 EFI（可能需要管理员授权）…", { progress in
                var repair = RepairReport()
                let enablePicker = self.root.efi.pickerChk.state == .on
                let replace = self.root.efi.replaceChk.state == .on
                var exp = EFIWriteExpectation()
                if enablePicker { exp.plist["Misc.Boot.PickerMode"] = "External" }
                if !variant.isEmpty {
                    exp.plist["Misc.Boot.PickerVariant"] =
                        variant.replacingOccurrences(of: "/", with: "\\")
                }
                exp.files = ["Resources"]
                let result = EFIWriteCoordinator.perform(operation: .applyTheme,
                                                         device: p.device, mount: p.mountPoint,
                                                         expectation: exp) {
                    // Repair first so the apply uses the freshly rebuilt manifest
                    // and flattened asset tree. Any failure aborts before touching EFI.
                    do {
                        progress(0.05, "正在修复主题目录…")
                        repair = try repairTheme(t)
                        ThemeLibrary.shared.reload()
                        guard let fixed = ThemeLibrary.shared.themes.first(where: { $0.id == t.id }) else {
                            return .fail("修复后无法重新加载主题，未写入 EFI")
                        }
                        progress(0.15, "主题目录已检查，正在准备写入…")
                        return EFIActions.apply(theme: fixed, device: p.device,
                                                mount: p.mountPoint, replace: replace,
                                                enablePicker: enablePicker, variant: variant,
                                                progress: progress)
                    } catch {
                        return .fail("写入 EFI 前修复目录出错，未写入 EFI：\(error.localizedDescription)")
                    }
                }
                return Result<(ActionResult, RepairReport), Error>.success((result, repair))
            }) { (out: Result<(ActionResult, RepairReport), Error>) in
                switch out {
                case .failure(let err):
                    self.notify("修复失败", "写入 EFI 前修复目录出错，未写入 EFI：\n" + err.localizedDescription,
                                critical: true)
                    return
                case .success(let pair):
                    let (r, report) = pair
                    self.reloadLibrary(selectId: t.id)
                    self.reloadBackups()
                    self.refreshInspect()
                    let repairLine = report.changed ? "目录修复：\(report.summary)\n\n" : ""
                    if r.ok {
                        self.notify("修复并应用成功", repairLine + r.message + "\n备份编号：" + r.backupId)
                    } else {
                        self.notify("应用失败", repairLine + r.message +
                            (r.backupId.isEmpty ? "" : "\n已保留备份：" + r.backupId), critical: true)
                    }
                }
            }
        }
    }

    private func reloadBackups() {
        backups = EFIActions.listBackups()
        let e = root.efi
        e.backupTable.reloadData()
        e.backupSection.stringValue = "备份 / 恢复 · \(backups.count)"
        let empty = backups.isEmpty
        e.backupHint.isHidden = !empty
        // The right column is a scrollable form. Without backups, hide the empty
        // list and its restore button so the whole column fits on screen; when
        // backups exist, reveal them and scroll the form to the backup area.
        e.backupScroll.isHidden = empty
        e.restoreBtn.isHidden = empty
        // The grouped card collapses when there is nothing to restore, so the
        // right column does not carry a large empty surface on first launch.
        e.backupGroup.setFrameSize(NSSize(width: e.backupGroup.frame.width,
                                          height: empty ? 92 : 268))
        e.form.doc.needsLayout = true
        if selectedBackup == nil, let first = backups.first {
            selectedBackup = first
            root.efi.backupTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateApplyButton()
        DispatchQueue.main.async {
            let form = e.form
            let y: CGFloat = empty ? 0 : max(0, form.doc.frame.height - form.contentSize.height)
            form.contentView.scroll(to: NSPoint(x: 0, y: y))
            form.reflectScrolledClipView(form.contentView)
        }
    }

    @objc private func confirmRestore() {
        guard let b = selectedBackup, let p = selectedPartition, p.mounted else { return }
        confirm("恢复备份", "将用「\(b.theme)」（\(b.time)）精确还原 \(p.device) 的 Resources 与 config.plist。\n\n恢复前会自动为当前状态再生成一份快照。",
                ok: "恢复", danger: true) {
            let bid = b.id, dev = p.device, mount = p.mountPoint
            self.runBusy("正在恢复备份…", {
                EFIWriteCoordinator.perform(operation: .restore,
                                            device: dev, mount: mount) {
                    EFIActions.restore(backupId: bid, device: dev, mount: mount)
                }
            }) { (r: ActionResult) in
                self.reloadBackups()
                self.refreshInspect()
                if r.ok { self.notify("恢复成功", r.message) }
                else { self.notify("恢复失败", r.message, critical: true) }
            }
        }
    }

    // MARK: Help

    @objc func showHelp() {
        let a = NSAlert()
        a.messageText = "OC Theme Studio · 原生 Swift 版 \(AppUpdater.currentVersion)"
        a.informativeText = """
        1. 导入主题：左侧「＋ 导入主题包」选择 ZIP 或文件夹；也可以直接把 ZIP / 文件夹拖进窗口（或拖到 Dock 的应用图标上）安装。支持 EFI/OC/Resources、多变体 PickerVariant、Windows 反斜杠打包的 ZIP，一次可拖多个。

        2. 主题管理：左栏第二行是「重命名 / 修复目录 / 识别启动项」，第三行是「转 ICNS / 更多」；右键任意主题也会弹出同样的菜单。「－ 删除」只删本机副本。批量删除：在主题列表里按 ⇧ 连选或 ⌘ 点选（⌘A 全选），第一行按钮会变成「－ 删除 N」，点一下按选区批量移除，主题会移到废纸篓可恢复。

        3. 新建主题：点「＋ 新建」，输入名称后可选「标准启动项 / 极简四图标 / 多发行版」等预设，直接生成真实图标与背景，无需再手动拖图标；选「空白主题」则从零开始。

        4. 修复主题目录：把误拖进来的嵌套 Resources 目录摊平到主题根目录，重建 manifest 索引，移除指向缺失文件的元素，并修正被压扁 / 越界的旧默认排版。

        5. 识别系统启动项：扫描当前系统卷、已挂载分区和 EFI 分区里已有的启动加载器（macOS / Windows / 各 Linux 发行版），勾选后一键加入当前主题，自动补齐图标与标签。

        6. 主题编辑器：可改名、设置 PickerVariant、添加 / 替换 / 删除资源、查看图片尺寸、改启动项预览名、导出 ZIP、另存副本。所有改动会重建安装清单，应用主题时真实写入 EFI。

        7. 图片转 ICNS：左栏「⇄ 转 ICNS」或文件菜单打开；把 JPG / PNG 拖进去（也可直接拖到 Dock 图标），选图标 / 背景 / 原尺寸规格，实时预览后可保存 .icns，或在编辑器里直接加入主题 / 替换选中资源。生成的是 ic07(1x)+ic13(2x) 的真实 OpenCore 格式，不是 macOS 应用图标。

        8. 可视化设计：选中主题后点预览区右上「✎ 可视化设计」（或文件菜单 ⌘D）。画布上可随意拖动元素并自动吸附网格 / 居中 / 相邻元素；拖八个白点缩放；双击文字就地编辑、双击图标换图；右键可替换资源、改字体与颜色、加粗、对齐、层级、隐藏、删除；右侧检查器可改字号 / 字体 / 颜色 / 对齐 / 不透明度，并可「替换主题字体文件」（.ttf / .otf / .ttc 直接嵌入主题）。设计坐标保存在 manifest 的 layout 字段，主窗口预览实时同步。

        9. 预览：中间是 OpenCanopy Boot Picker 渲染，点击图标可切换选中项。底部「▶ 真实 QEMU 引导」会把当前主题叠加到临时 EFI 副本，用内置 QEMU + OVMF 真实启动 OpenCore；不会写入真机 EFI。QEMU 窗口用方向键选择、Enter 启动、Esc 返回，状态窗可打开日志与临时 EFI 目录。

        10. 挂载与应用：右侧选分区 →「挂载」→「应用主题到 EFI」。自动备份 Resources 与 config.plist；「恢复选中备份」先清空再整体还原。

        注意：OpenCanopy 菜单上的真实文字来自 Label 目录的 .lbl / .l2x 位图，编辑器里的显示名用于本软件预览。EFI 写入采用独立状态机：按卷锁定、记录阶段、写后读回验证；异常中断后下次启动会提示检查。

        数据位置：~/Library/Application Support/OCThemeStudio
        本应用不依赖 Python、浏览器或本地 HTTP 服务。
        """
        a.alertStyle = .informational
        a.addButton(withTitle: "知道了")
        if let w = window { a.beginSheetModal(for: w, completionHandler: nil) }
        else { a.runModal() }
    }
}
