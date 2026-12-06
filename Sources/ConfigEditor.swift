import AppKit
import UniformTypeIdentifiers

// MARK: - Native, embedded config.plist editor
//
// A trimmed-down, in-window equivalent of what OCAT does for config.plist:
// read the mounted EFI, show every leaf setting with its key path, edit values,
// then write back through the same staged writer with an automatic backup.

/// Top-down coordinate system, matching the rest of the embedded panels.
private final class FlippedCard: NSView {
    override var isFlipped: Bool { true }
}

private struct QuirkPreset {
    let title: String
    let section: String
    let keys: [String]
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
    private let validateBtn = UI.button(L("校验配置"), height: 26)
    private let generateBtn = UI.button(L("生成 EFI 文件夹"), height: 26)
    private let presetBtn = UI.button(L("预设"), height: 26)
    private let toolsBtn = UI.button(L("工具"), height: 26)
    private let saveBtn = UI.primaryButton(L("保存到 EFI"), height: 30)
    private let statusF = NSTextField(labelWithString: "")
    private var syncController: OCSyncController?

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
                  reloadBtn, validateBtn, generateBtn, presetBtn, toolsBtn,
                  saveBtn, statusF] as [NSView] { addSubview(v) }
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
        validateBtn.target = self
        validateBtn.action = #selector(validateConfig)
        generateBtn.target = self
        generateBtn.action = #selector(generateEFI)
        presetBtn.target = self
        presetBtn.action = #selector(showPresets(_:))
        toolsBtn.target = self
        toolsBtn.action = #selector(showTools(_:))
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
        let searchW = min(260, max(140, (w - 2 * pad) * 0.2))
        searchF.frame = NSRect(x: pad, y: 74, width: searchW, height: 24)
        var bx = pad + searchW + 12
        for b in [validateBtn, generateBtn, presetBtn, toolsBtn] as [NSButton] {
            let bw: CGFloat = b === generateBtn ? 116 : (b === validateBtn ? 88 : 62)
            b.frame = NSRect(x: bx, y: 74, width: bw, height: 24)
            bx += bw + 8
        }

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

    // MARK: - OCAT toolchain helpers

    /// OCAT ships its database (validator-adjacent assets, templates, presets)
    /// inside Resources because the whole .app is bundled into this app.
    private var ocatDatabase: URL? {
        Bundle.main.resourceURL?
            .appendingPathComponent("OCAuxiliaryTools.app/Contents/MacOS/Database",
                                    isDirectory: true)
    }

    private func runTool(_ url: URL, args: [String], stdin: String? = nil) -> String {
        let task = Process()
        task.executableURL = url
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        if let input = stdin {
            let inp = Pipe()
            task.standardInput = inp
            inp.fileHandleForWriting.write(Data(input.utf8))
            try? inp.fileHandleForWriting.close()
        }
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return error.localizedDescription
        }
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(),
                      encoding: .utf8) ?? ""
    }

    private func showResult(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = String(text.prefix(6000))
        a.addButton(withTitle: L("知道了"))
        a.runModal()
    }

    // MARK: - OC Validate

    @objc private func validateConfig() {
        guard !plist.isEmpty else { alert(L("尚未读取配置")); return }
        guard let exe = Bundle.main.resourceURL?
                .appendingPathComponent("OCTools/ocvalidate"),
              FileManager.default.isExecutableFile(atPath: exe.path) else {
            alert(L("未找到 ocvalidate")); return
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("octheme-validate-\(UUID().uuidString).plist")
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                          format: .xml, options: 0)
            try data.write(to: tmp)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let out = runTool(exe, args: [tmp.path])
            let lines = out.split(separator: "\n").map(String.init)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let issues = lines.filter { $0.hasPrefix("OCS:") || $0.hasPrefix("OCV:") }
            if issues.isEmpty {
                showResult(L("校验通过"), lines.last ?? L("ocvalidate 未报告问题"))
            } else {
                showResult(LF("发现 %d 个问题", issues.count),
                           issues.joined(separator: "\n"))
            }
        } catch {
            alert(error.localizedDescription)
        }
    }

    // MARK: - Generate EFI folder

    @objc private func generateEFI() {
        guard !plist.isEmpty else { alert(L("尚未读取配置")); return }
        guard let db = ocatDatabase,
              FileManager.default.fileExists(atPath: db.appendingPathComponent("EFI").path) else {
            alert(L("未找到 EFI 模板")); return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("选择保存位置")
        panel.message = L("会在所选位置创建 EFI 文件夹并写入当前 config.plist")
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop")
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        var dest = parent.appendingPathComponent("EFI", isDirectory: true)
        if FileManager.default.fileExists(atPath: dest.path) {
            dest = parent.appendingPathComponent(
                "EFI-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        }
        do {
            try FileManager.default.copyItem(at: db.appendingPathComponent("EFI"), to: dest)
            let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                          format: .xml, options: 0)
            try data.write(to: dest.appendingPathComponent("OC/config.plist"))
            showResult(L("已生成 EFI 文件夹"), dest.path)
        } catch {
            alert(error.localizedDescription)
        }
    }

    // MARK: - Presets

    private func loadQuirkPresets() -> [QuirkPreset] {
        guard let db = ocatDatabase else { return [] }
        var out: [QuirkPreset] = []
        let files: [(String, String, String)] = [
            ("Kernel-Quirks.txt", L("内核 Quirks 推荐"), "Kernel"),
            ("Booter-Quirks.txt", L("引导 Quirks 推荐"), "Booter"),
            ("ACPI-Quirks.txt", L("ACPI Quirks 推荐"), "ACPI"),
            ("UEFI-Quirks.txt", L("UEFI Quirks 推荐"), "UEFI"),
        ]
        for (file, label, section) in files {
            let url = db.appendingPathComponent("preset/\(file)")
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            var cpu = ""
            for raw in text.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("CPU:") {
                    cpu = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if line.hasPrefix(section + ":") {
                    let keys = line.dropFirst(section.count + 1)
                        .split(whereSeparator: { $0 == " " || $0 == "\t" })
                        .map(String.init).filter { !$0.isEmpty }
                    guard !keys.isEmpty else { continue }
                    out.append(QuirkPreset(title: "\(cpu.isEmpty ? label : cpu) · \(label)",
                                           section: section, keys: keys))
                }
            }
        }
        return out
    }

    @objc private func showPresets(_ sender: NSButton) {
        let menu = NSMenu()
        let baseItem = NSMenuItem(title: L("载入基础配置…"),
                                  action: #selector(loadBaseConfig), keyEquivalent: "")
        baseItem.target = self
        menu.addItem(baseItem)
        menu.addItem(NSMenuItem.separator())
        for p in loadQuirkPresets().prefix(40) {
            let item = NSMenuItem(title: p.title,
                                  action: #selector(applyQuirkPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = p
            menu.addItem(item)
        }
        guard let w = window else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4),
                   in: sender)
        _ = w
    }

    @objc private func loadBaseConfig() {
        guard let dir = ocatDatabase?.appendingPathComponent("BaseConfigs", isDirectory: true) else {
            alert(L("未找到基础配置库")); return
        }
        let panel = NSOpenPanel()
        if let t = UTType(filenameExtension: "plist") { panel.allowedContentTypes = [t] }
        panel.allowsMultipleSelection = false
        panel.directoryURL = dir
        panel.message = L("选择一个基础配置，载入后仍需点「保存到 EFI」才会写入")
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url),
              let obj = try? PropertyListSerialization.propertyList(
                  from: data, options: [.mutableContainers], format: nil),
              let root = obj as? [String: Any] else { return }
        plist = root
        rows = []
        flatten(root as NSDictionary, prefix: "")
        rows.sort { $0.path.localizedCompare($1.path) == .orderedAscending }
        table.reloadData()
        refreshEditor()
        setStatus(LT("已载入基础配置：{0}", url.lastPathComponent))
    }

    @objc private func applyQuirkPreset(_ item: NSMenuItem) {
        guard let p = item.representedObject as? QuirkPreset else { return }
        guard let root = plist as? NSMutableDictionary else { return }
        let section = (root[p.section] as? NSMutableDictionary) ?? NSMutableDictionary()
        root[p.section] = section
        let quirks = (section["Quirks"] as? NSMutableDictionary) ?? NSMutableDictionary()
        section["Quirks"] = quirks
        for key in p.keys { quirks[key] = true }
        for row in rows where row.path.hasPrefix(p.section + ".Quirks.") {
            let leaf = String(row.path.dropFirst((p.section + ".Quirks.").count))
            if p.keys.contains(leaf) {
                row.value = true
                row.edited = true
            }
        }
        table.reloadData()
        setStatus(LT("已应用预设：{0}（尚未保存）", p.title))
    }

    // MARK: - Small tools (ASCII/HEX, Vault password)

    @objc private func showTools(_ sender: NSButton) {
        let menu = NSMenu()
        let hex = NSMenuItem(title: L("ASCII ↔ HEX 转换"),
                             action: #selector(hexTool), keyEquivalent: "")
        hex.target = self
        let pw = NSMenuItem(title: L("生成 Vault 密码哈希"),
                            action: #selector(passwordTool), keyEquivalent: "")
        pw.target = self
        let patch = NSMenuItem(title: L("内核补丁编辑…"),
                               action: #selector(editKernelPatches), keyEquivalent: "")
        patch.target = self
        let migrate = NSMenuItem(title: L("补齐缺失键（迁移）"),
                                 action: #selector(migrateConfig), keyEquivalent: "")
        migrate.target = self
        menu.addItem(hex); menu.addItem(pw)
        menu.addItem(NSMenuItem.separator())
        let sync = NSMenuItem(title: L("同步更新 OpenCore / Kext…"),
                              action: #selector(openSync), keyEquivalent: "")
        sync.target = self
        menu.addItem(patch); menu.addItem(migrate)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(sync)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4),
                   in: sender)
    }

    private func inputAlert(_ title: String, prompt: String,
                            secure: Bool = false) -> (NSAlert, NSTextField) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = prompt
        let frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        let f: NSTextField = secure ? NSSecureTextField(frame: frame) : NSTextField(frame: frame)
        f.bezelStyle = .roundedBezel
        a.accessoryView = f
        a.addButton(withTitle: L("确定"))
        a.addButton(withTitle: L("取消"))
        return (a, f)
    }

    @objc private func hexTool() {
        let (a, f) = inputAlert(L("ASCII ↔ HEX 转换"),
                                prompt: L("输入文本或十六进制串，再选转换方向"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if s.allSatisfy({ $0.isHexDigit }) && s.count % 2 == 0 {
            var bytes = [UInt8]()
            var i = s.startIndex
            while i < s.endIndex {
                let j = s.index(i, offsetBy: 2)
                bytes.append(UInt8(String(s[i..<j]), radix: 16) ?? 0)
                i = j
            }
            showResult(L("ASCII"), String(decoding: bytes, as: UTF8.self))
        } else {
            showResult(L("HEX"), Data(s.utf8).map { String(format: "%02X", $0) }.joined())
        }
    }

    @objc private func passwordTool() {
        guard let exe = ocatDatabase?.appendingPathComponent("mac/ocpasswordgen"),
              FileManager.default.isExecutableFile(atPath: exe.path) else {
            alert(L("未找到 ocpasswordgen")); return
        }
        let (a, f) = inputAlert(L("生成 Vault 密码哈希"),
                                prompt: L("输入密码，生成 OpenCore Vault 用的 PasswordHash / PasswordSalt"),
                                secure: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let out = runTool(exe, args: [], stdin: f.stringValue + "\n")
        showResult(L("生成结果"), out)
    }

    @objc private func openSync() {
        let c = syncController ?? OCSyncController()
        syncController = c
        c.syncView.partitionProvider = { [weak self] in self?.partitionProvider?() }
        c.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Kernel patches / config migration

    private func dataFromHex(_ s: String) -> Data {
        let t = s.filter { $0.isHexDigit }
        var bytes: [UInt8] = []
        var i = t.startIndex
        while i < t.endIndex {
            let j = t.index(i, offsetBy: 2, limitedBy: t.endIndex) ?? t.endIndex
            if j == t.endIndex { break }
            bytes.append(UInt8(String(t[i..<j]), radix: 16) ?? 0)
            i = j
        }
        return Data(bytes)
    }

    private func hexFromData(_ d: Data?) -> String {
        (d ?? Data()).map { String(format: "%02X", $0) }.joined()
    }

    @objc private func editKernelPatches() {
        guard !plist.isEmpty else { alert(L("尚未读取配置")); return }
        guard let root = plist as? NSMutableDictionary else { return }
        let kernel = (root["Kernel"] as? NSMutableDictionary) ?? NSMutableDictionary()
        let patches = (kernel["Patch"] as? NSMutableArray) ?? NSMutableArray()

        while true {
            let a = NSAlert()
            a.messageText = L("内核补丁编辑")
            a.informativeText = LF("共 %d 条。选一条后可编辑或删除；添加会插入 OCAT 的 TRIM 预设补丁。", patches.count)
            let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
            for (i, p) in patches.enumerated() {
                let d = p as? NSDictionary
                let comment = d?["Comment"] as? String ?? ""
                pop.addItem(withTitle: comment.isEmpty ? "Patch \(i + 1)" : comment)
            }
            if patches.count == 0 { pop.addItem(withTitle: L("（空）")) }
            a.accessoryView = pop
            a.addButton(withTitle: L("添加"))
            a.addButton(withTitle: L("编辑"))
            a.addButton(withTitle: L("删除"))
            a.addButton(withTitle: L("完成"))
            let r = a.runModal()
            if r.rawValue == 1003 { break }
            if r.rawValue == 1000 {
                var patch: NSMutableDictionary = NSMutableDictionary(dictionary: [
                    "Comment": "New patch", "Enabled": true,
                    "Find": Data(), "Replace": Data()])
                if let url = ocatDatabase?.appendingPathComponent(
                    "preset/Kernel-Patch/Enable TRIM for SSD.plist"),
                   let data = try? Data(contentsOf: url),
                   let obj = try? PropertyListSerialization.propertyList(
                       from: data, options: [.mutableContainers], format: nil),
                   let rootObj = obj as? NSDictionary,
                   let kernelObj = rootObj["Kernel"] as? NSDictionary,
                   let arr = kernelObj["Patch"] as? NSArray, arr.count > 0, let first = (arr as? [Any])?.first {
                    patch = (first as? NSMutableDictionary) ??
                        ((first as? NSDictionary)?.mutableCopy() as? NSMutableDictionary) ?? patch
                }
                patches.add(patch)
                continue
            }
            let idx = pop.indexOfSelectedItem
            guard idx >= 0, idx < patches.count else { continue }
            if r.rawValue == 1002 {
                patches.removeObject(at: idx)
                continue
            }
            guard r.rawValue == 1001,
                  let p = patches[idx] as? NSMutableDictionary else { continue }

            let box = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 152))
            func label(_ t: String, _ y: CGFloat) -> NSTextField {
                let l = NSTextField(labelWithString: t)
                l.frame = NSRect(x: 0, y: y, width: 90, height: 20)
                l.font = NSFont.systemFont(ofSize: 11)
                return l
            }
            let commentF = NSTextField(frame: NSRect(x: 96, y: 122, width: 336, height: 22))
            commentF.stringValue = p["Comment"] as? String ?? ""
            let findF = NSTextField(frame: NSRect(x: 96, y: 88, width: 336, height: 22))
            findF.stringValue = hexFromData(p["Find"] as? Data)
            let replaceF = NSTextField(frame: NSRect(x: 96, y: 54, width: 336, height: 22))
            replaceF.stringValue = hexFromData(p["Replace"] as? Data)
            let enabledPop = NSPopUpButton(frame: NSRect(x: 96, y: 20, width: 120, height: 22))
            enabledPop.addItems(withTitles: ["true", "false"])
            enabledPop.selectItem(at: (p["Enabled"] as? Bool == true) ? 0 : 1)
            for v in [label(L("说明"), 124), commentF,
                      label("Find (HEX)", 90), findF,
                      label("Replace (HEX)", 56), replaceF,
                      label(L("启用"), 22), enabledPop] as [NSView] { box.addSubview(v) }
            let e = NSAlert()
            e.messageText = L("编辑补丁")
            e.accessoryView = box
            e.addButton(withTitle: L("确定"))
            e.addButton(withTitle: L("取消"))
            guard e.runModal() == .alertFirstButtonReturn else { continue }
            p["Comment"] = commentF.stringValue
            p["Find"] = dataFromHex(findF.stringValue)
            p["Replace"] = dataFromHex(replaceF.stringValue)
            p["Enabled"] = enabledPop.indexOfSelectedItem == 0
            patches.replaceObject(at: idx, with: p)
        }
        kernel["Patch"] = patches
        root["Kernel"] = kernel
        for row in rows where row.path == "Kernel.Patch" {
            row.edited = true; row.value = patches
        }
        table.reloadData()
        setStatus(L("内核补丁已更新，尚未保存到 EFI"))
    }

    @objc private func migrateConfig() {
        guard let refURL = ocatDatabase?.appendingPathComponent("preset/PreSet.plist"),
              let data = try? Data(contentsOf: refURL),
              let obj = try? PropertyListSerialization.propertyList(
                  from: data, options: [.mutableContainers], format: nil),
              let ref = obj as? NSDictionary,
              let root = plist as? NSMutableDictionary else {
            alert(L("未找到迁移模板")); return
        }
        var added = 0
        func merge(_ target: NSMutableDictionary, _ source: NSDictionary) {
            for (k, v) in source {
                guard let key = k as? String, !key.hasPrefix("#") else { continue }
                if target[key] == nil {
                    target[key] = (v as? NSObject)?.mutableCopy() ?? v
                    added += 1
                } else if let td = target[key] as? NSMutableDictionary,
                          let sd = v as? NSDictionary {
                    merge(td, sd)
                }
            }
        }
        merge(root, ref)
        rows = []
        flatten(root, prefix: "")
        rows.sort { $0.path.localizedCompare($1.path) == .orderedAscending }
        for row in rows { row.edited = true }
        table.reloadData()
        refreshEditor()
        setStatus(LT("已补齐 %d 个缺失键，尚未保存到 EFI", "\(added)"))
        showResult(L("迁移完成"), LT("已补齐 %d 个缺失键。已有值保持不变，建议随后点「校验配置」。", "\(added)"))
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
