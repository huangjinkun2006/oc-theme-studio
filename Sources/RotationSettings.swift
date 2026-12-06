import Foundation

// MARK: - Persisted boot-theme rotation settings

/// Everything the launch-time rotation needs. Kept in its own JSON so it can
/// be edited / inspected independently of the main window state and so an old
/// state.json never breaks rotation.
struct RotationSettings: Codable {
    var enabled: Bool = false
    /// Theme ids, in the order they will be applied.
    var themeIds: [String] = []
    /// Index of the theme that will be applied next.
    var index: Int = 0
    /// Target EFI partition (saved from the current selection when enabling).
    var device: String = ""
    var mountPoint: String = ""
    /// kern.boottime value of the last completed rotation. Prevents a second
    /// write if the user relaunches the app during the same boot session.
    var lastBootToken: String = ""
    var lastAppliedThemeId: String = ""
    var lastAppliedAt: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        themeIds = (try? c.decode([String].self, forKey: .themeIds)) ?? []
        index = (try? c.decode(Int.self, forKey: .index)) ?? 0
        device = (try? c.decode(String.self, forKey: .device)) ?? ""
        mountPoint = (try? c.decode(String.self, forKey: .mountPoint)) ?? ""
        lastBootToken = (try? c.decode(String.self, forKey: .lastBootToken)) ?? ""
        lastAppliedThemeId = (try? c.decode(String.self, forKey: .lastAppliedThemeId)) ?? ""
        lastAppliedAt = (try? c.decode(String.self, forKey: .lastAppliedAt)) ?? ""
    }
}

final class RotationStore {
    static let shared = RotationStore()

    let url: URL
    private(set) var settings: RotationSettings

    init(dataURL: URL? = nil) {
        let u = dataURL ?? Paths.support.appendingPathComponent("rotation.json")
        self.url = u
        if let data = try? Data(contentsOf: u),
           let decoded = try? JSONDecoder().decode(RotationSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = RotationSettings()
        }
    }

    /// Reload from disk (used when another instance may have changed it).
    func reload() {
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(RotationSettings.self, from: data) {
            settings = decoded
        }
    }

    func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(settings) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func update(_ body: (inout RotationSettings) -> Void) {
        body(&settings)
        save()
    }

    /// Replace the whole snapshot (used by the settings panel and by advance).
    func replace(_ new: RotationSettings) {
        settings = new
        save()
    }
}

// MARK: - Login item (LaunchAgent)

/// Registers the app itself as a per-user login item. SMAppService requires
/// macOS 13+ and a properly notarised bundle; a plain LaunchAgent works with
/// the locally signed/ad-hoc build and is visible to launchctl for debugging.
enum RotationLaunchAgent {
    static let label = "com.huangjinkun.octhemestudio.rotation"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent(label + ".plist", isDirectory: false)
    }

    static func isInstalled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func isLoaded() -> Bool {
        guard isInstalled() else { return false }
        return shellRun("/bin/launchctl", ["list", label], timeout: 5).ok
    }

    static func statusText() -> String {
        if !isInstalled() { return L("未启用") }
        return isLoaded() ? L("已启用（登录后自动启动）") : L("配置存在，但尚未加载")
    }

    @discardableResult
    static func install() -> (ok: Bool, message: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: plistURL.deletingLastPathComponent(),
                                withIntermediateDirectories: true)
        let appPath = Bundle.main.bundleURL.path
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", appPath],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist,
                                                             format: .xml, options: 0) else {
            return (false, L("无法生成登录项配置"))
        }
        // Drop any previous registration first so a moved app bundle is fixed.
        _ = remove()
        do {
            try data.write(to: plistURL, options: .atomic)
        } catch {
            return (false, "写入登录项配置失败：\(error.localizedDescription)")
        }
        let domain = "gui/\(getuid())"
        var r = shellRun("/bin/launchctl", ["bootstrap", domain, plistURL.path], timeout: 15)
        if !r.ok {
            // "service already loaded" — unload then retry once.
            _ = shellRun("/bin/launchctl", ["bootout", domain, plistURL.path], timeout: 10)
            r = shellRun("/bin/launchctl", ["bootstrap", domain, plistURL.path], timeout: 15)
        }
        if r.ok { return (true, L("登录项已启用")) }
        // Older macOS accepts `load -w`; keep it as a compatibility path.
        let legacy = shellRun("/bin/launchctl", ["load", "-w", plistURL.path], timeout: 15)
        if legacy.ok { return (true, L("登录项已启用（兼容模式）")) }
        let detail = r.err.isEmpty ? legacy.err : r.err
        return (false, "登录项注册失败：\(detail.trimmingCharacters(in: .whitespacesAndNewlines))")
    }

    @discardableResult
    static func remove() -> (ok: Bool, message: String) {
        let domain = "gui/\(getuid())"
        if FileManager.default.fileExists(atPath: plistURL.path) {
            _ = shellRun("/bin/launchctl", ["bootout", domain, plistURL.path], timeout: 10)
            _ = shellRun("/bin/launchctl", ["unload", "-w", plistURL.path], timeout: 10)
            try? FileManager.default.removeItem(at: plistURL)
        }
        return (true, L("登录项已关闭"))
    }
}

// MARK: - Rotation engine

enum RotationEngine {
    /// Stable token for the current boot session. Rotation runs at most once
    /// per token, so relaunching the app in the same session does not rewrite EFI.
    static func bootToken() -> String {
        // macOS puts sysctl in /usr/sbin (not /sbin as on Linux).
        let r = shellRun("/usr/sbin/sysctl", ["-n", "kern.boottime"], timeout: 5)
        guard r.ok else { return "" }
        let s = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = s.range(of: "sec = "),
           let sec = String(s[range.upperBound...]).split(separator: ",").first {
            return String(sec).trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    static func nextTheme(in themes: [Theme]) -> Theme? {
        let s = RotationStore.shared.settings
        guard !s.themeIds.isEmpty else { return nil }
        let i = ((s.index % s.themeIds.count) + s.themeIds.count) % s.themeIds.count
        let id = s.themeIds[i]
        return themes.first { $0.id == id }
    }

    static func nextThemeName(in themes: [Theme]) -> String {
        nextTheme(in: themes)?.name ?? L("未设置")
    }

    static func advance(themeId: String) {
        let store = RotationStore.shared
        var s = store.settings
        if !s.themeIds.isEmpty { s.index = (s.index + 1) % s.themeIds.count }
        s.lastBootToken = bootToken()
        if !themeId.isEmpty { s.lastAppliedThemeId = themeId }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        s.lastAppliedAt = f.string(from: Date())
        store.replace(s)
    }
}
