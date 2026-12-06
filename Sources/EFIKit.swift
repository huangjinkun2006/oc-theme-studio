import Foundation
import AppKit

// MARK: - Models

/// 主题自带的启动项图标若是 256/512（ic07/ic13 超标），OpenCanopy 会拒绝加载
/// 并回退到内置默认图标——看起来就像"主题图标被换掉了"。这里把这类图标
/// 降采样到 OpenCore 要求的 128/256（保留图案），写入前替换掉原文件。
/// 返回 drop 到临时目录的新 URL；无法降采样时返回 nil。
private func resizedIconForOC(_ src: URL, stage: URL) -> URL? {
    guard src.pathExtension.lowercased() == "icns",
          let spec = try? ICNSConverter.load(src) else { return nil }
    // 只处理"方形启动项图标"，背景/宽图不动。
    let ratio = Double(spec.pixels.0) / Double(max(1, spec.pixels.1))
    guard ratio > 0.74 && ratio < 1.35 else { return nil }
    let tmp = stage.appendingPathComponent("_resized_" + UUID().uuidString + ".icns")
    do {
        try ICNSConverter.convert(source: src, to: tmp, spec: .icon, fit: .contain)
        return ResourceValidator.validate(tmp, role: .image).ok ? tmp : nil
    } catch { return nil }
}

/// Architecture of a PE/TE EFI binary, read from the COFF machine field.
/// OpenCanopy.efi must match OpenCore.efi: a 64-bit OpenCore with a 32-bit
/// OpenCanopy (or vice versa) simply will not load — the picker falls back to
/// the built-in text menu with no obvious error.
enum EFIBinaryArch: String {
    case x64 = "X64"
    case ia32 = "IA32"
    case arm64 = "ARM64"
    case invalid = "无效"
    case unknown = "未知"

    var display: String { rawValue }
}

/// Identify an EFI executable's architecture without executing it.
/// PE images start with `MZ`; the PE signature offset lives at 0x3C and the
/// COFF machine type follows the 4-byte signature + 2-byte machine field.
/// TE images (some drivers) start with `VZ` and carry machine at offset 2.
func efiBinaryArch(_ url: URL) -> EFIBinaryArch {
    guard let data = try? Data(contentsOf: url) else { return .unknown }
    let b = [UInt8](data.prefix(0x100))
    guard b.count >= 4 else { return .invalid }
    func machine(_ m: UInt16) -> EFIBinaryArch {
        switch m {
        case 0x8664: return .x64
        case 0x014c: return .ia32
        case 0xaa64: return .arm64
        default: return .unknown
        }
    }
    if b[0] == 0x4d, b[1] == 0x5a { // MZ
        guard b.count >= 0x40 else { return .invalid }
        let peOff = Int(b[0x3c]) | (Int(b[0x3d]) << 8)
        guard peOff > 0, peOff + 6 <= data.count else { return .invalid }
        let sig = [UInt8](data[peOff..<(peOff + 4)])
        guard sig == [0x50, 0x45, 0x00, 0x00] else { return .invalid } // PE\0\0
        let m = UInt16(data[peOff + 4]) | (UInt16(data[peOff + 5]) << 8)
        return machine(m)
    }
    if b[0] == 0x56, b[1] == 0x5a { // VZ (TE)
        guard b.count >= 4 else { return .invalid }
        return machine(UInt16(b[2]) | (UInt16(b[3]) << 8))
    }
    return .invalid
}

/// Result of checking the two filenames OpenCore actually considers for the
/// boot chime. OpenCore tries .mp3 first and only falls back to .wav when the
/// mp3 file does not exist — a corrupt mp3 does NOT fall through.
struct BootChimeAsset {
    var selectedName = ""
    var ok = false
    var detail = ""
    var advice = ""

    var shortState: String {
        if selectedName.isEmpty { return L("音效文件缺失") }
        return ok ? "音效文件 \(selectedName) 可用" : L("音效文件异常")
    }
}

/// Lightweight RIFF/WAVE validation mirroring OpenCore's OcWaveLib: PCM only,
/// a supported sample rate/bit depth, and a non-empty data chunk. Full audio
/// decoding is deliberately left to OpenCore; this is a preflight check.
func validateBootChimeWAV(_ url: URL) -> (ok: Bool, detail: String) {
    guard let data = try? Data(contentsOf: url), data.count >= 44 else {
        return (false, L("WAV 文件无法读取或小于 44 字节"))
    }
    let b = [UInt8](data)
    func asc(_ off: Int, _ n: Int) -> String {
        guard off >= 0, off + n <= b.count else { return "" }
        return String(bytes: b[off..<(off + n)], encoding: .ascii) ?? ""
    }
    func u16(_ off: Int) -> UInt16 { UInt16(b[off]) | (UInt16(b[off + 1]) << 8) }
    func u32(_ off: Int) -> UInt32 {
        UInt32(b[off]) | (UInt32(b[off + 1]) << 8)
            | (UInt32(b[off + 2]) << 16) | (UInt32(b[off + 3]) << 24)
    }

    guard asc(0, 4) == "RIFF", asc(8, 4) == "WAVE" else {
        return (false, "不是合法的 RIFF/WAVE 文件")
    }
    guard Int(u32(4)) + 8 == data.count else {
        return (false, "RIFF 长度与实际文件大小不一致，文件可能被截断")
    }

    var format: UInt16 = 0
    var channels: UInt16 = 0
    var rate: UInt32 = 0
    var bits: UInt16 = 0
    var dataSize = 0
    var off = 12
    while off + 8 <= b.count {
        let id = asc(off, 4)
        let size = Int(u32(off + 4))
        guard size >= 0, off + 8 + size <= b.count else {
            return (false, "WAV chunk 长度越界")
        }
        if id == "fmt ", size >= 16 {
            format = u16(off + 8)
            channels = u16(off + 10)
            rate = u32(off + 12)
            bits = u16(off + 22)
        } else if id == "data" {
            dataSize = size
        }
        if (format != 0 || channels != 0) && dataSize > 0 { break }
        off += 8 + size + (size % 2)
    }

    guard format == 1 else {
        return (false, "WAVE 不是 PCM 格式（format=\(format)），请转成 16-bit PCM WAV")
    }
    guard channels >= 1 else { return (false, L("WAV 声道数无效")) }
    let rates: Set<UInt32> = [8000, 11000, 16000, 22050, 32000, 44100,
                              48000, 88000, 96000, 192000]
    guard rates.contains(rate) else {
        return (false, "WAV 采样率 \(rate)Hz 不在 OpenCore 支持列表")
    }
    let widths: Set<UInt16> = [8, 16, 20, 24, 32]
    guard widths.contains(bits) else {
        return (false, "WAV 位深 \(bits)-bit 不在 OpenCore 支持列表")
    }
    guard dataSize > 0 else { return (false, L("WAV 没有音频数据")) }
    return (true, "WAV PCM \(rate / 1000)kHz · \(bits)-bit · \(channels)ch · \(dataSize) 字节")
}

/// MP3 cannot be fully decoded here, but OpenCore will NOT try the .wav
/// fallback if an .mp3 exists. A missing ID3/frame-sync header is therefore
/// worth flagging: it can silently block an otherwise valid wav file.
func validateBootChimeMP3(_ url: URL) -> (ok: Bool, detail: String) {
    guard let data = try? Data(contentsOf: url), data.count > 128 else {
        return (false, L("MP3 文件无法读取或为空"))
    }
    let head = [UInt8](data.prefix(4096))
    let hasID3 = head.count >= 3 && head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33
    var hasSync = false
    if head.count >= 2 {
        for i in 0..<(head.count - 1) where head[i] == 0xff && (head[i + 1] & 0xe0) == 0xe0 {
            hasSync = true
            break
        }
    }
    guard hasID3 || hasSync else {
        return (false, L("MP3 文件头异常，OpenCore 不会回退到 WAV，请删除或修复该 mp3"))
    }
    return (true, "MP3 \(data.count) 字节（基础头校验通过）")
}

/// Normalise a user-selected audio file to the single WAV name OpenCore reads.
/// Everything becomes 16-bit PCM / 44.1 kHz / stereo: OpenCore prefers .mp3,
/// so leaving a stale mp3 next to a new wav would silently play the old sound.
private func prepareBootChimeWAV(from source: URL) -> (url: URL?, tempDir: URL?, detail: String) {
    guard efiIsFile(source) else { return (nil, nil, L("找不到所选的音频文件")) }
    if source.pathExtension.lowercased() == "wav" {
        let v = validateBootChimeWAV(source)
        guard v.ok else { return (nil, nil, "WAV 校验失败：\(v.detail)") }
        return (source, nil, v.detail)
    }
    Paths.ensure()
    let dir = Paths.scratch.appendingPathComponent("chime-convert-\(UUID().uuidString)", isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent("OCEFIAudio_VoiceOver_Boot.wav")
        let conv = shellRun("/usr/bin/afconvert",
                            ["-f", "WAVE", "-d", "LEI16@44100", "-c", "2", source.path, dst.path],
                            timeout: 180)
        guard conv.ok else {
            let msg = (conv.err.isEmpty ? conv.out : conv.err)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, dir, "音频转换失败：\(msg.isEmpty ? "afconvert 返回非零" : msg)")
        }
        let v = validateBootChimeWAV(dst)
        guard v.ok else { return (nil, dir, "转换后的 WAV 校验失败：\(v.detail)") }
        return (dst, dir, "已转换为 \(v.detail)")
    } catch {
        return (nil, dir, "创建临时目录失败：\(error.localizedDescription)")
    }
}

/// Inspect `EFI/OC/Resources/Audio` using OpenCore's own lookup order.
func inspectBootChimeAsset(in oc: URL) -> BootChimeAsset {
    let audio = oc.appendingPathComponent("Resources/Audio", isDirectory: true)
    let names = ["OCEFIAudio_VoiceOver_Boot.mp3", "OCEFIAudio_VoiceOver_Boot.wav"]
    for name in names {
        let url = audio.appendingPathComponent(name)
        guard efiIsFile(url) else { continue }
        let result = name.hasSuffix(".mp3")
            ? validateBootChimeMP3(url)
            : validateBootChimeWAV(url)
        var advice = ""
        if !result.ok {
            advice = "当前生效文件 \(name) 校验失败：\(result.detail)。OpenCore 优先读取 mp3；若 mp3 存在但损坏，不会回退到 wav。"
        }
        return BootChimeAsset(selectedName: name, ok: result.ok,
                              detail: result.detail, advice: advice)
    }
    let legacy = oc.appendingPathComponent("Resources/Sound/OCEFIAudio_VoiceOver_Boot.wav")
    if efiIsFile(legacy) || efiIsFile(legacy.deletingPathExtension().appendingPathExtension("mp3")) {
        return BootChimeAsset(
            advice: "发现旧目录 Resources/Sound 里的开机音效，但 OpenCore 只读取 Resources/Audio。请把 OCEFIAudio_VoiceOver_Boot.mp3/.wav 移到 EFI/OC/Resources/Audio/。"
        )
    }
    return BootChimeAsset(
        advice: "缺少开机音效文件：请把 OCEFIAudio_VoiceOver_Boot.mp3 或 OCEFIAudio_VoiceOver_Boot.wav 放到 EFI/OC/Resources/Audio/（wav 推荐 16-bit PCM、44.1/48kHz 立体声）。"
    )
}

struct EFIPartition {
    let device: String
    let parent: String
    let volumeName: String
    let size: Int64
    let sizeText: String
    let mountPoint: String
    let mounted: Bool
    let sameDisk: Bool
    let hasOC: Bool
    let hasConfig: Bool
    var current: Bool = false

    /// Text shown in the EFI list.
    var title: String { device + (volumeName.isEmpty ? "" : " · " + volumeName) }
}

struct EFIScanResult {
    var physicalDisk: String = ""
    var rootVolume: String = ""
    var partitions: [EFIPartition] = []
    var privileged: Bool = false
    var ambiguous: Bool = false
    var systemDiskEfiCount: Int = 0

    var best: EFIPartition? { partitions.first { $0.current } }
}

struct EFIInspect {
    var mountPoint: String = ""
    var ocPath: String = ""
    var configPath: String = ""
    var hasOC = false
    var hasConfig = false
    var openCoreEfi = false
    var bootEfi = false
    var resources: [String: Int] = [:]
    var pickerMode: String = ""
    var pickerVariant: String = ""
    var configError: String = ""
    var canopyInConfig = false
    var canopyDriverFile = false
    var canopyArch: EFIBinaryArch = .unknown
    var openCoreArch: EFIBinaryArch = .unknown
    var imageVariantPresent = false
    // Boot chime (UEFI -> Audio). audioSupport is the master switch: OpenCore
    // never plays the chime when it is false, regardless of PlayChime.
    var audioSupport = false
    var playChime = ""
    var audioDevice = ""
    var audioPresent = false
    var audioDxeDriverFile = false
    var audioDxeInConfig = false
    /// Actual boot chime asset OpenCore will load from Resources/Audio.
    var chimeAsset = BootChimeAsset()
    /// NVRAM mute bit 0x80 on SystemAudioVolume. OpenCore will not play the
    /// chime at all when set, regardless of PlayChime (per Configuration.tex).
    var systemAudioMuted = false

    /// True when the graphical picker has everything it needs.
    var graphicalReady: Bool {
        pickerMode == "External" && canopyInConfig && canopyDriverFile
            && canopyArchMatches && imageVariantPresent
    }

    /// A malformed or wrong-architecture OpenCanopy.efi is as bad as a missing
    /// one — the picker silently falls back to text mode.
    var canopyArchMatches: Bool {
        guard canopyDriverFile else { return false }
        // If OpenCore.efi itself is unreadable we cannot prove a mismatch, so
        // do not block on it; an invalid driver, however, is always a problem.
        if canopyArch == .invalid { return false }
        if openCoreArch == .unknown || openCoreArch == .invalid { return true }
        return canopyArch == openCoreArch
    }

    /// Human-readable, graded guidance for the OpenCanopy driver.
    var canopyAdvice: String {
        if !canopyDriverFile {
            return "缺少 OpenCanopy.efi：从你的 OpenCore 同版本 RELEASE 包里取 X64/EFI/OC/Drivers/OpenCanopy.efi 放入 Drivers。"
        }
        if canopyArch == .invalid {
            return "OpenCanopy.efi 不是合法的 EFI 可执行文件，请重新从官方包解压，别用文本编辑器另存。"
        }
        if !canopyArchMatches {
            return "驱动架构不匹配：OpenCore 是 \(openCoreArch.display)，OpenCanopy 是 \(canopyArch.display)。请换同版本同架构包里的驱动。"
        }
        if !canopyInConfig {
            return "OpenCanopy.efi 文件存在，但 config.plist 的 UEFI → Drivers 没启用它。"
        }
        return ""
    }

    /// Normalised PlayChime policy (tolerates the old `Enable` typo on read).
    var chimePolicy: String { playChimePolicy(playChime) }

    /// Graded guidance for the boot chime. AudioDxe.efi (a separate driver in
    /// the OpenCore RELEASE package) is what actually drives the HDA codec in
    /// UEFI; without it AudioSupport cannot produce sound even if config is on.
    var audioAdvice: String {
        guard audioPresent else { return "" }   // no Audio config -> don't nag
        if chimePolicy == "Disabled" { return "" }
        if systemAudioMuted {
            return "系统处于静音（NVRAM SystemAudioVolume 位 0x80），开机音效无论如何都不会响。请开机进系统取消静音。"
        }
        if !audioDxeDriverFile {
            return "缺少 AudioDxe.efi：从你的 OpenCore 同版本 RELEASE 包的 Drivers 目录取 AudioDxe.efi 放入 EFI/OC/Drivers 并在 UEFI → Drivers 启用，否则无法出声。"
        }
        if !audioDxeInConfig {
            return "AudioDxe.efi 文件存在，但 config.plist 的 UEFI → Drivers 没启用它。"
        }
        if !audioSupport {
            return "UEFI → Audio → AudioSupport 为 false，开机音效主开关未开。"
        }
        if !chimeAsset.ok { return chimeAsset.advice }
        return ""
    }

    var totalResources: Int { resources.values.filter { $0 > 0 }.reduce(0, +) }
}

struct BackupItem {
    let id: String
    let dir: URL
    let time: String
    let device: String
    let mountPoint: String
    let volumeUUID: String
    let theme: String
    let sizeText: String
    let hasResources: Bool
}

struct ActionResult {
    var ok: Bool
    var message: String
    var backupId: String = ""
    var preRestoreBackup: String = ""
    var inspect: EFIInspect? = nil
    var scan: EFIScanResult? = nil

    static func fail(_ s: String) -> ActionResult { ActionResult(ok: false, message: s) }
    static func success(_ s: String) -> ActionResult { ActionResult(ok: true, message: s) }
}

// MARK: - EFI engine

private func efiIsDir(_ u: URL) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
}

private func efiIsFile(_ u: URL) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && !d.boolValue
}

private func diskutilInfo(_ arg: String) -> [String: Any]? {
    let r = shellRun("/usr/sbin/diskutil", ["info", "-plist", arg], timeout: 30)
    guard r.ok, let d = r.out.data(using: .utf8) else { return nil }
    return plistRead(d)
}

/// Stable partition identity used to bind a backup to the EFI it came from.
/// `diskutil` reports a VolumeUUID for most EFI volumes; DiskUUID is the
/// fallback for older FAT partitions.
private func partitionUUID(_ dev: String) -> String {
    guard let info = diskutilInfo(dev) else { return "" }
    let v = asString(info["VolumeUUID"])
    return v.isEmpty ? asString(info["DiskUUID"]) : v
}

private func diskutilList() -> [String: Any]? {
    let r = shellRun("/usr/sbin/diskutil", ["list", "-plist"], timeout: 30)
    guard r.ok, let d = r.out.data(using: .utf8) else { return nil }
    return plistRead(d)
}

private func asDict(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
private func asArray(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }
private func asString(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}
private func asInt(_ v: Any?) -> Int64 {
    if let n = v as? NSNumber { return n.int64Value }
    if let s = v as? String { return Int64(s) ?? 0 }
    return 0
}

/// OpenCore resolves `PickerVariant` as a UEFI path relative to
/// EFI/OC/Resources/Image, e.g. `Acidanthera\GoldenGate` (backslash!).
/// The importer uses "/" internally, so normalise here and return both the
/// config value and the matching filesystem relative directory. `Auto`
/// resolves to the default Acidanthera\GoldenGate set.
func variantLayout(_ raw: String, fallback: String) -> (config: String, relative: String) {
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

/// `UEFI -> Drivers` may contain plain strings or dictionaries with
/// Path / Enabled. A driver (OpenCanopy, AudioDxe, ...) must be both listed
/// and enabled to actually load.
private func driverEnabled(_ pl: [String: Any], named name: String) -> Bool {
    let drivers = asDict(pl["UEFI"])["Drivers"] as? [Any] ?? []
    for raw in drivers {
        if let s = raw as? String {
            if s.lowercased() == name.lowercased() { return true }
        } else {
            let d = raw as? [String: Any] ?? [:]
            let enabled = d["Enabled"] as? Bool ?? true
            if enabled && asString(d["Path"]).lowercased() == name.lowercased() { return true }
        }
    }
    return false
}

private func canopyEnabled(_ pl: [String: Any]) -> Bool {
    driverEnabled(pl, named: "OpenCanopy.efi")
}

/// Read the SystemAudioVolume NVRAM variable and report whether the mute bit
/// (0x80) is set. OpenCore skips the boot chime entirely while muted. `-p`
/// prints e.g. `SystemAudioVolume	%80`; the value may be bare hex or %-escaped.
private func readSystemAudioMuted() -> Bool {
    let r = shellRun("/usr/sbin/nvram", ["SystemAudioVolume"], timeout: 10)
    guard r.ok else { return false }
    // Output: "SystemAudioVolume\t%80" or "SystemAudioVolume 00".
    let raw = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
    let token = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).last.map(String.init) ?? ""
    let hex = token.hasPrefix("%") ? String(token.dropFirst()) : token
    guard let value = UInt8(hex, radix: 16) else { return false }
    return (value & 0x80) != 0
}

/// Valid PlayChime values per OpenCore Configuration.tex. `Enabled` is the
/// correct spelling; older app versions wrote `Enable`, which OpenCore does
/// not recognise and silently falls back to `Auto`.
private func playChimePolicy(_ raw: String) -> String {
    switch raw.lowercased() {
    case "enabled", "enable": return "Enabled"   // accept our old typo on read
    case "disabled": return "Disabled"
    default: return "Auto"
    }
}

/// Ensure `AudioDxe.efi` is present+enabled in `UEFI -> Drivers`. Returns true
/// when it actually changed something. Used when the user turns the chime on
/// so the backend driver is enabled in the same write.
@discardableResult
func enableAudioDxeDriver(in pl: inout [String: Any]) -> Bool {
    if driverEnabled(pl, named: "AudioDxe.efi") { return false }
    var uefi = asDict(pl["UEFI"])
    var drivers = uefi["Drivers"] as? [Any] ?? []
    var fixed = false
    for i in drivers.indices {
        if let d = drivers[i] as? [String: Any],
           asString(d["Path"]).lowercased() == "audiodxe.efi" {
            var f = d; f["Enabled"] = true; drivers[i] = f; fixed = true
        } else if let s = drivers[i] as? String, s.lowercased() == "audiodxe.efi" {
            fixed = true   // plain string entry is already enabled
        }
    }
    if !fixed { drivers.append("AudioDxe.efi") }
    uefi["Drivers"] = drivers
    pl["UEFI"] = uefi
    return true
}

/// "disk3" out of "disk3s2" / "disk3s2s1".
private func wholeDisk(_ s: String) -> String? {
    let pattern = "^(disk[0-9]+)"
    guard let r = s.range(of: pattern, options: .regularExpression) else { return nil }
    return String(s[r])
}

private func validDevice(_ s: String) -> Bool {
    s.range(of: "^disk[0-9]+s[0-9]+$", options: .regularExpression) != nil
}

/// `diskutil list -plist` can hang on some macOS hosts (observed on this
/// FA506IV machine: every `diskutil list*` call times out while
/// `diskutil info -plist <slice>` stays fast). Enumerating /dev and asking
/// each partition for its info avoids that global blockage.
private struct EFIPartitionSeed {
    let device: String
    let parent: String
    let volumeName: String
    let size: Int64
    let mount: String
}

private func efiPartitionSeedsFromDev() -> [EFIPartitionSeed] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/dev") else {
        return []
    }
    let candidates = names.filter(validDevice).sorted()
    var slots: [EFIPartitionSeed?] = Array(repeating: nil, count: candidates.count)
    let lock = NSLock()
    // Each query is an independent read-only `diskutil info` process. Running
    // them serially costs ~10 s on this host; concurrently it is ~1 s.
    DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
        let name = candidates[i]
        guard let info = diskutilInfo(name),
              asString(info["Content"]) == "EFI" else { return }
        let dev = asString(info["DeviceIdentifier"])
        let parent = asString(info["ParentWholeDisk"])
        let seed = EFIPartitionSeed(
            device: dev.isEmpty ? name : dev,
            parent: parent.isEmpty ? (wholeDisk(name) ?? "") : parent,
            volumeName: asString(info["VolumeName"]),
            size: asInt(info["Size"]),
            mount: asString(info["MountPoint"]))
        lock.lock()
        slots[i] = seed
        lock.unlock()
    }
    return slots.compactMap { $0 }
}

private func efiPartitionSeedsFromDiskutilList() -> [EFIPartitionSeed] {
    guard let list = diskutilList() else { return [] }
    var out: [EFIPartitionSeed] = []
    for disk in asArray(list["AllDisksAndPartitions"]) {
        let parent = asString(disk["DeviceIdentifier"])
        for part in asArray(disk["Partitions"]) {
            guard asString(part["Content"]) == "EFI" else { continue }
            let dev = asString(part["DeviceIdentifier"])
            guard !dev.isEmpty else { continue }
            out.append(EFIPartitionSeed(
                device: dev,
                parent: parent,
                volumeName: asString(part["VolumeName"]),
                size: asInt(part["Size"]),
                mount: asString(diskutilInfo(dev)?["MountPoint"])))
        }
    }
    return out
}

private func mountedOCProbe(_ mount: String) -> (hasOC: Bool, hasConfig: Bool) {
    guard !mount.isEmpty else { return (false, false) }
    let oc = URL(fileURLWithPath: mount).appendingPathComponent("EFI/OC", isDirectory: true)
    return (efiIsDir(oc), efiIsFile(oc.appendingPathComponent("config.plist")))
}

// MARK: Scan

extension EFIScanResult {
    static func scan() -> EFIScanResult {
        var result = EFIScanResult()
        result.privileged = geteuid() == 0

        let info = diskutilInfo("/") ?? [:]
        let stores = asArray(info["APFSPhysicalStores"])
        var physical = ""
        if let first = stores.first {
            physical = wholeDisk(asString(first["APFSPhysicalStore"])) ?? ""
        }
        if physical.isEmpty {
            physical = wholeDisk(asString(info["ParentWholeDisk"])) ??
                       wholeDisk(asString(info["DeviceIdentifier"])) ?? ""
        }
        result.physicalDisk = physical
        result.rootVolume = asString(info["VolumeName"])

        var seeds = efiPartitionSeedsFromDev()
        if seeds.isEmpty { seeds = efiPartitionSeedsFromDiskutilList() }
        var scored: [(entry: EFIPartition, score: Int)] = []

        for seed in seeds {
            let dev = seed.device
            let mount = seed.mount
            let probe = mountedOCProbe(mount)
            let vol = seed.volumeName
            let onSys = !physical.isEmpty && wholeDisk(dev) == physical
            var score = 0
            if onSys { score += 100 }
            if probe.hasConfig { score += 80 }
            else if probe.hasOC { score += 40 }
            let lowVol = vol.lowercased()
            if lowVol.contains("esp") || lowVol.contains("efi") { score += 15 }
            if dev.hasSuffix("s1") { score += 8 }
            if !mount.isEmpty { score += 3 }

            let entry = EFIPartition(
                device: dev,
                parent: seed.parent,
                volumeName: vol,
                size: seed.size,
                sizeText: humanSize(seed.size),
                mountPoint: mount,
                mounted: !mount.isEmpty,
                sameDisk: onSys,
                hasOC: probe.hasOC,
                hasConfig: probe.hasConfig)
            scored.append((entry, score))
        }

        let best = scored.map(\.score).max() ?? 0
        result.systemDiskEfiCount = scored.filter { $0.entry.sameDisk }.count
        result.ambiguous = result.systemDiskEfiCount > 1
        result.partitions = scored.map { item in
            var e = item.entry
            e.current = best > 0 && item.score == best
            return e
        }.sorted {
            if $0.current != $1.current { return $0.current }
            if $0.sameDisk != $1.sameDisk { return $0.sameDisk }
            return $0.device < $1.device
        }
        return result
    }
}

// MARK: Validation / inspection

enum EFIError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let s): return s }
    }
}

private func validateMount(_ mount: String) throws -> String {
    let p = URL(fileURLWithPath: mount).standardizedFileURL.path
    guard p.hasPrefix("/Volumes/") && p != "/Volumes" else {
        throw EFIError.message("挂载点无效：只允许 /Volumes 下的 EFI 卷")
    }
    guard efiIsDir(URL(fileURLWithPath: p)) else {
        throw EFIError.message(L("挂载点不存在，请先挂载 EFI 分区"))
    }
    return p
}

/// P1-01: OpenCore enforces an existing `vault.plist` even when
/// `Misc.Security.Vault` is Optional. Rewriting config.plist or Resources
/// then invalidates the stored hashes and can stop boot before the picker.
/// Every EFI write entry calls this before touching anything.
func assertVaultSafe(oc: URL) throws {
    let vault = oc.appendingPathComponent("vault.plist")
    guard efiIsFile(vault) else { return }
    throw EFIError.message(
        "该 EFI 已启用 Vault（存在 EFI/OC/vault.plist）。写入主题、音效或恢复会改变文件哈希，可能导致 OpenCore 拒绝读取配置并停在启动早期。已取消写入；请先在 OpenCore 中停用 Vault 或走可验证的重建流程后再试。"
    )
}

extension EFIInspect {
    static func inspect(mount: String) throws -> EFIInspect {
        let mp = try validateMount(mount)
        var r = EFIInspect(mountPoint: mp)
        let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
        r.ocPath = oc.path
        r.hasOC = efiIsDir(oc)
        r.openCoreEfi = efiIsFile(oc.appendingPathComponent("OpenCore.efi"))
        r.bootEfi = efiIsFile(URL(fileURLWithPath: mp)
            .appendingPathComponent("EFI/BOOT/BOOTx64.efi"))
        let cfg = oc.appendingPathComponent("config.plist")
        if efiIsFile(cfg) {
            r.hasConfig = true
            r.configPath = cfg.path
            if let data = try? Data(contentsOf: cfg), let pl = plistRead(data) {
                let boot = asDict(asDict(pl["Misc"])["Boot"])
                r.pickerMode = asString(boot["PickerMode"])
                r.pickerVariant = asString(boot["PickerVariant"])
                r.canopyInConfig = canopyEnabled(pl)
                let audio = asDict(asDict(pl["UEFI"])["Audio"])
                r.audioPresent = !audio.isEmpty
                r.audioSupport = audio["AudioSupport"] as? Bool ?? false
                r.playChime = asString(audio["PlayChime"])
                r.audioDevice = asString(audio["AudioDevice"])
                r.audioDxeInConfig = driverEnabled(pl, named: "AudioDxe.efi")
                r.systemAudioMuted = readSystemAudioMuted()
            } else {
                r.configError = "config.plist 无法解析"
            }
        }
        let res = oc.appendingPathComponent("Resources", isDirectory: true)
        if efiIsDir(res) {
            for sub in ["Image", "Font", "Label", "Audio"] {
                let d = res.appendingPathComponent(sub, isDirectory: true)
                if !efiIsDir(d) { r.resources[sub] = 0; continue }
                let items = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
                r.resources[sub] = items.filter { !$0.hasPrefix(".") }.count
            }
            // Old installs kept the chime in Resources/Sound. Count it into
            // Audio so pre-2.7.1 EFI layouts are still reported correctly.
            let legacy = res.appendingPathComponent("Sound", isDirectory: true)
            if efiIsDir(legacy) {
                let items = (try? FileManager.default.contentsOfDirectory(atPath: legacy.path)) ?? []
                r.resources["Audio"] = (r.resources["Audio"] ?? 0)
                    + items.filter { !$0.hasPrefix(".") }.count
            }
        }
        let canopyURL = oc.appendingPathComponent("Drivers/OpenCanopy.efi")
        r.canopyDriverFile = efiIsFile(canopyURL)
        r.canopyArch = r.canopyDriverFile ? efiBinaryArch(canopyURL) : .unknown
        r.openCoreArch = efiIsFile(oc.appendingPathComponent("OpenCore.efi"))
            ? efiBinaryArch(oc.appendingPathComponent("OpenCore.efi")) : .unknown
        r.audioDxeDriverFile = efiIsFile(oc.appendingPathComponent("Drivers/AudioDxe.efi"))
        r.chimeAsset = inspectBootChimeAsset(in: oc)
        // A PickerVariant pointing at a directory that no longer exists is the
        // single most common reason OpenCore silently shows the text picker.
        let layout = variantLayout(r.pickerVariant, fallback: "")
        var variantDir = res.appendingPathComponent("Image", isDirectory: true)
        for c in layout.relative.split(separator: "/").map(String.init) {
            variantDir.appendPathComponent(c, isDirectory: true)
        }
        r.imageVariantPresent = efiIsDir(variantDir)
        return r
    }
}

// MARK: Mount / unmount

enum EFIActions {
    private static let fm = FileManager.default

    /// Bundled fallback used by "恢复默认音效". The QEMU base already ships a
    /// known-good 48kHz/16-bit stereo chime, so no extra payload is needed.
    static func defaultBootChimeURL() -> URL? {
        let rel = "QEMU/efi-base/EFI/OC/Resources/Audio/OCEFIAudio_VoiceOver_Boot.wav"
        if let root = Bundle.main.resourceURL {
            let bundled = root.appendingPathComponent(rel)
            if efiIsFile(bundled) { return bundled }
        }
        let dev = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("WorkBuddy AI/opencore主题/qemu-fa506iv/efi-base/EFI/OC/Resources/Audio/OCEFIAudio_VoiceOver_Boot.wav")
        return efiIsFile(dev) ? dev : nil
    }

    static func mount(device dev: String) -> ActionResult {
        guard validDevice(dev) else { return .fail(L("无效的分区标识")) }
        let done = runRoot(["/usr/sbin/diskutil mount " + shq(dev)])
        if !done.ok { return .fail(done.message) }
        return ActionResult(ok: true, message: "已挂载 \(dev)", scan: EFIScanResult.scan())
    }

    static func unmount(device dev: String) -> ActionResult {
        guard validDevice(dev) else { return .fail(L("无效的分区标识")) }
        let done = runRoot(["/usr/sbin/diskutil unmount " + shq(dev)])
        if !done.ok { return .fail(done.message) }
        return ActionResult(ok: true, message: "已卸载 \(dev)", scan: EFIScanResult.scan())
    }

    /// Confirm that the chosen mount point really belongs to the chosen device.
    private static func verify(device dev: String, mount: String) throws -> String {
        guard validDevice(dev) else { throw EFIError.message(L("无效的分区标识")) }
        let mp = try validateMount(mount)
        guard let info = diskutilInfo(dev) else { throw EFIError.message(L("无法确认 EFI 设备")) }
        let actual = asString(info["MountPoint"])
        guard !actual.isEmpty,
              URL(fileURLWithPath: actual).standardizedFileURL.path == mp else {
            throw EFIError.message("设备与挂载点不匹配，请重新扫描")
        }
        return mp
    }

    private static func copyTree(_ src: URL, _ dst: URL) throws {
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        // The enumerator may return symlink-resolved absolute paths
        // (e.g. /private/tmp/... while `src` is /tmp/...). Resolve both sides
        // before computing the relative path, otherwise every nested item
        // falls back to `lastPathComponent` and the whole tree gets flattened.
        let base = src.resolvingSymlinksInPath().standardizedFileURL.path
        guard let e = fm.enumerator(at: src, includingPropertiesForKeys: nil,
                                    options: [.skipsHiddenFiles]) else { return }
        for case let u as URL in e {
            let full = u.resolvingSymlinksInPath().standardizedFileURL.path
            guard full.hasPrefix(base + "/") else { continue }
            let rel = String(full.dropFirst(base.count + 1))
            let target = dst.appendingPathComponent(rel)
            if efiIsDir(u) {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else if !efiIsFile(target) {
                try fm.copyItem(at: u, to: target)
            }
        }
    }

    private static func makeBackup(oc: URL, device: String, mount: String,
                                   theme: String, suffix: String) throws -> BackupItem {
        Paths.ensure()
        let id = stamp("yyyyMMdd-HHmmss") + "-" + suffix
        let dir = Paths.backups.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let res = oc.appendingPathComponent("Resources", isDirectory: true)
        let hasRes = efiIsDir(res)
        if hasRes { try copyTree(res, dir.appendingPathComponent("Resources", isDirectory: true)) }
        let cfg = oc.appendingPathComponent("config.plist")
        if efiIsFile(cfg) { try fm.copyItem(at: cfg, to: dir.appendingPathComponent("config.plist")) }
        let uuid = partitionUUID(device)
        let meta: [String: Any] = [
            "time": stamp("yyyy-MM-dd HH:mm:ss"),
            "device": device,
            "mountPoint": mount,
            "volumeUUID": uuid,
            "theme": theme,
            "hasResources": hasRes,
            "sizeText": humanSize(sizeOfDirectory(dir)),
        ]
        try jsonWrite(meta, to: dir.appendingPathComponent("backup.json"))
        return BackupItem(id: id, dir: dir, time: meta["time"] as? String ?? "",
                          device: device, mountPoint: mount, volumeUUID: uuid, theme: theme,
                          sizeText: meta["sizeText"] as? String ?? "", hasResources: hasRes)
    }

    /// Result of repairing missing/broken mandatory OpenCanopy UI icons.
    struct IconTopUpResult {
        var filled: [String] = []
        var missing: [String] = []
    }

    /// Candidate sources for mandatory UI icons. The theme itself is already
    /// staged; these are the legal fallbacks used when it has no icon or the
    /// icon is malformed. Order matters: target EFI first, bundled defaults
    /// second, local theme library last.
    private static func mandatoryIconDonors(oc: URL, layoutRelative: String) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = [
            oc.appendingPathComponent("Resources/Image", isDirectory: true)
                .appendingPathComponent(layoutRelative, isDirectory: true),
            oc.appendingPathComponent("Resources/Image/Acidanthera/GoldenGate",
                                      isDirectory: true),
        ]
        if let bundle = Bundle.main.resourceURL {
            out.append(bundle.appendingPathComponent("Presets/icons", isDirectory: true))
            out.append(bundle.appendingPathComponent(
                "QEMU/efi-base/EFI/OC/Resources/Image/FairyPlus/SwitchTheme",
                isDirectory: true))
        }
        let dev = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("WorkBuddy AI/opencore主题", isDirectory: true)
        out += [
            dev.appendingPathComponent("SwiftApp/Presets/icons", isDirectory: true),
            dev.appendingPathComponent(
                "qemu-fa506iv/efi-base/EFI/OC/Resources/Image/FairyPlus/SwitchTheme",
                isDirectory: true),
        ]
        for root in [Paths.themes, dev.appendingPathComponent("themes", isDirectory: true)] {
            guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            out += names.map { root.appendingPathComponent($0, isDirectory: true) }
        }
        return out.filter { efiIsDir($0) }
    }

    /// Fill every mandatory OpenCanopy icon that is missing or fails validation
    /// from a known-good donor. Broken staged files are removed so OpenCanopy
    /// never sees them. Only when no legal donor exists is the icon reported
    /// missing; the caller can then refuse the write.
    static func topUpMandatoryIcons(stageImage: URL, oc: URL, layoutRelative: String,
                                    extraDonors: [URL] = [],
                                    includeDefaultDonors: Bool = true) -> IconTopUpResult {
        let fm = FileManager.default
        var result = IconTopUpResult()
        let defaults = includeDefaultDonors
            ? mandatoryIconDonors(oc: oc, layoutRelative: layoutRelative) : []
        let donors = extraDonors + defaults
        for name in ResourceValidator.mandatoryIcons {
            let file = name + ".icns"
            let dst = stageImage.appendingPathComponent(file)
            if efiIsFile(dst) && ResourceValidator.validate(dst, role: .image).ok { continue }
            if efiIsFile(dst) { try? fm.removeItem(at: dst) }
            var source: URL?
            for dir in donors {
                let candidate = dir.appendingPathComponent(file)
                if efiIsFile(candidate),
                   ResourceValidator.validate(candidate, role: .image).ok {
                    source = candidate
                    break
                }
            }
            guard let src = source else {
                result.missing.append(file)
                continue
            }
            do {
                try fm.createDirectory(at: stageImage, withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: dst)
                result.filled.append(file)
            } catch {
                result.missing.append(file)
            }
        }
        return result
    }

    /// P1-02: stage the complete payload on the target volume, validate it,
    /// then swap it in with the old files kept as a rollback point. A trap
    /// restores the old Resources/config if anything fails mid-commit.
    static func transactionalWriteLines(oc: URL, mount: String,
                                                baseResources: URL?,
                                                overlay: URL?,
                                                config: URL?,
                                                replaceResources: Bool) -> (lines: [String], rollback: URL) {
        let token = String(UUID().uuidString.prefix(8)).lowercased()
        let stageDir = oc.appendingPathComponent(".octheme-stage-" + token, isDirectory: true)
        let oldDir = oc.appendingPathComponent(".octheme-old-" + token, isDirectory: true)
        let resources = oc.appendingPathComponent("Resources", isDirectory: true)
        let cfg = oc.appendingPathComponent("config.plist")
        // Paths are assigned to shell variables first: a trap is single-quoted,
        // so embedding shq()'d single-quoted paths inside it would break parsing.
        let neededKB = max(0, (overlay.map { sizeOfDirectory($0) } ?? 0) / 1024) + 4096
        var lines: [String] = [
            "OCT_STAGE=" + shq(stageDir.path),
            "OCT_OLD=" + shq(oldDir.path),
            "OCT_RES=" + shq(resources.path),
            "OCT_CFG=" + shq(cfg.path),
            "test -d " + shq(oc.path),
            "avail=$(/bin/df -k " + shq(mount) + " | /usr/bin/tail -1 | /usr/bin/awk '{print $4}')",
            "test ${avail:-0} -gt \(neededKB) || { echo 'EFI 分区可用空间不足，已取消写入'; exit 1; }",
            // Rollback is unconditional on any premature exit: the trap is
            // removed explicitly only after every move succeeds. Gating on a
            // COMMITTED flag here was wrong — the flag was set immediately
            // before `trap - EXIT`, so a failure between moving the original
            // aside and the final commit never restored it, leaving the EFI
            // with no Resources/config. Check the old-dir contents instead.
            "trap 'if [ -d \"$OCT_OLD\" ]; then "
                + (replaceResources ? "if [ -d \"$OCT_OLD/Resources\" ]; then /bin/rm -rf \"$OCT_RES\"; /bin/mv \"$OCT_OLD/Resources\" \"$OCT_RES\"; fi; " : "")
                + (config != nil ? "if [ -f \"$OCT_OLD/config.plist\" ]; then /bin/cp -f \"$OCT_OLD/config.plist\" \"$OCT_CFG\"; fi; " : "")
                + "fi; /bin/rm -rf \"$OCT_STAGE\"' EXIT",
            "/bin/rm -rf \"$OCT_STAGE\"",
            "/bin/mkdir -p \"$OCT_STAGE/current\"",
        ]
        if let base = baseResources {
            lines.append("if [ -d " + shq(base.path) + " ]; then /bin/cp -R "
                         + shq(base.path + "/.") + " \"$OCT_STAGE/current/\"; fi")
        }
        if let overlay = overlay {
            lines.append("if [ -d " + shq(overlay.path) + " ]; then /bin/cp -R "
                         + shq(overlay.path + "/.") + " \"$OCT_STAGE/current/\"; fi")
        }
        if let config = config {
            lines.append("/bin/cp " + shq(config.path) + " \"$OCT_STAGE/config.plist\"")
            lines.append("/usr/bin/plutil -lint \"$OCT_STAGE/config.plist\"")
        }
        lines.append("/bin/mkdir -p \"$OCT_OLD\"")
        if replaceResources {
            lines.append("if [ -d \"$OCT_RES\" ]; then /bin/mv \"$OCT_RES\" \"$OCT_OLD/Resources\"; fi")
        }
        if config != nil {
            lines.append("if [ -f \"$OCT_CFG\" ]; then /bin/mv \"$OCT_CFG\" \"$OCT_OLD/config.plist\"; fi")
        }
        if replaceResources {
            lines.append("/bin/mv \"$OCT_STAGE/current\" \"$OCT_RES\"")
        }
        if config != nil {
            lines.append("/bin/mv \"$OCT_STAGE/config.plist\" \"$OCT_CFG\"")
        }
        lines += ["trap - EXIT", "/bin/rm -rf \"$OCT_STAGE\""]
        return (lines, oldDir)
    }

    static func listBackups() -> [BackupItem] {
        let items = (try? fm.contentsOfDirectory(at: Paths.backups,
                                                 includingPropertiesForKeys: nil)) ?? []
        return items.filter { efiIsDir($0) }.compactMap { dir in
            let meta = jsonRead(dir.appendingPathComponent("backup.json")) ?? [:]
            return BackupItem(id: dir.lastPathComponent, dir: dir,
                              time: meta["time"] as? String ?? "",
                              device: meta["device"] as? String ?? "",
                              mountPoint: meta["mountPoint"] as? String ?? "",
                              volumeUUID: meta["volumeUUID"] as? String ?? "",
                              theme: meta["theme"] as? String ?? dir.lastPathComponent,
                              sizeText: meta["sizeText"] as? String ?? "",
                              hasResources: meta["hasResources"] as? Bool ?? false)
        }.sorted { $0.id > $1.id }
    }

    // MARK: EFI 配置包（按分区导出 / 安装）

    /// 从已选中的 EFI 分区生成可公开分享的配置包。
    /// 只包含 EFI/OC/Resources 与一个最小的 config.plist（PickerMode / PickerVariant），
    /// 明确排除 PlatformInfo、NVRAM、ACPI、Kexts、Drivers、Tools 等机器相关内容。
    static func makeConfigPackage(device dev: String, mount: String, to zip: URL) throws -> URL {
        let mp = try verify(device: dev, mount: mount)
        let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
        let volume = asString(diskutilInfo(dev)?["VolumeName"])
        return try makeConfigPackage(oc: oc, volumeName: volume, to: zip)
    }

    /// 内部实现：只依赖一个 EFI/OC 目录，便于离线验证打包内容而不必挂载真实分区。
    static func makeConfigPackage(oc: URL, volumeName: String, to zip: URL) throws -> URL {
        guard efiIsDir(oc) else {
            throw EFIError.message(L("该 EFI 分区中未找到 EFI/OC 目录，请确认选择了正确的分区"))
        }
        let cfg = oc.appendingPathComponent("config.plist")
        guard let cfgData = try? Data(contentsOf: cfg), let pl = plistRead(cfgData) else {
            throw EFIError.message("未找到或无法解析 EFI/OC/config.plist")
        }
        let res = oc.appendingPathComponent("Resources", isDirectory: true)
        guard efiIsDir(res) else {
            throw EFIError.message("该分区没有 EFI/OC/Resources，无法生成 EFI 配置包")
        }

        let stage = Paths.scratch.appendingPathComponent(
            "efi_pkg_" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        let stageOC = stage.appendingPathComponent("EFI/OC", isDirectory: true)
        try fm.createDirectory(at: stageOC, withIntermediateDirectories: true)
        try copyTree(res, stageOC.appendingPathComponent("Resources", isDirectory: true))

        let misc = asDict(pl["Misc"])
        let boot = asDict(misc["Boot"])
        let mode = asString(boot["PickerMode"])
        let variant = variantLayout(asString(boot["PickerVariant"]), fallback: "")
        let minimal: [String: Any] = [
            "Misc": ["Boot": [
                "PickerMode": mode.isEmpty ? "External" : mode,
                "PickerVariant": variant.config,
            ]]
        ]
        let outCfg = try PropertyListSerialization.data(fromPropertyList: minimal,
                                                         format: .xml, options: 0)
        try outCfg.write(to: stageOC.appendingPathComponent("config.plist"))

        let manifest: [String: Any] = [
            "kind": "oc-efi-config",
            "version": 1,
            "created": stamp("yyyy-MM-dd HH:mm:ss"),
            "sourceVolume": volumeName,
            "pickerMode": mode.isEmpty ? "External" : mode,
            "pickerVariant": variant.config,
            "variantRelative": variant.relative,
            "includes": ["EFI/OC/Resources", "EFI/OC/config.plist (minimal)"],
            "excluded": ["PlatformInfo", "NVRAM", "ACPI", "Kexts", "Drivers",
                         "Tools", "UEFI", "DeviceProperties", "Booter"],
            "target": "EFI/OC",
        ]
        try jsonWrite(manifest, to: stage.appendingPathComponent("oc-efi-manifest.json"))

        if fm.fileExists(atPath: zip.path) { try fm.removeItem(at: zip) }
        let r = shellRun("/usr/bin/ditto",
                         ["-c", "-k", "--norsrc", "--noextattr", stage.path, zip.path],
                         timeout: 240)
        if !r.ok {
            throw EFIError.message(L("打包失败：") + (r.err.isEmpty ? r.out : r.err))
        }
        return zip
    }

    /// 只把包里的 PickerMode / PickerVariant 合并进目标 config.plist，
    /// 其余键值（PlatformInfo / NVRAM / ACPI / Kernel / UEFI / …）原样保留。
    static func mergePickerSettings(target pl: [String: Any],
                                    packageBoot: [String: Any],
                                    variant configValue: String) -> [String: Any] {
        var out = pl
        var misc = asDict(out["Misc"])
        var boot = asDict(misc["Boot"])
        let mode = asString(packageBoot["PickerMode"])
        boot["PickerMode"] = mode.isEmpty ? "External" : mode
        boot["PickerVariant"] = configValue
        misc["Boot"] = boot
        out["Misc"] = misc
        return out
    }

    private static func packageRoot(in dir: URL) throws -> URL {
        if fm.fileExists(atPath: dir.appendingPathComponent("oc-efi-manifest.json").path) {
            return dir
        }
        let children = (try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        for c in children where efiIsDir(c) {
            if fm.fileExists(atPath: c.appendingPathComponent("oc-efi-manifest.json").path) {
                return c
            }
        }
        throw EFIError.message("EFI 配置包缺少 oc-efi-manifest.json，已中止安装")
    }

    /// 把下载的 EFI 配置包写入用户所选的目标 EFI 分区。
    /// 只合并 PickerMode / PickerVariant，不覆盖机器相关配置；写入前自动备份。
    static func installConfigPackage(zip: URL, device dev: String, mount: String) -> ActionResult {
        do {
            let mp = try verify(device: dev, mount: mount)
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            return try installConfigPackage(zip: zip, oc: oc, device: dev, mount: mp)
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    /// 内部实现：只依赖目标 EFI/OC 目录，便于离线 dry-run 验证安装脚本，
    /// 不必挂载真实 EFI 分区。公开入口仍会先做 device / mount 一致性校验。
    static func installConfigPackage(zip: URL, oc: URL, device dev: String,
                                     mount: String) throws -> ActionResult {
        do {
            guard efiIsDir(oc) else {
                throw EFIError.message(L("目标分区中未找到 EFI/OC 目录，已中止安装"))
            }
            try assertVaultSafe(oc: oc)
            let cfg = oc.appendingPathComponent("config.plist")
            guard let cfgData = try? Data(contentsOf: cfg), let pl = plistRead(cfgData) else {
                throw EFIError.message(L("目标分区的 config.plist 不存在或无法解析，已中止安装"))
            }

            let extract = Paths.scratch.appendingPathComponent(
                "efi_install_" + UUID().uuidString, isDirectory: true)
            defer { try? fm.removeItem(at: extract) }
            try fm.createDirectory(at: extract, withIntermediateDirectories: true)
            try safeExtractZip(zip, into: extract)
            let root = try packageRoot(in: extract)
            let mf = jsonRead(root.appendingPathComponent("oc-efi-manifest.json")) ?? [:]
            guard asString(mf["kind"]) == "oc-efi-config" else {
                throw EFIError.message(L("EFI 配置包格式不正确，已中止安装"))
            }
            let pkgOC = root.appendingPathComponent("EFI/OC", isDirectory: true)
            let pkgRes = pkgOC.appendingPathComponent("Resources", isDirectory: true)
            guard efiIsDir(pkgRes) else {
                throw EFIError.message("EFI 配置包中缺少 EFI/OC/Resources，已中止安装")
            }
            let pkgCfg = pkgOC.appendingPathComponent("config.plist")
            guard let pkgData = try? Data(contentsOf: pkgCfg), let pkgPl = plistRead(pkgData) else {
                throw EFIError.message(L("EFI 配置包中缺少最小 config.plist，已中止安装"))
            }
            let pkgBoot = asDict(asDict(pkgPl["Misc"])["Boot"])
            let layout = variantLayout(asString(pkgBoot["PickerVariant"]),
                                       fallback: asString(mf["variantRelative"]))
            let imageComps = layout.relative.split(separator: "/").map(String.init)
            guard !imageComps.isEmpty else {
                throw EFIError.message(L("EFI 配置包没有有效的 PickerVariant，已中止安装"))
            }

            // 备份编号需匹配 restore() 的白名单正则，后缀用 t_ + 十六进制串；
            // 用随机十六进制避免同一秒内连续安装时备份目录重名。
            let suffix = "t_" + String(UUID().uuidString.prefix(8)).lowercased()
            let backup = try makeBackup(oc: oc, device: dev, mount: mount,
                                        theme: L("EFI 配置包"), suffix: suffix)
            let stage = Paths.scratch.appendingPathComponent(
                "efi_stage_" + UUID().uuidString, isDirectory: true)
            defer { try? fm.removeItem(at: stage) }
            try fm.createDirectory(at: stage, withIntermediateDirectories: true)

            var srcImage = pkgRes.appendingPathComponent("Image", isDirectory: true)
            var stageImage = stage.appendingPathComponent("Image", isDirectory: true)
            for c in imageComps {
                srcImage.appendPathComponent(c, isDirectory: true)
                stageImage.appendPathComponent(c, isDirectory: true)
            }
            // P1-05: never point PickerVariant at a variant that will be empty
            // after installation. The package or the target must supply icons.
            var targetImage = oc.appendingPathComponent("Resources/Image", isDirectory: true)
            for c in imageComps { targetImage.appendPathComponent(c, isDirectory: true) }
            let icnsIn = { (dir: URL) -> [String] in
                guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
                return names.filter { ($0 as NSString).pathExtension.lowercased() == "icns" }
            }
            guard !icnsIn(srcImage).isEmpty || !icnsIn(targetImage).isEmpty else {
                throw EFIError.message(L("EFI 配置包与目标分区都没有该 PickerVariant 的图标，安装后启动菜单会回退到文本模式，已中止安装"))
            }
            if efiIsDir(srcImage) { try copyTree(srcImage, stageImage) }
            for folder in ["Font", "Label", "Audio"] {
                let s = pkgRes.appendingPathComponent(folder, isDirectory: true)
                if efiIsDir(s) {
                    try copyTree(s, stage.appendingPathComponent(folder, isDirectory: true))
                }
            }
            // EFI config packages made by older app versions store the chime in
            // Resources/Sound; fold them into Audio so the installed theme can
            // actually play on OpenCore.
            let legacySound = pkgRes.appendingPathComponent("Sound", isDirectory: true)
            if efiIsDir(legacySound) {
                try copyTree(legacySound, stage.appendingPathComponent("Audio", isDirectory: true))
            }

            let mergedPl = mergePickerSettings(target: pl, packageBoot: pkgBoot,
                                               variant: layout.config)
            let merged = try PropertyListSerialization.data(fromPropertyList: mergedPl,
                                                            format: .xml, options: 0)
            try merged.write(to: stage.appendingPathComponent("config.plist"))

            let tx = transactionalWriteLines(
                oc: oc, mount: mount,
                baseResources: oc.appendingPathComponent("Resources", isDirectory: true),
                overlay: stage,
                config: stage.appendingPathComponent("config.plist"),
                replaceResources: true)
            let done = runEFIWrite(tx.lines, mount: mount)
            if !done.ok {
                return ActionResult(ok: false, message: done.message, backupId: backup.id)
            }
            var warning = ""
            let canopyFile = efiIsFile(oc.appendingPathComponent("Drivers/OpenCanopy.efi"))
            if !canopyFile {
                warning = "\n⚠️ 目标分区 EFI/OC/Drivers 缺少 OpenCanopy.efi，图形菜单不会加载。"
            } else if !canopyEnabled(pl) {
                warning = "\n⚠️ 目标 config.plist 的 UEFI → Drivers 未启用 OpenCanopy.efi，图形菜单不会加载。"
            }
            return ActionResult(ok: true,
                                message: "已把 EFI 配置包写入 \(dev) 的 EFI/OC/Resources，"
                                    + "PickerVariant = \(layout.config)" + warning
                                    + "\n回滚点：\(tx.rollback.path)",
                                backupId: backup.id,
                                inspect: try? EFIInspect.inspect(mount: mount))
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    // MARK: Apply

    static func apply(theme: Theme, device dev: String, mount: String,
                      replace: Bool, enablePicker: Bool, variant: String,
                      progress: ((Double, String) -> Void)? = nil) -> ActionResult {
        do {
            progress?(0.18, "正在校验 EFI 分区与 config.plist…")
            let mp = try verify(device: dev, mount: mount)
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            guard efiIsDir(oc) else {
                throw EFIError.message(L("该 EFI 分区中未找到 EFI/OC 目录，请确认选择了正确的分区"))
            }
            try assertVaultSafe(oc: oc)
            let cfg = oc.appendingPathComponent("config.plist")
            guard efiIsFile(cfg) else {
                throw EFIError.message("未找到 EFI/OC/config.plist，已中止以避免误操作")
            }
            guard let cfgData = try? Data(contentsOf: cfg), var pl = plistRead(cfgData) else {
                throw EFIError.message("config.plist 无法解析")
            }

            // 1) Local backup, no privilege needed.
            progress?(0.24, "配置已读取，正在备份现有 Resources 与 config.plist…")
            let backup = try makeBackup(oc: oc, device: dev, mount: mp,
                                        theme: theme.name, suffix: theme.id)
            progress?(0.34, L("备份完成，正在校验主题资源…"))

            // 2) Stage the theme files locally.
            try fm.createDirectory(at: Paths.scratch, withIntermediateDirectories: true)
            let stage = Paths.scratch.appendingPathComponent("stage_" + UUID().uuidString,
                                                             isDirectory: true)
            // In dry-run validation keep the staged payload so the generated
            // config.plist and directory layout can be inspected afterwards.
            defer {
                if ProcessInfo.processInfo.environment["OCTHEME_DRY_RUN"] != "1" {
                    try? fm.removeItem(at: stage)
                }
            }
            try fm.createDirectory(at: stage, withIntermediateDirectories: true)

            // Icons MUST land in the exact directory that PickerVariant points
            // at. Writing them flat into Resources/Image while config still says
            // "Acidanthera\GoldenGate" makes OpenCanopy fail to load its theme
            // and OpenCore falls back to the built-in text picker.
            let layout = variantLayout(variant, fallback: theme.pickerVariant)
            let imageComps = layout.relative.split(separator: "/").map(String.init)
            let canopyListed = canopyEnabled(pl)

            // A theme with no image assets cannot render the OpenCanopy picker;
            // forcing PickerMode=External on it makes OpenCore fall back to the
            // built-in text menu. Keep the existing mode instead and warn.
            let imageRels = theme.installList("image")
                .filter { ($0 as NSString).pathExtension.lowercased() != "json" }
            let hasImages = !imageRels.isEmpty
            let efiFontDir = oc.appendingPathComponent("Resources/Font", isDirectory: true)

            // OpenCore reads the boot chime from Resources/Audio, never from
            // Resources/Sound. The manifest key stays "sound"; only the on-EFI
            // folder name changes so existing theme packages need no rebuild.
            let buckets: [(String, String)] = [("Image", "image"), ("Font", "font"),
                                                ("Label", "label"), ("Audio", "sound")]
            // Every staged file is validated before it may reach the EFI.
            // OpenCanopy aborts with EFI_UNSUPPORTED — and OpenCore then
            // silently shows the built-in *text* picker — as soon as one
            // resource is malformed. A single corrupt file therefore poisons
            // the whole boot menu, so bad files are dropped here instead of
            // being written.
            var rejected: [String] = []
            var resizedCount = 0
            for (bucketIndex, (folder, key)) in buckets.enumerated() {
                let bucketBase = 0.34 + 0.30 * Double(bucketIndex) / Double(buckets.count)
                progress?(bucketBase, "正在校验 \(folder) 资源…")
                var seen = Set<String>()
                let rels = theme.installList(key).filter { seen.insert($0).inserted }
                let paths = rels.compactMap { theme.url($0) }
                    .filter { $0.pathExtension.lowercased() != "json" }
                    .sorted { fileSize($0) < fileSize($1) }   // highest-resolution last wins
                var bucket = stage.appendingPathComponent(folder, isDirectory: true)
                if folder == "Image" {
                    for c in imageComps { bucket.appendPathComponent(c, isDirectory: true) }
                }
                let role: ResourceValidator.ResourceRole = {
                    switch folder {
                    case "Image": return .image
                    case "Font": return .font
                    case "Label": return .label
                    default: return .audio
                    }
                }()
                for (fileIndex, p) in paths.enumerated() {
                    if fileIndex % 6 == 0 {
                        let fraction = bucketBase + 0.30 / Double(buckets.count)
                            * Double(fileIndex) / Double(max(paths.count, 1))
                        progress?(fraction, "正在校验 \(folder) 资源 \(fileIndex + 1)/\(paths.count)…")
                    }
                    var verdict = ResourceValidator.validate(p, role: role)
                    var source = p
                    var downsampled = false
                    if !verdict.ok, let resized = resizedIconForOC(p, stage: stage) {
                        // 主题图标是 256/512 等超标尺寸：降采样到 128/256 再写入，
                        // 保留主题图案，避免 OpenCanopy 回退到默认图标。
                        source = resized
                        verdict = ResourceValidator.validate(resized, role: .image)
                        downsampled = verdict.ok
                        if downsampled { resizedCount += 1 }
                    }
                    if !verdict.ok {
                        rejected.append("\(p.lastPathComponent)（\(verdict.reason)）")
                        continue
                    }
                    let out = bucket.appendingPathComponent(p.lastPathComponent)
                    // 降采样后的文件比原图小，不能用原尺寸比较；以最终来源为准。
                    if !downsampled && efiIsFile(out) && fileSize(out) > fileSize(source) { continue }
                    try fm.createDirectory(at: out.deletingLastPathComponent(),
                                           withIntermediateDirectories: true)
                    if efiIsFile(out) { try fm.removeItem(at: out) }
                    try fm.copyItem(at: source, to: out)
                }
            }
            progress?(0.66, L("正在补齐必需图标与字体…"))

            // The mandatory icons are the ones OpenCanopy cannot start without:
            // their index is below ICON_NUM_MANDATORY, so a missing or broken
            // one aborts the whole picker. Many store packages ship only a
            // handful of icons, and `replace` wipes the variant directory —
            // which would delete the icons the target EFI already has.
            // Whatever the theme does not provide is therefore topped up from
            // the EFI's own variant directory (or the stock GoldenGate set).
            var stageImage = stage.appendingPathComponent("Image", isDirectory: true)
            for c in imageComps { stageImage.appendPathComponent(c, isDirectory: true) }
            // Missing or malformed mandatory icons are repaired automatically
            // from the target EFI or the bundled legal base set. A write is
            // refused only when no valid donor exists at all.
            let topUp = topUpMandatoryIcons(stageImage: stageImage, oc: oc,
                                            layoutRelative: layout.relative)
            let missingMandatory = topUp.filled

            // 非强制、但决定"这条启动项有没有图"的几个：OpenCanopy 会按条目类型
            // 单独找 ExtTool / ExtResetNVRAM / OpticalDrive / Other，主题通常只备了
            // 通用版，缺了就在日志里报 Not Found，条目只剩文字。
            let canopyFilled = CanopyIconFallback.fill(in: stageImage)

            // The font must survive the install. Store themes frequently ship
            // no font at all, and a *broken* font on the EFI (which is exactly
            // what makes OpenCanopy fall back to the text picker) must not be
            // carried over. The theme's own font wins when it is valid,
            // otherwise the EFI keeps the font it already has.
            let efiFontItems = (try? fm.contentsOfDirectory(at: efiFontDir,
                                                             includingPropertiesForKeys: nil)) ?? []
            let efiFontBroken = efiFontItems.filter { url in
                ["bin", "png"].contains(url.pathExtension.lowercased())
                    && !ResourceValidator.validate(url, role: .font).ok
            }.map { $0.lastPathComponent }
            let stagedFontItems = (try? fm.contentsOfDirectory(
                at: stage.appendingPathComponent("Font", isDirectory: true),
                includingPropertiesForKeys: nil)) ?? []
            let themeFontBroken = stagedFontItems.filter { url in
                ["bin", "png"].contains(url.pathExtension.lowercased())
                    && !ResourceValidator.validate(url, role: .font).ok
            }.map { $0.lastPathComponent }
            let fontAfterInstall: Bool
            if !themeFontBroken.isEmpty {
                // The theme's font is unusable — keep the EFI's font instead.
                for name in themeFontBroken {
                    try? fm.removeItem(at: stage.appendingPathComponent("Font", isDirectory: true)
                        .appendingPathComponent(name))
                }
                fontAfterInstall = efiFontBroken.isEmpty
                    && efiFontItems.contains { $0.lastPathComponent == "Font_1x.bin" }
                    && efiFontItems.contains { $0.lastPathComponent == "Font_2x.bin" }
            } else {
                // Both scales of the BMF glyph table must be present and valid:
                // OpenCanopy aborts the whole picker when either is missing.
                let stagedFont = stage.appendingPathComponent("Font", isDirectory: true)
                func fontOK(_ name: String) -> Bool {
                    let url = stagedFont.appendingPathComponent(name)
                    guard efiIsFile(url) else { return false }
                    return ResourceValidator.validate(url, role: .font).ok
                }
                let themeHasBoth = fontOK("Font_1x.bin") && fontOK("Font_2x.bin")
                if themeHasBoth {
                    fontAfterInstall = true
                } else {
                    // The theme ships no usable font pair — fall back to the
                    // EFI's own font, provided that one is intact.
                    fontAfterInstall = efiFontBroken.isEmpty
                        && efiFontItems.contains { $0.lastPathComponent == "Font_1x.bin" }
                        && efiFontItems.contains { $0.lastPathComponent == "Font_2x.bin" }
                    if fontAfterInstall {
                        for name in ["Font_1x.bin", "Font_2x.bin"] {
                            let dst = stagedFont.appendingPathComponent(name)
                            let src = efiFontDir.appendingPathComponent(name)
                            if !efiIsFile(dst), efiIsFile(src),
                               ResourceValidator.validate(src, role: .font).ok {
                                try? fm.createDirectory(at: stagedFont,
                                                       withIntermediateDirectories: true)
                                try? fm.removeItem(at: dst)
                                try? fm.copyItem(at: src, to: dst)
                            }
                        }
                    }
                }
            }

            // P1-05: after automatic top-up, only refuse when the final payload
            // still lacks a mandatory icon or a usable bitmap font pair.
            var stillMissing: [String] = []
            for name in ResourceValidator.mandatoryIcons {
                let f = stageImage.appendingPathComponent(name + ".icns")
                if !efiIsFile(f) || !ResourceValidator.validate(f, role: .image).ok {
                    stillMissing.append(name + ".icns")
                }
            }
            guard stillMissing.isEmpty else {
                throw EFIError.message(L("必需图标（")
                    + stillMissing.prefix(6).joined(separator: "、")
                    + "）缺少或校验不通过，且本机 EFI 与内置基底都没有可用于自动补齐的合法 ICNS，已取消写入 EFI。")
            }
            guard fontAfterInstall else {
                throw EFIError.message("主题与目标 EFI 都没有可用的 Font_1x.bin / Font_2x.bin，启动项文字无法渲染，已取消写入 EFI。")
            }

            // Always rewrite PickerVariant. Leaving a stale value that points at
            // a variant directory we just removed is a classic text-picker bug.
            var misc = asDict(pl["Misc"])
            var boot = asDict(misc["Boot"])
            if enablePicker && hasImages { boot["PickerMode"] = "External" }
            boot["PickerVariant"] = layout.config
            misc["Boot"] = boot
            pl["Misc"] = misc
            progress?(0.76, "正在生成 config.plist…")
            let data = try PropertyListSerialization.data(fromPropertyList: pl,
                                                          format: .xml, options: 0)
            try data.write(to: stage.appendingPathComponent("config.plist"))

            // 3) Privileged transactional commit. The full Resources tree is
            // staged with the new payload overlaid, so other picker variants
            // survive, and the old tree is kept for rollback.
            progress?(0.80, L("正在准备 EFI 事务写入…"))
            let tx = transactionalWriteLines(
                oc: oc, mount: mp,
                baseResources: oc.appendingPathComponent("Resources", isDirectory: true),
                overlay: stage,
                config: stage.appendingPathComponent("config.plist"),
                replaceResources: true)
            let canopyFile = efiIsFile(oc.appendingPathComponent("Drivers/OpenCanopy.efi"))
            progress?(0.86, L("正在写入 EFI（可能弹管理员密码）…"))
            let done = runEFIWrite(tx.lines, mount: mp)
            if !done.ok {
                return ActionResult(ok: false, message: done.message, backupId: backup.id)
            }
            progress?(0.96, L("EFI 写入完成，正在读回校验…"))
            var warning = ""
            if !canopyFile {
                warning = "\n⚠️ EFI/OC/Drivers 缺少 OpenCanopy.efi，图形菜单不会加载。请放入与 OpenCore 同版本的驱动。"
            } else if !canopyListed {
                warning = "\n⚠️ config.plist 的 UEFI → Drivers 未启用 OpenCanopy.efi，图形菜单不会加载。"
            }
            if enablePicker && !hasImages {
                warning += "\n⚠️ 该主题没有任何图片资源，图形选取器无法加载，已保留原有 PickerMode（请先在编辑器里添加背景与图标，或用「＋ 新建」从 EFI 复制主题）。"
            }
            if enablePicker && hasImages && !fontAfterInstall {
                warning += "\n⚠️ 目标 EFI 与主题都缺少可用的 Resources/Font 字体，启动项文字无法显示，重启会回退到文本菜单。请从 OpenCore 复制 Resources/Font 到 EFI。"
            }
            if resizedCount > 0 {
                warning += "\nℹ️ 已将 \(resizedCount) 个尺寸过大的启动项图标自动缩放到 OpenCore 要求的 128×128 / 256×256（图案保留）。"
            }
            if !rejected.isEmpty {
                let list = rejected.prefix(6).joined(separator: "、")
                let more = rejected.count > 6 ? " 等 \(rejected.count) 个" : ""
                warning += "\n⚠️ 已跳过 \(rejected.count) 个损坏的资源（\(list)\(more)），未写入 EFI。"
            }
            if !missingMandatory.isEmpty {
                let list = missingMandatory.prefix(6).joined(separator: "、")
                let more = missingMandatory.count > 6 ? " 等 \(missingMandatory.count) 个" : ""
                warning += "\n⚠️ 主题缺少或校验不通过的必需图标（\(list)\(more)），已自动从合法基底补齐并读回校验。"
            }
            if !canopyFilled.isEmpty {
                warning += "\nℹ️ 已为 \(canopyFilled.count) 个分类图标补上通用版副本"
                    + "（\(canopyFilled.joined(separator: "、"))），避免对应启动项只剩文字。"
            }
            progress?(0.99, L("写入完成，正在整理结果…"))
            return ActionResult(ok: true,
                                message: "已把「\(theme.name)」写入 EFI/OC/Resources/Image/\(layout.relative)，"
                                    + "PickerVariant = \(layout.config)" + warning
                                    + "\n回滚点：\(tx.rollback.path)",
                                backupId: backup.id,
                                inspect: try? EFIInspect.inspect(mount: mp))
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    // MARK: OpenCanopy driver install / update

    /// Install or replace `EFI/OC/Drivers/OpenCanopy.efi` from a user-supplied
    /// file (extracted from the OpenCore RELEASE package matching their build)
    /// and enable it in `UEFI -> Drivers`. We never bundle a driver ourselves:
    /// OpenCanopy must be the exact version/architecture as OpenCore.efi, or
    /// the picker silently falls back to the built-in text menu.
    static func installCanopyDriver(source: URL, device dev: String, mount: String) -> ActionResult {
        do {
            let mp = try verify(device: dev, mount: mount)
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            let cfg = oc.appendingPathComponent("config.plist")
            guard efiIsDir(oc), efiIsFile(cfg) else {
                return .fail("该分区缺少 EFI/OC/config.plist，无法安装驱动")
            }
            guard efiIsFile(source) else { return .fail("找不到所选的 OpenCanopy.efi 文件") }

            // Validate the candidate is a real EFI binary before anything is
            // written, and that it matches the installed OpenCore architecture.
            let srcArch = efiBinaryArch(source)
            guard srcArch == .x64 || srcArch == .ia32 || srcArch == .arm64 else {
                return .fail("所选文件不是合法的 EFI 驱动（架构无法识别）。请从 OpenCore 官方 RELEASE 包里解压 OpenCanopy.efi，不要用文本编辑器另存或改扩展名。")
            }
            let ocURL = oc.appendingPathComponent("OpenCore.efi")
            var expectedArch: EFIBinaryArch = .unknown
            if efiIsFile(ocURL) {
                expectedArch = efiBinaryArch(ocURL)
                if expectedArch != .unknown, expectedArch != .invalid, expectedArch != srcArch {
                    return .fail("架构不匹配：目标 EFI 的 OpenCore.efi 是 \(expectedArch.display)，所选驱动是 \(srcArch.display)。请从同版本、同架构的 OpenCore 包里取 OpenCanopy.efi。")
                }
            }
            try assertVaultSafe(oc: oc)
            guard let data = try? Data(contentsOf: cfg), var pl = plistRead(data) else {
                return .fail("config.plist 无法解析，已中止")
            }

            // Enable OpenCanopy in UEFI -> Drivers, preserving all other entries.
            var uefi = asDict(pl["UEFI"])
            var drivers = uefi["Drivers"] as? [Any] ?? []
            var found = false
            for i in drivers.indices {
                if let s = drivers[i] as? String, s.lowercased() == "opencanopy.efi" {
                    drivers[i] = "OpenCanopy.efi"; found = true
                } else if let d = drivers[i] as? [String: Any],
                          asString(d["Path"]).lowercased() == "opencanopy.efi" {
                    var fixed = d; fixed["Enabled"] = true; fixed["Path"] = "OpenCanopy.efi"
                    drivers[i] = fixed; found = true
                }
            }
            if !found { drivers.append("OpenCanopy.efi") }
            uefi["Drivers"] = drivers
            pl["UEFI"] = uefi

            let backup = try makeBackup(oc: oc, device: dev, mount: mp,
                                        theme: L("安装 OpenCanopy 驱动前快照"),
                                        suffix: "canopy")

            // makeBackup snapshots Resources + config.plist but not Drivers.
            // Keep the previous driver in the same backup dir so a restore can
            // put it back too.
            let driversDir = oc.appendingPathComponent("Drivers", isDirectory: true)
            let driverDst = driversDir.appendingPathComponent("OpenCanopy.efi")
            if efiIsFile(driverDst) {
                try? fm.copyItem(at: driverDst,
                                 to: backup.dir.appendingPathComponent("OpenCanopy.efi.bak"))
            }

            // Stage the validated config in scratch, then let the shared
            // transactional writer validate + commit it (Vault/space/plutil
            // checks, trap-based rollback). The driver itself is tiny and is
            // copied in the same privileged script right before the config
            // commit, so a failure anywhere still triggers the tx trap.
            Paths.ensure()
            let tmpCfg = Paths.scratch.appendingPathComponent("canopy-config-\(UUID().uuidString).plist")
            let stagedCfgData = try PropertyListSerialization.data(fromPropertyList: pl,
                                                                   format: .xml, options: 0)
            try stagedCfgData.write(to: tmpCfg)
            defer { try? fm.removeItem(at: tmpCfg) }

            let tx = transactionalWriteLines(oc: oc, mount: mp,
                                              baseResources: nil, overlay: nil,
                                              config: tmpCfg, replaceResources: false)
            // Insert the driver install right after the trap is armed but
            // before `mkdir "$OCT_OLD"`. If the copy fails here, the trap fires
            // with an empty/absent OLD dir, so nothing is rolled back and both
            // config and the original driver remain untouched.
            var merged = tx.lines
            let mkdirOldIdx = merged.firstIndex { $0 == "/bin/mkdir -p \"$OCT_OLD\"" } ?? merged.count
            let driverStep = [
                "/bin/mkdir -p " + shq(driversDir.path),
                "/bin/cp " + shq(source.path) + " " + shq(driverDst.path),
            ]
            merged.insert(contentsOf: driverStep, at: mkdirOldIdx)

            let done = runEFIWrite(merged, mount: mp)
            guard done.ok else {
                return ActionResult(ok: false, message: done.message, backupId: backup.id)
            }
            let archNote = expectedArch == .unknown ? "" : "（架构 \(srcArch.display)，与 OpenCore 一致）"
            return ActionResult(ok: true,
                                message: "已安装并启用 OpenCanopy.efi\(archNote)，重启即可看到图形启动菜单。\n回滚点：\(tx.rollback.path)",
                                backupId: backup.id,
                                inspect: try? EFIInspect.inspect(mount: mp))
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    // MARK: Boot chime toggle (UEFI -> Audio)

    /// Enable or disable the OpenCore boot chime. `AudioSupport` is the master
    /// switch (OpenCore never plays when false); `PlayChime` selects the policy.
    /// Save an edited config.plist through the same staged + backed-up writer
    /// used by theme apply and boot-chime changes, so "Backups / Restore" can
    /// put the previous config back exactly.
    static func saveConfig(_ plist: [String: Any], device dev: String,
                           mount: String) -> ActionResult {
        do {
            let mp = try verify(device: dev, mount: mount)
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            guard efiIsDir(oc) else { return .fail(L("未找到 EFI/OC 目录")) }
            let cfg = oc.appendingPathComponent("config.plist")
            guard efiIsFile(cfg) else { return .fail(L("未找到 config.plist")) }

            // Serialise first: an unrepresentable value must fail before any
            // backup or write is attempted.
            let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                          format: .xml, options: 0)
            let backup = try makeBackup(oc: oc, device: dev, mount: mp,
                                        theme: L("config 编辑前快照"),
                                        suffix: "config-edit")
            Paths.ensure()
            let tmp = Paths.scratch.appendingPathComponent(
                "config-edit-\(UUID().uuidString).plist")
            try data.write(to: tmp)
            let tx = transactionalWriteLines(oc: oc, mount: mp,
                                              baseResources: nil, overlay: nil,
                                              config: tmp, replaceResources: false)
            let done = runEFIWrite(tx.lines, mount: mp)
            try? fm.removeItem(at: tmp)
            guard done.ok else {
                return ActionResult(ok: false, message: done.message, backupId: backup.id)
            }
            return ActionResult(ok: true,
                                message: L("config.plist 已写入并自动备份") + "\n"
                                    + LT("备份编号：{0}", "\(backup.id)"),
                                backupId: backup.id,
                                inspect: try? EFIInspect.inspect(mount: mp))
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    /// Replace a subtree of EFI/OC with files downloaded by Sync. The old
    /// subtree is kept alongside the new one until the copy succeeds, and is
    /// restored by the trap on any failure. Uses the same backup list as the
    /// other writers so the previous state stays recoverable.
    static func syncFiles(from src: URL, into subpath: String,
                          device dev: String, mount: String) -> ActionResult {
        do {
            let mp = try verify(device: dev, mount: mount)
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            guard efiIsDir(oc) else { return .fail(L("未找到 EFI/OC 目录")) }
            let backup = try makeBackup(oc: oc, device: dev, mount: mp,
                                        theme: L("Sync 更新前快照"), suffix: "sync")
            let token = String(UUID().uuidString.prefix(8)).lowercased()
            let old = oc.appendingPathComponent(".octheme-sync-old-" + token, isDirectory: true)
            let target = oc.appendingPathComponent(subpath, isDirectory: true)
            let lines: [String] = [
                "OCT_OLD=" + shq(old.path),
                "OCT_TGT=" + shq(target.path),
                "OCT_SRC=" + shq(src.path),
                "trap 'if [ -d \"$OCT_OLD\" ]; then /bin/rm -rf \"$OCT_TGT\"; "
                    + "/bin/mv \"$OCT_OLD\" \"$OCT_TGT\"; fi' EXIT",
                "/bin/mkdir -p \"$OCT_OLD\"",
                "if [ -d \"$OCT_TGT\" ]; then /bin/cp -R \"$OCT_TGT/.\" \"$OCT_OLD/\"; fi",
                "/bin/mkdir -p \"$OCT_TGT\"",
                "/bin/cp -R " + shq(src.path + "/.") + " \"$OCT_TGT/\"",
                "trap - EXIT",
                "/bin/rm -rf \"$OCT_OLD\"",
            ]
            let done = runEFIWrite(lines, mount: mp)
            guard done.ok else {
                return ActionResult(ok: false, message: done.message, backupId: backup.id)
            }
            return ActionResult(ok: true,
                                message: L("同步完成，已自动备份。")
                                    + "\n" + LT("备份编号：{0}", "\(backup.id)"),
                                backupId: backup.id,
                                inspect: try? EFIInspect.inspect(mount: mp))
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    /// Per OpenCore Configuration.tex the valid values are Auto / Enabled /
    /// Disabled — note "Enabled", not "Enable" (an older app typo OpenCore
    /// silently ignored, falling back to Auto). We keep the existing
    /// AudioDevice/Codec/OutMask untouched.
    /// mode: "on" -> AudioSupport=true, PlayChime=Enabled
    ///       "auto" -> AudioSupport=true, PlayChime=Auto (follows system)
    ///       "off" -> AudioSupport=false (PlayChime left as-is)
    static func setBootChime(mode: String, device dev: String, mount: String) -> ActionResult {
        guard ["on", "auto", "off"].contains(mode) else {
            return .fail("无效的开机音效模式")
        }
        do {
            let mp = try verify(device: dev, mount: mount)
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            let cfg = oc.appendingPathComponent("config.plist")
            guard efiIsDir(oc), efiIsFile(cfg) else {
                return .fail("该分区缺少 EFI/OC/config.plist")
            }
            try assertVaultSafe(oc: oc)
            guard let data = try? Data(contentsOf: cfg), var pl = plistRead(data) else {
                return .fail("config.plist 无法解析，已中止")
            }
            var uefi = asDict(pl["UEFI"])
            var audio = asDict(uefi["Audio"])
            let hadAudio = !audio.isEmpty
            let devicePath = asString(audio["AudioDevice"])
            if mode != "off" && devicePath.isEmpty && !hadAudio {
                return .fail("config.plist 没有 UEFI → Audio 配置，且无法推断声卡路径；请先用能播放音效的 EFI 配置作为基础。")
            }
            var audioDxeEnabledNow = false
            if mode == "off" {
                audio["AudioSupport"] = false
            } else {
                audio["AudioSupport"] = true
                audio["PlayChime"] = (mode == "on") ? "Enabled" : "Auto"
                if audio["AudioOutMask"] == nil { audio["AudioOutMask"] = 1 }
                if audio["AudioCodec"] == nil { audio["AudioCodec"] = 0 }

                // Turning the chime on is useless without the audio backend:
                // enable AudioDxe.efi automatically when its file is present.
                // Do not copy a driver we did not bring — only flip the config
                // entry for a driver the user already has on this EFI.
                let dxeURL = oc.appendingPathComponent("Drivers/AudioDxe.efi")
                if efiIsFile(dxeURL) {
                    audioDxeEnabledNow = enableAudioDxeDriver(in: &pl)
                    uefi = asDict(pl["UEFI"])   // refresh after the helper edited it
                }
            }
            uefi["Audio"] = audio
            pl["UEFI"] = uefi

            let backup = try makeBackup(oc: oc, device: dev, mount: mp,
                                        theme: L("开机音效修改前快照"),
                                        suffix: "chime")

            let stagedCfg = try PropertyListSerialization.data(fromPropertyList: pl,
                                                               format: .xml, options: 0)
            Paths.ensure()
            let tmpCfg = Paths.scratch.appendingPathComponent("chime-config-\(UUID().uuidString).plist")
            try stagedCfg.write(to: tmpCfg)
            let tx = transactionalWriteLines(oc: oc, mount: mp,
                                              baseResources: nil, overlay: nil,
                                              config: tmpCfg, replaceResources: false)
            let done = runEFIWrite(tx.lines, mount: mp)
            try? FileManager.default.removeItem(at: tmpCfg)
            guard done.ok else {
                return ActionResult(ok: false, message: done.message, backupId: backup.id)
            }
            let label = mode == "off" ? "已关闭开机音效" :
                        (mode == "on" ? "已开启开机音效（每次启动必响）" : "已设为开机音效跟随系统设置")
            let fresh = try? EFIInspect.inspect(mount: mp)
            var hint = audioDxeEnabledNow ? "\n\n已自动在 UEFI → Drivers 启用 AudioDxe.efi（驱动文件本来就在 EFI 里）。" : ""
            if mode != "off", let advice = fresh?.audioAdvice, !advice.isEmpty {
                hint += "\n\n注意：\(advice)"
            }
            return ActionResult(ok: true,
                                message: label + "。已自动备份 config.plist，可一键恢复。回滚点：\(tx.rollback.path)" + hint,
                                backupId: backup.id,
                                inspect: fresh)
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    /// Replace OpenCore's boot chime from a user-selected audio file. The file
    /// is normalised to the one WAV name OpenCore reads, stale mp3/legacy Sound
    /// copies are removed, and AudioSupport/PlayChime are switched on so the
    /// new sound is actually used. Resources + config are staged and swapped
    /// through the same transactional writer as theme apply, so the existing
    /// backup list can restore the previous sound exactly.
    static func installBootChime(from source: URL, device dev: String, mount: String) -> ActionResult {
        let prepared = prepareBootChimeWAV(from: source)
        guard let wav = prepared.url else { return .fail(prepared.detail) }
        defer { if let d = prepared.tempDir { try? fm.removeItem(at: d) } }
        do {
            let mp = try verify(device: dev, mount: mount)
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            let cfg = oc.appendingPathComponent("config.plist")
            guard efiIsDir(oc), efiIsFile(cfg) else {
                return .fail("该分区缺少 EFI/OC/config.plist")
            }
            try assertVaultSafe(oc: oc)
            guard let data = try? Data(contentsOf: cfg), var pl = plistRead(data) else {
                return .fail("config.plist 无法解析，已中止")
            }
            var uefi = asDict(pl["UEFI"])
            var audio = asDict(uefi["Audio"])
            audio["AudioSupport"] = true
            audio["PlayChime"] = "Enabled"
            if audio["AudioOutMask"] == nil { audio["AudioOutMask"] = 1 }
            if audio["AudioCodec"] == nil { audio["AudioCodec"] = 0 }
            var dxeEnabledNow = false
            if efiIsFile(oc.appendingPathComponent("Drivers/AudioDxe.efi")) {
                dxeEnabledNow = enableAudioDxeDriver(in: &pl)
                uefi = asDict(pl["UEFI"])
            }
            uefi["Audio"] = audio
            pl["UEFI"] = uefi

            let backup = try makeBackup(oc: oc, device: dev, mount: mp,
                                        theme: L("更换开机音效前快照"),
                                        suffix: "chime")
            Paths.ensure()
            let stageRoot = Paths.scratch.appendingPathComponent("chime-stage-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: stageRoot) }
            let stageCur = stageRoot.appendingPathComponent("current", isDirectory: true)
            try fm.createDirectory(at: stageCur, withIntermediateDirectories: true)
            let currentRes = oc.appendingPathComponent("Resources", isDirectory: true)
            if efiIsDir(currentRes) { try copyTree(currentRes, stageCur) }

            let stageAudio = stageCur.appendingPathComponent("Audio", isDirectory: true)
            try fm.createDirectory(at: stageAudio, withIntermediateDirectories: true)
            let dstWav = stageAudio.appendingPathComponent("OCEFIAudio_VoiceOver_Boot.wav")
            if efiIsFile(dstWav) { try? fm.removeItem(at: dstWav) }
            try fm.copyItem(at: wav, to: dstWav)
            try? fm.removeItem(at: stageAudio.appendingPathComponent("OCEFIAudio_VoiceOver_Boot.mp3"))
            for ext in ["wav", "mp3"] {
                try? fm.removeItem(at: stageCur.appendingPathComponent("Sound/OCEFIAudio_VoiceOver_Boot.\(ext)"))
            }

            let stagedCfg = try PropertyListSerialization.data(fromPropertyList: pl,
                                                               format: .xml, options: 0)
            let tmpCfg = Paths.scratch.appendingPathComponent("chime-audio-config-\(UUID().uuidString).plist")
            try stagedCfg.write(to: tmpCfg)
            defer { try? fm.removeItem(at: tmpCfg) }

            let tx = transactionalWriteLines(oc: oc, mount: mp,
                                              baseResources: stageCur, overlay: nil,
                                              config: tmpCfg, replaceResources: true)
            let done = runEFIWrite(tx.lines, mount: mp)
            guard done.ok else {
                return ActionResult(ok: false, message: done.message, backupId: backup.id)
            }
            let fresh = try? EFIInspect.inspect(mount: mp)
            var hint = dxeEnabledNow ? "\n\n已自动在 UEFI → Drivers 启用 AudioDxe.efi（驱动文件本来就在 EFI 里）。" : ""
            if let advice = fresh?.audioAdvice, !advice.isEmpty { hint += "\n\n注意：\(advice)" }
            let sourceNote = wav == source ? "使用原始 WAV" : "已统一转换为 44.1kHz / 16-bit 立体声 WAV"
            return ActionResult(ok: true,
                                message: "已更换开机音效：\(prepared.detail)（\(sourceNote)）。\n已开启 AudioSupport / PlayChime，并自动备份 Resources 与 config.plist，可在备份列表一键恢复。回滚点：\(tx.rollback.path)\(hint)",
                                backupId: backup.id,
                                inspect: fresh)
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    // MARK: Restore (exact)

    static func restore(backupId: String, device dev: String, mount: String) -> ActionResult {
        do {
            // Chime snapshots use the "-chime" suffix; theme snapshots use
            // "-t_<hex>". Both are legitimate restore targets (P1-03).
            guard backupId.range(of: "^[0-9]{8}-[0-9]{6}-(t_[0-9a-fA-F]+|chime|canopy)$",
                                 options: .regularExpression) != nil else {
                throw EFIError.message("无效的备份编号")
            }
            let bdir = Paths.backups.appendingPathComponent(backupId, isDirectory: true)
            guard efiIsDir(bdir) else { throw EFIError.message(L("备份不存在")) }
            let mp = try verify(device: dev, mount: mount)

            // Bind the snapshot to the EFI it came from. A device identifier
            // can be reused; the volume UUID cannot (P1-03).
            let bmeta = asDict(jsonRead(bdir.appendingPathComponent("backup.json")))
            let savedUUID = asString(bmeta["volumeUUID"])
            let currentUUID = partitionUUID(dev)
            var legacyWarning = ""
            if !savedUUID.isEmpty || !currentUUID.isEmpty {
                guard !currentUUID.isEmpty else {
                    throw EFIError.message(L("无法读取当前分区 UUID，已拒绝恢复以避免写错 EFI"))
                }
                guard !savedUUID.isEmpty else {
                    throw EFIError.message(L("该旧备份缺少分区 UUID，已拒绝恢复；请用新版重新备份后再恢复"))
                }
                guard savedUUID.caseInsensitiveCompare(currentUUID) == .orderedSame else {
                    throw EFIError.message(L("备份来自另一块 EFI 分区（UUID 不匹配），已拒绝恢复"))
                }
            } else {
                let savedDev = asString(bmeta["device"])
                let savedMount = asString(bmeta["mountPoint"])
                guard !savedDev.isEmpty, savedDev == dev,
                      !savedMount.isEmpty, savedMount == mp else {
                    throw EFIError.message("旧备份与目标分区不匹配，已拒绝恢复")
                }
                legacyWarning = "⚠️ 旧备份没有分区 UUID，仅按设备与挂载点校验，请确认目标分区无误。\n"
            }

            let bcfgCheck = bdir.appendingPathComponent("config.plist")
            let bresCheck = bdir.appendingPathComponent("Resources", isDirectory: true)
            guard efiIsFile(bcfgCheck) || efiIsDir(bresCheck) else {
                throw EFIError.message(L("备份内容为空或损坏，已拒绝恢复"))
            }
            let oc = URL(fileURLWithPath: mp).appendingPathComponent("EFI/OC", isDirectory: true)
            guard efiIsDir(oc) else {
                throw EFIError.message(L("该分区中未找到 EFI/OC 目录，已中止恢复"))
            }
            try assertVaultSafe(oc: oc)

            // Snapshot the current state first, so the restore itself is reversible.
            let pre = try makeBackup(oc: oc, device: dev, mount: mp,
                                     theme: "恢复前自动快照（用于回退 \(backupId)）",
                                     suffix: "t_" + String(UUID().uuidString.prefix(8)).lowercased())

            // Exact restore through the same transactional path: the backup
            // payload is staged on the volume first, then swapped in atomically.
            let bres = bdir.appendingPathComponent("Resources", isDirectory: true)
            let bcfg = bdir.appendingPathComponent("config.plist")
            let tx = transactionalWriteLines(
                oc: oc, mount: mp, baseResources: nil,
                overlay: efiIsDir(bres) ? bres : nil,
                config: efiIsFile(bcfg) ? bcfg : nil,
                replaceResources: efiIsDir(bres))
            var restoreLines = tx.lines
            // A canopy-driver snapshot stores the previous OpenCanopy.efi.bak
            // alongside Resources/config; put it back so the restore is exact.
            let bDriver = bdir.appendingPathComponent("OpenCanopy.efi.bak")
            if efiIsFile(bDriver) {
                let driversDir = oc.appendingPathComponent("Drivers", isDirectory: true)
                let dst = driversDir.appendingPathComponent("OpenCanopy.efi")
                let mkdirOldIdx = restoreLines.firstIndex { $0 == "/bin/mkdir -p \"$OCT_OLD\"" }
                    ?? restoreLines.count
                restoreLines.insert(contentsOf: [
                    "/bin/mkdir -p " + shq(driversDir.path),
                    "/bin/cp " + shq(bDriver.path) + " " + shq(dst.path),
                ], at: mkdirOldIdx)
            }
            let done = runEFIWrite(restoreLines, mount: mp)
            if !done.ok {
                return ActionResult(ok: false, message: done.message,
                                    preRestoreBackup: pre.id)
            }
            return ActionResult(ok: true,
                                message: legacyWarning + "已精确还原应用前的 Resources 与 config.plist。回滚点：\(tx.rollback.path)",
                                preRestoreBackup: pre.id,
                                inspect: try? EFIInspect.inspect(mount: mp))
        } catch {
            return .fail(error.localizedDescription)
        }
    }
}
