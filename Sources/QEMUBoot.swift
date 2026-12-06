import AppKit
import Darwin

// MARK: - Real QEMU boot preview
//
// The old BootSimWindow drew a fake POST screen and a fake picker with AppKit.
// This module replaces it with a real OpenCore boot inside QEMU:
//
//   * copy the bundled read-only EFI base into a temporary scratch directory
//   * overlay the currently selected theme into PickerVariant's image folder
//   * rewrite only the VM copy of config.plist (never the mounted real EFI)
//   * expose that directory to QEMU through the `fat:rw:` block driver
//   * launch the bundled QEMU with an OVMF firmware and a Cocoa display
//
// No administrator privileges and no writes to /Volumes/EFI are involved.

private enum QEMUPath {
    static func resources() -> (qemu: URL, firmware: URL, efiBase: URL)? {
        let fm = FileManager.default
        // Bundled layout: Contents/Resources/QEMU/{bin,share,efi-base}.
        // Development layout: <project>/qemu-fa506iv/{install/{bin,share},efi-base}.
        var roots: [(install: URL, efi: URL)] = []
        if let bundle = Bundle.main.resourceURL {
            let base = bundle.appendingPathComponent("QEMU", isDirectory: true)
            roots.append((base, base))
        }
        let dev = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("WorkBuddy AI/opencore主题/qemu-fa506iv",
                                    isDirectory: true)
        roots.append((dev.appendingPathComponent("install", isDirectory: true), dev))

        for root in roots {
            let qemu = root.install.appendingPathComponent("bin/qemu-system-x86_64")
            let fw = root.install.appendingPathComponent("share/qemu/edk2-x86_64-code.fd")
            let efi = root.efi.appendingPathComponent("efi-base", isDirectory: true)
            guard fm.isExecutableFile(atPath: qemu.path),
                  fm.fileExists(atPath: fw.path),
                  fm.fileExists(atPath: efi.appendingPathComponent("EFI/OC/config.plist").path)
            else { continue }
            return (qemu, fw, efi)
        }
        return nil
    }
}

// MARK: - Auto-detected host capabilities
//
// Earlier builds hard-coded -smp 8, -m 16384 and a 1920x1080 OpenCore
// framebuffer. On a machine with less RAM, or a laptop screen below 1080p,
// QEMU either refuses to start or opens a window outside the visible area.
// Detect the real host once per session and derive safe values instead.
struct HostCaps {
    let logicalCPU: Int
    let memoryMB: Int
    let width: Int
    let height: Int
    let translated: Bool
    let summary: String

    static func detect() -> HostCaps {
        var mem: UInt64 = 0
        var memLen = MemoryLayout<UInt64>.size
        let memOK = sysctlbyname("hw.memsize", &mem, &memLen, nil, 0) == 0
        let totalMB = memOK ? Int(mem / (1024 * 1024)) : 4096
        // TCG emulation is memory-hungry but never needs more than half the
        // host RAM; keep at least 2 GB so OpenCanopy has room to render.
        let vmMB = max(2048, min(totalMB / 2, 8192))

        let cpu = max(2, min(ProcessInfo.processInfo.processorCount, 8))

        // Fit the framebuffer inside the visible screen with a small margin,
        // round down to even numbers and keep 16:9. Some OVMF modes dislike
        // odd dimensions, and a 1080p framebuffer overflows a 1366x768 panel.
        let f = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)
        var w = max(800, min(Int(f.width) - 80, 1920)) / 2 * 2
        var h = max(600, min(Int(f.height) - 100, 1080)) / 2 * 2
        if w * 9 > h * 16 { w = h * 16 / 9 / 2 * 2 }
        else { h = w * 9 / 16 / 2 * 2 }

        // A x86_64 binary on Apple Silicon runs through Rosetta 2. Software
        // emulation still works there, but flag it so the UI can explain why
        // the window is slow instead of looking like a hang.
        var tr: Int32 = 0
        var trLen = MemoryLayout<Int32>.size
        let translated = sysctlbyname("sysctl.proc_translated", &tr, &trLen, nil, 0) == 0 && tr == 1

        let summary = "\(cpu) 核 · \(vmMB / 1024) GB · \(w)×\(h)"
            + (translated ? L(" · Rosetta 转译（偏慢属正常）") : "")
        return HostCaps(logicalCPU: cpu, memoryMB: vmMB, width: w, height: h,
                        translated: translated, summary: summary)
    }
}

private func qemuIsDir(_ url: URL) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
}

/// Return both the UEFI path form (`Vendor\Variant`) and the on-disk form
/// (`Vendor/Variant`). Mirrors EFIKit.variantLayout but stays local so the VM
/// preview cannot accidentally mutate real EFI state.
private func qemuVariant(_ raw: String, fallback: String) -> (config: String, relative: String) {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { s = fallback }
    if s.isEmpty { s = "Acidanthera/GoldenGate" }
    s = s.replacingOccurrences(of: "\\", with: "/")
    var parts = s.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    parts = parts.filter { $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
    if parts.isEmpty { parts = ["Acidanthera", "GoldenGate"] }
    if parts.count == 1 {
        if parts[0].lowercased() == "auto" {
            return ("Auto", "Acidanthera/GoldenGate")
        }
        parts.insert("Acidanthera", at: 0)
    }
    return (parts.joined(separator: "\\"), parts.joined(separator: "/"))
}

private func qemuCopyDir(from: URL, to: URL) throws {
    let fm = FileManager.default
    guard qemuIsDir(from) else { throw AppError.message("QEMU EFI 基底缺失：\(from.path)") }
    if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
    try fm.copyItem(at: from, to: to)
}

private func qemuCopyFile(from: URL, to: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
    if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
    try fm.copyItem(at: from, to: to)
}

private func qemuEnsureDriver(_ name: String, in plist: inout [String: Any]) {
    var uefi = plist["UEFI"] as? [String: Any] ?? [:]
    var drivers = uefi["Drivers"] as? [Any] ?? []
    var found = false
    for i in drivers.indices {
        if let s = drivers[i] as? String, s.lowercased() == name.lowercased() {
            found = true
        } else if var d = drivers[i] as? [String: Any],
                  (d["Path"] as? String ?? "").lowercased() == name.lowercased() {
            d["Enabled"] = true
            drivers[i] = d
            found = true
        }
    }
    if !found { drivers.append(name) }
    uefi["Drivers"] = drivers
    plist["UEFI"] = uefi
}

struct QEMUBootPrepared {
    let themeName: String
    let variant: String
    let qemu: URL
    let firmware: URL
    let workDir: URL
    let serialLog: URL
    let stderrLog: URL
    let monitorSocket: String
    let caps: HostCaps
    let windowsDisk: URL
}

final class QEMUBootSession {
    let prepared: QEMUBootPrepared
    private var process: Process?
    private var stderrPipe: Pipe?
    private var stderrHandle: FileHandle?
    var onExit: ((Int32) -> Void)?

    static func prepare(theme: Theme) throws -> QEMUBootPrepared {
        let fm = FileManager.default
        guard let res = QEMUPath.resources() else {
            throw AppError.message("找不到内置 QEMU。请确认应用内 Resources/QEMU 完整，或本机 qemu-fa506iv 目录存在。")
        }
        try fm.createDirectory(at: Paths.scratch, withIntermediateDirectories: true)
        let work = Paths.scratch.appendingPathComponent("qemu_\(UUID().uuidString)",
                                                        isDirectory: true)
        try qemuCopyDir(from: res.efiBase, to: work)

        // OpenCore 每个文件系统只注册一个 predefined 启动项：同一个 FAT 卷里
        // 先找到 macOS 的 boot.efi 后就不会再看 Windows 的 bootmgfw.efi。
        // 因此 EFI 盘放 macOS 占位，另挂一块独立 FAT 盘放 Windows 占位，
        // 两个条目都能出现在 OpenCanopy 里，主题的 Apple/Windows 图标才会显示。
        let bootEFI = work.appendingPathComponent("EFI/BOOT/BOOTx64.efi")
        let macBoot = work.appendingPathComponent("System/Library/CoreServices/boot.efi")
        if fm.fileExists(atPath: bootEFI.path) {
            try qemuCopyFile(from: bootEFI, to: macBoot)
        }
        let winDisk = work.deletingLastPathComponent()
            .appendingPathComponent("qemu_win_\(UUID().uuidString)", isDirectory: true)
        let winLoader = winDisk.appendingPathComponent("EFI/Microsoft/Boot/bootmgfw.efi")
        try qemuCopyFile(from: bootEFI, to: winLoader)

        let cfg = work.appendingPathComponent("EFI/OC/config.plist")
        guard let cfgData = try? Data(contentsOf: cfg),
              var plist = plistRead(cfgData) else {
            throw AppError.message("QEMU EFI 基底的 config.plist 无法解析")
        }
        var misc = plist["Misc"] as? [String: Any] ?? [:]
        var boot = misc["Boot"] as? [String: Any] ?? [:]
        let baseVariant = boot["PickerVariant"] as? String ?? ""
        let target = qemuVariant(theme.pickerVariant, fallback: baseVariant)
        boot["PickerMode"] = "External"
        boot["PickerVariant"] = target.config
        boot["ShowPicker"] = true
        misc["Boot"] = boot
        plist["Misc"] = misc

        // The VM's HDA controller sits at a different PCI path than the real
        // FA506IV. Clearing the device path lets AudioDxe auto-select it; this
        // only affects the temporary VM copy.
        var uefi = plist["UEFI"] as? [String: Any] ?? [:]
        var output = uefi["Output"] as? [String: Any] ?? [:]
        // The stock VM config uses Resolution=Max, which makes OpenCanopy pick
        // 2560x1600 and opens a QEMU window larger than the host screen.
        // Derive from the current display so a 768p laptop is not overflowed.
        let caps = HostCaps.detect()
        output["Resolution"] = "\(caps.width)x\(caps.height)"
        uefi["Output"] = output
        var audio = uefi["Audio"] as? [String: Any] ?? [:]
        audio["AudioSupport"] = true
        audio["AudioDevice"] = ""
        audio["PlayChime"] = "Enabled"
        uefi["Audio"] = audio
        plist["UEFI"] = uefi
        qemuEnsureDriver("OpenCanopy.efi", in: &plist)
        qemuEnsureDriver("AudioDxe.efi", in: &plist)
        let xml = try PropertyListSerialization.data(fromPropertyList: plist,
                                                     format: .xml, options: 0)
        try xml.write(to: cfg, options: .atomic)

        let imageRoot = work.appendingPathComponent("EFI/OC/Resources/Image",
                                                    isDirectory: true)
        let baseLayout = qemuVariant(baseVariant, fallback: "")
        let baseImage = imageRoot.appendingPathComponent(baseLayout.relative,
                                                         isDirectory: true)
        let targetImage = imageRoot.appendingPathComponent(target.relative,
                                                           isDirectory: true)
        if baseImage.standardizedFileURL != targetImage.standardizedFileURL,
           qemuIsDir(baseImage), !qemuIsDir(targetImage) {
            // copyItem requires the destination parent to exist already.
            try fm.createDirectory(at: targetImage.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try qemuCopyDir(from: baseImage, to: targetImage)
        }
        try fm.createDirectory(at: targetImage, withIntermediateDirectories: true)

        let resources = work.appendingPathComponent("EFI/OC/Resources", isDirectory: true)
        let buckets: [(String, String, URL, ResourceValidator.ResourceRole)] = [
            ("image", "Image", targetImage, .image),
            ("font", "Font", resources.appendingPathComponent("Font", isDirectory: true), .font),
            ("label", "Label", resources.appendingPathComponent("Label", isDirectory: true), .label),
            ("sound", "Audio", resources.appendingPathComponent("Audio", isDirectory: true), .audio),
        ]
        // Keep temporary resize artefacts outside the directory exposed to
        // QEMU as a FAT volume, so OpenCore never sees stray files.
        let resizeDir = Paths.scratch.appendingPathComponent(
            "qemu_resize_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: resizeDir, withIntermediateDirectories: true)

        for (key, _, dest, role) in buckets {
            var seen = Set<String>()
            let rels = theme.installList(key).filter { seen.insert($0).inserted }
            for rel in rels {
                guard let src = theme.url(rel),
                      src.pathExtension.lowercased() != "json" else { continue }
                var verdict = ResourceValidator.validate(src, role: role)
                var actual = src
                if !verdict.ok, role == .image {
                    let out = resizeDir.appendingPathComponent(
                        "resized_\(UUID().uuidString).icns")
                    if (try? ICNSConverter.convert(source: src, to: out,
                                                   spec: .icon, fit: .contain)) != nil {
                        let after = ResourceValidator.validate(out, role: .image)
                        if after.ok { actual = out; verdict = after }
                    }
                }
                guard verdict.ok else { continue }
                try qemuCopyFile(from: actual,
                                 to: dest.appendingPathComponent(src.lastPathComponent))
            }
        }

        // 主题通常只备了 Tool / ResetNVRAM 这类通用图标；OpenCanopy 按条目类型
        // 还会找 ExtTool / ExtResetNVRAM / OpticalDrive / Other，缺了就只剩文字。
        CanopyIconFallback.fill(in: targetImage)

        let serial = work.appendingPathComponent("opencore-serial.log")
        let stderr = work.appendingPathComponent("qemu-stderr.log")
        fm.createFile(atPath: serial.path, contents: nil)
        fm.createFile(atPath: stderr.path, contents: nil)
        let monitor = "/tmp/ocqemu_\(UUID().uuidString.prefix(8)).sock"
        if fm.fileExists(atPath: monitor) { try? fm.removeItem(atPath: monitor) }

        return QEMUBootPrepared(themeName: theme.name, variant: target.config,
                                qemu: res.qemu, firmware: res.firmware, workDir: work,
                                serialLog: serial, stderrLog: stderr,
                                monitorSocket: monitor, caps: caps,
                                windowsDisk: winDisk)
    }

    init(prepared: QEMUBootPrepared) throws {
        self.prepared = prepared
        let audio = ProcessInfo.processInfo.environment["OC_QEMU_AUDIO"] ?? "none"
        let p = Process()
        p.executableURL = prepared.qemu
        p.arguments = [
            "-name", "OC Theme Studio - \(prepared.themeName)",
            "-machine", "q35,accel=tcg",
            "-cpu", "max",
            "-smp", "\(prepared.caps.logicalCPU),sockets=1,cores=\(prepared.caps.logicalCPU),threads=1",
            "-m", "\(prepared.caps.memoryMB)",
            "-drive", "if=pflash,format=raw,unit=0,file=\(prepared.firmware.path),readonly=on",
            "-drive", "file=fat:rw:\(prepared.workDir.path),format=raw,if=ide,index=0,media=disk",
            "-drive", "file=fat:rw:\(prepared.windowsDisk.path),format=raw,if=ide,index=1,media=disk",
            "-boot", "order=d",
            "-audiodev", "\(audio),id=audio0",
            "-serial", "file:\(prepared.serialLog.path)",
            "-device", "ich9-intel-hda",
            "-device", "hda-duplex,audiodev=audio0",
            "-usb",
            "-device", "usb-kbd",
            "-device", "usb-mouse",
            "-vga", "std",
            "-display", "cocoa,zoom-to-fit=on",
            "-monitor", "unix:\(prepared.monitorSocket),server,nowait",
            "-net", "none",
        ]
        let pipe = Pipe()
        p.standardError = pipe
        p.standardOutput = nil
        try p.run()
        process = p
        stderrPipe = pipe
        stderrHandle = pipe.fileHandleForReading
        let log = prepared.stderrLog
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            try? data.write(to: log, options: .atomic)
            DispatchQueue.main.async { self?.stderrHandle = nil; self?.stderrPipe = nil }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            DispatchQueue.main.async {
                self?.stderrHandle = nil
                self?.stderrPipe = nil
                self?.onExit?(code)
            }
        }
    }

    var isRunning: Bool { process?.isRunning ?? false }

    func stop() {
        guard let p = process, p.isRunning else { return }
        p.terminate()
    }
}

// MARK: - Status window

private func qemuAutoStart() -> Bool {
    (jsonRead(Paths.state)?["autoBootSim"] as? Bool) ?? false
}

private func setQEMUAutoStart(_ on: Bool) {
    var obj = jsonRead(Paths.state) ?? [:]
    obj["autoBootSim"] = on
    try? jsonWrite(obj, to: Paths.state)
}

final class QEMUBootView: NSView {
    override var isFlipped: Bool { true }

    let heading = UI.label("真实 QEMU 引导", size: 18, weight: .bold)
    let themeLine = UI.label("主题：—", size: 12, weight: .medium)
    let status = UI.label("尚未启动", size: 12, weight: .semibold)
    let detail = UI.label("", size: 11, color: .secondaryLabelColor)
    let spinner = NSProgressIndicator()
    let startBtn = UI.button("▶ 启动真实 QEMU", height: 30, accent: true)
    let stopBtn = UI.button("■ 停止", height: 30)
    let logBtn = UI.button("打开 OpenCore 日志", height: 26)
    let dirBtn = UI.button("打开临时 EFI", height: 26)
    let autoChk = UI.checkbox("下次启动软件时自动运行真实 QEMU", on: qemuAutoStart())
    let foot = UI.label("使用内置 QEMU + OVMF 软件模拟，OpenCore / OpenCanopy 真实启动。临时 EFI 副本不会写入真机 EFI。",
                        size: 10.5, color: .tertiaryLabelColor)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for v in [heading, themeLine, status, detail, spinner, startBtn, stopBtn,
                  logBtn, dirBtn, autoChk, foot] as [NSView] { addSubview(v) }
        detail.lineBreakMode = .byWordWrapping
        detail.maximumNumberOfLines = 8
        foot.lineBreakMode = .byWordWrapping
        foot.maximumNumberOfLines = 3
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.isHidden = true
        autoChk.target = self
        autoChk.action = #selector(toggleAuto)
        stopBtn.isEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    @objc private func toggleAuto() { setQEMUAutoStart(autoChk.state == .on) }

    override func layout() {
        super.layout()
        let pad: CGFloat = 20
        let w = bounds.width - pad * 2
        heading.frame = NSRect(x: pad, y: 18, width: w, height: 24)
        themeLine.frame = NSRect(x: pad, y: 48, width: w, height: 18)
        status.frame = NSRect(x: pad, y: 72, width: w - 30, height: 18)
        spinner.frame = NSRect(x: bounds.width - pad - 18, y: 72, width: 18, height: 18)
        detail.frame = NSRect(x: pad, y: 100, width: w, height: 118)
        startBtn.frame = NSRect(x: pad, y: 232, width: (w - 10) / 2, height: 30)
        stopBtn.frame = NSRect(x: pad + (w + 10) / 2, y: 232, width: (w - 10) / 2, height: 30)
        logBtn.frame = NSRect(x: pad, y: 272, width: (w - 10) / 2, height: 26)
        dirBtn.frame = NSRect(x: pad + (w + 10) / 2, y: 272, width: (w - 10) / 2, height: 26)
        autoChk.frame = NSRect(x: pad, y: 310, width: w, height: 20)
        foot.frame = NSRect(x: pad, y: bounds.height - 62, width: w, height: 44)
    }
}

final class QEMUBootWindowController: NSWindowController, NSWindowDelegate, EmbeddablePanel {
    private let bootView: QEMUBootView
    private var theme: Theme?
    private var session: QEMUBootSession?
    private var busy = false
    var onClosed: (() -> Void)?

    // MARK: EmbeddablePanel
    var onDismissRequest: (() -> Void)?
    var embeddedMode = false

    func detachContentView() -> NSView? {
        if window?.contentView === bootView { window?.contentView = NSView(frame: .zero) }
        return bootView
    }

    init(theme: Theme?) {
        self.theme = theme
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 410),
                           styleMask: [.titled, .closable, .miniaturizable],
                           backing: .buffered, defer: false)
        win.title = L("真实 QEMU 引导")
        win.center()
        let view = QEMUBootView(frame: NSRect(origin: .zero,
                                              size: NSSize(width: 620, height: 410)))
        win.contentView = view
        self.bootView = view
        super.init(window: win)
        win.delegate = self
        view.themeLine.stringValue = "主题：\(theme?.name ?? "未选择主题")"
        view.startBtn.target = self
        view.startBtn.action = #selector(start)
        view.stopBtn.target = self
        view.stopBtn.action = #selector(stop)
        view.logBtn.target = self
        view.logBtn.action = #selector(openLog)
        view.dirBtn.target = self
        view.dirBtn.action = #selector(openDir)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    /// 主界面换主题后再打开 QEMU 面板时，面板必须改用当前选中的主题。
    /// 已经启动的 QEMU 不能热替换资源；这里只更新待启动主题，停止后重新启动生效。
    func updateTheme(_ theme: Theme?) {
        let changed = self.theme?.id != theme?.id || self.theme?.name != theme?.name
        self.theme = theme
        let name = theme?.name ?? L("未选择主题")
        bootView.themeLine.stringValue = "主题：\(name)"
        guard changed else { return }
        if session != nil || busy {
            setStatus("QEMU 会话未切换",
                      detail: "面板已记录「\(name)」。请先停止当前 QEMU，再重新启动以使用新主题。")
        } else {
            setStatus(L("主题已切换"),
                      detail: "下次启动 QEMU 会使用「\(name)」的已保存资源准备临时 EFI。")
        }
    }

    func showBoot() {
        // 内嵌时由主窗口负责显示，这里只负责真正启动 QEMU。
        if !embeddedMode { window?.makeKeyAndOrderFront(nil) }
        if session == nil && !busy { start() }
    }

    private func setStatus(_ s: String, detail: String? = nil, busy: Bool? = nil) {
        bootView.status.stringValue = s
        if let d = detail { bootView.detail.stringValue = d }
        if let b = busy {
            self.busy = b
            bootView.spinner.isHidden = !b
            if b { bootView.spinner.startAnimation(nil) } else { bootView.spinner.stopAnimation(nil) }
            bootView.startBtn.isEnabled = !b && session == nil
            bootView.stopBtn.isEnabled = session != nil
        }
    }

    @objc private func start() {
        guard !busy, session == nil else { return }
        guard let theme = theme else {
            setStatus(L("启动失败"), detail: L("请先在主题库中选择一套主题。"))
            return
        }
        setStatus(L("正在准备临时 EFI…"),
                  detail: "复制基底、叠加 \(theme.name) 的资源并改写 VM 专用 config.plist。",
                  busy: true)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            do {
                let prepared = try QEMUBootSession.prepare(theme: theme)
                let s = try QEMUBootSession(prepared: prepared)
                DispatchQueue.main.async {
                    guard let self = self else { s.stop(); return }
                    self.session = s
                    s.onExit = { [weak self] code in
                        guard let self = self else { return }
                        self.session = nil
                        self.setStatus("QEMU 已退出（代码 \(code)）",
                                       detail: L("可查看 OpenCore 日志，或重新启动一次。"),
                                       busy: false)
                    }
                    self.setStatus(L("QEMU 已启动"),
                                   detail: "自动识别配置：\(prepared.caps.summary)\n"
                                     + "启动项：macOS / Windows / 工具项\n"
                                     + "变体：\(prepared.variant)\n"
                                     + "QEMU 窗口已单独打开。用方向键选择、Enter 启动、Esc 返回。\n"
                                     + "日志：\(prepared.serialLog.path)\n"
                                     + "临时 EFI：\(prepared.workDir.path)",
                                   busy: false)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.setStatus(L("启动失败"), detail: error.localizedDescription, busy: false)
                }
            }
        }
    }

    @objc private func stop() {
        session?.stop()
        session = nil
        setStatus(L("已停止 QEMU"), detail: L("临时 EFI 与日志仍保留，方便复查。"), busy: false)
    }

    @objc private func openLog() {
        guard let s = session else {
            setStatus(L("没有运行中的 QEMU"), detail: L("请先启动，或到上次临时 EFI 目录手动查看日志。"))
            return
        }
        NSWorkspace.shared.open(s.prepared.serialLog)
    }

    @objc private func openDir() {
        guard let s = session else {
            setStatus(L("没有运行中的 QEMU"), detail: L("临时 EFI 目录仅在会话存在时可直接打开。"))
            return
        }
        NSWorkspace.shared.open(s.prepared.workDir)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        session?.stop()
        session = nil
        onClosed?()
        return true
    }
}
