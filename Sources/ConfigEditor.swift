import AppKit

// MARK: - Native, embedded config.plist editor
//
// A trimmed-down, in-window equivalent of what OCAT does for config.plist:
// read the mounted EFI, show every leaf setting with its key path, edit values,
// then write back through the same staged writer with an automatic backup.

/// Top-down coordinate system, matching the rest of the embedded panels.
private final class FlippedCard: NSView {
    override var isFlipped: Bool { true }
}

private enum ConfigValueKind {
    case boolean, number, string, array, dictionary, other
}

private final class ConfigRow {
    let path: String
    let components: [String]
    var value: Any
    var edited = false

    init(path: String, components: [String], value: Any) {
        self.path = path
        self.components = components
        self.value = value
    }

    var kind: ConfigValueKind {
        if CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() { return .boolean }
        if value is NSNumber { return .number }
        if value is String { return .string }
        if value is NSArray { return .array }
        if value is NSDictionary { return .dictionary }
        return .other
    }

    var displayValue: String {
        switch kind {
        case .boolean:
            return (value as? Bool == true) ? "true" : "false"
        case .array:
            let items = (value as? NSArray)?.compactMap { $0 as? String } ?? []
            return items.isEmpty ? "[]" : items.joined(separator: ", ")
        case .dictionary:
            return LT("{0} 项", "\((value as? NSDictionary)?.count ?? 0)")
        case .other:
            return String(describing: value)
        default:
            return String(describing: value)
        }
    }

    var editable: Bool {
        switch kind {
        case .boolean, .number, .string, .array: return true
        default: return false
        }
    }
}

final class ConfigEditorView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    var partitionProvider: (() -> EFIPartition?)?
    var onStatus: ((String) -> Void)?

    private var plist: [String: Any] = [:]
    private var rows: [ConfigRow] = []
    private var selectedPath: String?

    private var visibleRows: [ConfigRow] {
        let q = searchF.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return rows }
        return rows.filter { $0.path.localizedCaseInsensitiveContains(q) }
    }

    private let titleF = NSTextField(labelWithString: L("config.plist 编辑器"))
    private let subtitleF = NSTextField(labelWithString:
        L("选择 EFI 分区后读取配置；修改会自动备份并写回，可在「备份 / 恢复」中还原。"))
    private let searchF = NSTextField()
    private let tableScroll = NSScrollView()
    private let table = NSTableView()
    private let editorCard = FlippedCard()
    private let editorTitle = NSTextField(labelWithString: "")
    private let editorHint = NSTextField(labelWithString: "")
    private let boolPopup = NSPopUpButton()
    private let valueF = NSTextField()
    private let applyBtn = UI.button(L("应用修改"), height: 26)
    private let reloadBtn = UI.button(L("重新读取"), height: 26)
    private let saveBtn = UI.primaryButton(L("保存到 EFI"), height: 30)
    private let statusF = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        titleF.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        subtitleF.font = NSFont.systemFont(ofSize: 11)
        subtitleF.textColor = .secondaryLabelColor
        subtitleF.lineBreakMode = .byWordWrapping
        subtitleF.maximumNumberOfLines = 2
        searchF.font = NSFont.systemFont(ofSize: 12)
        searchF.placeholderString = L("搜索设置项")
        searchF.bezelStyle = .roundedBezel
        searchF.delegate = self
        statusF.font = NSFont.systemFont(ofSize: 11)
        statusF.textColor = .secondaryLabelColor
        statusF.lineBreakMode = .byTruncatingTail
        editorTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        editorTitle.lineBreakMode = .byTruncatingTail
        editorHint.font = NSFont.systemFont(ofSize: 10.5)
        editorHint.textColor = .secondaryLabelColor
        editorHint.lineBreakMode = .byWordWrapping
        editorHint.maximumNumberOfLines = 3
        valueF.font = NSFont.systemFont(ofSize: 12)
        valueF.bezelStyle = .roundedBezel
        boolPopup.font = NSFont.systemFont(ofSize: 12)

        for v in [titleF, subtitleF, searchF, tableScroll, editorCard,
                  reloadBtn, saveBtn, statusF] as [NSView] { addSubview(v) }
        for v in [editorTitle, editorHint, valueF, boolPopup, applyBtn] as [NSView] {
            editorCard.addSubview(v)
        }
        editorCard.wantsLayer = true
        editorCard.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        editorCard.layer?.cornerRadius = 8
        boolPopup.addItems(withTitles: ["true", "false"])
        boolPopup.isHidden = true

        let c1 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        c1.title = L("设置项"); c1.width = 330; c1.minWidth = 160
        let c2 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("value"))
        c2.title = L("值"); c2.width = 420; c2.minWidth = 140
        table.addTableColumn(c1)
        table.addTableColumn(c2)
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 21
        table.allowsMultipleSelection = false
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = false
        tableScroll.drawsBackground = true

        reloadBtn.target = self
        reloadBtn.action = #selector(reloadConfig)
        saveBtn.target = self
        saveBtn.action = #selector(saveConfig)
        applyBtn.target = self
        applyBtn.action = #selector(applyEdit)

        setStatus(L("尚未读取配置"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let pad: CGFloat = 20
        titleF.frame = NSRect(x: pad, y: 14, width: w - 2 * pad, height: 22)
        subtitleF.frame = NSRect(x: pad, y: 38, width: w - 2 * pad, height: 30)
        searchF.frame = NSRect(x: pad, y: 74, width: min(320, w - 2 * pad), height: 24)

        let contentY: CGFloat = 108
        let bottomH: CGFloat = 74
        let contentH = max(120, h - contentY - bottomH)
        let leftW = max(280, (w - 2 * pad - 16) * 0.56)
        tableScroll.frame = NSRect(x: pad, y: contentY, width: leftW, height: contentH)
        let rightX = pad + leftW + 16
        editorCard.frame = NSRect(x: rightX, y: contentY,
                                  width: max(220, w - pad - rightX), height: contentH)

        editorTitle.frame = NSRect(x: 14, y: 14, width: editorCard.bounds.width - 28, height: 18)
        editorHint.frame = NSRect(x: 14, y: 36, width: editorCard.bounds.width - 28, height: 42)
        let fy: CGFloat = 92
        valueF.frame = NSRect(x: 14, y: fy, width: editorCard.bounds.width - 28, height: 24)
        boolPopup.frame = NSRect(x: 14, y: fy, width: 140, height: 24)
        applyBtn.frame = NSRect(x: 14, y: fy + 36, width: 120, height: 26)

        let by = h - 42
        reloadBtn.frame = NSRect(x: pad, y: by, width: 100, height: 26)
        saveBtn.frame = NSRect(x: pad + 112, y: by, width: 130, height: 30)
        statusF.frame = NSRect(x: pad + 254, y: by + 4,
                               width: max(120, w - pad - 254 - pad), height: 20)
    }

    private func setStatus(_ text: String) {
        statusF.stringValue = text
        onStatus?(text)
    }

    // MARK: - Load / flatten

    @objc private func reloadConfig() { load() }

    func load() {
        // OCTHEME_CONFIG_TEST lets regression runs load an arbitrary plist
        // without needing a mounted EFI partition. It is ignored in normal use.
        let testPath = ProcessInfo.processInfo.environment["OCTHEME_CONFIG_TEST"] ?? ""
        let cfg: URL
        if testPath.isEmpty {
            guard let p = partitionProvider?(), p.mounted else {
                setStatus(L("请先选择并挂载一个 EFI 分区"))
                plist = [:]; rows = []; table.reloadData(); refreshEditor()
                return
            }
            cfg = URL(fileURLWithPath: p.mountPoint)
                .appendingPathComponent("EFI/OC/config.plist")
        } else {
            cfg = URL(fileURLWithPath: testPath)
        }
        guard FileManager.default.fileExists(atPath: cfg.path),
              let data = try? Data(contentsOf: cfg),
              let obj = try? PropertyListSerialization.propertyList(
                  from: data, options: [.mutableContainers], format: nil),
              let root = obj as? [String: Any] else {
            setStatus(L("EFI/OC/config.plist 不存在或无法解析"))
            plist = [:]; rows = []; table.reloadData(); refreshEditor()
            return
        }
        plist = root
        rows = []
        flatten(root as NSDictionary, prefix: "")
        rows.sort { $0.path.localizedCompare($1.path) == .orderedAscending }
        selectedPath = rows.first?.path
        table.reloadData()
        if !rows.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        refreshEditor()
        setStatus(LT("已读取 {0} 个设置项", "\(rows.count)"))
    }

    private func flatten(_ dict: NSDictionary, prefix: String) {
        for (key, value) in dict {
            guard let k = key as? String else { continue }
            let path = prefix.isEmpty ? k : prefix + "." + k
            let comps = path.components(separatedBy: ".")
            rows.append(ConfigRow(path: path, components: comps, value: value))
            if let sub = value as? NSDictionary {
                flatten(sub, prefix: path)
            }
        }
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { visibleRows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard row < visibleRows.count else { return nil }
        let r = visibleRows[row]
        let isPath = tableColumn?.identifier.rawValue == "path"
        let text = isPath ? r.path : r.displayValue
        let f = NSTextField(labelWithString: r.edited && !isPath ? "● " + text : text)
        f.font = NSFont.systemFont(ofSize: 11.5)
        f.lineBreakMode = .byTruncatingTail
        if r.edited { f.textColor = .controlAccentColor }
        return f
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard row >= 0, row < visibleRows.count else { return }
        selectedPath = visibleRows[row].path
        refreshEditor()
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTextField == searchF {
            table.reloadData()
        }
    }

    // MARK: - Editor

    private var selectedRow: ConfigRow? {
        guard let path = selectedPath else { return nil }
        return rows.first { $0.path == path }
    }

    private func refreshEditor() {
        guard let r = selectedRow else {
            editorTitle.stringValue = L("尚未选择配置项")
            editorHint.stringValue = ""
            valueF.isHidden = true; boolPopup.isHidden = true; applyBtn.isHidden = true
            return
        }
        editorTitle.stringValue = r.path
        applyBtn.isHidden = !r.editable
        valueF.isHidden = !r.editable || r.kind == .boolean
        boolPopup.isHidden = r.kind != .boolean
        switch r.kind {
        case .boolean:
            boolPopup.selectItem(at: (r.value as? Bool == true) ? 0 : 1)
            editorHint.stringValue = L("布尔值：true / false")
        case .number:
            valueF.stringValue = String(describing: r.value)
            editorHint.stringValue = L("数字。OpenCore 的数字键多数是整数。")
        case .string:
            valueF.stringValue = String(describing: r.value)
            editorHint.stringValue = L("文本值。修改后需点「应用到这一项」再保存。")
        case .array:
            valueF.stringValue = r.displayValue
            editorHint.stringValue = L("字符串数组，用逗号分隔；例如 OpenCanopy.efi, AudioDxe.efi")
        case .dictionary:
            editorHint.stringValue = L("字典请在下方子项里编辑，例如 Misc.Boot.PickerMode。")
        default:
            editorHint.stringValue = L("此类型暂不支持编辑。")
        }
    }

    @objc private func applyEdit() {
        guard let r = selectedRow else { return }
        guard r.editable else { setStatus(L("此类型暂不支持编辑。")); return }
        switch r.kind {
        case .boolean:
            r.value = boolPopup.indexOfSelectedItem == 0
        case .number:
            let s = valueF.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let n = Int(s) else { setStatus(L("请输入整数")); return }
            r.value = NSNumber(value: n)
        case .string:
            r.value = valueF.stringValue
        case .array:
            let items = valueF.stringValue.split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            r.value = items as NSArray
        default:
            return
        }
        writeValue(r.value, at: r)
        r.edited = true
        table.reloadData()
        if let idx = rows.firstIndex(where: { $0.path == r.path }) {
            // keep the edited row visible in the current filtered list
            if let v = visibleRows.firstIndex(where: { $0.path == r.path }) {
                table.selectRowIndexes(IndexSet(integer: v), byExtendingSelection: false)
            }
            _ = idx
        }
        setStatus(L("修改已应用，尚未保存到 EFI"))
    }

    private func writeValue(_ value: Any, at row: ConfigRow) {
        guard var node = plist as? NSMutableDictionary else { return }
        let comps = row.components
        guard let last = comps.last else { return }
        for key in comps.dropLast() {
            guard let next = node[key] as? NSMutableDictionary else { return }
            node = next
        }
        node[last] = value
    }

    // MARK: - Save

    @objc private func saveConfig() {
        guard let p = partitionProvider?(), p.mounted else {
            alert(L("请先选择并挂载一个 EFI 分区"))
            return
        }
        let edited = rows.filter { $0.edited }.count
        guard edited > 0 else { alert(L("还没有修改任何设置项")); return }
        setStatus(L("正在写入 EFI…"))
        let result = EFIActions.saveConfig(plist, device: p.device, mount: p.mountPoint)
        DispatchQueue.main.async {
            let a = NSAlert()
            a.messageText = result.ok ? L("保存成功") : L("保存失败")
            a.informativeText = result.message
            a.addButton(withTitle: L("知道了"))
            a.runModal()
            if result.ok { self.load() }
            else { self.setStatus(L("保存失败，未写入 EFI")) }
        }
    }

    private func alert(_ text: String) {
        let a = NSAlert()
        a.messageText = text
        a.addButton(withTitle: L("知道了"))
        a.runModal()
    }
}

// MARK: - Controller (also works as a standalone window)

final class ConfigEditorController: NSWindowController, EmbeddablePanel {
    var onDismissRequest: (() -> Void)?
    var embeddedMode = false
    let editorView = ConfigEditorView()

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 660),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = L("config.plist 编辑器")
        w.minSize = NSSize(width: 760, height: 520)
        self.init(window: w)
        w.contentView = editorView
    }

    func detachContentView() -> NSView? {
        editorView.removeFromSuperview()
        return editorView
    }
}
