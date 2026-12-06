import AppKit

// MARK: - Sync: update OpenCore / Resources / Kexts from GitHub releases
//
// OCAT's Sync dialog is reimplemented natively here. The Kext repository list
// is reused from the bundled OCAT database; everything else comes from the
// public GitHub releases API. Writes go through EFIActions.syncFiles, which
// backs up and rolls back exactly like the other EFI writers.

private struct SyncRelease {
    let tag: String
    let assets: [(name: String, url: URL)]
}

final class OCSyncView: NSView {
    var partitionProvider: (() -> EFIPartition?)?

    private enum Kind: String { case opencore, resources, kext }

    private let kindPopup = NSPopUpButton()
    private let kextPopup = NSPopUpButton()
    private let statusF = NSTextField(labelWithString: "")
    private let checkBtn = UI.button(L("检查更新"), height: 28)
    private let applyBtn = UI.primaryButton(L("下载并应用"), height: 30)
    private let closeBtn = UI.button(L("关闭"), height: 28)

    private var kexts: [(name: String, repo: String)] = []
    private var release: SyncRelease?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        kindPopup.addItems(withTitles: [L("OpenCore"), L("Resources"), L("Kext")])
        kindPopup.target = self
        kindPopup.action = #selector(kindChanged)
        kextPopup.target = self
        kextPopup.action = #selector(kextChanged)
        statusF.font = NSFont.systemFont(ofSize: 11)
        statusF.textColor = .secondaryLabelColor
        statusF.lineBreakMode = .byWordWrapping
        statusF.maximumNumberOfLines = 4

        for v in [kindPopup, kextPopup, statusF, checkBtn, applyBtn, closeBtn] as [NSView] {
            addSubview(v)
        }
        checkBtn.target = self; checkBtn.action = #selector(checkUpdate)
        applyBtn.target = self; applyBtn.action = #selector(applyUpdate)
        closeBtn.target = self; closeBtn.action = #selector(closePanel)

        loadKextList()
        setStatus(L("选择组件后点「检查更新」。写入 EFI 前会自动备份。"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        let w = bounds.width, p: CGFloat = 20
        kindPopup.frame = NSRect(x: p, y: 20, width: 180, height: 26)
        kextPopup.frame = NSRect(x: p + 192, y: 20, width: w - p * 2 - 192, height: 26)
        statusF.frame = NSRect(x: p, y: 58, width: w - p * 2, height: 70)
        checkBtn.frame = NSRect(x: p, y: 140, width: 110, height: 28)
        applyBtn.frame = NSRect(x: p + 120, y: 140, width: 130, height: 30)
        closeBtn.frame = NSRect(x: w - p - 90, y: 140, width: 90, height: 28)
    }

    private func setStatus(_ s: String) { statusF.stringValue = s }

    private var kind: Kind {
        Kind(rawValue: kindPopup.titleOfSelectedItem ?? "") ??
            (kindPopup.indexOfSelectedItem == 1 ? .resources :
             kindPopup.indexOfSelectedItem == 2 ? .kext : .opencore)
    }

    private func loadKextList() {
        guard let url = Bundle.main.resourceURL?
                .appendingPathComponent("OCAuxiliaryTools.app/Contents/MacOS/Database/preset/KextUrl.txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        kexts = text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "|", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2, !parts[0].isEmpty, parts[1].hasPrefix("https://github.com/") else {
                return nil
            }
            return (parts[0], String(parts[1].dropFirst("https://github.com/".count)))
        }
        kextPopup.removeAllItems()
        for k in kexts { kextPopup.addItem(withTitle: k.name) }
        kextChanged()
    }

    @objc private func kindChanged() {
        kextPopup.isEnabled = kind == .kext
        release = nil
        setStatus(L("选择组件后点「检查更新」。写入 EFI 前会自动备份。"))
    }

    @objc private func kextChanged() {
        release = nil
    }

    @objc private func closePanel() { window?.close() }

    private var repo: String {
        switch kind {
        case .opencore: return "acidanthera/OpenCorePkg"
        case .resources: return "acidanthera/OcBinaryData"
        case .kext:
            let i = kextPopup.indexOfSelectedItem
            return i >= 0 && i < kexts.count ? kexts[i].repo : ""
        }
    }

    // MARK: - Network

    private func fetchJSON(_ url: URL, _ done: @escaping ([String: Any]?) -> Void) {
        var req = URLRequest(url: url)
        req.setValue("OCThemeStudio", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let obj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
                as? [String: Any]
            DispatchQueue.main.async { done(obj) }
        }.resume()
    }

    private func download(_ url: URL, _ done: @escaping (URL?) -> Void) {
        var req = URLRequest(url: url)
        req.setValue("OCThemeStudio", forHTTPHeaderField: "User-Agent")
        URLSession.shared.downloadTask(with: req) { tmp, _, _ in
            DispatchQueue.main.async { done(tmp) }
        }.resume()
    }

    @objc private func checkUpdate() {
        let r = repo
        guard !r.isEmpty else { setStatus(L("未找到该组件的更新源")); return }
        setStatus(LF("正在从 GitHub 检查 %@ 的最新版本…", r))
        fetchJSON(URL(string: "https://api.github.com/repos/\(r)/releases/latest")!) { obj in
            guard let o = obj, let tag = o["tag_name"] as? String else {
                self.setStatus(L("检查失败：无法读取 GitHub 发布信息"))
                return
            }
            var assets: [(String, URL)] = []
            if let arr = o["assets"] as? [[String: Any]] {
                for a in arr {
                    if let name = a["name"] as? String,
                       let s = a["browser_download_url"] as? String,
                       let u = URL(string: s) {
                        assets.append((name, u))
                    }
                }
            }
            self.release = SyncRelease(tag: tag, assets: assets)
            self.setStatus(LT("最新版本：{0} · {1} 个下载文件", "\(tag)", "\(assets.count)"))
        }
    }

    // MARK: - Apply

    private func unzip(_ zip: URL, to dir: URL) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        task.arguments = ["-q", zip.path, "-d", dir.path]
        do { try task.run(); task.waitUntilExit() } catch { return false }
        return task.terminationStatus == 0
    }

    private func findDir(_ root: URL, named name: String) -> URL? {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let u as URL in e {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &isDir),
               isDir.boolValue, u.lastPathComponent == name { return u }
        }
        return nil
    }

    private func findFiles(_ root: URL, suffix: String) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return out }
        for case let u as URL in e where u.lastPathComponent.hasSuffix(suffix) { out.append(u) }
        return out
    }

    @objc private func applyUpdate() {
        guard let r = release else { setStatus(L("请先检查更新")); return }
        guard let p = partitionProvider?(), p.mounted else {
            setStatus(L("请先选择并挂载 EFI 分区")); return
        }
        let asset: (name: String, url: URL)?
        switch kind {
        case .opencore:
            asset = r.assets.first { $0.name.contains("RELEASE") && $0.name.hasSuffix(".zip") }
                ?? r.assets.first { $0.name.hasSuffix(".zip") }
        default:
            asset = r.assets.first { $0.name.hasSuffix(".zip") }
        }
        guard let a = asset else { setStatus(L("该版本没有可用的 ZIP 包")); return }

        setStatus(LT("正在下载 {0}…", a.name))
        applyBtn.isEnabled = false
        download(a.url) { tmp in
            guard let tmp else {
                self.setStatus(L("下载失败")); self.applyBtn.isEnabled = true; return
            }
            let fm = FileManager.default
            let base = fm.temporaryDirectory.appendingPathComponent(
                "octheme-sync-\(UUID().uuidString)", isDirectory: true)
            let extracted = base.appendingPathComponent("x", isDirectory: true)
            let stage = base.appendingPathComponent("stage", isDirectory: true)
            do {
                try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
                try fm.createDirectory(at: stage, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: base) }
                guard self.unzip(tmp, to: extracted) else {
                    self.setStatus(L("解压失败")); self.applyBtn.isEnabled = true; return
                }
                var src: URL?
                var sub = ""
                switch self.kind {
                case .opencore:
                    // X64/EFI/OC holds OpenCore.efi + Drivers + Tools + Resources.
                    // Never take the release's config.plist: it would erase the
                    // user's machine-specific settings.
                    let oc = self.findDir(extracted, named: "OC")
                    guard let oc else { self.setStatus(L("压缩包里没有 OC 目录")); self.applyBtn.isEnabled = true; return }
                    for item in (try? fm.contentsOfDirectory(at: oc, includingPropertiesForKeys: nil)) ?? [] {
                        if item.lastPathComponent == "config.plist" { continue }
                        try? fm.copyItem(at: item, to: stage.appendingPathComponent(item.lastPathComponent))
                    }
                    src = stage
                case .resources:
                    src = self.findDir(extracted, named: "Resources")
                    sub = "Resources"
                case .kext:
                    let kexts = self.findFiles(extracted, suffix: ".kext")
                    guard !kexts.isEmpty else { self.setStatus(L("压缩包里没有 .kext")); self.applyBtn.isEnabled = true; return }
                    for k in kexts {
                        try? fm.copyItem(at: k, to: stage.appendingPathComponent(k.lastPathComponent))
                    }
                    src = stage
                    sub = "Kexts"
                }
                guard let src else { self.applyBtn.isEnabled = true; return }
                let result = EFIActions.syncFiles(from: src, into: sub,
                                                  device: p.device, mount: p.mountPoint)
                let a = NSAlert()
                a.messageText = result.ok ? L("同步完成") : L("同步失败")
                a.informativeText = result.message
                a.addButton(withTitle: L("知道了"))
                a.runModal()
                self.setStatus(result.ok ? L("同步完成，已自动备份。") : result.message)
            } catch {
                self.setStatus(error.localizedDescription)
            }
            self.applyBtn.isEnabled = true
        }
    }
}

final class OCSyncController: NSWindowController {
    let syncView = OCSyncView()

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 220),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("同步更新 OpenCore / Kext")
        self.init(window: w)
        w.contentView = syncView
    }
}
