import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?
    private var mainWindow: MainWindowController?
    /// Files handed over before the main window exists (Finder "open with").
    private var pendingFiles: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMenu()
        let controller = MainWindowController()
        mainWindow = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppDelegate.shared = self
        showPendingEFIWriteRecoveryIfNeeded()
        // Debug hook: open the (scrollable) help window on launch for screenshots.
        if ProcessInfo.processInfo.environment["OCTHEME_SHOW_HELP"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.mainWindow?.showHelp()
            }
        }
        // Optional real QEMU boot preview on launch (set from the QEMU panel).
        if (jsonRead(Paths.state)?["autoBootSim"] as? Bool) == true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.mainWindow?.openBootSim()
            }
        }
        // Optional boot-theme rotation (opt-in, at most once per boot session).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.mainWindow?.startRotationIfNeeded()
        }
        if !pendingFiles.isEmpty {
            let files = pendingFiles
            pendingFiles.removeAll()
            DispatchQueue.main.async { self.dispatchOpen(files) }
        }
        handleDebugFlags()
        // 后台预热启动 U 盘识别（diskutil 调用会阻塞主线程，绝不能放 detect() 里）。
        DispatchQueue.global(qos: .utility).async {
            BootScanner.refreshUSBDisks()
            DispatchQueue.main.async {
                BootScanner.invalidateCache()
                NotificationCenter.default.post(name: .ocBootEntriesRefreshed, object: nil)
            }
        }
        // 启动后静默检查更新（有更新才弹窗）；同时清理上次更新遗留的备份目录
        AppUpdater.cleanupStaleBackup()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            AppUpdater.shared.check(manual: false)
        }
    }

    /// Dragging a ZIP / folder onto the app icon installs a theme; dragging a
    /// JPG / PNG opens the ICNS converter with that picture already loaded.
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        dispatchOpen([URL(fileURLWithPath: filename)])
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        dispatchOpen(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    private func dispatchOpen(_ urls: [URL]) {
        guard let w = mainWindow else {
            pendingFiles += urls
            return
        }
        let images = urls.filter { ICNSConverter.isImage($0) }
        let packages = urls.filter { !ICNSConverter.isImage($0) }
        if !images.isEmpty { w.openICNSConverter(initialFile: images[0]) }
        if !packages.isEmpty { w.importURLs(packages) }
    }

    /// Optional introspection used when validating a build. Not active in
    /// normal launches (no flags passed by Finder / `open`).
    private func handleDebugFlags() {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--debug"),
              idx + 1 < args.count else { return }
        let base = args[idx + 1]
        var row: Int? = nil
        if let si = args.firstIndex(of: "--select"), si + 1 < args.count {
            row = Int(args[si + 1])
        }
        var assetRow: Int? = nil
        if let ai = args.firstIndex(of: "--asset"), ai + 1 < args.count {
            assetRow = Int(args[ai + 1])
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        let debugImage: URL = {
            if let ii = args.firstIndex(of: "--image"), ii + 1 < args.count {
                return URL(fileURLWithPath: args[ii + 1])
            }
            return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(".cache/icns_test/wide.jpg")
        }()
        if args.contains("--icns") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                self?.mainWindow?.debugOpenConverter(debugImage)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    guard let w = NSApp.windows.first(where: {
                        $0.title.hasPrefix("图片转 ICNS")
                    }) else { return }
                    w.makeKeyAndOrderFront(nil)
                    w.displayIfNeeded()
                    guard let cv = w.contentView else { return }
                    cv.layoutSubtreeIfNeeded()
                    self?.dump(cv, to: base + "_icns.txt")
                    self?.snapshot(cv, to: base + "_icns.png")
                }
            }
        }
        if args.contains("--editor-icns") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                if let row = row { self?.mainWindow?.debugSelect(row) }
                self?.mainWindow?.debugOpenEditor()
                if let a = assetRow { self?.mainWindow?.debugSelectEditorAsset(a) }
                self?.mainWindow?.debugOpenEditorConverter(debugImage)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    guard let w = NSApp.windows.first(where: {
                        $0.title.hasPrefix("图片转 ICNS")
                    }) else { return }
                    w.makeKeyAndOrderFront(nil)
                    w.displayIfNeeded()
                    guard let cv = w.contentView else { return }
                    cv.layoutSubtreeIfNeeded()
                    self?.dump(cv, to: base + "_editor_icns.txt")
                    self?.snapshot(cv, to: base + "_editor_icns.png")
                }
            }
        }
        if args.contains("--editor") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                if let row = row { self?.mainWindow?.debugSelect(row) }
                self?.mainWindow?.debugOpenEditor()
                if let a = assetRow { self?.mainWindow?.debugSelectEditorAsset(a) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    guard let w = NSApp.windows.first(where: {
                        $0.title.hasPrefix("主题编辑器")
                    }) else { return }
                    w.makeKeyAndOrderFront(nil)
                    w.displayIfNeeded()
                    guard let cv = w.contentView else { return }
                    cv.layoutSubtreeIfNeeded()
                    self?.dump(cv, to: base + "_editor.txt")
                    self?.snapshot(cv, to: base + "_editor.png")
                }
            }
        }
        // 开机音效素材库验证：把已安装主题里的音效补进素材库后退出。
        if args.contains("--importsounds") {
            let added = self.mainWindow?.debugImportThemeSounds() ?? 0
            let report = "theme sounds imported=\(added)\n"
            try? report.write(to: URL(fileURLWithPath: base + "_importsounds.txt"),
                              atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
            return
        }
        // 素材库「开机音效」面板渲染验证。
        if args.contains("--assets") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.mainWindow?.debugOpenAssetLibrary(chimeRow: 0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    guard let cv = self?.mainWindow?.window?.contentView else { return }
                    cv.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    self?.dump(cv, to: base + "_assets.txt")
                    self?.snapshot(cv, to: base + "_assets.png")
                    NSApp.terminate(nil)
                }
            }
        }
        // 批量删除的确认弹窗渲染验证：选中若干行后真的调起「－ 删除」。
        if let ci = args.firstIndex(of: "--multiselectconfirm"), ci + 1 < args.count {
            let rows = args[ci + 1].split(separator: ",").compactMap { Int($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                guard let self = self, let w = self.mainWindow, let win = w.window else { return }
                w.debugSelectRows(rows)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    w.removeSelectedTheme()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        guard let sheet = win.attachedSheet, let scv = sheet.contentView else {
                            NSApp.terminate(nil); return
                        }
                        sheet.displayIfNeeded()
                        scv.layoutSubtreeIfNeeded()
                        self.dump(scv, to: base + "_confirm.txt")
                        self.snapshot(scv, to: base + "_confirm.png")
                        NSApp.terminate(nil)
                    }
                }
            }
        }
        // 批量删除验证：--multiselect 0,1,2 只选中并快照；--batchdelete 名字1,名字2 真删。
        if let mi = args.firstIndex(of: "--multiselect"), mi + 1 < args.count {
            let rows = args[mi + 1].split(separator: ",").compactMap { Int($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                guard let self = self, let w = self.mainWindow, let win = w.window,
                      let cv = win.contentView else { return }
                w.debugSelectRows(rows)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    win.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    self.dump(cv, to: base + "_multiselect.txt")
                    self.snapshot(cv, to: base + "_multiselect.png")
                    NSApp.terminate(nil)
                }
            }
        }
        if let bi = args.firstIndex(of: "--batchdelete"), bi + 1 < args.count {
            let names = args[bi + 1].split(separator: ",").map(String.init)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                guard let self = self, let w = self.mainWindow, let win = w.window,
                      let cv = win.contentView else { return }
                let removed = w.debugBatchRemove(names)
                var report = "batch delete\nrequested=\(names.joined(separator: ","))\n"
                report += "removed=\(removed.joined(separator: ","))\n"
                report += "remaining=\(ThemeLibrary.shared.themes.count)\n"
                try? report.write(toFile: base + "_batchdelete.txt",
                                  atomically: true, encoding: .utf8)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    win.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    self.snapshot(cv, to: base + "_batchdelete.png")
                    NSApp.terminate(nil)
                }
            }
        }
        // 侧边栏批量删除弹窗：--batchsheet [勾选索引] [搜索词]
        // 例：--batchsheet 0,1 → 勾选前两行后快照；--batchsheet 0 测试 → 过滤后勾第 0 行。
        if let si = args.firstIndex(of: "--batchsheet") {
            let rest = Array(args[(si + 1)...])
            let idxArg = rest.first.flatMap { $0.hasPrefix("-") ? nil : $0 } ?? ""
            let queryArg = rest.count > 1 ? rest[1] : ""
            let idx = idxArg.split(separator: ",").compactMap { Int($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self = self, let w = self.mainWindow, let win = w.window else { return }
                w.openBatchDelete()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    var report = "batch sheet\nopened=\(win.attachedSheet != nil)\n"
                    if let info = w.debugBatchSheet(check: idx, query: queryArg) {
                        report += info + "\n"
                    } else {
                        report += "state=unavailable\n"
                    }
                    try? report.write(toFile: base + "_batchsheet_report.txt",
                                      atomically: true, encoding: .utf8)
                    if let sheet = win.attachedSheet, let scv = sheet.contentView {
                        sheet.displayIfNeeded()
                        scv.layoutSubtreeIfNeeded()
                        self.dump(scv, to: base + "_batchsheet.txt")
                        self.snapshot(scv, to: base + "_batchsheet.png")
                        // sheet 未收起时 NSApp.terminate 会被挡住，先收再退。
                        win.endSheet(sheet)
                    }
                    NSApp.terminate(nil)
                }
            }
        }
        // QEMU 准备阶段验证：--qemuprepare [主题名片段]
        // 只做 prepare（复制基底 + 写主题资源 + 补分类图标），不启动虚拟机。
        if let qi = args.firstIndex(of: "--qemuprepare") {
            let want = qi + 1 < args.count && !args[qi + 1].hasPrefix("--") ? args[qi + 1] : ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                var report = "qemu prepare\n"
                let pool = ThemeLibrary.shared.themes
                let t = (want.isEmpty ? nil : pool.first { $0.name.contains(want) }) ?? pool.first
                guard let t = t else {
                    try? "no theme\n".write(toFile: base + "_qemuprepare.txt",
                                             atomically: true, encoding: .utf8)
                    NSApp.terminate(nil); return
                }
                report += "theme=\(t.name)\n"
                do {
                    let p = try QEMUBootSession.prepare(theme: t)
                    let img = p.workDir
                        .appendingPathComponent("EFI/OC/Resources/Image/Custom/OCThemeStudio")
                    let names = ((try? FileManager.default.contentsOfDirectory(atPath: img.path)) ?? [])
                        .filter { $0.hasSuffix(".icns") }.sorted()
                    report += "variant=\(p.variant)\n"
                    report += "icnsCount=\(names.count)\n"
                    let need = ["ExtTool.icns", "ExtResetNVRAM.icns",
                                "OpticalDrive.icns", "Other.icns"]
                    for n in need {
                        report += "\(n)=\(names.contains(n) ? "OK" : "MISSING")\n"
                    }
                    report += "imageDir=\(img.path)\n"
                } catch {
                    report += "error=\(error.localizedDescription)\n"
                }
                try? report.write(toFile: base + "_qemuprepare.txt",
                                  atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        // 商店三个子窗口的布局验证：--storewindows
        // 登录 / 注册 / 编辑资料 / 上传新版本 四个形态各出一张快照，
        // 用来确认表单没有上下颠倒、按钮没被挤出可视区。
        if args.contains("--storewindows") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                var report = "store windows\n"
                let store = StoreWindowController()
                store.showWindow(nil)
                store.openAccount()
                if let acc = store.debugAccountController(),
                   let w = acc.window, let cv = w.contentView {
                    w.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    report += "login size=\(Int(cv.bounds.width))x\(Int(cv.bounds.height))\n"
                    self?.dump(cv, to: base + "_acct_login.txt")
                    self?.snapshot(cv, to: base + "_acct_login.png")
                    acc.debugMode(register: true)
                    cv.layoutSubtreeIfNeeded()
                    report += "register ok\n"
                    self?.dump(cv, to: base + "_acct_register.txt")
                    self?.snapshot(cv, to: base + "_acct_register.png")
                } else {
                    report += "account=nil\n"
                }
                let edit = StoreProfileEditWindowController()
                edit.showWindow(nil)
                if let w = edit.window, let cv = w.contentView {
                    w.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    report += "profileEdit size=\(Int(cv.bounds.width))x\(Int(cv.bounds.height))\n"
                    self?.dump(cv, to: base + "_profileedit.txt")
                    self?.snapshot(cv, to: base + "_profileedit.png")
                }
                let dummy = StoreTheme(id: "t_layout", name: L("布局验证主题"), author: L("调试"),
                                       authorLogin: "ocdebug01", authorAvatar: nil,
                                       description: L("布局验证"), version: "1.0", tags: [],
                                       category: "theme", categoryLabel: L("完整主题"),
                                       thumbnail: nil, download: nil, sizeText: "1 MB",
                                       updated: nil, downloads: 0, commentCount: 0,
                                       previews: nil, cover: nil, versions: nil,
                                       latestVersion: "1.0", versionCount: 1)
                let vu = StoreVersionUploadWindowController(theme: dummy)
                vu.showWindow(nil)
                if let w = vu.window, let cv = w.contentView {
                    w.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    report += "versionUpload size=\(Int(cv.bounds.width))x\(Int(cv.bounds.height))\n"
                    self?.dump(cv, to: base + "_versionupload.txt")
                    self?.snapshot(cv, to: base + "_versionupload.png")
                }
                // 上传主题面板：用主题库真实壁纸预填，验证卡片分组 + 缩略图网格
                let up = StoreUploadWindowController()
                let fm = FileManager.default
                func images(in dir: URL?) -> [URL] {
                    guard let dir else { return [] }
                    return ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                        .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
                }
                // 用户可能清空了主题库，回退到 app bundle 里的预设主题壁纸。
                var samples = images(in: Paths.themes)
                if samples.isEmpty {
                    let presets = Paths.bundledThemes.flatMap {
                        try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
                    } ?? []
                    for t in presets where fm.fileExists(atPath: t.path) {
                        samples += images(in: t)
                    }
                }
                up.applyPrefill(name: L("布局验证主题"), description: "这是一段用于验证描述框换行的示例文本。\n第二行内容。",
                                package: samples.first, previews: Array(samples.prefix(5)))
                up.showWindow(nil)
                // 缩略图是后台 CGImageSource 解码，延迟再截图才能看到真实壁纸。
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self, let w = up.window, let cv = w.contentView else {
                        try? report.write(toFile: base + "_storewindows.txt",
                                          atomically: true, encoding: .utf8)
                        NSApp.terminate(nil); exit(0)
                    }
                    w.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    report += "upload size=\(Int(cv.bounds.width))x\(Int(cv.bounds.height)) samples=\(samples.count)\n"
                    self.dump(cv, to: base + "_uploadsheet.txt")
                    self.snapshot(cv, to: base + "_uploadsheet.png")
                    try? report.write(toFile: base + "_storewindows.txt",
                                      atomically: true, encoding: .utf8)
                    NSApp.terminate(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { exit(0) }
                }
                return
            }
        }
        // 商店账号登录实测：--storelogin <用户名> <密码>
        // 走真实 UI 路径：开商店窗口 → 调起登录窗 → 填表 → 点「登录」→ 记录结果，
        // 用来区分「窗口没弹出来 / 请求没发出 / 服务端拒绝 / 成功」四种情况。
        if let li = args.firstIndex(of: "--storelogin"), li + 2 < args.count {
            let user = args[li + 1], pass = args[li + 2]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                var report = "store login\n"
                report += "baseURL=\(StoreClient.baseURL?.absoluteString ?? "nil")\n"
                report += "tokenBefore=\(StoreClient.userToken.count)\n"
                let store = StoreWindowController()
                store.showWindow(nil)
                store.openAccount()
                guard let acc = store.debugAccountController(), let win = acc.window else {
                    report += "accountWindow=nil\n"
                    try? report.write(toFile: base + "_storelogin.txt",
                                      atomically: true, encoding: .utf8)
                    NSApp.terminate(nil)
                    return
                }
                win.displayIfNeeded()
                win.contentView?.layoutSubtreeIfNeeded()
                report += "windowVisible=\(win.isVisible)\n"
                report += "windowKey=\(win.isKeyWindow)\n"
                report += "windowSize=\(Int(win.frame.width))x\(Int(win.frame.height))\n"
                report += "submitEnabled=\(acc.debugSubmitEnabled)\n"
                if let cv = win.contentView {
                    self?.dump(cv, to: base + "_storelogin_before.txt")
                    self?.snapshot(cv, to: base + "_storelogin_before.png")
                }
                acc.debugFill(user: user, pass: pass)
                var ticks = 0
                func finish() {
                    var out = report
                    out += "busy=\(acc.debugBusy)\n"
                    out += "msg=\(acc.debugMsg)\n"
                    out += "tokenLen=\(StoreClient.userToken.count)\n"
                    out += "displayName=\(StoreClient.currentUser?.displayName ?? "nil")\n"
                    out += "loginName=\(StoreClient.currentUser?.loginName ?? "nil")\n"
                    out += "isAdmin=\(String(describing: StoreClient.currentUser?.isAdmin))\n"
                    out += "windowVisibleAfter=\(win.isVisible)\n"
                    try? out.write(toFile: base + "_storelogin.txt",
                                   atomically: true, encoding: .utf8)
                    if let cv = win.contentView {
                        cv.layoutSubtreeIfNeeded()
                        self?.dump(cv, to: base + "_storelogin_after.txt")
                        self?.snapshot(cv, to: base + "_storelogin_after.png")
                    }
                    StoreClient.logout()   // 别把调试账号的 token 留在本机
                    NSApp.terminate(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { exit(0) }
                }
                func poll() {
                    ticks += 1
                    if !acc.debugBusy || ticks > 80 { finish(); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { poll() }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { poll() }
            }
        }
        // 内嵌功能面板的确定性验证：打开指定面板 → 快照 → 返回主界面 → 再快照。
        if let pi = args.firstIndex(of: "--panel"), pi + 1 < args.count {
            let which = args[pi + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                guard let self = self, let w = self.mainWindow, let win = w.window,
                      let cv = win.contentView else { return }
                switch which {
                case "store": w.openStore()
                case "assets": w.openAssetLibrary()
                case "ai": w.openAIThemeGenerator()
                case "qemu": w.openBootSim()
                default: break
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                    win.displayIfNeeded()
                    cv.layoutSubtreeIfNeeded()
                    self.dump(cv, to: base + "_panel_" + which + ".txt")
                    self.snapshot(cv, to: base + "_panel_" + which + ".png")
                    w.backToMain()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        cv.layoutSubtreeIfNeeded()
                        self.snapshot(cv, to: base + "_panel_back.png")
                        NSApp.terminate(nil)
                    }
                }
            }
        }
        if args.contains("--bootentries") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                if let row = row { self?.mainWindow?.debugSelect(row) }
                self?.mainWindow?.debugOpenEditor()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    self?.mainWindow?.debugOpenBootEntries()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        guard let w = NSApp.windows.first(where: {
                            $0.title.hasPrefix("编辑启动项")
                        }) else { return }
                        w.makeKeyAndOrderFront(nil)
                        w.displayIfNeeded()
                        guard let cv = w.contentView else { return }
                        cv.layoutSubtreeIfNeeded()
                        self?.dump(cv, to: base + "_bootentries.txt")
                        self?.snapshot(cv, to: base + "_bootentries.png")
                        // 顺带快照「更换 Logo」选取面板（嵌套 sheet）
                        self?.mainWindow?.debugOpenLogoPicker(row: 0)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            guard let pw = NSApp.windows.first(where: {
                                $0.title.hasPrefix("更换 Logo")
                            }) else { return }
                            pw.displayIfNeeded()
                            guard let pcv = pw.contentView else { return }
                            pcv.layoutSubtreeIfNeeded()
                            self?.dump(pcv, to: base + "_bootlogo.txt")
                            self?.snapshot(pcv, to: base + "_bootlogo.png")
                        }
                    }
                }
            }
        }
        if args.contains("--boottest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                var report = "bootEntries model test\n"
                guard let t = ThemeLibrary.shared.themes.first else {
                    report += "ERR no themes\n"
                    try? report.write(toFile: base + "_boottest.txt",
                                      atomically: true, encoding: .utf8)
                    return
                }
                let fm = FileManager.default
                let tmp = fm.temporaryDirectory
                    .appendingPathComponent("oc_boottest_\(UUID().uuidString)", isDirectory: true)
                defer { try? fm.removeItem(at: tmp) }
                do {
                    try fm.copyItem(at: t.dir, to: tmp)
                    report += "theme=\(t.name) icons=\(t.icons.count) "
                        + "defaultEntries=\(t.bootEntries.count)\n"
                    for e in t.bootEntries {
                        report += "  entry [\(e.name)] label=\(e.label) path=\(e.path)\n"
                    }
                    guard let stems = Theme(dir: tmp)?.icons.map(\.name), !stems.isEmpty else {
                        report += "ERR no icon stems\n"
                        throw AppError.message("no stems")
                    }
                    try setThemeBootEntryName(tmp, index: 0, name: "测试启动项甲")
                    let n1 = Theme(dir: tmp)?.bootEntries.first
                    report += "after rename: [\(n1?.name ?? "?")] label=\(n1?.label ?? "?")\n"
                    try setThemeBootEntryLogo(tmp, index: 0, stem: stems[stems.count - 1])
                    let n2 = Theme(dir: tmp)?.bootEntries.first
                    report += "after logo=\(stems[stems.count - 1]): path=\(n2?.path ?? "?") "
                        + "label=\(n2?.label ?? "?")\n"
                    let before = Theme(dir: tmp)?.bootEntries.count ?? -1
                    try addThemeBootEntry(tmp, stem: stems[0])
                    let afterAdd = Theme(dir: tmp)?.bootEntries.count ?? -1
                    try removeThemeBootEntry(tmp, index: afterAdd - 1)
                    let afterDel = Theme(dir: tmp)?.bootEntries.count ?? -1
                    report += "add/remove: \(before) -> \(afterAdd) -> \(afterDel)\n"
                    try resetThemeBootEntries(tmp)
                    let n3 = Theme(dir: tmp)?.bootEntries.count ?? -1
                    report += "after reset: \(n3) entries (期望 \(t.bootEntries.count))\n"
                    report += n3 == t.bootEntries.count ? "PASS\n" : "FAIL reset\n"
                } catch {
                    report += "ERR \(error.localizedDescription)\n"
                }
                try? report.write(toFile: base + "_boottest.txt",
                                  atomically: true, encoding: .utf8)
                print(report)
            }
        }
        if args.contains("--bootwrite") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                var report = "boot name write (.contentDetails) test\n"
                let themes = ThemeLibrary.shared.themes
                guard !themes.isEmpty else {
                    report += "ERR no themes\n"
                    try? report.write(toFile: base + "_bootwrite.txt",
                                      atomically: true, encoding: .utf8)
                    return
                }
                let t = (row != nil && row! < themes.count) ? themes[row!] : themes[0]
                report += "theme=\(t.name)\n"
                let plan = planBootNameWrites(themeDir: t.dir)
                report += "plan items=\(plan.items.count) skips=\(plan.skips.count) nonASCII=\(plan.nonASCII)\n"
                for it in plan.items {
                    report += "  WRITE [\(it.name)] scanESP=\(it.scanESP)\n"
                    for d in it.dirs { report += "    dir \(d)\n" }
                }
                for s in plan.skips { report += "  SKIP \(s)\n" }
                let r = executeBootNameWrites(plan)
                report += "execute ok=\(r.ok)\n\(r.message)\n"
                report += r.ok ? "PASS\n" : "FAIL\n"
                try? report.write(toFile: base + "_bootwrite.txt",
                                  atomically: true, encoding: .utf8)
                print(report)
            }
        }
        if args.contains("--design") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                if let row = row { self?.mainWindow?.debugSelect(row) }
                self?.mainWindow?.debugOpenDesign()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    guard let w = NSApp.windows.first(where: {
                        $0.title.hasPrefix("可视化设计")
                    }) else { return }
                    w.makeKeyAndOrderFront(nil)
                    w.displayIfNeeded()
                    guard let cv = w.contentView else { return }
                    cv.layoutSubtreeIfNeeded()
                    self?.dump(cv, to: base + "_design.txt")
                    self?.snapshot(cv, to: base + "_design.png")
                }
            }
        }
        if args.contains("--bootscan") {
            // debug 模式：后台预热 U 盘检测（diskutil 会阻塞，不能在 main 上跑），
            // 完成后再开识别窗口，确保快照包含 U 盘启动项。
            DispatchQueue.global(qos: .utility).async {
                BootScanner.refreshUSBDisks()
                BootScanner.invalidateCache()
                DispatchQueue.main.async {
                    if let row = row { self.mainWindow?.debugSelect(row) }
                    self.mainWindow?.debugOpenBootScan()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        guard let w = NSApp.windows.first(where: {
                            $0.title.hasPrefix("识别系统启动项")
                        }) else { return }
                        w.makeKeyAndOrderFront(nil)
                        w.displayIfNeeded()
                        guard let cv = w.contentView else { return }
                        cv.layoutSubtreeIfNeeded()
                        self.dump(cv, to: base + "_bootscan.txt")
                        self.snapshot(cv, to: base + "_bootscan.png")
                    }
                }
            }
        }
        if args.contains("--applytest") {
            // debug：在 dry-run 下走真实 apply 流程，报告哪些资源被降采样/丢弃。
            DispatchQueue.global(qos: .utility).async {
                var report = "apply test (dry-run)\n"
                let themes = ThemeLibrary.shared.themes
                guard let t = themes.first(where: {
                    $0.name.localizedCaseInsensitiveContains("GTA")
                }) ?? themes.first else {
                    report += "ERR no themes\n"
                    try? report.write(toFile: base + "_applytest.txt",
                                      atomically: true, encoding: .utf8)
                    return
                }
                let efiDev = EFIScanResult.scan().best?.device ?? "disk1s1"
                report += "theme=\(t.name) efi=\(efiDev)\n"
                for name in ["Apple", "Windows", "HardDrive", "Tool", "Shell",
                             "Bootloader", "Background"] {
                    guard let u = t.url(name + ".icns") else {
                        report += "  \(name): missing in theme\n"; continue
                    }
                    let before = ResourceValidator.validate(u, role: .image)
                    report += "  \(name): before=\(before.ok ? "OK" : before.reason)"
                    if !before.ok {
                        let tmp = Paths.scratch.appendingPathComponent(
                            "applytest_\(name)_\(UUID().uuidString.prefix(6)).icns")
                        if (try? ICNSConverter.convert(source: u, to: tmp,
                                                       spec: .icon, fit: .contain)) != nil {
                            let after = ResourceValidator.validate(tmp, role: .image)
                            report += " -> resized=\(after.ok ? "OK" : after.reason)"
                        } else { report += " -> resize FAILED" }
                    }
                    report += "\n"
                }
                try? report.write(toFile: base + "_applytest.txt",
                                  atomically: true, encoding: .utf8)
                print(report)
            }
        }
        if args.contains("--scanhidden") {
            // debug：后台扫描未挂载 EFI 分区（runRoot 会弹授权，不能在 main 跑）。
            DispatchQueue.global(qos: .utility).async {
                let r = scanHiddenBootLoaders()
                var report = "scan hidden EFI loaders\nok=\(r.ok)\n"
                for l in r.loaders {
                    report += "  \(l.device) \(l.relPath)\n"
                }
                report += "raw:\n\(r.message)\n"
                try? report.write(toFile: base + "_scanhidden.txt",
                                  atomically: true, encoding: .utf8)
                print(report)
            }
        }
        if args.contains("--repair") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard let t = ThemeLibrary.shared.themes.first else {
                    try? "no themes".write(toFile: base + "_repair.txt",
                                           atomically: true, encoding: .utf8)
                    return
                }
                var report = "theme=\(t.id) \(t.name)\n"
                do {
                    let r = try repairTheme(t)
                    report += "changed=\(r.changed) flattened=\(r.flattened) "
                        + "removed=\(r.removedElements) regen=\(r.regeneratedLayout)\n"
                    report += r.summary + "\n"
                    if let t2 = Theme(dir: t.dir) {
                        report += "after icons=\(t2.icons.count) bg=\(t2.background ?? "nil") "
                            + "files=\(t2.fileCount) layout=\(t2.layout != nil)\n"
                    }
                } catch {
                    report += "ERR \(error.localizedDescription)\n"
                }
                try? report.write(toFile: base + "_repair.txt",
                                  atomically: true, encoding: .utf8)
            }
        }
        if args.contains("--bootadd") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard let t = ThemeLibrary.shared.themes.first else { return }
                let found = BootScanner.detect()
                var rep = "detected=\(found.count)\n"
                for e in found { rep += "  \(e.name) [\(e.kind)] -> \(e.iconStem)\n" }
                do {
                    let r = try addBootEntries(found, to: t)
                    rep += "added=\(r.added) layout=\(r.layoutUpdated)\n"
                    if let t2 = Theme(dir: t.dir) {
                        rep += "after icons=\(t2.icons.count)\n"
                        for ic in t2.icons { rep += "  \(ic.path) => \(ic.label)\n" }
                    }
                } catch {
                    rep += "ERR \(error.localizedDescription)\n"
                }
                try? rep.write(toFile: base + "_bootadd.txt",
                               atomically: true, encoding: .utf8)
            }
        }
        if let ni = args.firstIndex(of: "--newpreset"), ni + 1 < args.count {
            let pid = args[ni + 1]
            let preset = ThemePreset.all().first { $0.id == pid }
            var report = "presets=\(ThemePreset.all().map { $0.id }.joined(separator: ","))\n"
            do {
                let t = try makeTheme(name: "预设测试-\(pid)", preset: preset)
                report += "OK id=\(t.id) name=\(t.name) icons=\(t.icons.count) "
                    + "bg=\(t.background ?? "nil") layout=\(t.layout != nil) "
                    + "files=\(t.fileCount)\n"
                for ic in t.icons { report += "  icon \(ic.path) -> \(ic.label)\n" }
            } catch {
                report += "ERR \(error.localizedDescription)\n"
            }
            try? report.write(toFile: base + "_newpreset.txt", atomically: true, encoding: .utf8)
        }
        if args.contains("--design-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                if let row = row { self?.mainWindow?.debugSelect(row) }
                self?.mainWindow?.debugOpenDesign()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    guard let mw = self?.mainWindow else { return }
                    mw.debugDesignAddText(L("可视化编辑验证"))
                    mw.debugDesignMove(dx: 0.05, dy: -0.08)
                    mw.debugDesignResize(dw: 0.10, dh: 0.04)
                    mw.debugDesignFont("Helvetica Neue", size: 40)
                    mw.debugDesignPersist()
                    let dump = mw.debugDesignDump()
                    try? dump.write(toFile: base + "_design_layout.txt",
                                    atomically: true, encoding: .utf8)
                    mw.debugDesignExportPNG(to: base + "_design_export.png")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        guard let w = NSApp.windows.first(where: {
                            $0.title.hasPrefix("可视化设计")
                        }), let cv = w.contentView else { return }
                        w.displayIfNeeded()
                        cv.layoutSubtreeIfNeeded()
                        self?.snapshot(cv, to: base + "_design_test.png")
                    }
                }
            }
        }
        // AI 生成主题的素材格式验证：--aibuild
        // 直接构建一个 AI 主题，列出落盘文件，并用 ResourceValidator 校验
        // Background/Selected/Cursor/Dot/BtnFocus 是否为合规 ICNS。
        if args.contains("--aibuild") {
            var report = "ai build\n"
            do {
                let id = try AIThemeBuilder.build(AIThemeDesign())
                report += "theme=\(id)\n"
                let dir = Paths.themes.appendingPathComponent(id, isDirectory: true)
                let files = (try? FileManager.default.contentsOfDirectory(at: dir,
                             includingPropertiesForKeys: nil)) ?? []
                report += "png=\(files.filter { $0.pathExtension.lowercased() == "png" }.count)\n"
                report += "icns=\(files.filter { $0.pathExtension.lowercased() == "icns" }.count)\n"
                var invalid = 0
                for item in AIThemeRenderer.iconFiles(AIThemeDesign()) {
                    let stem = (item.file as NSString).deletingPathExtension
                    let u = dir.appendingPathComponent(stem + ".icns")
                    let v = ResourceValidator.validate(u, role: .image)
                    if !v.ok { invalid += 1 }
                    report += "\(stem): exists=\(FileManager.default.fileExists(atPath: u.path))"
                        + " valid=\(v.ok) \(v.reason)\n"
                }
                report += "invalidIcons=\(invalid)\n"
                let labels = files.filter { $0.pathExtension == "lbl" }.map(\.lastPathComponent).sorted()
                report += "labels=\(labels.joined(separator: ","))\n"
            } catch {
                report += "ERROR=\(error.localizedDescription)\n"
            }
            try? report.write(toFile: base + "_aibuild.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        // 上传背景适配验证：--aibgtest <图片路径>
        // 提取配色 -> 应用到一个设计 -> 写出壁纸 PNG 与配色报告。
        if let bi = args.firstIndex(of: "--aibgtest"), bi + 1 < args.count {
            let imgPath = args[bi + 1]
            var report = "ai bg test\nimage=\(imgPath)\n"
            if let pal = AIPaletteExtractor.extract(from: URL(fileURLWithPath: imgPath)) {
                report += "palette=\(pal.base.joined(separator: ","))\n"
                report += "accent=\(pal.accent) glow=\(pal.glow)\n"
                report += "meanLuma=\(String(format: "%.3f", pal.meanLuma))\n"
                var d = AIThemeDesign()
                d.customBackgroundURL = imgPath
                d.palette = pal.base; d.accent = pal.accent; d.glow = pal.glow
                if let wall = AIThemeRenderer.wallpaper(d) {
                    try? wall.write(to: URL(fileURLWithPath: base + "_aibg_wallpaper.png"), options: .atomic)
                    report += "wallpaperBytes=\(wall.count)\n"
                }
                if let prev = AIThemeRenderer.preview(d) {
                    let rep = NSBitmapImageRep(data: prev.tiffRepresentation ?? Data())
                    if let png = rep?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: base + "_aibg_preview.png"), options: .atomic)
                        report += "previewBytes=\(png.count)\n"
                    }
                }
            } else {
                report += "ERROR=extract failed\n"
            }
            try? report.write(toFile: base + "_aibgtest.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        // 修复被 GTA 背景污染的「森林 · 浮光」主题：--fixforestbg
        // 这些主题是本地引擎生成的，但 Background.icns 变成了 GTA 图。
        // 用同一个提示词 + 固定 seed 重新渲染真正的森林壁纸，逐个替换。
        if args.contains("--fixforestbg") {
            var report = "fix forest background\n"
            let fm = FileManager.default
            let ids = ["t_4ba62581", "t_c771e039", "t_60bbb0c1", "t_75791d87"]
            let d = AIThemeEngine.design(
                prompt: "雨后森林，苔绿与薄雾，同心光环", seed: 20261206)
            guard let wall = AIThemeRenderer.wallpaper(d) else {
                report += "ERROR wallpaper nil\n"
                try? report.write(toFile: base + "_fixforestbg.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
            let icns = try? ICNSConverter.icns(fromPNG: wall, size1x: (1600, 900), fit: .contain)
            report += "wallpaperBytes=\(wall.count) icnsBytes=\(icns?.count ?? 0)\n"
            if let data = icns {
                for id in ids {
                    let dir = Paths.themes.appendingPathComponent(id, isDirectory: true)
                    let dst = dir.appendingPathComponent("Background.icns")
                    guard fm.fileExists(atPath: dir.path) else {
                        report += "\(id): MISSING\n"; continue
                    }
                    let bak = dir.appendingPathComponent("Background.icns.gta-bak")
                    if !fm.fileExists(atPath: bak.path) { try? fm.copyItem(at: dst, to: bak) }
                    do {
                        try data.write(to: dst, options: .atomic)
                        report += "\(id): OK \(data.count)\n"
                    } catch {
                        report += "\(id): ERROR \(error.localizedDescription)\n"
                    }
                }
            }
            try? report.write(toFile: base + "_fixforestbg.txt", atomically: true, encoding: .utf8)
            print(report)
            exit(0)
        }
        // Magpie 模型读取验证：--magpiemodels
        // 直接访问本机 Magpie 网关的 /v1/models，验证预设地址与解析逻辑。
        if args.contains("--magpiemodels") {
            var s = AISettings()
            s.baseURL = "http://127.0.0.1:3425/v1"
            s.model = "copilot/auto"
            var report = "magpie models\nbase=\(s.baseURL)\n"
            let sem = DispatchSemaphore(value: 0)
            AIThemeEngine.fetchModels(settings: s) { result in
                switch result {
                case .success(let ids):
                    report += "count=\(ids.count)\n"
                    report += "first=\(ids.prefix(8).joined(separator: ","))\n"
                    report += "hasDefault=\(ids.contains("copilot/auto"))\n"
                case .failure(let e):
                    report += "ERROR=\(e.localizedDescription)\n"
                }
                sem.signal()
            }
            if sem.wait(timeout: .now() + 20) == .timedOut {
                report += "ERROR=timeout\n"
            }
            try? report.write(toFile: base + "_magpiemodels.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        // 模型连通性验证：--magpietest [模型名]
        // 走设置面板「测试模型」按钮背后的同一段 AIThemeEngine.testModel。
        if args.contains("--magpietest") {
            var s = AISettings()
            s.baseURL = "http://127.0.0.1:3425/v1"
            s.model = "copilot/auto"
            if let ti = args.firstIndex(of: "--magpietest"), ti + 1 < args.count,
               !args[ti + 1].hasPrefix("--") {
                s.model = args[ti + 1]
            }
            var report = "magpie model test\nbase=\(s.baseURL)\nmodel=\(s.model)\n"
            let sem = DispatchSemaphore(value: 0)
            AIThemeEngine.testModel(settings: s) { result in
                switch result {
                case .success(let preview):
                    report += "RESULT=success\npreview=\(preview)\n"
                case .failure(let e):
                    report += "RESULT=failure\nERROR=\(e.localizedDescription)\n"
                }
                sem.signal()
            }
            if sem.wait(timeout: .now() + 30) == .timedOut {
                report += "RESULT=timeout\n"
            }
            try? report.write(toFile: base + "_magpietest.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        // 大模型设置面板布局验证：--aisettings
        if args.contains("--aisettings") {
            var s = AISettings()
            s.enabled = true
            s.baseURL = "http://127.0.0.1:3425/v1"
            s.model = "copilot/auto"
            let panel = AISettingsPanel(frame: NSRect(x: 0, y: 0, width: 400, height: 238))
            panel.configure(s)
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 238),
                                styleMask: [.titled], backing: .buffered, defer: false)
            host.contentView = panel
            host.displayIfNeeded()
            // Let the automatic /models request finish before snapshotting.
            RunLoop.main.run(until: Date().addingTimeInterval(2.0))
            panel.layoutSubtreeIfNeeded()
            dump(panel, to: base + "_aisettings.txt")
            snapshot(panel, to: base + "_aisettings.png")
            exit(0)
        }
        // Rotation logic self-test: --rotationlogic <base>
        if args.contains("--rotationlogic") {
            var report = ""
            let tmp = URL(fileURLWithPath: base + "_rotation_store.json")
            try? FileManager.default.removeItem(at: tmp)
            let store = RotationStore(dataURL: tmp)
            var s = RotationSettings()
            s.enabled = true
            s.themeIds = ["t_a", "t_b", "t_c"]
            s.index = 0
            s.device = "disk0s1"
            s.mountPoint = "/Volumes/EFI"
            store.replace(s)
            let r1 = RotationStore(dataURL: tmp)
            report += "RELOAD_ENABLED=\(r1.settings.enabled)\n"
            report += "RELOAD_IDS=\(r1.settings.themeIds.joined(separator: ","))\n"
            // Pure index progression on a detached store (never touch the
            // singleton so the self-test cannot pollute real rotation.json).
            var probe = r1.settings
            let pool = ThemeLibrary.shared.themes
            var order: [String] = []
            for _ in 0..<4 {
                let i = ((probe.index % probe.themeIds.count) + probe.themeIds.count) % probe.themeIds.count
                let id = probe.themeIds[i]
                if let t = pool.first(where: { $0.id == id }) { order.append(t.id) }
                probe.index = (probe.index + 1) % probe.themeIds.count
            }
            report += "ORDER=\(order.joined(separator: "->"))\n"
            report += "INDEX_AFTER_4=\(probe.index)\n"
            report += "BOOT_TOKEN_NONEMPTY=\(!RotationEngine.bootToken().isEmpty)\n"
            report += "PLIST_LABEL=\(RotationLaunchAgent.label)\n"
            report += "PLIST_PATH=\(RotationLaunchAgent.plistURL.path)\n"
            try? report.write(toFile: base + "_rotationlogic.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        // Boot rotation settings panel layout verification: --rotation
        if args.contains("--rotation") {
            let panel = RotationRootView(frame: NSRect(x: 0, y: 0, width: 640, height: 860))
            // Populate representative text so the snapshot shows real layout.
            panel.enableChk.state = .on
            panel.intro.stringValue = """
            开启后会在每次开机时自动把下一个主题写入 EFI，重启后生效。\
            需要管理员授权，并且会先自动备份现有 Resources 与 config.plist。
            """
            panel.launchStatus.stringValue = L("登录项：未启用")
            panel.partitionInfo.stringValue = "disk0s1\n/Volumes/EFI"
            panel.stateInfo.stringValue = """
            轮放主题：3 套
            下一个主题：晨光双音
            上次轮放：2026-12-06 08:30:00 · 极简清脆
            登录项：未启用
            """
            panel.footer.stringValue = """
            同一开机周期内只会轮放一次；关闭开关会同时移除登录项，不再自动启动。\
            写入失败不会推进顺序，下次开机仍会重试同一个主题。
            """
            panel.layoutSubtreeIfNeeded()
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 860),
                                styleMask: [.titled], backing: .buffered, defer: false)
            host.contentView = panel
            host.displayIfNeeded()
            panel.layoutSubtreeIfNeeded()
            dump(panel, to: base + "_rotation.txt")
            snapshot(panel, to: base + "_rotation.png")
            exit(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
            guard let self = self, let w = self.mainWindow?.window else { return }
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            if let row = row { self.mainWindow?.debugSelect(row) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard let cv = w.contentView else { return }
                cv.window?.displayIfNeeded()
                cv.layoutSubtreeIfNeeded()
                self.dump(cv, to: base + ".txt")
                self.snapshot(cv, to: base + ".png")
            }
        }
    }

    private func dump(_ view: NSView, to path: String, depth: Int = 0) {
        var lines: [String] = []
        func walk(_ v: NSView, _ d: Int) {
            let f = v.frame
            lines.append(String(repeating: "  ", count: d) +
                "\(type(of: v)) frame=\(Int(f.origin.x)),\(Int(f.origin.y)) \(Int(f.width))x\(Int(f.height))" +
                " hidden=\(v.isHidden) layer=\(v.wantsLayer)")
            for s in v.subviews { walk(s, d + 1) }
        }
        walk(view, depth)
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func snapshot(_ view: NSView, to path: String) {
        let b = view.bounds
        guard b.width > 1, b.height > 1,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(b.width), pixelsHigh: Int(b.height),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = b.size
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
            NSBezierPath(rect: b).fill()
            view.cacheDisplay(in: b, to: rep)
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// If the app was killed or crashed during an EFI write, tell the user
    /// before offering more write actions. The state file is a诊断记录 only —
    /// actual rollback points remain on the EFI volume and in the backup list.
    private func showPendingEFIWriteRecoveryIfNeeded() {
        let pending = EFIWriteCoordinator.pendingRecoveries()
        guard !pending.isEmpty else { return }
        let detail = pending.prefix(3).map { s in
            "• \(s.operation.label) · \(s.phase.rawValue) · \(s.updatedAt)\n  \(s.device) \(s.mountPoint)"
        }.joined(separator: "\n")
        let a = NSAlert()
        a.messageText = L("检测到未完成的 EFI 写入")
        a.informativeText = "上次写入没有走到读回验证，无法确认 EFI 当前状态。请先用备份列表检查 / 恢复，再继续写入。\n\n"
            + detail + (pending.count > 3 ? "\n\n还有 \(pending.count - 3) 条记录" : "")
        a.alertStyle = .warning
        a.addButton(withTitle: L("知道了"))
        a.addButton(withTitle: L("打开状态目录"))
        a.addButton(withTitle: L("我已检查，清除提示"))

        func handle(_ r: NSApplication.ModalResponse) {
            if r == .alertSecondButtonReturn {
                NSWorkspace.shared.open(Paths.efiOps)
            } else if r == .alertThirdButtonReturn {
                EFIWriteCoordinator.clearAllPending()
            }
        }
        if let w = mainWindow?.window {
            a.beginSheetModal(for: w, completionHandler: handle)
        } else {
            handle(a.runModal())
        }
    }

    // MARK: - 应用内更新

    @objc func checkUpdateAction(_ sender: Any?) {
        AppUpdater.shared.check(manual: true)
    }

    @objc func switchUpdateChannel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let ch = UpdateChannel(rawValue: raw) else { return }
        AppUpdater.channel = ch
        // 刷新勾选状态
        if let menu = sender.menu {
            for item in menu.items {
                item.state = (item.representedObject as? String) == raw ? .on : .off
            }
        }
    }

    private func buildMenu() {
        let menu = NSMenu()

        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: L("关于 OC Theme Studio"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: L("检查更新…"), action: #selector(checkUpdateAction(_:)), keyEquivalent: ""))
        let channelItem = NSMenuItem(title: L("更新通道"), action: nil, keyEquivalent: "")
        let channelMenu = NSMenu()
        for ch in [UpdateChannel.server, UpdateChannel.github] {
            let mi = NSMenuItem(title: L(ch.label), action: #selector(switchUpdateChannel(_:)), keyEquivalent: "")
            mi.representedObject = ch.rawValue
            mi.state = AppUpdater.channel == ch ? .on : .off
            channelMenu.addItem(mi)
        }
        channelItem.submenu = channelMenu
        appMenu.addItem(channelItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("隐藏 OC Theme Studio"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: L("退出 OC Theme Studio"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenu.addItem(quit)

        let fileItem = NSMenuItem()
        menu.addItem(fileItem)
        let fileMenu = NSMenu(title: L("文件"))
        fileItem.submenu = fileMenu
        fileMenu.addItem(NSMenuItem(title: L("导入主题包…"), action: #selector(importZip(_:)), keyEquivalent: "o"))
        fileMenu.addItem(NSMenuItem(title: L("导入文件夹…"), action: #selector(importFolder(_:)), keyEquivalent: "O"))
        fileMenu.addItem(.separator())
        fileMenu.addItem(NSMenuItem(title: L("编辑选中主题…"), action: #selector(editTheme(_:)), keyEquivalent: "e"))
        fileMenu.addItem(NSMenuItem(title: L("可视化设计…"), action: #selector(designTheme(_:)), keyEquivalent: "d"))
        fileMenu.addItem(NSMenuItem(title: L("重命名主题…"), action: #selector(renameThemeAction(_:)), keyEquivalent: ""))
        fileMenu.addItem(NSMenuItem(title: L("修复主题目录"), action: #selector(repairThemeAction(_:)), keyEquivalent: ""))
        fileMenu.addItem(NSMenuItem(title: L("识别系统启动项…"), action: #selector(bootScanAction(_:)), keyEquivalent: "b"))
        fileMenu.addItem(NSMenuItem(title: L("新建主题…"), action: #selector(newTheme(_:)), keyEquivalent: "n"))
        fileMenu.addItem(NSMenuItem(title: L("移除选中主题"), action: #selector(removeTheme(_:)), keyEquivalent: "\u{8}"))
        fileMenu.addItem(.separator())
        fileMenu.addItem(NSMenuItem(title: L("图片转 ICNS…"), action: #selector(convertImage(_:)), keyEquivalent: "i"))
        fileMenu.addItem(NSMenuItem(title: L("重新扫描 EFI"), action: #selector(scanEFI(_:)), keyEquivalent: "r"))
        fileMenu.addItem(.separator())
        fileMenu.addItem(NSMenuItem(title: L("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))

        let toolsItem = NSMenuItem()
        menu.addItem(toolsItem)
        let toolsMenu = NSMenu(title: L("工具"))
        toolsItem.submenu = toolsMenu
        toolsMenu.addItem(NSMenuItem(title: L("AI 一键生成主题…"), action: #selector(openAIThemeMenu(_:)), keyEquivalent: "g"))
        toolsMenu.addItem(NSMenuItem(title: L("图标 / 壁纸素材库…"), action: #selector(openAssetLibraryMenu(_:)), keyEquivalent: "k"))
        toolsMenu.addItem(NSMenuItem(title: L("真实 QEMU 引导…"), action: #selector(openBootSimMenu(_:)), keyEquivalent: ""))
        toolsMenu.addItem(NSMenuItem(title: L("主题商店…"), action: #selector(openStoreMenu(_:)), keyEquivalent: ""))
        toolsMenu.addItem(NSMenuItem(title: L("开机主题轮放…"), action: #selector(openRotationMenu(_:)), keyEquivalent: ""))
        // App chrome theme switcher (Aero / macOS 26)
        let themeItem = NSMenuItem(title: L("外观主题"), action: nil, keyEquivalent: "")
        let themeMenu = NSMenu()
        for kind in AppThemeKind.allCases {
            let mi = NSMenuItem(title: L(kind.label), action: #selector(switchAppTheme(_:)), keyEquivalent: "")
            mi.representedObject = kind.rawValue
            mi.state = AppTheme.shared.current == kind ? .on : .off
            themeMenu.addItem(mi)
        }
        themeItem.submenu = themeMenu
        toolsMenu.addItem(themeItem)
        // Interface language switcher (follow system / zh / ja / ko / en)
        let langItem = NSMenuItem(title: L("语言"), action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        for lang in AppLanguage.allCases {
            let mi = NSMenuItem(title: LName(lang), action: #selector(switchAppLanguage(_:)), keyEquivalent: "")
            mi.representedObject = lang.rawValue
            mi.state = L10n.shared.setting == lang ? .on : .off
            langMenu.addItem(mi)
        }
        langItem.submenu = langMenu
        toolsMenu.addItem(langItem)
        toolsMenu.addItem(NSMenuItem.separator())
        toolsMenu.addItem(NSMenuItem(title: L("批量删除主题…"), action: #selector(openBatchDeleteMenu(_:)), keyEquivalent: ""))

        let helpItem = NSMenuItem()
        menu.addItem(helpItem)
        let helpMenu = NSMenu(title: L("帮助"))
        helpItem.submenu = helpMenu
        helpMenu.addItem(NSMenuItem(title: L("使用说明"), action: #selector(showHelp(_:)), keyEquivalent: "?"))

        NSApp.mainMenu = menu
        // Actions target the delegate (responder chain reaches it).
        for item in menu.items {
            for sub in item.submenu?.items ?? [] {
                if sub.action != nil && sub.target == nil,
                   sub.action != #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                   sub.action != #selector(NSApplication.hide(_:)),
                   sub.action != #selector(NSApplication.terminate(_:)),
                   sub.action != #selector(NSWindow.performClose(_:)) {
                    sub.target = self
                }
            }
        }
    }

    @objc func importZip(_ sender: Any?) { mainWindow?.chooseZip() }
    @objc func importFolder(_ sender: Any?) { mainWindow?.chooseFolder() }
    @objc func scanEFI(_ sender: Any?) { mainWindow?.scanEFI() }
    @objc func removeTheme(_ sender: Any?) { mainWindow?.removeSelectedTheme() }
    @objc func editTheme(_ sender: Any?) { mainWindow?.editSelectedTheme() }
    @objc func designTheme(_ sender: Any?) { mainWindow?.openDesignEditor() }
    @objc func renameThemeAction(_ sender: Any?) { mainWindow?.renameSelectedTheme() }
    @objc func repairThemeAction(_ sender: Any?) { mainWindow?.repairSelectedTheme() }
    @objc func bootScanAction(_ sender: Any?) { mainWindow?.scanBootEntries() }
    @objc func newTheme(_ sender: Any?) { mainWindow?.makeNewTheme() }
    @objc func showHelp(_ sender: Any?) { mainWindow?.showHelp() }
    @objc func convertImage(_ sender: Any?) { mainWindow?.openICNSConverter() }
    @objc func openBootSimMenu(_ sender: Any?) { mainWindow?.openBootSim() }
    @objc func openStoreMenu(_ sender: Any?) { mainWindow?.openStore() }
    @objc func openBatchDeleteMenu(_ sender: Any?) { mainWindow?.openBatchDelete() }
    @objc func openAssetLibraryMenu(_ sender: Any?) { mainWindow?.openAssetLibrary() }
    @objc func openAIThemeMenu(_ sender: Any?) { mainWindow?.openAIThemeGenerator() }
    @objc func openRotationMenu(_ sender: Any?) { mainWindow?.openRotationSettings() }

    /// Switch the app's chrome theme. The visual palette is read at view-build
    /// time, so the main window is rebuilt to apply it everywhere at once.
    @objc func switchAppTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let kind = AppThemeKind(rawValue: raw) else { return }
        guard kind != AppTheme.shared.current else { return }
        AppTheme.shared.set(kind)
        // Reflect checkmarks immediately.
        if let menu = sender.menu {
            for item in menu.items {
                item.state = (item.representedObject as? String) == raw ? .on : .off
            }
        }
        rebuildMainWindowForThemePublic()
    }

    /// Switch the interface language. Like the chrome theme, captions are
    /// resolved when views are built, so the main window is rebuilt.
    @objc func switchAppLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = AppLanguage(rawValue: raw) else { return }
        guard lang != L10n.shared.setting else { return }
        L10n.shared.set(lang)
        if let menu = sender.menu {
            for item in menu.items {
                item.state = (item.representedObject as? String) == raw ? .on : .off
            }
        }
        rebuildMainWindowForThemePublic()
    }

    func rebuildMainWindowForThemePublic() {
        // MainWindowController.setup() reloads state.json (themeId, options)
        // and rescans EFI, so a fresh controller restores the working context.
        mainWindow?.window?.close()
        mainWindow = nil
        let controller = MainWindowController()
        mainWindow = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Forward a store-downloaded theme to the main window's apply flow.
    func applyThemeFromStore(_ theme: Theme) {
        mainWindow?.applyThemeFromStore(theme)
    }

    /// 商店上传：从主窗口当前选中的 EFI 分区生成脱敏配置包。
    func exportEFIConfigPackageForStore() throws -> URL {
        guard let w = mainWindow else { throw AppError.message("主窗口未就绪") }
        return try w.exportEFIConfigPackageForStore()
    }

    /// 商店下载：把 EFI 配置包交给主窗口，按用户所选分区安装。
    func installEFIConfigPackage(_ zip: URL) {
        mainWindow?.installEFIConfigPackage(zip)
    }
}
