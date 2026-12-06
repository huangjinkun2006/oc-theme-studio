import Foundation
import Darwin

// MARK: - EFI write state machine
//
// The existing EFIActions methods already stage payloads on the EFI volume and
// roll back a failed shell transaction. This coordinator adds the missing
// outer layer: one writer per volume, a persisted state file, and a read-back
// verification step before anything is reported as "written".
//
// It deliberately wraps only EFI write operations (apply theme, install config
// package, boot chime, OpenCanopy driver, restore). Importing themes, scanning
// disks and mounting stay on the existing generic busy UI.

enum EFIWriteOperation: String, Codable {
    case applyTheme
    case installConfigPackage
    case bootChime
    case canopyDriver
    case restore

    var label: String {
        switch self {
        case .applyTheme: return "应用主题"
        case .installConfigPackage: return "安装 EFI 配置包"
        case .bootChime: return "修改开机音效"
        case .canopyDriver: return "安装 OpenCanopy 驱动"
        case .restore: return "恢复备份"
        }
    }
}

enum EFIWritePhase: String, Codable {
    case notWritten = "未写入"
    case preparing = "准备中"
    case writing = "写入中"
    case verifying = "读回验证中"
    case verified = "写入已验证"
    case rolledBack = "已回滚"
    case pendingRecovery = "待恢复"

    var unfinished: Bool {
        self == .writing || self == .verifying || self == .pendingRecovery
    }
}

struct EFIWriteState: Codable {
    var id: String
    var operation: EFIWriteOperation
    var volumeID: String
    var device: String
    var mountPoint: String
    var phase: EFIWritePhase
    var startedAt: String
    var updatedAt: String
    var detail: String = ""
    var backupId: String = ""
}

/// What must be true after the write before we call it a success.
struct EFIWriteExpectation {
    /// Dot-separated key paths inside config.plist, e.g. `Misc.Boot.PickerMode`.
    var plist: [String: String] = [:]
    /// Paths relative to EFI/OC that must exist.
    var files: [String] = []
    /// A driver that must be listed and enabled in UEFI → Drivers.
    var driver: String? = nil
}

struct EFIWriteVerification {
    var ok: Bool
    var detail: String
}

private func efiWriteSafe(_ raw: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let mapped = String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    return mapped.isEmpty ? "unknown" : mapped
}

private func efiWriteNow() -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f.string(from: Date())
}

private func efiWriteString(_ v: Any?) -> String {
    if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}

private func efiWriteUsableID(_ s: String) -> Bool {
    !s.isEmpty && s != "00000000-0000-0000-0000-000000000000"
}

/// POSIX exclusive lock file. Stale locks (app crashed) are detected by PID.
final class EFIWriteLock {
    let volumeID: String
    private let path: String
    private var fd: Int32 = -1
    private var released = false

    private init(volumeID: String, path: String, fd: Int32) {
        self.volumeID = volumeID
        self.path = path
        self.fd = fd
    }

    deinit { release() }

    static func acquire(volumeID: String) throws -> EFIWriteLock {
        try FileManager.default.createDirectory(at: Paths.efiOps,
                                                withIntermediateDirectories: true)
        let comp = efiWriteSafe(volumeID)
        let path = Paths.efiOps.appendingPathComponent("\(comp).lock").path
        for _ in 0..<2 {
            let fd = path.withCString { open($0, O_CREAT | O_WRONLY | O_EXCL, 0o600) }
            if fd >= 0 {
                let pid = "\(getpid())\n"
                _ = pid.withCString { write(fd, $0, strlen($0)) }
                return EFIWriteLock(volumeID: volumeID, path: path, fd: fd)
            }
            if errno == EEXIST {
                if isStale(path) {
                    unlink(path)
                    continue
                }
                throw AppError.message(L("这块 EFI 分区已有另一项写入正在进行。请等它结束，或重启应用后检查写入状态。"))
            }
            throw AppError.message("无法创建 EFI 写入锁：\(String(cString: strerror(errno)))")
        }
        throw AppError.message(L("无法清理 EFI 写入锁，已取消写入"))
    }

    private static func storedPID(_ path: String) -> Int32? {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return Int32(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func isStale(_ path: String) -> Bool {
        guard let pid = storedPID(path) else { return true }
        return kill(pid, 0) != 0
    }

    func release() {
        guard !released else { return }
        released = true
        if fd >= 0 { close(fd); fd = -1 }
        if EFIWriteLock.storedPID(path) == getpid() { unlink(path) }
    }
}

struct EFIWriteTarget {
    let volumeID: String
    let device: String
    let mountPoint: String
}

private func efiWriteValue(_ path: String, in plist: [String: Any]) -> String? {
    var cur: Any = plist
    for key in path.split(separator: ".").map(String.init) {
        guard let dict = cur as? [String: Any], let next = dict[key] else { return nil }
        cur = next
    }
    if let s = cur as? String { return s }
    if let b = cur as? Bool { return b ? "true" : "false" }
    if let n = cur as? NSNumber { return n.stringValue }
    return nil
}

private func efiWriteDriverEnabled(_ plist: [String: Any], named name: String) -> Bool {
    let uefi = plist["UEFI"] as? [String: Any] ?? [:]
    let drivers = uefi["Drivers"] as? [Any] ?? []
    for raw in drivers {
        if let s = raw as? String, s.lowercased() == name.lowercased() { return true }
        if let d = raw as? [String: Any],
           (d["Path"] as? String ?? "").lowercased() == name.lowercased() {
            return d["Enabled"] as? Bool ?? true
        }
    }
    return false
}

enum EFIWriteCoordinator {
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static func stateURL(_ volumeID: String) -> URL {
        Paths.efiOps.appendingPathComponent("\(efiWriteSafe(volumeID)).state.json")
    }

    private static func loadState(_ volumeID: String) -> EFIWriteState? {
        guard let data = try? Data(contentsOf: stateURL(volumeID)) else { return nil }
        return try? JSONDecoder().decode(EFIWriteState.self, from: data)
    }

    private static func saveState(_ state: EFIWriteState) {
        try? FileManager.default.createDirectory(at: Paths.efiOps,
                                                 withIntermediateDirectories: true)
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: stateURL(state.volumeID), options: .atomic)
    }

    /// Extract a stable volume identity from `diskutil info -plist`.
    /// The plist uses VolumeUUID/MountPoint (no spaces); older human-readable
    /// output uses "Volume UUID"/"Mount Point". FAT32 EFI partitions may also
    /// lack a VolumeUUID, so fall back to the GPT partition UUID and finally
    /// the device identifier.
    static func identity(from info: [String: Any]) -> (volumeID: String, mountPoint: String)? {
        let idKeys = ["VolumeUUID", "Volume UUID", "DiskUUID", "Disk / Partition UUID",
                      "DeviceIdentifier", "Device Identifier"]
        let volumeID = idKeys.map { efiWriteString(info[$0]) }
            .first(where: efiWriteUsableID) ?? ""
        let mountKeys = ["MountPoint", "Mount Point"]
        let mountPoint = mountKeys.map { efiWriteString(info[$0]) }
            .first(where: { !$0.isEmpty }) ?? ""
        guard efiWriteUsableID(volumeID), !mountPoint.isEmpty else { return nil }
        return (volumeID, mountPoint)
    }

    /// Recheck the selected device still owns the selected mount point and get
    /// a stable identity for the lock/state files.
    static func target(device: String, mount: String) throws -> EFIWriteTarget {
        let r = shellRun("/usr/sbin/diskutil", ["info", "-plist", device], timeout: 30)
        guard r.ok, let data = r.out.data(using: .utf8),
              let info = plistRead(data), let id = identity(from: info) else {
            throw AppError.message(L("无法确认 EFI 分区身份，已取消写入"))
        }
        let wanted = URL(fileURLWithPath: mount).standardizedFileURL.path
        guard URL(fileURLWithPath: id.mountPoint).standardizedFileURL.path == wanted else {
            throw AppError.message("EFI 分区已变化：所选挂载点不再属于 \(device)。请重新扫描后再写入")
        }
        return EFIWriteTarget(volumeID: id.volumeID, device: device, mountPoint: wanted)
    }

    /// Read-back verification of the actual EFI/OC tree.
    static func verify(oc: URL, expectation: EFIWriteExpectation) -> EFIWriteVerification {
        let fm = FileManager.default
        let cfg = oc.appendingPathComponent("config.plist")
        guard fm.fileExists(atPath: cfg.path) else {
            return EFIWriteVerification(ok: false, detail: "写入后找不到 EFI/OC/config.plist")
        }
        let lint = shellRun("/usr/bin/plutil", ["-lint", cfg.path], timeout: 20)
        guard lint.ok else {
            return EFIWriteVerification(ok: false, detail: "写入后的 config.plist 未通过 plutil 校验")
        }
        guard let data = try? Data(contentsOf: cfg), let plist = plistRead(data) else {
            return EFIWriteVerification(ok: false, detail: L("写入后的 config.plist 无法解析"))
        }
        for (path, wanted) in expectation.plist {
            let got = efiWriteValue(path, in: plist)
            guard got == wanted else {
                return EFIWriteVerification(ok: false,
                                            detail: "写入后 \(path)=\(got ?? "缺失")，期望 \(wanted)")
            }
        }
        for rel in expectation.files {
            let u = oc.appendingPathComponent(rel)
            guard fm.fileExists(atPath: u.path) else {
                return EFIWriteVerification(ok: false, detail: "写入后缺少 \(rel)")
            }
        }
        if let driver = expectation.driver, !efiWriteDriverEnabled(plist, named: driver) {
            return EFIWriteVerification(ok: false, detail: "写入后 \(driver) 未在 UEFI → Drivers 中启用")
        }
        return EFIWriteVerification(ok: true, detail: L("config 校验通过，关键字段与资源均已读回确认"))
    }

    /// Wrap one EFI write with lock + persisted phases + read-back verification.
    static func perform(operation: EFIWriteOperation,
                        device: String,
                        mount: String,
                        expectation: EFIWriteExpectation = EFIWriteExpectation(),
                        work: () -> ActionResult) -> ActionResult {
        do {
            let t = try target(device: device, mount: mount)
            let lock = try EFIWriteLock.acquire(volumeID: t.volumeID)
            defer { lock.release() }

            if let pending = loadState(t.volumeID), pending.phase.unfinished {
                return .fail("上次 EFI 写入停在「\(pending.phase.rawValue)」（\(pending.operation.label)，\(pending.updatedAt)）。请先检查 EFI 当前状态并使用备份恢复或清除提示，再重新写入。")
            }

            let now = efiWriteNow()
            var state = EFIWriteState(id: String(UUID().uuidString.prefix(8)).lowercased(),
                                      operation: operation, volumeID: t.volumeID,
                                      device: t.device, mountPoint: t.mountPoint,
                                      phase: .preparing, startedAt: now, updatedAt: now)
            saveState(state)

            let oc = URL(fileURLWithPath: t.mountPoint).appendingPathComponent("EFI/OC",
                                                                              isDirectory: true)
            guard FileManager.default.fileExists(atPath: oc.path) else {
                state.phase = .notWritten
                state.detail = L("未找到 EFI/OC 目录")
                saveState(state)
                return .fail(L("未找到 EFI/OC 目录，已取消写入"))
            }

            state.phase = .writing
            state.updatedAt = efiWriteNow()
            saveState(state)

            let result = work()
            guard result.ok else {
                if result.message.contains("未写入 EFI") || result.message.contains("已取消写入") {
                    state.phase = .notWritten
                } else if result.message.contains("回滚点") {
                    state.phase = .rolledBack
                } else {
                    state.phase = .pendingRecovery
                }
                state.detail = String(result.message.prefix(600))
                state.backupId = result.backupId
                state.updatedAt = efiWriteNow()
                saveState(state)
                return result
            }

            state.phase = .verifying
            state.updatedAt = efiWriteNow()
            saveState(state)
            let check = verify(oc: oc, expectation: expectation)
            guard check.ok else {
                state.phase = .pendingRecovery
                state.detail = check.detail
                state.backupId = result.backupId
                state.updatedAt = efiWriteNow()
                saveState(state)
                var failed = result
                failed.ok = false
                failed.message = result.message + "\n\n写后验证失败：\(check.detail)\n状态：待恢复（\(state.id)）"
                return failed
            }

            state.phase = .verified
            state.detail = check.detail
            state.backupId = result.backupId
            state.updatedAt = efiWriteNow()
            saveState(state)
            var done = result
            done.message += "\n状态：写入已验证（\(state.id)）"
            return done
        } catch {
            return .fail(error.localizedDescription)
        }
    }

    /// States left behind by a crash or a killed app.
    static func pendingRecoveries() -> [EFIWriteState] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: Paths.efiOps.path)
        else { return [] }
        return names.compactMap { name in
            guard name.hasSuffix(".state.json"),
                  let data = try? Data(contentsOf: Paths.efiOps.appendingPathComponent(name)),
                  let s = try? JSONDecoder().decode(EFIWriteState.self, from: data),
                  s.phase.unfinished else { return nil }
            return s
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func clearPending(volumeID: String) {
        guard let s = loadState(volumeID), s.phase.unfinished else { return }
        try? FileManager.default.removeItem(at: stateURL(volumeID))
    }

    static func clearAllPending() {
        for s in pendingRecoveries() { clearPending(volumeID: s.volumeID) }
    }
}
