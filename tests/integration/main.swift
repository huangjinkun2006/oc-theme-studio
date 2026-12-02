import Foundation
import AppKit

// Integration checks for the six P1 fixes. Runs without a GUI, EFI mount or
// network. `run_integration_tests.sh` compiles the app sources plus this file.

var passed = 0
var failed: [String] = []

func check(_ name: String, _ condition: Bool, _ detail: String = "") {
    if condition {
        passed += 1
        print("  PASS  \(name)")
    } else {
        failed.append(name + (detail.isEmpty ? "" : " — \(detail)"))
        print("  FAIL  \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

let tfs = FileManager.default
let tmpRoot = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("oc-p1-tests-" + UUID().uuidString, isDirectory: true)
try? tfs.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
defer { try? tfs.removeItem(at: tmpRoot) }
// Must be set before Paths is first used, so StoreClient state stays isolated.
setenv("OCTHEME_DATA", tmpRoot.path, 1)

@discardableResult
func write(_ text: String, _ url: URL) -> URL {
    try? text.write(to: url, atomically: true, encoding: .utf8)
    return url
}
func exists(_ url: URL) -> Bool { tfs.fileExists(atPath: url.path) }
func dir(_ url: URL) { try? tfs.createDirectory(at: url, withIntermediateDirectories: true) }
func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
func efiWriteNowForTest() -> String { "2026-11-24 21:40:00" }

func runShell(_ script: String) -> (Int32, String) {
    let p = Process()
    p.launchPath = "/bin/bash"
    p.arguments = ["-c", script]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, error.localizedDescription) }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

let goodPlist = """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Misc</key><dict/></dict></plist>
"""

print("OC Theme Studio · P1 integration tests")

// P1-01 Vault precheck
let vaultOC = tmpRoot.appendingPathComponent("vault_oc", isDirectory: true)
dir(vaultOC)
var allowed = true
do { try assertVaultSafe(oc: vaultOC) } catch { allowed = false }
check("无 vault.plist 时允许 EFI 写入", allowed)
write("dummy", vaultOC.appendingPathComponent("vault.plist"))
var blocked = false
do { try assertVaultSafe(oc: vaultOC) } catch { blocked = true }
check("存在 vault.plist 时拒绝 EFI 写入", blocked)

// P1-02 transactional commit
let oc = tmpRoot.appendingPathComponent("commit_oc", isDirectory: true)
let res = oc.appendingPathComponent("Resources", isDirectory: true)
dir(res)
write("old", res.appendingPathComponent("old.txt"))
write(goodPlist, oc.appendingPathComponent("config.plist"))
let overlay = tmpRoot.appendingPathComponent("overlay", isDirectory: true)
dir(overlay)
write("new", overlay.appendingPathComponent("new.txt"))
let newCfg = write(goodPlist, tmpRoot.appendingPathComponent("new-config.plist"))
let tx = EFIActions.transactionalWriteLines(
    oc: oc, mount: tmpRoot.path,
    baseResources: res, overlay: overlay, config: newCfg, replaceResources: true)
let script = "#!/bin/bash\nset -e\n" + tx.lines.joined(separator: "\n") + "\necho OCTHEME_OK\n"
let committed = runShell(script)
check("事务脚本提交成功", committed.0 == 0, committed.1)
check("新资源已写入目标 Resources", exists(res.appendingPathComponent("new.txt")))
check("原资源保留在回滚点", exists(tx.rollback.appendingPathComponent("Resources/old.txt")))
check("config.plist 已替换", text(oc.appendingPathComponent("config.plist")) == goodPlist)

// P1-02 rollback when the new config is invalid
let badOC = tmpRoot.appendingPathComponent("rollback_oc", isDirectory: true)
let badRes = badOC.appendingPathComponent("Resources", isDirectory: true)
dir(badRes)
write("original", badRes.appendingPathComponent("keep.txt"))
write(goodPlist, badOC.appendingPathComponent("config.plist"))
let badCfg = write("not a plist", tmpRoot.appendingPathComponent("bad-config.plist"))
let txBad = EFIActions.transactionalWriteLines(
    oc: badOC, mount: tmpRoot.path,
    baseResources: badRes, overlay: nil, config: badCfg, replaceResources: true)
let failedRun = runShell("#!/bin/bash\nset -e\n" + txBad.lines.joined(separator: "\n") + "\necho OK\n")
check("非法 config 导致写入中止", failedRun.0 != 0, failedRun.1)
check("失败后原资源仍在", exists(badRes.appendingPathComponent("keep.txt")))
check("失败后原 config 未被破坏", text(badOC.appendingPathComponent("config.plist")) == goodPlist)

// P1-02 rollback when failure happens AFTER originals were moved aside.
// The earlier case fails at plutil -lint, before anything is moved, so it
// cannot detect a trap whose rollback condition is wired backwards.
let midOC = tmpRoot.appendingPathComponent("midfail_oc", isDirectory: true)
let midRes = midOC.appendingPathComponent("Resources", isDirectory: true)
dir(midRes)
write("precious", midRes.appendingPathComponent("keep.txt"))
write(goodPlist, midOC.appendingPathComponent("config.plist"))
let midOverlay = tmpRoot.appendingPathComponent("mid_overlay", isDirectory: true)
dir(midOverlay)
write("fresh", midOverlay.appendingPathComponent("new.txt"))
let midCfg = write(goodPlist, tmpRoot.appendingPathComponent("mid-config.plist"))
let txMid = EFIActions.transactionalWriteLines(
    oc: midOC, mount: tmpRoot.path,
    baseResources: midRes, overlay: midOverlay, config: midCfg, replaceResources: true)
var midLines = txMid.lines
let cfgMoveMarker = "/bin/mv \"$OCT_CFG\" \"$OCT_OLD/config.plist\""
if let idx = midLines.firstIndex(where: { $0.contains(cfgMoveMarker) }) {
    midLines.insert("exit 7", at: idx + 1)
}
let midRun = runShell("#!/bin/bash\nset -e\n" + midLines.joined(separator: "\n") + "\necho OK\n")
check("原件移走后中断会被检出", midRun.0 != 0, midRun.1)
check("中断后原 Resources 自动回滚", exists(midRes.appendingPathComponent("keep.txt")),
      "tx lines: \(midLines.joined(separator: " | "))")

// P1-04 store token bound to base URL
StoreClient.saveBaseURL("https://store-a.example")
StoreClient.userToken = "token-from-a"
check("登录令牌在当前站点可用", StoreClient.userToken == "token-from-a")
StoreClient.saveBaseURL("https://store-b.example")
check("切换站点后令牌自动失效", StoreClient.userToken.isEmpty)
StoreClient.saveBaseURL("")

// P1-06 safe asset replacement
let themeDir = tmpRoot.appendingPathComponent("theme", isDirectory: true)
dir(themeDir)
write("{}", themeDir.appendingPathComponent("manifest.json"))
let oldAsset = themeDir.appendingPathComponent("Apple.icns")
write("old-art", oldAsset)
let replacement = write("new-art", tmpRoot.appendingPathComponent("replacement.icns"))
var replacedRel = ""
do { replacedRel = try replaceThemeAsset(themeDir, relative: "Apple.icns", with: replacement) }
catch { check("正常替换资源", false, error.localizedDescription) }
check("替换返回同一相对路径", replacedRel == "Apple.icns", replacedRel)
check("替换后内容为新材料", text(oldAsset) == "new-art")
var rejectedSame = false
do { _ = try replaceThemeAsset(themeDir, relative: "Apple.icns", with: oldAsset) }
catch { rejectedSame = true }
check("拒绝把文件替换成它自己", rejectedSame)
check("同文件替换后原内容未丢失", text(oldAsset) == "new-art")

// OpenCanopy driver: PE architecture detection from raw EFI headers.
func makePE(_ machine: UInt16) -> URL {
    var bytes = [UInt8](repeating: 0, count: 0x48)
    bytes[0] = 0x4d; bytes[1] = 0x5a          // MZ
    bytes[0x3c] = 0x40                         // PE offset
    bytes[0x40] = 0x50; bytes[0x41] = 0x45     // PE\0\0
    bytes[0x44] = UInt8(machine & 0xff)
    bytes[0x45] = UInt8(machine >> 8)
    let u = tmpRoot.appendingPathComponent("pe-\(machine).efi")
    try? Data(bytes).write(to: u)
    return u
}
check("识别 X64 EFI 驱动", efiBinaryArch(makePE(0x8664)) == .x64)
check("识别 IA32 EFI 驱动", efiBinaryArch(makePE(0x014c)) == .ia32)
check("识别 ARM64 EFI 驱动", efiBinaryArch(makePE(0xaa64)) == .arm64)
let junkEFI = write("not an efi at all, plain text", tmpRoot.appendingPathComponent("junk.efi"))
check("拒绝非 EFI 文件", efiBinaryArch(junkEFI) == .invalid)
let missingEFI = tmpRoot.appendingPathComponent("missing.efi")
check("缺失文件返回 unknown", efiBinaryArch(missingEFI) == .unknown)

// Graded advice + architecture-match gating.
var diag = EFIInspect()
check("驱动缺失时给出引导", diag.canopyAdvice.contains("缺少 OpenCanopy.efi"))
diag.canopyDriverFile = true
diag.canopyArch = .x64
diag.openCoreArch = .ia32
check("架构不符时判定不匹配", !diag.canopyArchMatches)
check("架构不符时引导提示换驱动", diag.canopyAdvice.contains("架构不匹配"))
diag.openCoreArch = .x64
diag.canopyInConfig = true
check("架构一致且已启用时无引导", diag.canopyAdvice.isEmpty && diag.canopyArchMatches)
diag.canopyArch = .invalid
check("非法驱动始终判不匹配", !diag.canopyArchMatches && diag.canopyAdvice.contains("不是合法"))

// A canopy backup id must be restorable, not rejected by the regex.
let canopyIdOk = "20261124-170000-canopy".range(
    of: "^[0-9]{8}-[0-9]{6}-(t_[0-9a-fA-F]+|chime|canopy)$",
    options: .regularExpression) != nil
check("canopy 备份编号可被恢复正则接受", canopyIdOk)

// Preset-created themes must ship a complete, loadable font+label base.
let ttfFont = write("a fake ttf", tmpRoot.appendingPathComponent("Font.ttf"))
check("字体目标拒绝 TTF 文件", !ResourceValidator.validate(ttfFont, role: .font).ok)
check("非字体目标不误拒 TTF 文件", ResourceValidator.validate(ttfFont, role: .generic).ok)
if let preset = ThemePreset.all().first(where: { $0.id == "standard" }) {
    let fresh = try? makeTheme(name: "基底探测", preset: preset)
    if let fresh = fresh {
        let names = Set(((try? FileManager.default.contentsOfDirectory(atPath: fresh.dir.path)) ?? [])
            .map { $0.lowercased() })
        check("预设主题含 Font_1x.bin", names.contains("font_1x.bin"))
        check("预设主题含 Font_2x.bin", names.contains("font_2x.bin"))
        check("预设主题含字体图集 PNG", names.contains("font_1x.png") && names.contains("font_2x.png"))
        check("预设主题不含无效 TTF", !names.contains("font.ttf"))
        let installedFont = fresh.installList("font")
        check("字体图集归入 font 安装段", installedFont.contains("Font_1x.png")
              && installedFont.contains("Font_2x.png"))
        check("预设主题含通用 Label", fresh.installList("label").contains("Apple.lbl")
              && fresh.installList("label").contains("Windows.l2x"))
    } else {
        check("预设主题创建成功", false)
    }
} else {
    check("能读取 standard 预设", false)
}

// Boot chime: policy normalisation + AudioDxe guidance.
var chime = EFIInspect()
chime.audioPresent = true
chime.audioSupport = true
chime.playChime = "Enable"           // old app typo must read as Enabled
check("旧值 Enable 归一为 Enabled", chime.chimePolicy == "Enabled")
chime.playChime = "Enabled"
check("标准值 Enabled 保持", chime.chimePolicy == "Enabled")
chime.playChime = "Auto"
check("Auto 策略保持", chime.chimePolicy == "Auto")
chime.playChime = "Enabled"
chime.audioDxeDriverFile = false
check("缺 AudioDxe 时给出引导", chime.audioAdvice.contains("AudioDxe.efi"))
chime.audioDxeDriverFile = true
chime.audioDxeInConfig = true
chime.chimeAsset = BootChimeAsset(selectedName: "OCEFIAudio_VoiceOver_Boot.wav",
                                  ok: true, detail: "WAV PCM 48kHz")
check("AudioDxe 就绪且未静音时无引导", chime.audioAdvice.isEmpty)
chime.systemAudioMuted = true
check("静音时提示系统取消静音", chime.audioAdvice.contains("静音"))
chime.systemAudioMuted = false
chime.audioSupport = false
check("主开关关闭时给出提示", chime.audioAdvice.contains("AudioSupport"))
chime.playChime = "Disabled"
check("禁用策略不啰嗦引导", chime.audioAdvice.isEmpty)

// Enabling the chime must flip on the AudioDxe backend in config too.
var chimePl: [String: Any] = ["UEFI": ["Audio": ["AudioSupport": false]]]
check("空 Drivers 时加入 AudioDxe 并返回已修改", enableAudioDxeDriver(in: &chimePl))
let chimeDrivers = (chimePl["UEFI"] as? [String: Any])?["Drivers"] as? [Any] ?? []
check("AudioDxe 被写入 Drivers", chimeDrivers.contains { ($0 as? String)?.lowercased() == "audiodxe.efi" })
check("已启用时重复调用不再修改", !enableAudioDxeDriver(in: &chimePl))
var chimePl2: [String: Any] = ["UEFI": ["Drivers": [["Path": "AudioDxe.efi", "Enabled": false]]]]
check("禁用条目被改为启用", enableAudioDxeDriver(in: &chimePl2))
let d2 = ((chimePl2["UEFI"] as? [String: Any])?["Drivers"] as? [[String: Any]])?.first ?? [:]
check("AudioDxe Enabled=true", d2["Enabled"] as? Bool == true)

// Boot chime asset detection: OpenCore lookup order + WAV/MP3 preflight.
func u16Bytes(_ v: UInt16) -> [UInt8] {
    [UInt8(v & 0xff), UInt8(v >> 8)]
}
func u32Bytes(_ v: UInt32) -> [UInt8] {
    [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8(v >> 24)]
}
func makeTestWAV(format: UInt16 = 1) -> URL {
    let dataSize = 64
    var bytes: [UInt8] = []
    bytes += Array("RIFF".utf8)
    bytes += u32Bytes(UInt32(36 + dataSize))
    bytes += Array("WAVE".utf8)
    bytes += Array("fmt ".utf8)
    bytes += u32Bytes(16)
    bytes += u16Bytes(format)
    bytes += u16Bytes(2)
    bytes += u32Bytes(48000)
    bytes += u32Bytes(48000 * 4)
    bytes += u16Bytes(4)
    bytes += u16Bytes(16)
    bytes += Array("data".utf8)
    bytes += u32Bytes(UInt32(dataSize))
    bytes += [UInt8](repeating: 1, count: dataSize)
    let u = tmpRoot.appendingPathComponent("boot-\(format).wav")
    try? Data(bytes).write(to: u)
    return u
}
let goodWAV = makeTestWAV()
let wavCheck = validateBootChimeWAV(goodWAV)
check("识别 48kHz/16-bit 立体声 PCM 启动音", wavCheck.ok && wavCheck.detail.contains("48kHz"),
      wavCheck.detail)
let nonPCM = validateBootChimeWAV(makeTestWAV(format: 3))
check("拒绝非 PCM 的 WAV 启动音", !nonPCM.ok, nonPCM.detail)
let junkWAV = write("not a wav", tmpRoot.appendingPathComponent("junk-boot.wav"))
check("拒绝非 RIFF 启动音", !validateBootChimeWAV(junkWAV).ok)

let chimeOC = tmpRoot.appendingPathComponent("chime_oc", isDirectory: true)
let chimeAudio = chimeOC.appendingPathComponent("Resources/Audio", isDirectory: true)
dir(chimeAudio)
let installedWAV = chimeAudio.appendingPathComponent("OCEFIAudio_VoiceOver_Boot.wav")
try? Data(contentsOf: goodWAV).write(to: installedWAV)
let wavAsset = inspectBootChimeAsset(in: chimeOC)
check("EFI 中的 wav 启动音被识别", wavAsset.ok && wavAsset.selectedName.hasSuffix(".wav"),
      wavAsset.detail)

let installedMP3 = chimeAudio.appendingPathComponent("OCEFIAudio_VoiceOver_Boot.mp3")
write("ID3\u{03}\u{00}\u{00}\u{00}\u{00}\u{00}\u{00}" + String(repeating: "x", count: 256), installedMP3)
let bothAsset = inspectBootChimeAsset(in: chimeOC)
check("mp3 存在时优先于 wav", bothAsset.ok && bothAsset.selectedName.hasSuffix(".mp3"),
      bothAsset.detail)
write(String(repeating: "z", count: 256), installedMP3)
let badMP3Asset = inspectBootChimeAsset(in: chimeOC)
check("损坏 mp3 阻断 wav 回退并给出提示",
      !badMP3Asset.ok && badMP3Asset.advice.contains("不会回退"),
      badMP3Asset.advice)
try? tfs.removeItem(at: installedMP3)

let legacyOC = tmpRoot.appendingPathComponent("legacy_chime_oc", isDirectory: true)
let legacySound = legacyOC.appendingPathComponent("Resources/Sound", isDirectory: true)
dir(legacySound)
write("legacy", legacySound.appendingPathComponent("OCEFIAudio_VoiceOver_Boot.wav"))
let legacyAsset = inspectBootChimeAsset(in: legacyOC)
check("旧 Sound 目录提示迁移到 Audio", !legacyAsset.ok && legacyAsset.advice.contains("Resources/Audio"),
      legacyAsset.advice)

let emptyChimeOC = tmpRoot.appendingPathComponent("empty_chime_oc", isDirectory: true)
dir(emptyChimeOC)
let missingAsset = inspectBootChimeAsset(in: emptyChimeOC)
check("无音效文件时给出缺失提示", !missingAsset.ok && missingAsset.advice.contains("缺少开机音效文件"),
      missingAsset.advice)

chime.audioPresent = true
chime.audioSupport = true
chime.playChime = "Enabled"
chime.systemAudioMuted = false
chime.audioDxeDriverFile = true
chime.audioDxeInConfig = true
chime.chimeAsset = missingAsset
check("其余项就绪时仍提示音效文件缺失", chime.audioAdvice.contains("缺少开机音效文件"),
      chime.audioAdvice)

// Real QEMU boot preparation: overlay a selected theme into a throwaway EFI
// tree and rewrite only the VM's config.plist. Needs the bundled dev QEMU base.
func qemuTestPNG(_ w: Int, _ h: Int) -> Data {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: w, pixelsHigh: h,
                                     bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return Data() }
    rep.size = NSSize(width: w, height: h)
    return rep.representation(using: .png, properties: [:]) ?? Data()
}

let qemuThemeDir = tmpRoot.appendingPathComponent("qemu_theme", isDirectory: true)
dir(qemuThemeDir)
let qemuIcon = try? ICNSConverter.container(png1x: qemuTestPNG(128, 128),
                                            png2x: qemuTestPNG(256, 256))
try? qemuIcon?.write(to: qemuThemeDir.appendingPathComponent("Apple.icns"))
let qemuManifest: [String: Any] = [
    "name": "QEMU 测试主题",
    "pickerVariant": "Test/Variant",
    "install": ["image": ["Apple.icns"], "font": [], "label": [], "sound": []],
]
try? jsonWrite(qemuManifest, to: qemuThemeDir.appendingPathComponent("manifest.json"))
if let qemuTheme = Theme(dir: qemuThemeDir) {
    do {
        let prepared = try QEMUBootSession.prepare(theme: qemuTheme)
        check("QEMU 准备生成独立临时 EFI", exists(prepared.workDir.appendingPathComponent("EFI/OC/OpenCore.efi")))
        let cfgURL = prepared.workDir.appendingPathComponent("EFI/OC/config.plist")
        let vmPlist = plistRead(try Data(contentsOf: cfgURL)) ?? [:]
        let vmBoot = ((vmPlist["Misc"] as? [String: Any])?["Boot"] as? [String: Any]) ?? [:]
        check("QEMU VM 配置启用 External picker", vmBoot["PickerMode"] as? String == "External")
        check("QEMU VM 配置写入测试主题变体", vmBoot["PickerVariant"] as? String == "Test\\Variant",
              vmBoot["PickerVariant"] as? String ?? "")
        let vmOutput = ((vmPlist["UEFI"] as? [String: Any])?["Output"] as? [String: Any]) ?? [:]
        check("QEMU VM 配置限制 1080p", vmOutput["Resolution"] as? String == "1920x1080",
              vmOutput["Resolution"] as? String ?? "")
        check("主题图标叠加进 VM 变体",
              exists(prepared.workDir.appendingPathComponent("EFI/OC/Resources/Image/Test/Variant/Apple.icns")))
        check("基底必备图标仍保留",
              exists(prepared.workDir.appendingPathComponent("EFI/OC/Resources/Image/Test/Variant/Selected.icns")))
        check("QEMU 串行日志路径就绪", exists(prepared.serialLog))
    } catch {
        check("QEMU 准备流程无异常", false, error.localizedDescription)
    }
} else {
    check("QEMU 测试主题可解析", false)
}

// EFI write state machine: lock + persisted phase + read-back verification.
let lockVolume = "test-\(UUID().uuidString)"
let lock1 = try? EFIWriteLock.acquire(volumeID: lockVolume)
check("EFI 写入锁首获取成功", lock1 != nil)
var secondLockBlocked = false
if (try? EFIWriteLock.acquire(volumeID: lockVolume)) == nil { secondLockBlocked = true }
check("同一卷重复写入被拒绝", secondLockBlocked)
lock1?.release()
check("释放后可再次获取写入锁", (try? EFIWriteLock.acquire(volumeID: lockVolume)) != nil)

let coordOC = tmpRoot.appendingPathComponent("coord_oc", isDirectory: true)
dir(coordOC.appendingPathComponent("Resources", isDirectory: true))
let coordPlist: [String: Any] = [
    "Misc": ["Boot": ["PickerMode": "External", "PickerVariant": "Test\\Variant"]],
    "UEFI": [
        "Drivers": ["OpenCanopy.efi"],
        "Audio": ["AudioSupport": true, "PlayChime": "Enabled"],
    ],
]
let coordData = try! PropertyListSerialization.data(fromPropertyList: coordPlist,
                                                    format: .xml, options: 0)
try? coordData.write(to: coordOC.appendingPathComponent("config.plist"))
var coordExp = EFIWriteExpectation()
coordExp.plist["Misc.Boot.PickerMode"] = "External"
coordExp.plist["Misc.Boot.PickerVariant"] = "Test\\Variant"
coordExp.plist["UEFI.Audio.AudioSupport"] = "true"
coordExp.files = ["Resources"]
coordExp.driver = "OpenCanopy.efi"
let coordOK = EFIWriteCoordinator.verify(oc: coordOC, expectation: coordExp)
check("写后读回验证接受正确配置", coordOK.ok, coordOK.detail)
var coordBad = coordExp
coordBad.plist["Misc.Boot.PickerVariant"] = "Wrong\\Variant"
let coordFail = EFIWriteCoordinator.verify(oc: coordOC, expectation: coordBad)
check("写后读回验证抓到错误变体", !coordFail.ok && coordFail.detail.contains("PickerVariant"),
      coordFail.detail)

let stateNow = efiWriteNowForTest()
let coordState = EFIWriteState(id: "abc12345", operation: .applyTheme,
                               volumeID: lockVolume, device: "disk1s1",
                               mountPoint: "/Volumes/EFI", phase: .verifying,
                               startedAt: stateNow, updatedAt: stateNow)
if let sd = try? JSONEncoder().encode(coordState),
   let back = try? JSONDecoder().decode(EFIWriteState.self, from: sd) {
    check("EFI 写入状态可持久化", back.phase == .verifying && back.operation == .applyTheme)
} else {
    check("EFI 写入状态可持久化", false)
}

let diskutilInfo: [String: Any] = [
    "VolumeUUID": "CA19EFCD-8EAE-34CA-8EA4-C0B416FBCCC0",
    "MountPoint": "/Volumes/EFI",
]
let parsedIdentity = EFIWriteCoordinator.identity(from: diskutilInfo)
check("diskutil plist 键 VolumeUUID/MountPoint 可识别",
      parsedIdentity?.volumeID == "CA19EFCD-8EAE-34CA-8EA4-C0B416FBCCC0"
      && parsedIdentity?.mountPoint == "/Volumes/EFI")
let fallbackInfo: [String: Any] = [
    "VolumeUUID": "00000000-0000-0000-0000-000000000000",
    "DiskUUID": "A2DF0CA5-D685-47B7-86AB-568CDB0D1E0F",
    "MountPoint": "/Volumes/EFI",
]
check("无有效 VolumeUUID 时回退 DiskUUID",
      EFIWriteCoordinator.identity(from: fallbackInfo)?.volumeID
      == "A2DF0CA5-D685-47B7-86AB-568CDB0D1E0F")

// Mandatory icon auto top-up: broken/missing icons are repaired from donors.
let iconDonor = tmpRoot.appendingPathComponent("icon_donor", isDirectory: true)
dir(iconDonor)
let iconSpecs: [String: (Int, Int)] = [
    "Selected": (144, 288),
    "Left": (40, 80),
]
for (stem, dims) in iconSpecs {
    let data = try! ICNSConverter.container(png1x: qemuTestPNG(dims.0, dims.0),
                                            png2x: qemuTestPNG(dims.1, dims.1))
    try? data.write(to: iconDonor.appendingPathComponent(stem + ".icns"))
}
let iconStage = tmpRoot.appendingPathComponent("icon_stage", isDirectory: true)
dir(iconStage)
write("broken", iconStage.appendingPathComponent("Selected.icns"))
let topUp = EFIActions.topUpMandatoryIcons(stageImage: iconStage,
                                           oc: tmpRoot.appendingPathComponent("no_oc"),
                                           layoutRelative: "X/Y",
                                           extraDonors: [iconDonor],
                                           includeDefaultDonors: false)
check("损坏与缺失的必需图标被自动补齐",
      topUp.filled.contains("Selected.icns") && topUp.filled.contains("Left.icns"),
      topUp.filled.joined(separator: "、"))
check("补齐后的 ICNS 通过 OpenCanopy 校验",
      ResourceValidator.validate(iconStage.appendingPathComponent("Selected.icns"),
                                 role: .image).ok
      && ResourceValidator.validate(iconStage.appendingPathComponent("Left.icns"),
                                    role: .image).ok)
check("没有合法来源的图标仍明确报缺失", topUp.missing.contains("Dot.icns"),
      topUp.missing.joined(separator: "、"))

// EFI scan must not depend on `diskutil list -plist`, which can hang on this
// host. The /dev + per-slice `diskutil info` path should finish quickly and
// still find the ESP.
let scanStarted = Date()
let liveScan = EFIScanResult.scan()
let scanElapsed = Date().timeIntervalSince(scanStarted)
check("EFI 扫描不依赖会卡住的 diskutil list",
      !liveScan.partitions.isEmpty && scanElapsed < 10,
      "partitions=\(liveScan.partitions.count) elapsed=\(String(format: "%.2f", scanElapsed))s")

print("\n结果：\(passed) 通过，\(failed.count) 失败")
if !failed.isEmpty {
    for f in failed { print("  - \(f)") }
    exit(1)
}
