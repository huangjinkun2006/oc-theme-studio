import AppKit
import ImageIO

// MARK: - Model
//
// The asset library is a browsable pool of wallpapers, UI chrome and boot
// icons. Bundled assets live in the read-only app bundle; user imports live in
// ~/Library/Application Support/OCThemeStudio/Assets. Choosing an asset does
// not write into the theme directly — the caller stages it under the correct
// file name (Background.png / Selected.png / …) and goes through the normal
// addThemeAssets / replaceThemeAsset path so buildManifest() classifies it.

enum AssetCategory: String {
    case wallpaper = "壁纸"
    case ui = "界面元素"
    case icon = "图标"
    case chime = "开机音效"
}

/// How a chosen asset should be used inside a theme. The stem is significant:
/// buildManifest() classifies resources purely by file name, so unique roles
/// must be written under their canonical names.
enum AssetRole: String, CaseIterable {
    case auto = "自动识别"
    case background = "背景壁纸"
    case selected = "选中框"
    case cursor = "光标"
    case ui = "界面元素"
    case icon = "启动项图标"
    /// Audio is never written into a theme — it is installed into the
    /// selected EFI partition instead (see `onSetChime`). Listed here so the
    /// role popup can label it, and intercepted in `applySelection`.
    case chime = "开机音效"

    var stem: String? {
        switch self {
        case .background: return "Background"
        case .selected: return "Selected"
        case .cursor: return "Cursor"
        default: return nil
        }
    }

    /// UI roles are single-instance files; always write them as PNG so an
    /// .icns picked as a wallpaper never ends up as Background.icns.
    var forcePNG: Bool {
        switch self {
        case .background, .selected, .cursor, .ui: return true
        default: return false
        }
    }

    func resolved(for item: AssetItem) -> AssetRole {
        guard self == .auto else { return self }
        switch item.category {
        case .wallpaper: return .background
        case .ui:
            let n = item.name.lowercased()
            if n.contains("cursor") || n.contains("pointer") { return .cursor }
            if n.contains("select") || n.contains("selector") { return .selected }
            return .ui
        case .icon: return .icon
        case .chime: return .chime
        }
    }
}

struct AssetItem: Equatable {
    let url: URL
    let fileName: String
    let name: String
    let category: AssetCategory
    let isCustom: Bool
    let dims: String
    let sizeText: String

    var isAudio: Bool { category == .chime }

    static func == (a: AssetItem, b: AssetItem) -> Bool { a.url == b.url }
}

enum AssetLibraryMode {
    case browse
    case add(AssetRole)
    case replace(String, AssetRole)

    var isPick: Bool {
        switch self { case .browse: return false; default: return true }
    }
    var defaultRole: AssetRole {
        switch self {
        case .browse: return .auto
        case .add(let r), .replace(_, let r): return r
        }
    }
    var replaceTarget: String? {
        switch self { case .replace(let r, _): return r; default: return nil }
    }
}

// MARK: - Store

enum AssetLibraryStore {
    static let imageExt: Set<String> = [
        "png", "icns", "jpg", "jpeg", "webp", "bmp", "tif", "tiff", "gif", "heic",
    ]
    /// Boot-chime sources. `prepareBootChimeWAV` normalises every one of these
    /// to 44.1kHz/16-bit PCM before writing to EFI, so the library can hold
    /// mp3/m4a/flac as-is without pre-converting on import.
    static let audioExt: Set<String> = [
        "wav", "mp3", "aiff", "aif", "m4a", "caf", "flac",
    ]

    /// Wallpaper is checked first, then the exact same keyword set
    /// buildManifest() uses for uiAssets — so a file shown as「界面元素」in the
    /// library really lands in the theme's uiAssets bucket.
    private static func classify(_ stem: String, hint: String = "") -> AssetCategory {
        let low = stem.lowercased()
        let h = hint.lowercased()
        if h == "chime" || h == "audio" || h == "音效"
            || low.contains("chime") || low.contains("音效") {
            return .chime
        }
        if low.contains("background") || low.contains("wallpaper") || low.contains("backdrop")
            || low == "bg"
            || h.contains("wallpaper") || h.contains("壁纸") || h.contains("背景") {
            return .wallpaper
        }
        if isUIAssetName(stem)
            || h == "ui" || h == "界面" || h.contains("界面元素") {
            return .ui
        }
        return .icon
    }

    private static func dimensionText(_ url: URL) -> String {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else {
            if let img = NSImage(contentsOf: url) {
                for rep in img.representations where rep.pixelsWide > 0 {
                    return "\(rep.pixelsWide)×\(rep.pixelsHigh)"
                }
            }
            return ""
        }
        return "\(w)×\(h)"
    }

    /// Duration label for an audio file. NSSound can read every format we
    /// accept (it is what prepareBootChimeWAV's afconvert path uses on macOS),
    /// so no extra framework is needed. Falls back to "" when unknown.
    private static func audioDuration(_ url: URL) -> String {
        guard let s = NSSound(contentsOfFile: url.path, byReference: false),
              s.duration.isFinite, s.duration > 0 else { return "" }
        let total = Int(s.duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func makeItem(_ url: URL, isCustom: Bool, hint: String) -> AssetItem? {
        let leaf = url.lastPathComponent
        guard !leaf.hasPrefix("."), !leaf.hasPrefix("._") else { return nil }
        let ext = url.pathExtension.lowercased()
        let isAudio = audioExt.contains(ext)
        guard isAudio || imageExt.contains(ext) else { return nil }
        let stem = (leaf as NSString).deletingPathExtension
        let cat: AssetCategory = isAudio ? .chime : classify(stem, hint: hint)
        return AssetItem(url: url, fileName: leaf, name: stem,
                         category: cat, isCustom: isCustom,
                         dims: isAudio ? audioDuration(url) : dimensionText(url),
                         sizeText: humanSize(fileSize(url)))
    }

    /// Bundled pool + user imports. Built-in entries come first so the grid
    /// always has content even on a fresh install with an empty Assets folder.
    static func scan() -> [AssetItem] {
        let fm = FileManager.default
        var out: [AssetItem] = []
        var seen = Set<String>()

        func addFlat(_ dir: URL?, hint: String, custom: Bool) {
            guard let d = dir, fm.fileExists(atPath: d.path),
                  let items = try? fm.contentsOfDirectory(
                    at: d, includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]) else { return }
            for u in items {
                guard let it = makeItem(u, isCustom: custom, hint: hint),
                      seen.insert(u.standardizedFileURL.path).inserted else { continue }
                out.append(it)
            }
        }

        let root = ThemePreset.root
        addFlat(root?.appendingPathComponent("wallpapers", isDirectory: true),
                hint: "wallpaper", custom: false)
        addFlat(root?.appendingPathComponent("icons", isDirectory: true),
                hint: "", custom: false)
        addFlat(root?.appendingPathComponent("defaults", isDirectory: true),
                hint: "ui", custom: false)

        // Built-in default chime: same file the "恢复默认音效" button uses,
        // exposed here so the library always has at least one boot sound.
        if let chime = EFIActions.defaultBootChimeURL(),
           let it = makeItem(chime, isCustom: false, hint: "chime"),
           seen.insert(chime.standardizedFileURL.path).inserted {
            out.append(it)
        }

        // User imports: recurse so people can organise Assets/Wallpapers etc.
        try? fm.createDirectory(at: Paths.assets, withIntermediateDirectories: true)
        if let e = fm.enumerator(at: Paths.assets, includingPropertiesForKeys: [.isDirectoryKey],
                                 options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                var d: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &d), !d.boolValue else { continue }
                let folder = u.deletingLastPathComponent().lastPathComponent
                let hint = folder == Paths.assets.lastPathComponent ? "" : folder
                guard let it = makeItem(u, isCustom: true, hint: hint),
                      seen.insert(u.standardizedFileURL.path).inserted else { continue }
                out.append(it)
            }
        }

        let order: [AssetCategory: Int] = [
            .wallpaper: 0, .ui: 1, .icon: 2, .chime: 3,
        ]
        return out.sorted { a, b in
            if a.isCustom != b.isCustom { return !a.isCustom }
            let oa = order[a.category] ?? 9, ob = order[b.category] ?? 9
            if oa != ob { return oa < ob }
            return a.name.lowercased() < b.name.lowercased()
        }
    }

    /// Copy chosen files into the user's Assets folder (never the bundle).
    @discardableResult
    static func importFiles(_ urls: [URL]) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: Paths.assets, withIntermediateDirectories: true)
        var candidates: [URL] = []
        for u in urls {
            var d: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &d) else { continue }
            if d.boolValue {
                guard let e = fm.enumerator(at: u, includingPropertiesForKeys: [.isDirectoryKey],
                                            options: [.skipsHiddenFiles]) else { continue }
                for case let f as URL in e {
                    var fd: ObjCBool = false
                    guard fm.fileExists(atPath: f.path, isDirectory: &fd), !fd.boolValue else { continue }
                    candidates.append(f)
                }
            } else {
                candidates.append(u)
            }
        }
        var n = 0
        let allowed = imageExt.union(audioExt)
        for src in candidates where allowed.contains(src.pathExtension.lowercased()) {
            let leaf = src.lastPathComponent
            guard !leaf.hasPrefix(".") else { continue }
            var dst = Paths.assets.appendingPathComponent(leaf)
            var i = 2
            let stem = src.deletingPathExtension().lastPathComponent
            let ext = src.pathExtension
            while fm.fileExists(atPath: dst.path) {
                dst = Paths.assets.appendingPathComponent("\(stem) \(i).\(ext)")
                i += 1
            }
            try fm.copyItem(at: src, to: dst)
            n += 1
        }
        return n
    }

    /// Folder under Assets/ that holds images pulled from downloaded themes.
    /// Keeping them in per-theme subfolders avoids the "same icon name in ten
    /// themes overwrites itself" problem (Apple.icns, Windows.icns, ...).
    static let downloadedThemesFolder = "下载主题"

    /// FNV-1a 64-bit content hash. Cheap, dependency-free and stable across
    /// runs — enough to detect that the very same icon was already imported.
    private static func contentHash(_ url: URL) -> UInt64? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var hash: UInt64 = 14695981039346656037
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    /// Import the icons and wallpapers of a freshly downloaded theme into the
    /// user asset library. Scans the whole theme directory (a manifest only
    /// lists the first 24 icons, so it would miss most of a real theme), keeps
    /// only image files, skips store preview shots and font atlases, and
    /// de-duplicates by content so re-downloading a theme adds nothing.
    ///
    /// - Returns: number of newly added files.
    @discardableResult
    static func importThemeImages(_ theme: Theme) -> Int {
        let fm = FileManager.default
        let images = Paths.assets.appendingPathComponent(downloadedThemesFolder,
                                                         isDirectory: true)
        try? fm.createDirectory(at: images, withIntermediateDirectories: true)

        // Hashes of everything already in the library, bundled + downloaded,
        // so an icon identical to a bundled one is not duplicated.
        var seen: Set<UInt64> = []
        func collectHashes(_ dir: URL?) {
            guard let d = dir, fm.fileExists(atPath: d.path) else { return }
            guard let e = fm.enumerator(at: d, includingPropertiesForKeys: nil,
                                        options: [.skipsHiddenFiles]) else { return }
            for case let u as URL in e {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue,
                      imageExt.contains(u.pathExtension.lowercased()),
                      let h = contentHash(u) else { continue }
                seen.insert(h)
            }
        }
        collectHashes(Paths.assets)
        if let root = ThemePreset.root {
            for sub in ["wallpapers", "icons", "defaults"] {
                collectHashes(root.appendingPathComponent(sub, isDirectory: true))
            }
        }

        // Per-theme destination, named after the theme but sanitised.
        let rawName = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var safe = rawName.isEmpty ? theme.id : rawName
        for ch in ["/", ":", "\\", "*", "?", "\"", "<", ">", "|"] {
            safe = safe.replacingOccurrences(of: ch, with: "_")
        }
        safe = String(safe.prefix(60))
        let destDir = images.appendingPathComponent(safe, isDirectory: true)
        try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        var added = 0
        guard let e = fm.enumerator(at: theme.dir, includingPropertiesForKeys: nil,
                                    options: [.skipsHiddenFiles]) else { return 0 }
        for case let u as URL in e {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            let leaf = u.lastPathComponent
            let ext = u.pathExtension.lowercased()
            guard imageExt.contains(ext), !leaf.hasPrefix("."), !leaf.hasPrefix("._") else { continue }
            // Store preview shots and font atlases are not reusable artwork.
            let low = leaf.lowercased()
            if low.hasPrefix("cover") || low.hasPrefix("preview") || low.hasPrefix("screenshot")
                || low.hasPrefix("thumbnail") || isFontAtlas(leaf) { continue }
            guard let h = contentHash(u), seen.insert(h).inserted else { continue }

            var dst = destDir.appendingPathComponent(leaf)
            var i = 2
            let stem = (leaf as NSString).deletingPathExtension
            while fm.fileExists(atPath: dst.path) {
                dst = destDir.appendingPathComponent("\(stem) \(i).\(u.pathExtension)")
                i += 1
            }
            do {
                try fm.copyItem(at: u, to: dst)
                added += 1
            } catch { /* keep going — one bad file must not abort the import */ }
        }
        return added
    }

    /// Import boot-chime audio bundled inside a downloaded theme into the
    /// library, under `Assets/下载主题/<theme>/`. Themes from the store usually
    /// ship `Resources/Audio/OCEFIAudio_VoiceOver_Boot.wav`; older ones use
    /// `Sound/`. We scan the whole tree so either layout works, skip anything
    /// already present by content hash, and keep the filename intact so the
    /// sound is recognisable in the library grid.
    ///
    /// - Returns: number of newly added audio files.
    @discardableResult
    static func importThemeSounds(_ theme: Theme) -> Int {
        let fm = FileManager.default
        let root = Paths.assets.appendingPathComponent(downloadedThemesFolder,
                                                       isDirectory: true)
        // 磁盘目录名固定用中文，不随界面语言变化，否则各语言会读到不同文件夹
        let sounds = root.appendingPathComponent("开机音效", isDirectory: true)
        try? fm.createDirectory(at: sounds, withIntermediateDirectories: true)

        // Everything already in the library counts, so re-downloading a theme
        // (or two themes sharing the same chime) never duplicates a file.
        var seen: Set<UInt64> = []
        func collect(_ dir: URL?) {
            guard let d = dir, fm.fileExists(atPath: d.path) else { return }
            guard let e = fm.enumerator(at: d, includingPropertiesForKeys: nil,
                                        options: [.skipsHiddenFiles]) else { return }
            for case let u as URL in e {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue,
                      audioExt.contains(u.pathExtension.lowercased()),
                      let h = contentHash(u) else { continue }
                seen.insert(h)
            }
        }
        collect(Paths.assets)
        if let chime = EFIActions.defaultBootChimeURL() { collect(chime.deletingLastPathComponent()) }

        // Per-theme destination, same sanitising rule as the image importer.
        let rawName = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var safe = rawName.isEmpty ? theme.id : rawName
        for ch in ["/", ":", "\\", "*", "?", "\"", "<", ">", "|"] {
            safe = safe.replacingOccurrences(of: ch, with: "_")
        }
        safe = String(safe.prefix(60))
        let destDir = sounds.appendingPathComponent(safe, isDirectory: true)
        try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        var added = 0
        guard let e = fm.enumerator(at: theme.dir, includingPropertiesForKeys: nil,
                                    options: [.skipsHiddenFiles]) else { return 0 }
        for case let u as URL in e {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            let leaf = u.lastPathComponent
            guard audioExt.contains(u.pathExtension.lowercased()),
                  !leaf.hasPrefix("."), !leaf.hasPrefix("._") else { continue }
            guard let h = contentHash(u), seen.insert(h).inserted else { continue }

            let dst = destDir.appendingPathComponent(leaf)
            do {
                try fm.copyItem(at: u, to: dst)
                added += 1
            } catch { /* keep going — one bad file must not abort the import */ }
        }
        return added
    }

    static func remove(_ item: AssetItem) throws {
        guard item.isCustom else { throw AppError.message(L("内置素材不能删除")) }
        try FileManager.default.removeItem(at: item.url)
    }

    static func thumbnail(_ url: URL, maxPx: Int = 220) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSImage(contentsOf: url)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPx,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func fullImage(_ url: URL) -> NSImage? { NSImage(contentsOf: url) }

    /// Highest-resolution PNG representation of any image we can read.
    private static func pngData(_ url: URL) throws -> Data {
        guard let img = NSImage(contentsOf: url) else {
            throw AppError.message("无法读取素材图片：\(url.lastPathComponent)")
        }
        var best: NSBitmapImageRep?
        for rep in img.representations {
            guard let b = rep as? NSBitmapImageRep else { continue }
            if best == nil || b.pixelsWide * b.pixelsHigh > best!.pixelsWide * best!.pixelsHigh {
                best = b
            }
        }
        let fallback = img.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
        guard let rep = best ?? fallback,
              let data = rep.representation(using: .png, properties: [:]) else {
            throw AppError.message("无法转换素材图片：\(url.lastPathComponent)")
        }
        return data
    }

    /// Preferred extension when adding an asset under `role`.
    static func preferredExt(_ item: AssetItem, role: AssetRole) -> String {
        role.forcePNG ? "png"
            : (item.url.pathExtension.isEmpty ? "png" : item.url.pathExtension)
    }

    /// Stage the asset in scratch under its destination file name. The caller
    /// passes this URL to addThemeAssets / replaceThemeAsset and then removes
    /// the scratch directory. Whenever the source format differs from the
    /// requested extension the bitmap is converted to a real PNG, so a file
    /// never ends up with a misleading extension.
    static func stage(_ item: AssetItem, destStem: String,
                      preferredExt: String) throws -> URL {
        let fm = FileManager.default
        let dir = Paths.scratch.appendingPathComponent("asset-\(UUID().uuidString)",
                                                      isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let srcExt = item.url.pathExtension.lowercased()
        let want = preferredExt.lowercased().isEmpty ? "png" : preferredExt.lowercased()
        let dst = dir.appendingPathComponent("\(destStem).\(want)")
        if want == "icns" && srcExt != "icns" {
            // Replacing a boot-picker icon: the source is a PNG/JPG but the
            // target must stay `X.icns`. Convert to a real 128/256 ICNS so the
            // original icns can be overwritten in place — writing a .png here
            // would delete the icns and make OpenCanopy fall back to defaults.
            try ICNSConverter.convert(source: item.url, to: dst, spec: .icon, fit: .contain)
        } else if want == "png" && srcExt != "png" {
            try pngData(item.url).write(to: dst)
        } else {
            try fm.copyItem(at: item.url, to: dst)
        }
        return dst
    }
}

// MARK: - Shared thumbnail cache
//
// The asset grid asks for a thumbnail for every visible cell. Decoding those
// files on the main thread (and throwing the cache away whenever the window
// was reopened) made scrolling and opening the library visibly stutter.
private final class AssetThumbCache {
    static let shared = AssetThumbCache()
    private let lock = NSLock()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 700
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    func image(_ key: String) -> NSImage? {
        lock.lock(); defer { lock.unlock() }
        return cache.object(forKey: key as NSString)
    }

    func decode(_ url: URL, key: String, maxPx: Int = 220) -> NSImage? {
        if let hit = image(key) { return hit }
        guard let img = AssetLibraryStore.thumbnail(url, maxPx: maxPx) else { return nil }
        lock.lock()
        cache.setObject(img, forKey: key as NSString, cost: 220 * 220 * 4)
        lock.unlock()
        return img
    }

    func remove(_ key: String) {
        lock.lock(); cache.removeObject(forKey: key as NSString); lock.unlock()
    }

    func removeAll() {
        lock.lock(); cache.removeAllObjects(); lock.unlock()
    }
}

// MARK: - Grid cell

final class FlippedContainer: NSView {
    override var isFlipped: Bool { true }
}

private let assetCellID = NSUserInterfaceItemIdentifier("AssetGridCell")

private final class AssetCellContainer: NSView {
    override var isFlipped: Bool { true }
    let img = NSImageView()
    let nameF = UI.label("", size: 10.5, weight: .medium, align: .center)
    let kindF = UI.label("", size: 9, color: .secondaryLabelColor, align: .center)
    let customF = UI.label("自定义", size: 8.5, weight: .semibold,
                           color: .controlAccentColor, align: .center)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7
        img.imageScaling = .scaleProportionallyUpOrDown
        img.imageAlignment = .alignCenter
        img.wantsLayer = true
        img.layer?.cornerRadius = 4
        img.layer?.masksToBounds = true
        nameF.lineBreakMode = .byTruncatingMiddle
        kindF.lineBreakMode = .byTruncatingTail
        customF.wantsLayer = true
        customF.layer?.cornerRadius = 3
        customF.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
        for v in [img, nameF, kindF, customF] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    func setSelected(_ on: Bool) {
        layer?.backgroundColor = on
            ? NSColor.controlAccentColor.withAlphaComponent(0.20).cgColor
            : NSColor.controlBackgroundColor.withAlphaComponent(0.75).cgColor
        layer?.borderColor = on
            ? NSColor.controlAccentColor.cgColor
            : NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        layer?.borderWidth = on ? 2 : 1
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        img.frame = NSRect(x: 8, y: 8, width: w - 16, height: bounds.height - 48)
        nameF.frame = NSRect(x: 4, y: bounds.height - 38, width: w - 8, height: 15)
        kindF.frame = NSRect(x: 4, y: bounds.height - 22, width: w - 8, height: 13)
        customF.frame = NSRect(x: w - 48, y: 10, width: 40, height: 13)
    }
}

private final class AssetGridCell: NSCollectionViewItem {
    private var container: AssetCellContainer? { view as? AssetCellContainer }
    /// Reuse token: an async thumbnail must not land on a cell that has since
    /// been recycled for a different asset.
    var thumbKey = ""

    override func loadView() {
        view = AssetCellContainer(frame: .zero)
    }

    override var isSelected: Bool {
        didSet { container?.setSelected(isSelected) }
    }

    func setThumbnail(_ img: NSImage) { container?.img.image = img }

    func configure(_ item: AssetItem, thumb: NSImage?, selected: Bool) {
        guard let c = container else { return }
        c.img.image = item.isAudio
            ? NSImage(systemSymbolName: "waveform", accessibilityDescription: L("开机音效"))
            : thumb
        c.img.contentTintColor = item.isAudio ? .controlAccentColor : nil
        c.nameF.stringValue = item.name
        c.kindF.stringValue = item.category.rawValue +
            (item.dims.isEmpty ? "" : " · " + item.dims)
        c.customF.isHidden = !item.isCustom
        c.setSelected(selected)
        c.needsLayout = true
    }
}

// MARK: - Root view

final class AssetLibraryRootView: NSView {
    override var isFlipped: Bool { true }
    /// Browse mode only needs one bottom button ("关闭").
    var singleButton = false
    /// Browse/replace modes hide the role popup (no target role to choose).
    var roleControlsHidden = false

    let searchField = UI.field("搜索素材名称…")
    let categoryCtrl = NSSegmentedControl(
        labels: [L("全部"), L("壁纸"), L("界面元素"), L("图标"), L("开机音效"), L("自定义")],
        trackingMode: .selectOne, target: nil, action: nil)
    let importBtn = UI.button("＋ 导入素材…", height: 26)
    let folderBtn = UI.button("打开素材文件夹", height: 26)
    let removeBtn = UI.button("移出素材库", height: 26)
    let topLine = UI.hLine()

    let gridScroll = NSScrollView()
    let grid: NSCollectionView

    let detailBox = NSBox()
    let detailContent = FlippedContainer()
    let previewImage = NSImageView()
    let previewEmpty = UI.label("选择一张素材以预览", size: 11.5,
                                color: .secondaryLabelColor, align: .center)
    let detailName = UI.label("", size: 13, weight: .semibold, align: .center)
    let detailInfo = UI.label("", size: 10.5, color: .secondaryLabelColor, align: .center)
    let roleTitle = UI.label("写入主题时用作", size: 10.5, color: .secondaryLabelColor)
    let rolePopup = NSPopUpButton()
    let roleNote = UI.label("", size: 10, color: .secondaryLabelColor)
    /// Audio-only controls. Hidden for wallpaper/icon assets; occupy the same
    /// detail slots as the role popup + note so the panel height never changes.
    let audioTitle = UI.label("开机音效", size: 10.5, color: .secondaryLabelColor)
    let previewAudioBtn = UI.button("▶ 试听", height: 26)
    let setChimeBtn = UI.button("设为开机音效", height: 28, accent: true)
    let audioNote = UI.label("", size: 10, color: .secondaryLabelColor)

    let bottomLine = UI.hLine()
    let statusF = UI.label("", size: 10.5, color: .secondaryLabelColor)
    let cancelBtn = UI.button("取消", height: 28)
    let applyBtn = UI.button("应用到主题", height: 28, accent: true)

    override init(frame frameRect: NSRect) {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 134, height: 126)
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        layout.minimumLineSpacing = 10
        layout.minimumInteritemSpacing = 8
        grid = NSCollectionView()
        grid.collectionViewLayout = layout
        super.init(frame: frameRect)

        grid.isSelectable = true
        grid.allowsMultipleSelection = false
        grid.backgroundColors = [.clear]
        grid.register(AssetGridCell.self, forItemWithIdentifier: assetCellID)
        gridScroll.documentView = grid
        gridScroll.drawsBackground = false
        gridScroll.hasVerticalScroller = true
        gridScroll.wantsLayer = true
        gridScroll.layer?.cornerRadius = 8

        detailBox.boxType = .custom
        detailBox.fillColor = .controlBackgroundColor
        detailBox.borderColor = .separatorColor
        detailBox.borderWidth = 1
        detailBox.cornerRadius = 8
        detailBox.titlePosition = .noTitle
        previewImage.imageScaling = .scaleProportionallyUpOrDown
        previewImage.imageAlignment = .alignCenter
        previewImage.wantsLayer = true
        previewImage.layer?.cornerRadius = 6
        previewImage.layer?.masksToBounds = true
        detailInfo.lineBreakMode = .byWordWrapping
        detailInfo.maximumNumberOfLines = 3
        roleNote.lineBreakMode = .byWordWrapping
        roleNote.maximumNumberOfLines = 4
        roleNote.stringValue = """
        按用途自动命名写入主题（如 Background.png、Selected.png），\
        并同步更新安装清单。内置素材不会被修改。
        """
        categoryCtrl.selectedSegment = 0
        categoryCtrl.segmentStyle = .texturedRounded
        detailBox.addSubview(detailContent)
        audioNote.lineBreakMode = .byWordWrapping
        audioNote.maximumNumberOfLines = 4
        audioNote.stringValue = """
        试听不会改动系统。设为开机音效会写入当前选中的 EFI 分区，\
        自动转换为 44.1kHz / 16-bit PCM WAV，开启 AudioSupport / PlayChime，\
        并在写入前备份，可在主窗口备份列表恢复。
        """
        for v in [previewImage, previewEmpty, detailName, detailInfo,
                  roleTitle, rolePopup, roleNote,
                  audioTitle, previewAudioBtn, setChimeBtn, audioNote,
                  removeBtn] as [NSView] {
            detailContent.addSubview(v)
        }

        for v in [searchField, categoryCtrl, importBtn, folderBtn,
                  topLine, gridScroll, detailBox, bottomLine, statusF,
                  cancelBtn, applyBtn] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layout() {
        super.layout()
        let pad: CGFloat = 16
        let w = bounds.width - pad * 2
        // .fullSizeContentView windows put their content under the title bar,
        // so keep the toolbar below the ~28pt title-bar strip.
        let top: CGFloat = 30
        let toolY = top + 10
        searchField.frame = NSRect(x: pad, y: toolY, width: 200, height: 24)
        categoryCtrl.frame = NSRect(x: pad + 208, y: toolY, width: 300, height: 25)
        folderBtn.frame = NSRect(x: bounds.width - pad - 124, y: toolY,
                                 width: 124, height: 26)
        importBtn.frame = NSRect(x: folderBtn.frame.minX - 8 - 108, y: toolY,
                                 width: 108, height: 26)
        topLine.frame = NSRect(x: pad, y: top + 46, width: w, height: 1)

        let bodyTop = top + 56
        let bodyBottom = bounds.height - 62
        let bodyH = max(180, bodyBottom - bodyTop)
        let detailW: CGFloat = 250
        let gridW = w - detailW - 12
        gridScroll.frame = NSRect(x: pad, y: bodyTop, width: gridW, height: bodyH)
        detailBox.frame = NSRect(x: pad + gridW + 12, y: bodyTop,
                                 width: detailW, height: bodyH)
        detailContent.frame = detailBox.bounds

        let dp: CGFloat = 12
        let iw = detailContent.bounds.width - dp * 2
        previewImage.frame = NSRect(x: dp, y: dp, width: iw, height: 150)
        previewEmpty.frame = NSRect(x: dp, y: dp + 66, width: iw, height: 20)
        detailName.frame = NSRect(x: dp, y: dp + 158, width: iw, height: 19)
        detailInfo.frame = NSRect(x: dp, y: dp + 182, width: iw, height: 42)
        roleTitle.frame = NSRect(x: dp, y: dp + 230, width: iw, height: 15)
        rolePopup.frame = NSRect(x: dp, y: dp + 248, width: iw, height: 26)
        roleNote.frame = NSRect(x: dp, y: dp + 282, width: iw, height: 58)
        // Audio controls share the role area so the panel height is constant.
        let audioRowW = (iw - 8) / 2
        audioTitle.frame = NSRect(x: dp, y: dp + 230, width: iw, height: 15)
        previewAudioBtn.frame = NSRect(x: dp, y: dp + 248, width: audioRowW, height: 26)
        setChimeBtn.frame = NSRect(x: dp + audioRowW + 8, y: dp + 248,
                                   width: audioRowW, height: 26)
        audioNote.frame = NSRect(x: dp, y: dp + 282, width: iw, height: 58)
        removeBtn.frame = NSRect(x: dp, y: dp + 348, width: iw, height: 26)

        bottomLine.frame = NSRect(x: pad, y: bounds.height - 54, width: w, height: 1)
        let by = bounds.height - 42
        applyBtn.isHidden = singleButton
        if singleButton {
            cancelBtn.frame = NSRect(x: bounds.width - pad - 92, y: by,
                                     width: 92, height: 28)
        } else {
            cancelBtn.frame = NSRect(x: bounds.width - pad - 176, y: by,
                                     width: 76, height: 28)
            applyBtn.frame = NSRect(x: bounds.width - pad - 92, y: by,
                                    width: 92, height: 28)
        }
        statusF.frame = NSRect(x: pad, y: by + 6,
                               width: max(60, cancelBtn.frame.minX - pad - 10), height: 16)
    }
}

// MARK: - Window controller

final class AssetLibraryWindowController: NSWindowController,
        NSCollectionViewDataSource, NSCollectionViewDelegate,
        NSTextFieldDelegate, NSWindowDelegate, EmbeddablePanel {

    private var mode: AssetLibraryMode = .browse
    var onChoose: ((AssetItem, AssetRole) -> Void)?
    /// Called when the user picks a sound in browse mode. The main window owns
    /// the selected EFI partition and the confirmation/write flow, so the
    /// library only hands back the file URL.
    var onSetChime: ((AssetItem) -> Void)?
    var onClose: (() -> Void)?
    private var previewSound: NSSound?

    // MARK: EmbeddablePanel
    var onDismissRequest: (() -> Void)?
    var embeddedMode = false

    private var allItems: [AssetItem] = []
    private var filtered: [AssetItem] = []
    private var selected: AssetItem?
    private var searchText = ""

    /// 首次访问时缓存，内嵌后内容视图已从窗口摘走也不会崩。
    private var cachedRoot: AssetLibraryRootView?
    private var root: AssetLibraryRootView {
        if let r = cachedRoot { return r }
        let r = window!.contentView as! AssetLibraryRootView
        cachedRoot = r
        return r
    }

    func detachContentView() -> NSView? {
        let r = root
        if window?.contentView === r { window?.contentView = NSView(frame: .zero) }
        return r
    }

    convenience init(mode: AssetLibraryMode = .browse) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = L("素材库 · 壁纸 / 图标 / 开机音效")
        window.minSize = NSSize(width: 820, height: 560)
        window.center()
        window.setFrameAutosaveName("OCThemeStudioSwiftAssetLibrary")
        self.init(window: window)
        self.mode = mode
        let size = window.contentRect(forFrameRect: window.frame).size
        window.contentView = AssetLibraryRootView(frame: NSRect(origin: .zero, size: size))
        window.delegate = self
        setup()
    }

    private func setup() {
        let r = root
        switch mode {
        case .browse:
            window?.title = L("素材库 · 壁纸、图标与开机音效")
            r.singleButton = true
            r.roleControlsHidden = true
        case .add:
            window?.title = L("从素材库添加资源")
            r.applyBtn.title = L("添加到主题")
        case .replace(let rel, _):
            window?.title = "从素材库替换 · \((rel as NSString).lastPathComponent)"
            r.applyBtn.title = L("替换该资源")
            r.roleControlsHidden = true
        }
        r.cancelBtn.title = mode.isPick ? L("取消") : L("关闭")
        r.needsLayout = true

        for role in AssetRole.allCases {
            r.rolePopup.addItem(withTitle: role.rawValue)
        }
        r.rolePopup.selectItem(withTitle: mode.defaultRole.rawValue)

        r.grid.dataSource = self
        r.grid.delegate = self
        r.searchField.delegate = self
        for (b, sel) in [(r.importBtn, #selector(importAssets)),
                         (r.folderBtn, #selector(revealAssetsFolder)),
                         (r.removeBtn, #selector(removeCustom)),
                         (r.cancelBtn, #selector(closeWindow)),
                         (r.applyBtn, #selector(applySelection)),
                         (r.previewAudioBtn, #selector(previewAudio)),
                         (r.setChimeBtn, #selector(setAsChime))] as [(NSButton, Selector)] {
            b.target = self; b.action = sel
        }
        r.categoryCtrl.target = self
        r.categoryCtrl.action = #selector(categoryChanged)
        reload(selectURL: nil)
        updateDetail()
    }

    // MARK: Data

    private func reload(selectURL: URL?) {
        allItems = AssetLibraryStore.scan()
        applyFilter(selectURL: selectURL)
    }

    private func applyFilter(selectURL: URL?) {
        let seg = root.categoryCtrl.selectedSegment
        let q = searchText.lowercased()
        filtered = allItems.filter { item in
            // Audio is installed into EFI, never written into a theme — hide
            // it when the theme editor opened the library to add/replace art.
            if mode.isPick && item.isAudio { return false }
            if !q.isEmpty && !item.name.lowercased().contains(q)
                && !item.fileName.lowercased().contains(q) { return false }
            switch seg {
            case 1: return item.category == .wallpaper
            case 2: return item.category == .ui
            case 3: return item.category == .icon
            case 4: return item.category == .chime
            case 5: return item.isCustom
            default: return true
            }
        }
        root.grid.reloadData()
        let target = selectURL ?? selected?.url
        selected = target.flatMap { u in filtered.first { $0.url == u } }
        if let s = selected, let i = filtered.firstIndex(of: s) {
            root.grid.selectItems(at: [IndexPath(item: i, section: 0)],
                                  scrollPosition: .centeredVertically)
        }
        root.statusF.stringValue = "共 \(allItems.count) 项素材 · 当前显示 \(filtered.count) 项" +
            (mode.isPick ? " · 选中后「添加到主题」" : " · 音效可试听或设为开机音效")
        updateDetail()
    }

    private func updateDetail() {
        let r = root
        guard let item = selected else {
            r.previewImage.image = nil
            r.previewImage.isHidden = true
            r.previewEmpty.isHidden = false
            r.previewEmpty.stringValue = L("选择一张素材以预览")
            r.detailName.stringValue = L("未选择素材")
            r.detailInfo.stringValue = ""
            r.removeBtn.isEnabled = false
            r.applyBtn.isEnabled = false
            r.setChimeBtn.isEnabled = false
            r.previewAudioBtn.isEnabled = false
            return
        }

        // Switch the detail panel between image and audio layouts.
        let audio = item.isAudio
        r.roleTitle.isHidden = audio || r.roleControlsHidden
        r.rolePopup.isHidden = audio || r.roleControlsHidden
        r.roleNote.isHidden = audio || r.roleControlsHidden
        r.audioTitle.isHidden = !audio
        r.previewAudioBtn.isHidden = !audio
        r.setChimeBtn.isHidden = !audio
        r.audioNote.isHidden = !audio
        r.applyBtn.isHidden = r.singleButton || audio

        if audio {
            r.previewImage.image = NSImage(systemSymbolName: "waveform",
                                           accessibilityDescription: L("开机音效"))
            r.previewImage.contentTintColor = .controlAccentColor
            r.previewImage.isHidden = false
            r.previewEmpty.isHidden = true
            r.setChimeBtn.isEnabled = true
            r.previewAudioBtn.isEnabled = true
        } else {
            r.previewImage.image = AssetLibraryStore.fullImage(item.url)
            r.previewImage.contentTintColor = nil
            r.previewImage.isHidden = r.previewImage.image == nil
            r.previewEmpty.isHidden = r.previewImage.image != nil
            r.rolePopup.isEnabled = true
            r.roleNote.stringValue = explainRole(for: item)
        }
        r.detailName.stringValue = item.name
        r.detailInfo.stringValue = "\(item.category.rawValue) · \(item.isCustom ? "自定义" : "内置")\n" +
            (item.dims.isEmpty ? "" : item.dims + " · ") + item.sizeText + "\n" + item.fileName
        r.removeBtn.isEnabled = item.isCustom
        r.applyBtn.isEnabled = true
    }

    private func chosenRole() -> AssetRole {
        let raw = root.rolePopup.titleOfSelectedItem ?? AssetRole.auto.rawValue
        return AssetRole(rawValue: raw) ?? .auto
    }

    private func explainRole(for item: AssetItem) -> String {
        switch mode {
        case .browse:
            return "在主题编辑器里点「素材库」即可把选中的素材写入当前主题。"
        case .replace(let rel, _):
            return "将替换当前选中的资源 \((rel as NSString).lastPathComponent)，文件名保持不变，安装清单自动更新。"
        case .add:
            let role = chosenRole().resolved(for: item)
            if let stem = role.stem {
                return "将写入 \(stem).png；若主题已有同用途资源会被直接替换，不会生成重复文件。"
            }
            return "将保留素材名称写入主题，作为启动项图标使用，安装清单自动更新。"
        }
    }

    // MARK: Collection view

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView,
                        numberOfItemsInSection section: Int) -> Int { filtered.count }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: assetCellID,
                                           for: indexPath) as? AssetGridCell
            ?? AssetGridCell()
        let item = filtered[indexPath.item]
        let key = item.url.path
        cell.thumbKey = key
        if item.isAudio {
            cell.configure(item, thumb: nil, selected: item == selected)
            return cell
        }
        if let cached = AssetThumbCache.shared.image(key) {
            cell.configure(item, thumb: cached, selected: item == selected)
        } else {
            cell.configure(item, thumb: nil, selected: item == selected)
            DispatchQueue.global(qos: .userInitiated).async {
                guard let img = AssetThumbCache.shared.decode(item.url, key: key) else { return }
                DispatchQueue.main.async { [weak cell] in
                    guard let cell, cell.thumbKey == key else { return }
                    cell.setThumbnail(img)
                }
            }
        }
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView,
                        didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let i = indexPaths.first?.item, i < filtered.count else { return }
        selected = filtered[i]
        updateDetail()
    }

    func collectionView(_ collectionView: NSCollectionView,
                        didDeselectItemsAt indexPaths: Set<IndexPath>) {
        // Selecting another item already updates the detail; keep the last
        // selection highlighted until then.
    }

    // MARK: Actions

    func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, f === root.searchField else { return }
        searchText = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        applyFilter(selectURL: selected?.url)
    }

    @objc private func categoryChanged() { applyFilter(selectURL: selected?.url) }

    @objc private func revealAssetsFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([Paths.assets])
    }

    @objc private func importAssets() {
        let p = NSOpenPanel()
        p.message = "选择要加入素材库的图片或开机音效（WAV / MP3 / AIFF / M4A 等），可多选文件或整个文件夹"
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.beginSheetModal(for: window!) { [weak self] resp in
            guard resp == .OK, let self = self else { return }
            do {
                let n = try AssetLibraryStore.importFiles(p.urls)
                AssetThumbCache.shared.removeAll()
                self.reload(selectURL: nil)
                self.root.statusF.stringValue = n > 0
                    ? "已导入 \(n) 项素材到「\(Paths.assets.path)」"
                    : "没有找到可导入的素材（支持图片 png/icns/jpg/webp 与音效 wav/mp3/aiff/m4a）"
            } catch {
                NSAlert(error: error).beginSheetModal(for: self.window!, completionHandler: nil)
            }
        }
    }

    @objc private func removeCustom() {
        guard let item = selected, item.isCustom else { return }
        let a = NSAlert()
        a.messageText = L("移出素材库")
        a.informativeText = "「\(item.fileName)」将从素材库中移除（只删除应用素材文件夹里的副本，原文件不受影响）。"
        a.alertStyle = .warning
        a.addButton(withTitle: L("移出"))
        a.addButton(withTitle: L("取消"))
        a.beginSheetModal(for: window!) { [weak self] resp in
            guard resp == .alertFirstButtonReturn, let self = self else { return }
            do {
                try AssetLibraryStore.remove(item)
                AssetThumbCache.shared.remove(item.url.path)
                self.selected = nil
                self.reload(selectURL: nil)
            } catch {
                NSAlert(error: error).beginSheetModal(for: self.window!, completionHandler: nil)
            }
        }
    }

    @objc private func applySelection() {
        guard mode.isPick else { window?.close(); return }
        guard let item = selected, !item.isAudio else { return }
        let role = chosenRole().resolved(for: item)
        onChoose?(item, role)
        window?.close()
    }

    /// Audition the selected sound locally; never touches EFI.
    @objc private func previewAudio() {
        guard let item = selected, item.isAudio else { return }
        previewSound?.stop()
        previewSound = nil
        guard let s = NSSound(contentsOfFile: item.url.path, byReference: false) else {
            root.statusF.stringValue = "试听失败：\(item.fileName) 不是系统支持的音频格式"
            return
        }
        s.volume = 1.0
        previewSound = s
        if s.play() {
            root.statusF.stringValue = "正在试听：\(item.name)"
        } else {
            root.statusF.stringValue = "试听失败：无法播放 \(item.fileName)"
        }
    }

    /// Hand the chosen sound back to the main window, which owns the selected
    /// EFI partition and the confirm/write/backup flow.
    @objc private func setAsChime() {
        guard let item = selected, item.isAudio else { return }
        previewSound?.stop()
        onSetChime?(item)
    }

    @objc private func closeWindow() { requestDismiss() }

    func windowWillClose(_ notification: Notification) {
        previewSound?.stop()
        previewSound = nil
        onClose?()
    }

    /// Hook for the build validation harness.
    func debugSetCategory(_ index: Int) {
        guard index >= 0, index < root.categoryCtrl.segmentCount else { return }
        root.categoryCtrl.selectedSegment = index
        applyFilter(selectURL: nil)
    }

    /// Hook for the build validation harness.
    func debugSelect(_ index: Int) {
        guard index >= 0, index < filtered.count else { return }
        selected = filtered[index]
        root.grid.selectItems(at: [IndexPath(item: index, section: 0)],
                              scrollPosition: .centeredVertically)
        updateDetail()
    }
}
