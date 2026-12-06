import AppKit

// MARK: - Bundled presets
//
// A small curated icon pool ships inside the .app so a new theme can start
// with real boot icons instead of an empty canvas the user has to fill by
// dragging files one by one.

struct ThemePreset {
    let id: String
    let name: String
    let desc: String
    let background: String
    let selected: String
    let icons: [(file: String, label: String)]

    static var root: URL? {
        // Explicit override (used by tests and custom installs).
        if let env = ProcessInfo.processInfo.environment["OCTHEME_PRESETS"], !env.isEmpty,
           FileManager.default.fileExists(atPath: env) {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        if let r = Bundle.main.resourceURL?
            .appendingPathComponent("Presets", isDirectory: true),
           FileManager.default.fileExists(atPath: r.path) { return r }
        // Dev fallback when the binary is run straight from the build dir.
        let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("SwiftApp/Presets", isDirectory: true)
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    static var iconsDir: URL? { root?.appendingPathComponent("icons", isDirectory: true) }

    static func all() -> [ThemePreset] {
        guard let r = root,
              let data = try? Data(contentsOf: r.appendingPathComponent("presets.json")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["presets"] as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
            let icons = (d["icons"] as? [[String: Any]] ?? []).compactMap { i -> (String, String)? in
                guard let f = i["file"] as? String else { return nil }
                return (f, i["label"] as? String ?? (f as NSString).deletingPathExtension)
            }
            return ThemePreset(id: id, name: name,
                               desc: d["desc"] as? String ?? "",
                               background: d["background"] as? String ?? "",
                               selected: d["selected"] as? String ?? "",
                               icons: icons)
        }
    }

    static func icon(_ stem: String) -> URL? {
        guard let dir = iconsDir else { return nil }
        let u = dir.appendingPathComponent("\(stem).icns")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Legal, self-contained base assets (a working BMF font pair + its atlas
    /// and a generic Label set) that every new theme inherits. Sourced from
    /// this project's own early bundled themes, so no third-party artwork is
    /// redistributed. Without these a preset-created theme has no font
    /// OpenCanopy can load and silently falls back to the text picker.
    static var baseDir: URL? {
        root?.appendingPathComponent("base", isDirectory: true)
    }
}

/// Fill in the base font + label assets a new theme needs to actually load in
/// OpenCanopy. EFI-inherited assets win: only files that are still missing are
/// copied from the bundled base, so an existing working EFI theme is preserved.
private func seedBaseAssets(into dest: URL) {
    guard let base = ThemePreset.baseDir, isDir(base) else { return }
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return }
    for src in items where !isDir(src) {
        let dst = dest.appendingPathComponent(src.lastPathComponent)
        if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: src, to: dst) }
    }
}

/// True when the theme has a usable BMF font pair (`Font_1x.bin` + atlas).
/// Only then is the picker able to render entry labels; a lone TTF is not.
private func hasUsableFontPair(_ dir: URL) -> Bool {
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
    let set = Set(names.map { $0.lowercased() })
    return set.contains("font_1x.bin") && set.contains("font_2x.bin")
}

private let tvFontExt: Set<String> = ["ttf", "otf", "bin", "pf2"]
private let tvLabelExt: Set<String> = ["label", "lbl", "l2x", "txt", "strings"]

private func tvStr(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}

/// Copy the bundled default UI chrome (background / selector / cursor / dot /
/// focus) into a new theme so its variant directory is never empty.
private func copyDefaults(into dest: URL) {
    guard let d = ThemePreset.root?.appendingPathComponent("defaults"), isDir(d) else { return }
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) else { return }
    for it in items where !isDir(it) {
        let dst = dest.appendingPathComponent(it.lastPathComponent)
        if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: it, to: dst) }
    }
}

/// Fallback font for a brand-new theme when no EFI is mounted. OpenCanopy
/// requires a real TrueType font to render entry labels; without one the picker
/// silently falls back to the built-in text menu. We copy a system font the user
/// is already licensed to use (kept out of the app bundle / DMG so we never
/// redistribute a copyrighted font). The EFI font from `seedFromEFI` always
/// wins when present.
private let systemFontCandidates = [
    "/System/Library/Fonts/Geneva.ttf",
    "/System/Library/Fonts/NewYork.ttf",
    "/System/Library/Fonts/SFCompact.ttf",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/System/Library/Fonts/Supplemental/Verdana.ttf",
]
private func seedSystemFont(into dir: URL) {
    let fm = FileManager.default
    // A real BMF pair (from EFI or the bundled base) is all OpenCanopy needs.
    if hasUsableFontPair(dir) { return }
    guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
    // Already has any font file? Do not pile on a second one.
    if items.contains(where: { tvFontExt.contains($0.pathExtension.lowercased()) }) { return }
    for c in systemFontCandidates {
        let src = URL(fileURLWithPath: c)
        guard fm.fileExists(atPath: src.path) else { continue }
        let dst = dir.appendingPathComponent("Font.ttf")
        try? fm.copyItem(at: src, to: dst)
        if fm.fileExists(atPath: dst.path) { return }
    }
}

/// Seed a brand-new theme from the EFI currently mounted at `efiMount` so the
/// folder is already a complete, loadable OpenCore theme: it inherits the
/// working selection box, the global font and the entry labels. Font / Label
/// are copied as-is; the active variant's images are flattened into the theme
/// root (the app re-nests them under the new PickerVariant when applied).
private func seedFromEFI(_ dir: URL, efiMount: String) {
    let fm = FileManager.default
    let res = URL(fileURLWithPath: efiMount).appendingPathComponent("EFI/OC/Resources", isDirectory: true)
    guard isDir(res) else { return }

    // 1) Global Font + Label, routed by file extension.
    for (bucket, exts) in [("Font", tvFontExt), ("Label", tvLabelExt)] {
        let src = res.appendingPathComponent(bucket, isDirectory: true)
        guard isDir(src) else { continue }
        guard let items = try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) else { continue }
        for it in items where !isDir(it) {
            guard exts.contains(it.pathExtension.lowercased()) else { continue }
            let dst = dir.appendingPathComponent(it.lastPathComponent)
            if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: it, to: dst) }
        }
    }

    // 2) Active variant images, flattened into the theme root.
    let variant = activeVariant(from: res, mount: efiMount)
    let img = res.appendingPathComponent("Image").appendingPathComponent(variant, isDirectory: true)
    guard isDir(img) else { return }
    guard let en = fm.enumerator(at: img, includingPropertiesForKeys: nil) else { return }
    for case let u as URL in en where !isDir(u) {
        let dst = dir.appendingPathComponent(u.lastPathComponent)
        if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: u, to: dst) }
    }
}

/// Resolve the variant directory that the EFI's config.plist currently points
/// at. Falls back to the first variant that actually has images.
private func activeVariant(from res: URL, mount: String) -> String {
    let cfg = URL(fileURLWithPath: mount).appendingPathComponent("EFI/OC/config.plist")
    var fallback = "Acidanthera/GoldenGate"
    if let data = try? Data(contentsOf: cfg), let pl = plistRead(data) {
        let boot = (pl["Misc"] as? [String: Any])?["Boot"] as? [String: Any] ?? [:]
        var v = tvStr(boot["PickerVariant"]).replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty || v.lowercased() == "auto" { v = fallback }
        let cand = res.appendingPathComponent("Image").appendingPathComponent(v, isDirectory: true)
        if isDir(cand) { return v }
        fallback = v
    }
    let image = res.appendingPathComponent("Image", isDirectory: true)
    guard isDir(image), let subs = try? FileManager.default.contentsOfDirectory(at: image, includingPropertiesForKeys: nil) else { return fallback }
    for s in subs where isDir(s) {
        if let kids = try? FileManager.default.contentsOfDirectory(at: s, includingPropertiesForKeys: nil),
           kids.contains(where: { !isDir($0) }) {
            return String(s.path.dropFirst(image.path.count + 1))
        }
    }
    return fallback
}

/// Create a theme. A nil preset creates an empty canvas; a preset pre-fills
/// bundled icons + background. `efiMount` (the currently mounted EFI) lets the
/// new theme inherit that EFI's working selection box, font and labels so the
/// folder is already a complete, loadable OpenCore theme instead of an asset-
/// less one that makes OpenCanopy fall back to the built-in text picker.
@discardableResult
func makeTheme(name: String, preset: ThemePreset? = nil, efiMount: String? = nil) throws -> Theme {
    Paths.ensure()
    let fm = FileManager.default
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let finalName = String((trimmed.isEmpty ? L("我的主题") : trimmed).prefix(60))

    var dest = Paths.themes.appendingPathComponent(slugId(finalName), isDirectory: true)
    var n = 2
    while fm.fileExists(atPath: dest.path) {
        dest = Paths.themes.appendingPathComponent("\(slugId(finalName))-\(n)", isDirectory: true)
        n += 1
    }
    try fm.createDirectory(at: dest, withIntermediateDirectories: true)

    // 1) Bundled default UI chrome: guarantees a non-empty variant even when no
    //    EFI is mounted (a blank variant makes OpenCanopy fail to load).
    copyDefaults(into: dest)
    // 2) Seed from the mounted EFI so the folder is a complete theme: it keeps
    //    the working selection box (Selected), font and labels. EFI assets win
    //    over the bundled defaults on name collision.
    if let mount = efiMount, !mount.isEmpty { seedFromEFI(dest, efiMount: mount) }
    // 3) Backfill the bundled legal BMF font + generic Labels for anything the
    //    EFI did not provide. This is what makes a preset-created theme load
    //    in OpenCanopy instead of silently dropping to the text picker.
    seedBaseAssets(into: dest)
    // 4) Last-resort system font only when there is still no usable BMF pair.
    //    OpenCanopy cannot read a TTF, so never leave one alone as "the font".
    seedSystemFont(into: dest)

    var overrides: [String: String] = [:]
    if let p = preset, let iconDir = ThemePreset.iconsDir {
        for item in p.icons {
            let src = iconDir.appendingPathComponent(item.file)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = dest.appendingPathComponent(item.file)
            try? fm.copyItem(at: src, to: dst)
            overrides[(item.file as NSString).deletingPathExtension] = item.label
        }
        for f in [p.background, p.selected] where !f.isEmpty {
            let src = iconDir.appendingPathComponent(f)
            if fm.fileExists(atPath: src.path) {
                try? fm.copyItem(at: src, to: dest.appendingPathComponent(f))
            }
        }
    }

    let source = preset.map { "主题编辑器 · 预设「\($0.name)」" } ?? L("主题编辑器 · 新建")
    var mf = buildManifest(dest, name: finalName, source: source)
    mf["created"] = stamp("yyyy-MM-dd HH:mm")
    mf["pickerVariant"] = "Custom/OCThemeStudio"
    if !overrides.isEmpty {
        mf["labelOverrides"] = overrides
        var icons = mf["icons"] as? [[String: Any]] ?? []
        for i in icons.indices {
            if let stem = icons[i]["name"] as? String, let l = overrides[stem] {
                icons[i]["label"] = l
            }
        }
        mf["icons"] = icons
    }
    let manifest = dest.appendingPathComponent("manifest.json")
    try jsonWrite(mf, to: manifest)

    ThemeLibrary.shared.reload()
    guard let t = Theme(dir: dest) else { throw AppError.message(L("无法新建主题")) }
    if !t.icons.isEmpty {
        let l = ThemeLayout.defaults(for: t)
        try? ThemeLayout.save(l, to: dest)
        ThemeLibrary.shared.reload()
    }
    return Theme(dir: dest) ?? t
}

// MARK: - Rename

@discardableResult
func renameTheme(_ theme: Theme, to newName: String) throws -> String {
    let clean = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    guard !clean.isEmpty else { throw AppError.message(L("主题名不能为空")) }
    let manifest = theme.dir.appendingPathComponent("manifest.json")
    guard var mf = jsonRead(manifest) else {
        throw AppError.message(L("主题缺少 manifest.json"))
    }
    mf["name"] = clean
    try jsonWrite(mf, to: manifest)
    ThemeLibrary.shared.reload()
    return clean
}

// MARK: - Directory repair

struct RepairReport {
    var flattened = false
    var rebuilt = false
    var removedElements = 0
    var regeneratedLayout = false
    var setVariant = false
    var notes: [String] = []

    var changed: Bool {
        flattened || rebuilt || removedElements > 0 || regeneratedLayout || setVariant
    }

    var summary: String {
        if notes.isEmpty { return L("主题目录结构正常，无需修复。") }
        return notes.map { "• " + $0 }.joined(separator: "\n")
    }
}

/// Fix a theme whose folder structure or manifest drifted from what OpenCore
/// expects: flatten a dropped `Resources` tree, rebuild the manifest from the
/// real files, drop layout elements that point at missing assets, regenerate a
/// stretched/overflowing auto layout and make sure PickerVariant is set.
func repairTheme(_ theme: Theme) throws -> RepairReport {
    var r = RepairReport()
    let fm = FileManager.default
    let dir = theme.dir
    let manifest = dir.appendingPathComponent("manifest.json")

    r.flattened = flattenResources(dir)
    if r.flattened { r.notes.append(L("整理嵌套的 Resources 目录")) }

    if jsonRead(manifest) != nil {
        try rebuildThemeManifest(dir)
        r.rebuilt = true
    }

    guard var mf = jsonRead(manifest) else {
        throw AppError.message("无法读取 manifest.json")
    }
    if (mf["name"] as? String ?? "").isEmpty {
        mf["name"] = L("未命名主题")
        r.notes.append(L("补全主题名"))
    }
    if (mf["pickerVariant"] as? String ?? "").isEmpty {
        mf["pickerVariant"] = "Custom/OCThemeStudio"
        r.setVariant = true
        r.notes.append("设置 PickerVariant = Custom/OCThemeStudio")
    }

    if var lay = ThemeLayout.load(from: mf) {
        let before = lay.elements.count
        lay.elements.removeAll { e in
            guard !e.asset.isEmpty else { return false }
            let u = dir.appendingPathComponent(e.asset).standardizedFileURL
            return !fm.fileExists(atPath: u.path)
        }
        r.removedElements = before - lay.elements.count
        if r.removedElements > 0 {
            r.notes.append("移除 \(r.removedElements) 个指向缺失文件的元素")
        }
        if lay.isAutoGenerated && (lay.overflows || lay.distorted) {
            try jsonWrite(mf, to: manifest)
            ThemeLibrary.shared.reload()
            if let t = Theme(dir: dir) {
                lay = ThemeLayout.defaults(for: t, aspect: lay.aspect)
                r.regeneratedLayout = true
                r.notes.append(L("重建默认排版（修正图标比例 / 位置）"))
            }
        }
        mf["layout"] = lay.dict
    } else {
        // No layout yet — build one from the freshly rebuilt manifest so a
        // theme that only just had its icons flattened also gets a canvas.
        ThemeLibrary.shared.reload()
        if let t = Theme(dir: dir), !t.icons.isEmpty {
            mf["layout"] = ThemeLayout.defaults(for: t).dict
            r.regeneratedLayout = true
            r.notes.append(L("生成默认排版"))
        }
    }

    try jsonWrite(mf, to: manifest)
    ThemeLibrary.shared.reload()
    r.notes.insert("已重建 manifest 索引", at: 0)
    return r
}

/// Move files from a nested `Resources` tree up to the theme root.
private func flattenResources(_ dir: URL) -> Bool {
    let fm = FileManager.default
    let candidates = ["Resources", "EFI/OC/Resources", "OC/Resources"]
        .map { dir.appendingPathComponent($0, isDirectory: true) }
    guard let res = candidates.first(where: { isDir($0) }) else { return false }

    var moved = 0
    func moveFiles(from src: URL) {
        guard let items = try? fm.contentsOfDirectory(at: src,
                                                      includingPropertiesForKeys: nil) else { return }
        for it in items where !isDir(it) {
            var dst = dir.appendingPathComponent(it.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: dst.path) {
                let stem = it.deletingPathExtension().lastPathComponent
                let ext = it.pathExtension
                dst = dir.appendingPathComponent("\(stem) \(n).\(ext)")
                n += 1
            }
            try? fm.moveItem(at: it, to: dst)
            moved += 1
        }
    }
    for bucket in ["Font", "Label", "Audio", "Sound"] {
        moveFiles(from: res.appendingPathComponent(bucket))
    }
    // Image/<Vendor>/<Variant>/* — take the first variant that has pictures.
    let image = res.appendingPathComponent("Image")
    if let en = fm.enumerator(at: image, includingPropertiesForKeys: nil) {
        for case let u as URL in en
            where ["icns", "png", "jpg", "jpeg"].contains(u.pathExtension.lowercased()) {
            moveFiles(from: u.deletingLastPathComponent())
            break
        }
    }
    moveFiles(from: res)

    if moved > 0 && !hasRegularFiles(res) {
        try? fm.removeItem(at: res)
        for parent in ["EFI/OC", "EFI", "OC"] {
            let p = dir.appendingPathComponent(parent)
            if isEmptyTree(p) { try? fm.removeItem(at: p) }
        }
    }
    return moved > 0
}

private func isDir(_ url: URL) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
}

private func hasRegularFiles(_ url: URL) -> Bool {
    let fm = FileManager.default
    guard let en = fm.enumerator(at: url, includingPropertiesForKeys: nil) else { return false }
    for case let u as URL in en where !isDir(u) { return true }
    return false
}

private func isEmptyTree(_ url: URL) -> Bool {
    guard isDir(url) else { return false }
    return !hasRegularFiles(url)
}

// MARK: - Boot entry detection

struct DetectedEntry {
    let name: String
    let kind: String
    let iconStem: String
    let detail: String
}

extension Notification.Name {
    /// 后台检测到启动项变化（如插入/拔出 U 盘）后通知预览重绘。
    static let ocBootEntriesRefreshed = Notification.Name("ocBootEntriesRefreshed")
}

/// 启动 U 盘：MBR 整盘 + 0xEF 裸 FAT 分区（Ventoy / PE 盘的典型布局）。
struct RawBootUSB {
    let name: String    // 数据卷卷标（Ventoy）
    let detail: String  // 数据卷挂载点（面板副标题）
    let efiDev: String  // 0xEF 分区设备（disk4s2），用于挂载写名字
}

enum BootScanner {

    private static var cache: [DetectedEntry]?
    private static let cacheLock = NSLock()
    /// U 盘检测结果单独缓存：识别要跑 diskutil（GUI App 主线程会阻塞），
    /// 所以只在后台预热，`detect()` 只读缓存，绝不碰 shell。
    private static var usbCache: [RawBootUSB] = []
    private static let usbLock = NSLock()

    /// 进程内缓存的检测结果：默认启动项列表（预览 / 布局 / 统计）都用它，
    /// 避免每次重绘都扫盘。识别窗口自己调 `detect()` 拿实时结果。
    static func detectCached() -> [DetectedEntry] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let c = cache { return c }
        let d = detect()
        cache = d
        return d
    }

    static func invalidateCache() {
        cacheLock.lock()
        cache = nil
        cacheLock.unlock()
    }

    /// 后台预热 U 盘检测结果。调用方应在后台线程调，完成后主线程 invalidateCache()
    /// 并 post `.ocBootEntriesRefreshed` 让预览重绘。
    @discardableResult
    static func refreshUSBDisks() -> [RawBootUSB] {
        let found = scanRawBootUSBDisks()
        usbLock.lock(); usbCache = found; usbLock.unlock()
        return found
    }

    fileprivate static func cachedUSBDisks() -> [RawBootUSB] {
        usbLock.lock(); defer { usbLock.unlock() }
        return usbCache
    }

    /// Look at the running system volume, every mounted volume and any mounted
    /// EFI partition for boot loaders that already exist on this machine.
    static func detect() -> [DetectedEntry] {
        let fm = FileManager.default
        var out: [DetectedEntry] = []
        var seen = Set<String>()

        func add(_ name: String, _ kind: String, _ stem: String, _ detail: String) {
            let key = name.lowercased()
            guard !key.isEmpty, !seen.contains(key) else { return }
            seen.insert(key)
            out.append(DetectedEntry(name: name, kind: kind, iconStem: stem, detail: detail))
        }

        /// `.contentVisibility = Disabled` 的 loader 开机菜单里被 OC 隐藏，
        /// 识别也要跳过，否则会把真启动项挤掉（同名去重只留第一个）。
        func hidden(_ dir: URL) -> Bool {
            guard let s = try? String(contentsOf: dir.appendingPathComponent(".contentVisibility"),
                                      encoding: .utf8) else { return false }
            return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "disabled"
        }

        var roots: [URL] = [URL(fileURLWithPath: "/")]
        if let vols = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: "/Volumes"),
                                                  includingPropertiesForKeys: nil) {
            roots += vols.filter { !$0.lastPathComponent.hasPrefix(".") }
        }

        for v in roots {
            // macOS
            let sv = v.appendingPathComponent("System/Library/CoreServices/SystemVersion.plist")
            if let data = try? Data(contentsOf: sv), let pl = plistRead(data) {
                let name = pl["ProductName"] as? String ?? "macOS"
                let ver = pl["ProductVersion"] as? String ?? ""
                add(ver.isEmpty ? name : "\(name) \(ver)", "macOS", "Apple", v.path)
                continue
            }
            // Linux root
            let osr = v.appendingPathComponent("etc/os-release")
            if let text = try? String(contentsOf: osr, encoding: .utf8) {
                let pretty = osValue(text, "PRETTY_NAME") ?? osValue(text, "NAME") ?? "Linux"
                let id = (osValue(text, "ID") ?? "").lowercased()
                add(pretty.replacingOccurrences(of: "\"", with: ""),
                    "Linux", distroStem(id), v.path)
                continue
            }
            // Windows data volume
            if fm.fileExists(atPath: v.appendingPathComponent("Windows/System32").path) {
                add("Windows", "Windows", "Windows", v.path)
                continue
            }
        }

        for v in roots {
            let efi = v.appendingPathComponent("EFI")
            guard isDir(efi) else { continue }

            if fm.fileExists(atPath: efi.appendingPathComponent("Microsoft/Boot/bootmgfw.efi").path),
               !hidden(efi.appendingPathComponent("Microsoft/Boot")) {
                add("Windows Boot Manager", "Windows", "Windows", efi.path)
            }
            if isDir(efi.appendingPathComponent("Apple")) {
                add("Apple EFI", "macOS", "Apple", efi.path)
            }
            let dirs = (try? fm.contentsOfDirectory(at: efi, includingPropertiesForKeys: nil)) ?? []
            for d in dirs where isDir(d) {
                let n = d.lastPathComponent
                let low = n.lowercased()
                if ["boot", "microsoft", "apple", "oc", "opencore"].contains(low) { continue }
                let files = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil))?
                    .map { $0.lastPathComponent.lowercased() } ?? []
                let linux = files.contains {
                    $0.hasPrefix("grub") || $0.hasPrefix("shim") ||
                    $0.hasPrefix("vmlinuz") || $0.hasPrefix("linux") || $0.hasPrefix("initrd")
                }
                let anyEfi = files.contains { $0.hasSuffix(".efi") }
                let pretty = n.prefix(1).uppercased() + String(n.dropFirst())
                if linux {
                    add(pretty, "Linux", distroStem(low), d.path)
                } else if anyEfi {
                    if !hidden(d) { add(pretty, "EFI", "Tool", d.path) }
                }
            }
            let bootDir = efi.appendingPathComponent("BOOT")
            if fm.fileExists(atPath: bootDir.appendingPathComponent("BOOTx64.efi").path),
               !hidden(bootDir) {
                add("Fallback (EFI/BOOT)", "EFI", "Bootloader", bootDir.path)
            }
        }

        // 启动 U 盘（Ventoy 等）：整盘是 MBR(FDisk) + 一个 0xEF 裸 FAT 分区。
        // macOS 认不出 0xEF 文件系统、不会自动挂载它，loader 在里面的
        // EFI/BOOT/BOOTX64.EFI，所以 /Volumes/* 扫描根本看不到。这里直接用
        // 分区表特征识别，名字取同盘数据卷卷标，detail 用其挂载点。
        for u in Self.cachedUSBDisks() {
            add(u.name, "USB", "usb", u.detail)
        }
        return out
    }

    /// 从磁盘分区表找出「0xEF 裸分区」的启动 U 盘（Ventoy 的典型布局）。
    /// 只读 diskutil plist，不挂载、不提权；U 盘没插时自然返回空。
    /// 仅供后台预热调用，绝不在 detect() 主线程路径里同步跑。
    private static func scanRawBootUSBDisks() -> [RawBootUSB] {
        let r = shellRun("/usr/sbin/diskutil", ["list", "-plist"], timeout: 20)
        guard r.ok, let pl = plistRead(Data(r.out.utf8)),
              let disks = pl["AllDisksAndPartitions"] as? [[String: Any]] else { return [] }
        var found: [RawBootUSB] = []
        for disk in disks {
            let parts = (disk["Partitions"] as? [[String: Any]] ?? [])
            // 0xEF 分区是启动 U 盘（Ventoy / 各类 PE 盘）的 bootloader 所在。
            guard let efiPart = parts.first(where: { ($0["Content"] as? String ?? "") == "0xEF" }),
                  let efiDev = efiPart["DeviceIdentifier"] as? String else { continue }
            for p in parts where (p["Content"] as? String ?? "") != "0xEF" {
                guard let dev = p["DeviceIdentifier"] as? String, !dev.isEmpty else { continue }
                let vol = (p["VolumeName"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                // 只用 diskutil list 的数据，不再逐分区跑 diskutil info——
                // detectCached() 在启动热路径上，逐分区 info 会拖慢主线程。
                // 挂载点按 /Volumes/<卷名> 约定推断（macOS 标准挂载位置）。
                let guessed = vol.isEmpty ? "" : "/Volumes/\(vol)"
                let mp = (vol.isEmpty || !FileManager.default.fileExists(atPath: guessed)) ? "" : guessed
                let name = vol.isEmpty ? dev : vol
                let detail = mp.isEmpty ? "\(dev) · 未挂载" : mp
                found.append(RawBootUSB(name: name, detail: detail, efiDev: efiDev))
                break
            }
        }
        return found
    }

    private static func osValue(_ text: String, _ key: String) -> String? {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, parts[0] == key {
                return parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
        }
        return nil
    }

    private static func distroStem(_ id: String) -> String {
        let map: [String: String] = [
            "ubuntu": "Ubuntu", "kubuntu": "Ubuntu", "xubuntu": "Ubuntu",
            "lubuntu": "Ubuntu", "ubuntu-mate": "Ubuntu",
            "fedora": "Fedora", "debian": "Debian", "arch": "Arch",
            "manjaro": "Manjaro", "linuxmint": "Mint", "mint": "Mint",
            "opensuse": "openSUSE", "opensuse-leap": "openSUSE",
            "rhel": "RHEL", "centos": "Centos", "gentoo": "Gentoo",
            "kali": "Kali", "pop": "PopOS", "elementary": "ElementaryOS",
            "zorin": "Zorin", "deepin": "Deepin", "void": "Void",
            "freebsd": "FreeBSD", "android": "Android",
        ]
        let key = id.lowercased()
        if let s = map[key] { return s }
        for (k, v) in map where key.contains(k) { return v }
        return "Linux"
    }
}

struct BootAddResult {
    let added: Int
    let layoutUpdated: Bool
}

/// Copy a matching icon into the theme for every detected entry and record the
/// display label. If the layout is auto-generated it is rebuilt so the new
/// icons actually show up on the canvas.
@discardableResult
func addBootEntries(_ entries: [DetectedEntry], to theme: Theme) throws -> BootAddResult {
    let fm = FileManager.default
    let dir = theme.dir
    let manifest = dir.appendingPathComponent("manifest.json")
    guard var mf = jsonRead(manifest) else {
        throw AppError.message(L("主题缺少 manifest.json"))
    }
    var overrides = mf["labelOverrides"] as? [String: String] ?? [:]
    var added = 0
    var newEntries: [(stem: String, name: String)] = []

    for e in entries {
        // 同一个 Logo 可以被多个启动项共用（如 UMAF / UMAF-zh 都用 Tool），
        // 不再复制出 “Tool 2” 之类的假 stem。
        let stem = e.iconStem.isEmpty ? "Linux" : e.iconStem
        let dst = dir.appendingPathComponent("\(stem).icns")
        if !fm.fileExists(atPath: dst.path) {
            if let src = ThemePreset.icon(stem) {
                try? fm.copyItem(at: src, to: dst)
            } else if let src = ThemePreset.icon("Linux") {
                try? fm.copyItem(at: src, to: dst)
            }
        }
        if overrides[stem] == nil { overrides[stem] = e.name }
        newEntries.append((stem, e.name))
        added += 1
    }

    mf["labelOverrides"] = overrides
    try jsonWrite(mf, to: manifest)
    try rebuildThemeManifest(dir)

    // 启动项列表：保留已有条目，把识别到的目标并入。优先按名字对上已有行，
    // 其次给“有 Logo 但没名字”的行补名，其余显式追加（同一 Logo 可共用 stem）。
    if var mf2 = jsonRead(manifest) {
        var list = rawBootEntries(mf2)
        for ne in newEntries {
            if let i = list.firstIndex(where: {
                !ne.name.isEmpty && ($0["name"] as? String ?? "") == ne.name
            }) {
                if (list[i]["stem"] as? String ?? "").isEmpty { list[i]["stem"] = ne.stem }
            } else if let i = list.firstIndex(where: {
                ($0["stem"] as? String ?? "").lowercased() == ne.stem.lowercased()
                    && ($0["name"] as? String ?? "").isEmpty
            }) {
                list[i]["name"] = ne.name
            } else {
                list.append(["stem": ne.stem, "name": ne.name])
            }
        }
        mf2["bootEntries"] = list
        try? jsonWrite(mf2, to: manifest)
    }
    ThemeLibrary.shared.reload()

    var layoutUpdated = false
    if let t = Theme(dir: dir), let existing = ThemeLayout.load(from: t.raw) {
        if existing.isAutoGenerated {
            let l = ThemeLayout.defaults(for: t, aspect: existing.aspect)
            try? ThemeLayout.save(l, to: dir)
            layoutUpdated = true
        }
    } else if let t = Theme(dir: dir), !t.icons.isEmpty {
        let l = ThemeLayout.defaults(for: t)
        try? ThemeLayout.save(l, to: dir)
        layoutUpdated = true
    }
    ThemeLibrary.shared.reload()
    return BootAddResult(added: added, layoutUpdated: layoutUpdated)
}

// MARK: - 真实 OC 启动项改名（.contentDetails）
//
// OpenCore 显示名机制（源码 OcBootManagementLib/BootEntryInfo.c
// InternalDescribeBootEntry）：优先读「loader 所在目录」的 `.contentDetails`，
// 其次 `.disk_label.contentDetails`，都没有才落到卷标 / "Windows" 等默认名。
// 每个目录一个名字；DiskGenius / 社区教程手改用的也是这个文件。
// 注意：OC 用 AsciiStrCopyToUnicode 逐字节读取该文件——中文等非 ASCII
// 名字开机可能乱码，UI 会提示用户。

struct BootNamePlanItem {
    let name: String        // 写入的真实 OC 显示名
    let dirs: [String]      // 已定位的落点目录（.contentDetails 放这里）
    let scanESP: Bool       // 还需在各 EFI 分区自动找 Microsoft/Boot（Windows 类）
    let usbEFIDev: String   // 启动 U 盘的 0xEF 裸分区设备（如 disk4s2），空表示非 U 盘
}

struct BootNamePlan {
    var items: [BootNamePlanItem] = []
    var skips: [String] = []
    var nonASCII: Bool = false
}

private func bnIsDir(_ p: String) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
}

/// `.contentVisibility = Disabled` 的 loader 目录 OC 开机菜单里不显示。
private func bnHidden(_ dir: String) -> Bool {
    guard let s = try? String(contentsOf: URL(fileURLWithPath: dir)
                                .appendingPathComponent(".contentVisibility"),
                              encoding: .utf8) else { return false }
    return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "disabled"
}

private func bnHasEfi(_ dir: String) -> Bool {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
        .contains { $0.lowercased().hasSuffix(".efi") }
}

/// 解析一个检测到的启动项的 `.contentDetails` 落点目录（loader 所在目录）。
func resolveContentDirs(for e: DetectedEntry) -> [String] {
    let fm = FileManager.default
    var dirs: [String] = []
    let detail = e.detail
    func add(_ d: String) {
        if !d.isEmpty && bnIsDir(d) && !dirs.contains(d) { dirs.append(d) }
    }
    // 1) detail 本身就是 loader 目录（工具 / Fallback / EFI 内子目录）
    if bnHasEfi(detail) { add(detail) }
    // 2) detail 是 EFI 目录时的 Windows loader
    add((detail as NSString).appendingPathComponent("Microsoft/Boot"))
    // 3) detail 是卷根时的 macOS loader（只收可写目录；SSV 系统卷只读，靠 Preboot）
    let cs = (detail as NSString).appendingPathComponent("System/Library/CoreServices")
    if fm.isWritableFile(atPath: cs) { add(cs) }
    // 4) Preboot：APFS 系统 macOS loader 的真身（bless 也把名字写在这里）
    if e.kind == "macOS" {
        let pre = "/System/Volumes/Preboot"
        for u in ((try? fm.contentsOfDirectory(atPath: pre)) ?? []) where !u.hasPrefix(".") {
            let c = (pre as NSString).appendingPathComponent(u + "/System/Library/CoreServices")
            if fm.fileExists(atPath: (c as NSString).appendingPathComponent("boot.efi"))
                || fm.fileExists(atPath: (c as NSString).appendingPathComponent(".disk_label.contentDetails")) {
                add(c)
            }
        }
    }
    // 5) Windows 数据卷条目：在挂载卷里找 Microsoft/Boot
    if e.kind == "Windows" {
        for v in ((try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? []) where !v.hasPrefix(".") {
            add("/Volumes/\(v)/EFI/Microsoft/Boot")
        }
    }
    // 6) Fallback：OC 扫全盘的 \EFI\BOOT\BOOTx64.efi，多块盘可能各有一份；
    // detect() 同名去重只留一个，这里把所有非隐藏 Fallback 目录并进来，
    // 保证开机菜单显示哪一份都能改到。
    if e.iconStem == "Bootloader" {
        for v in ((try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? []) where !v.hasPrefix(".") {
            let b = "/Volumes/\(v)/EFI/BOOT"
            if bnHasEfi(b) && !bnHidden(b) { add(b) }
        }
    }
    return dirs
}

/// 未挂载 EFI 分区里发现的 loader（"未识别启动项"候选）。
struct HiddenBootLoader {
    let device: String    // 分区设备（disk0s1）
    let relPath: String   // 相对分区根的路径（EFI/Microsoft/Boot/bootmgfw.efi）
}

/// 用户主动触发：临时挂载所有未挂载的 ESP，扫描其中的 .efi loader，扫完即卸载。
/// 只在后台线程调用（runRoot 会弹管理员授权，且 diskutil 阻塞）。
func scanHiddenBootLoaders() -> (ok: Bool, message: String, loaders: [HiddenBootLoader]) {
    let unmounted = EFIScanResult.scan().partitions.filter { !$0.mounted }.map { $0.device }
    guard !unmounted.isEmpty else {
        return (true, L("所有 EFI 分区均已挂载，没有未识别的 loader"), [])
    }
    let root = "/tmp/octheme_scanhl_" + UUID().uuidString.prefix(8)
    var lines: [String] = ["SCANROOT=" + shq(root),
                           "/bin/mkdir -p \"$SCANROOT\" || true"]
    for dev in unmounted {
        let mp = root + "/" + dev
        lines.append("MP=" + shq(mp))
        lines.append("/bin/mkdir -p \"$MP\" || true")
        lines.append("if /sbin/mount -t msdos -o ro /dev/" + dev + " \"$MP\" 2>/dev/null; then")
        lines.append("  echo \"PART|\(dev)\"")
        lines.append("  /usr/bin/find \"$MP/EFI\" -type f -iname '*.efi' 2>/dev/null | /usr/bin/head -50 | while IFS= read -r F; do echo \"LOADER|${F#$MP/}\"; done || true")
        lines.append("  /sbin/umount \"$MP\" 2>/dev/null || true")
        lines.append("else")
        lines.append("  echo \"FAIL|\(dev)\"")
        lines.append("fi")
        lines.append("/bin/rmdir \"$MP\" 2>/dev/null || true")
    }
    let r = runRoot(lines)
    var found: [HiddenBootLoader] = []
    var current = ""
    // AppleScript `do shell script` 会把 stdout 的 \n 转成 \r，两种分隔符都要认。
    for raw in r.message.components(separatedBy: .newlines) {
        let s = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("PART|") {
            current = String(s.dropFirst("PART|".count))
        } else if s.hasPrefix("LOADER|") && !current.isEmpty {
            found.append(HiddenBootLoader(device: current,
                                          relPath: String(s.dropFirst("LOADER|".count))))
        }
    }
    return (r.ok, r.message, found)
}

/// 按主题的启动项列表生成写入计划：每行名字对上真实磁盘启动项后解析落点目录。
/// 对不上（手工添加的预览项 / 卷未挂载）的行进 skips，不瞎写。
func planBootNameWrites(themeDir: URL) -> BootNamePlan {
    var plan = BootNamePlan()
    guard let mf = jsonRead(themeDir.appendingPathComponent("manifest.json")) else {
        plan.skips.append(L("主题缺少 manifest.json"))
        return plan
    }
    var iconLabel: [String: String] = [:]
    for i in (mf["icons"] as? [[String: Any]] ?? []) {
        iconLabel[(i["name"] as? String ?? "").lowercased()] = i["label"] as? String ?? ""
    }
    let rows = rawBootEntries(mf)
    let detected = BootScanner.detect()
    // USB 启动盘的 0xEF 设备：按名字 / detail 匹配，供写入时自动挂载。
    let usbDisks = BootScanner.cachedUSBDisks()
    // 缓存尚未预热时同步补扫一次（写名字由用户点击触发，非启动热路径）。
    let resolvedUSB = usbDisks.isEmpty ? BootScanner.refreshUSBDisks() : usbDisks
    var used = Set<Int>()
    for row in rows {
        let stem = row["stem"] as? String ?? ""
        var name = (row["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = (iconLabel[stem.lowercased()] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { name = displayLabel(stem) }
        }
        guard !name.isEmpty else {
            plan.skips.append(L("有一行没有可用名字，跳过"))
            continue
        }
        // 对上真实启动项：先按名字（未改名的行），再按 stem（改过名的行，按顺序消费）
        var idx: Int? = nil
        for (i, e) in detected.enumerated() where !used.contains(i) {
            if e.name.caseInsensitiveCompare(name) == .orderedSame { idx = i; break }
        }
        if idx == nil {
            for (i, e) in detected.enumerated() where !used.contains(i) {
                if e.iconStem.caseInsensitiveCompare(stem) == .orderedSame { idx = i; break }
            }
        }
        guard let i = idx else {
            plan.skips.append("「\(name)」：找不到对应的真实磁盘启动项（手工添加的预览项不写入）")
            continue
        }
        used.insert(i)
        let entry = detected[i]
        let dirs = resolveContentDirs(for: entry)
        let scanESP = dirs.isEmpty && entry.kind == "Windows"
        // USB 盘的 loader 在未挂载的 0xEF 分区里，dirs 必然为空，单独走挂载分支。
        var usbDev = ""
        if entry.kind == "USB" || entry.iconStem == "usb" {
            usbDev = resolvedUSB.first { $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
                || $0.detail == entry.detail }?.efiDev ?? ""
        }
        if dirs.isEmpty && !scanESP && usbDev.isEmpty {
            plan.skips.append("「\(name)」：找不到 loader 目录（所在卷可能未挂载）")
            continue
        }
        plan.items.append(BootNamePlanItem(name: name, dirs: dirs,
                                           scanESP: scanESP, usbEFIDev: usbDev))
        if name.unicodeScalars.contains(where: { !$0.isASCII }) { plan.nonASCII = true }
    }
    return plan
}

/// 执行写入：一个 root 脚本完成全部 `.contentDetails` 写入（一次管理员授权）。
/// Windows 类条目还会自动挂载未挂载的 EFI 分区查找 bootmgfw.efi。
/// 已有文件备份为 `.contentDetails.bak-octheme`；只读目录只报 WARN 不中断。
func executeBootNameWrites(_ plan: BootNamePlan) -> (ok: Bool, message: String) {
    var lines: [String] = []
    lines.append("# 真实 OC 启动项改名（.contentDetails）")
    lines.append("write_cd() {")
    lines.append("  D=\"$1\"; N=\"$2\"")
    lines.append("  [ -d \"$D\" ] || { echo \"WARN 无目录 $D\"; return; }")
    lines.append("  if [ -f \"$D/.contentDetails\" ] && [ ! -f \"$D/.contentDetails.bak-octheme\" ]; then cp -p \"$D/.contentDetails\" \"$D/.contentDetails.bak-octheme\" 2>/dev/null || true; fi")
    lines.append("  if printf '%s' \"$N\" > \"$D/.contentDetails\" 2>/dev/null; then echo \"OK $D/.contentDetails\"; else echo \"WARN 写入失败(只读?) $D\"; fi")
    lines.append("}")
    let espDevs = EFIScanResult.scan().partitions.map { $0.device }
    for item in plan.items {
        for d in item.dirs {
            lines.append("write_cd \(shq(d)) \(shq(item.name))")
        }
        // 启动 U 盘：0xEF 是裸 FAT（diskutil 认不出、不自动挂载），
        // 用 mount_msdos 挂到临时点，写 EFI/BOOT/.contentDetails 后卸载。
        if !item.usbEFIDev.isEmpty {
            let dev = shq(item.usbEFIDev)
            let mp = "/tmp/octheme_usbefi_\(UUID().uuidString.prefix(8))"
            lines.append("USBMP=\(shq(mp))")
            lines.append("/bin/mkdir -p \"$USBMP\" 2>/dev/null || true")
            lines.append("if /sbin/mount -t msdos -o rw \(dev) \"$USBMP\" 2>/dev/null; then")
            lines.append("  write_cd \"$USBMP/EFI/BOOT\" \(shq(item.name))")
            lines.append("  /sbin/umount \"$USBMP\" 2>/dev/null || true")
            lines.append("else")
            lines.append("  echo \"WARN U 盘 EFI 分区挂载失败 \(item.usbEFIDev)\"")
            lines.append("fi")
            lines.append("/bin/rmdir \"$USBMP\" 2>/dev/null || true")
        }
        if item.scanESP {
            if espDevs.isEmpty {
                lines.append("echo \"WARN 找不到 EFI 分区，跳过 \(item.name)\"")
            } else {
                let devList = espDevs.map(shq).joined(separator: " ")
                lines.append("for DEV in \(devList); do")
                lines.append("  MP=$(/usr/sbin/diskutil info \"$DEV\" 2>/dev/null | awk -F': *' '/Mount Point/{print $2}')")
                lines.append("  if [ -z \"$MP\" ] || [ \"$MP\" = \"Not applicable\" ]; then")
                // diskutil mount 的输出格式随版本变化（"Volume X mounted at Y" /
                // "Volume X on diskYsZ mounted"），解析文本不可靠；挂载后重新查
                // Mount Point。已挂载时 mount 会报错，|| true 放行。
                lines.append("    /usr/sbin/diskutil mount \"$DEV\" >/dev/null 2>&1 || true")
                lines.append("    MP=$(/usr/sbin/diskutil info \"$DEV\" 2>/dev/null | awk -F': *' '/Mount Point/{print $2}')")
                lines.append("  fi")
                lines.append("  if [ -n \"$MP\" ] && [ \"$MP\" != \"Not applicable\" ] && [ -f \"$MP/EFI/Microsoft/Boot/bootmgfw.efi\" ]; then write_cd \"$MP/EFI/Microsoft/Boot\" \(shq(item.name)); fi")
                lines.append("done")
            }
        }
    }
    return runRoot(lines)
}
