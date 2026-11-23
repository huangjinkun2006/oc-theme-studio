import Foundation

/// Validation of OpenCore resource files before they are written to an EFI.
///
/// OpenCanopy is unforgiving: a single malformed file makes it bail out with
/// `EFI_UNSUPPORTED`, and OpenCore then silently falls back to the built-in
/// *text* picker. The failure modes reproduced here come straight from the
/// upstream sources:
///
///  * `Platform/OpenCanopy/GuiApp.c` — a font that fails to load, or a missing
///    mandatory icon, ends in `return EFI_UNSUPPORTED`.
///  * `Platform/OpenCanopy/BitmapFont.c` — `BmfContextInitialize()` validates
///    the `BMF` signature, the version and every block length.
///  * `Platform/OpenCanopy/Images.c` — `GuiIcnsToImageIcon()` requires an
///    `icns` container whose declared size matches the file and whose `ic07`
///    (1x) / `ic13` (2x) payload is a valid PNG of the expected dimensions.
///
/// Every check below mirrors those rules, so a file that passes here is
/// accepted by OpenCanopy and a file that fails is refused *before* it can
/// poison the EFI.
enum ResourceValidator {

    // MARK: - OpenCore constants (Platform/OpenCanopy/GuiApp.h)

    /// Height of a boot entry label; the font must match it exactly.
    static let bootEntryLabelHeight = 12
    /// Vertical text offset inside the label box.
    static let bootEntryLabelTextOffset = 2
    /// Maximum cursor size, also the "allow less" bound.
    static let maxCursorDimension = 144
    /// Minimum cursor size.
    static let minCursorDimension = 4
    /// Size of the highlighted-entry background.
    static let selectorBackgroundDimension = 144
    /// Selector / SetDefault button size.
    static let selectorButtonWidth = 144
    static let selectorButtonHeight = 40
    /// Scroll arrow size.
    static let scrollButtonDimension = 40
    /// Shut down / restart action button size.
    static let actionButtonDimension = 128
    /// Focused action button size.
    static let actionButtonFocusDimension = 144
    /// Password box and lock sizes.
    static let passwordLockDimension = 144
    static let passwordEnterWidth = 75
    static let passwordEnterHeight = 30
    static let passwordBoxWidth = 288
    static let passwordBoxHeight = 30
    static let passwordDotDimension = 10
    /// Generic disk / CD icon size (APPLE_DISK_ICON_DIMENSION).
    static let diskIconDimension = 128

    /// Icons whose absence or corruption is *fatal* for OpenCanopy: their
    /// index is below `ICON_NUM_MANDATORY` in `GuiApp.h`, so a load failure
    /// makes `InternalInitializeGui()` return `EFI_UNSUPPORTED`.
    static let mandatoryIcons = [
        "Cursor", "Selected", "Selector", "SetDefault", "Left", "Right",
        "ShutDown", "Restart", "BtnFocus", "Password", "Dot", "Enter",
        "Lock", "HardDrive",
    ]

    /// Per-icon size rules: (matchWidth, matchHeight, allowLessSize).
    /// `allowLessSize` mirrors OpenCanopy's `AllowLessSize` argument — when
    /// false the icon dimensions must match exactly.
    static let iconSpecs: [String: (width: Int, height: Int, allowLess: Bool)] = [
        "Cursor": (maxCursorDimension, maxCursorDimension, true),
        "Selected": (selectorBackgroundDimension, selectorBackgroundDimension, false),
        "Selector": (selectorButtonWidth, selectorButtonHeight, true),
        "SetDefault": (selectorButtonWidth, selectorButtonHeight, true),
        "Left": (scrollButtonDimension, scrollButtonDimension, false),
        "Right": (scrollButtonDimension, scrollButtonDimension, false),
        "ShutDown": (actionButtonDimension, actionButtonDimension, true),
        "Restart": (actionButtonDimension, actionButtonDimension, true),
        "BtnFocus": (actionButtonFocusDimension, actionButtonFocusDimension, true),
        "Password": (passwordBoxWidth, passwordBoxHeight, true),
        "Dot": (passwordDotDimension, passwordDotDimension, true),
        "Enter": (passwordEnterWidth, passwordEnterHeight, true),
        "Lock": (passwordLockDimension, passwordLockDimension, true),
        "HardDrive": (diskIconDimension, diskIconDimension, false),
        "OpticalDrive": (diskIconDimension, diskIconDimension, false),
        "Apple": (diskIconDimension, diskIconDimension, false),
        "AppleRecv": (diskIconDimension, diskIconDimension, false),
        "AppleTM": (diskIconDimension, diskIconDimension, false),
        "Windows": (diskIconDimension, diskIconDimension, false),
        "Other": (diskIconDimension, diskIconDimension, false),
        "Tool": (diskIconDimension, diskIconDimension, false),
        "ResetNVRAM": (diskIconDimension, diskIconDimension, false),
        "Shell": (diskIconDimension, diskIconDimension, false),
    ]

    // MARK: - Results

    struct Verdict {
        let ok: Bool
        let reason: String
        /// Font height in pixels (`BMF` glyph height), when the file is a font.
        let height: Int?
    }

    static let good = Verdict(ok: true, reason: "", height: nil)

    // MARK: - Dispatch

    /// Validate a resource file by its extension.
    static func validate(_ url: URL) -> Verdict {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "bin": return validateFontBin(url)
        case "png": return validatePNG(url)
        case "icns": return validateICNS(url, scale: 1)
        case "lbl", "l2x": return validateLabel(url)
        default: return good
        }
    }

    /// True when the file may be written to the EFI as-is.
    static func isUsable(_ url: URL) -> Bool {
        validate(url).ok
    }

    // MARK: - Fonts

    /// Validate an OpenCore BMF font (`Font_1x.bin` / `Font_2x.bin`).
    ///
    /// `BmfContextInitialize()` requires the `BMF` signature, version 3, one
    /// texture page, and well-formed blocks; `GuiApp.c` additionally requires
    /// the resulting height to equal
    /// `(BOOT_ENTRY_LABEL_HEIGHT - BOOT_ENTRY_LABEL_TEXT_OFFSET) * scale`.
    static func validateFontBin(_ url: URL) -> Verdict {
        guard let data = try? Data(contentsOf: url) else {
            return Verdict(ok: false, reason: "无法读取", height: nil)
        }
        // BASE_2MB sanity limit from BitmapFont.c.
        guard data.count >= 4, data.count <= 2 * 1024 * 1024 else {
            return Verdict(ok: false, reason: "字体文件大小异常", height: nil)
        }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x42, bytes[1] == 0x4D, bytes[2] == 0x46, bytes[3] == 3 else {
            return Verdict(ok: false, reason: "不是有效的 BMF 字体（签名或版本不符）", height: nil)
        }
        // Walk the block chain exactly like BitmapFont.c does.
        var offset = 4
        var infoFound = false
        var commonFound = false
        var pagesFound = false
        var charsFound = false
        var numChars = 0
        var charsOffset = 0
        while data.count - offset >= 5 {
            let identifier = bytes[offset]
            let size = Int(bytes[offset + 1]) | (Int(bytes[offset + 2]) << 8)
                | (Int(bytes[offset + 3]) << 16) | (Int(bytes[offset + 4]) << 24)
            offset += 5
            guard data.count - offset >= size else {
                return Verdict(ok: false, reason: "字体数据块越界", height: nil)
            }
            switch identifier {
            case 1:
                guard size >= 14 else {
                    return Verdict(ok: false, reason: "字体 Info 块异常", height: nil)
                }
                infoFound = true
            case 2:
                guard size == 15 else {
                    return Verdict(ok: false, reason: "字体 Common 块异常", height: nil)
                }
                let pages = Int(bytes[offset + 8]) | (Int(bytes[offset + 9]) << 8)
                guard pages == 1 else {
                    return Verdict(ok: false, reason: "字体只支持单页", height: nil)
                }
                commonFound = true
            case 3:
                pagesFound = true
            case 4:
                guard size % 20 == 0 else {
                    return Verdict(ok: false, reason: "字体字符块异常", height: nil)
                }
                numChars = size / 20
                charsOffset = offset
                charsFound = true
            default:
                break
            }
            offset += size
        }
        guard infoFound, commonFound, pagesFound, charsFound else {
            return Verdict(ok: false, reason: "字体缺少必需数据块", height: nil)
        }
        // Glyph geometry: compute the maximum height the same way
        // BitmapFont.c does and reject insane glyphs.
        var maxHeight = 0
        var previousID: UInt32?
        for i in 0..<numChars {
            let base = charsOffset + i * 20
            let id = readUInt32LE(data, base)
            let width = readUInt16(data, base + 8)
            let height = readUInt16(data, base + 10)
            let xOffset = readInt16(data, base + 12)
            let yOffset = readInt16(data, base + 14)
            let xAdvance = readInt16(data, base + 16)
            if xAdvance < 0 || yOffset + Int(height) < 0 || xOffset + Int(width) < 0
                || xOffset + Int(xAdvance) < 0 {
                return Verdict(ok: false, reason: "字体字形数据异常", height: nil)
            }
            maxHeight = max(maxHeight, Int(yOffset) + Int(height))
            if let prev = previousID {
                if prev > id { return Verdict(ok: false, reason: "字体字符未按 ID 排序", height: nil) }
                if prev == id { return Verdict(ok: false, reason: "字体字符 ID 重复", height: nil) }
            }
            previousID = id
        }
        let scale = url.lastPathComponent.contains("2x") ? 2 : 1
        let expected = (bootEntryLabelHeight - bootEntryLabelTextOffset) * scale
        guard maxHeight == expected else {
            return Verdict(ok: false,
                          reason: "字体高度 \(maxHeight) 与启动项文字高度 \(expected) 不符",
                          height: maxHeight)
        }
        return Verdict(ok: true, reason: "", height: maxHeight)
    }

    // MARK: - PNG

    static func validatePNG(_ url: URL) -> Verdict {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return Verdict(ok: false, reason: "无法读取", height: nil)
        }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8), head.count == 8 else {
            return Verdict(ok: false, reason: "无法读取", height: nil)
        }
        let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard Array(head) == magic else {
            return Verdict(ok: false, reason: "不是有效的 PNG 文件", height: nil)
        }
        return good
    }

    // MARK: - ICNS

    /// Validate an `.icns` icon the way `GuiIcnsToImageIcon()` does.
    ///
    /// `scale` selects the record OpenCanopy reads: `ic07` for 1x, `ic13` for
    /// 2x. The container must declare its true size, the payload must be a PNG
    /// and — for icons with a known size — the dimensions must match.
    static func validateICNS(_ url: URL, scale: Int) -> Verdict {
        guard let data = try? Data(contentsOf: url), data.count >= 8 else {
            return Verdict(ok: false, reason: "无法读取", height: nil)
        }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x69, bytes[1] == 0x63, bytes[2] == 0x6E, bytes[3] == 0x73 else {
            return Verdict(ok: false, reason: "不是有效的 ICNS 图标", height: nil)
        }
        let declared = Int(readUInt32BE(data, 4))
        guard declared == data.count else {
            return Verdict(ok: false, reason: "ICNS 声明大小与实际不符", height: nil)
        }
        var offset = 8
        var found: [String: (Int, Int)] = [:]
        while offset < data.count - 8 {
            let type = String(bytes: bytes[offset..<(offset + 4)], encoding: .isoLatin1) ?? ""
            let length = Int(readUInt32BE(data, offset + 4))
            guard length >= 12, offset + length <= data.count else {
                return Verdict(ok: false, reason: "ICNS 数据块越界", height: nil)
            }
            if type == "ic07" || type == "ic13" {
                guard let dims = pngDimensions(data, from: offset + 8, to: offset + length) else {
                    return Verdict(ok: false, reason: "ICNS 内嵌图片不是有效 PNG", height: nil)
                }
                found[type] = dims
            }
            offset += length
        }
        let key = scale == 1 ? "ic07" : "ic13"
        guard let dims = found[key] else {
            return Verdict(ok: false, reason: "ICNS 缺少 \(key) 缩放图层", height: nil)
        }
        let stem = url.deletingPathExtension().lastPathComponent
        if let spec = iconSpecs[stem] {
            let wantW = spec.width * scale
            let wantH = spec.height * scale
            if spec.allowLess {
                // OpenCanopy compares both axes against MatchWidth when
                // AllowLessSize is set, and additionally requires non-zero.
                if dims.0 > wantW || dims.1 > wantW || dims.0 == 0 || dims.1 == 0 {
                    return Verdict(ok: false,
                                  reason: "图标尺寸 \(dims.0)x\(dims.1) 超出允许范围",
                                  height: nil)
                }
            } else if dims.0 != wantW || dims.1 != wantH {
                return Verdict(ok: false,
                              reason: "图标尺寸 \(dims.0)x\(dims.1) 与要求的 \(wantW)x\(wantH) 不符",
                              height: nil)
            }
        }
        return good
    }

    // MARK: - Labels

    /// Validate an OpenCore label image (`.lbl` / `.l2x`): a 4-byte header
    /// holding width and height (little endian) followed by BGRA pixels.
    static func validateLabel(_ url: URL) -> Verdict {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return Verdict(ok: false, reason: "无法读取", height: nil)
        }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8), head.count == 8 else {
            return Verdict(ok: false, reason: "无法读取", height: nil)
        }
        let bytes = [UInt8](head)
        let width = Int(bytes[0]) | (Int(bytes[1]) << 8)
        let height = Int(bytes[2]) | (Int(bytes[3]) << 8)
        guard width > 0, height > 0, width <= 4096, height <= 4096 else {
            return Verdict(ok: false, reason: "标签尺寸异常", height: nil)
        }
        let expected = 8 + width * height * 4
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard Int(size) >= expected else {
            return Verdict(ok: false, reason: "标签数据不完整", height: nil)
        }
        return good
    }

    // MARK: - Byte helpers

    private static func readUInt16(_ data: Data, _ offset: Int) -> Int {
        let b = [UInt8](data)
        guard offset + 1 < b.count else { return 0 }
        return Int(b[offset]) | (Int(b[offset + 1]) << 8)
    }

    private static func readInt16(_ data: Data, _ offset: Int) -> Int {
        let raw = readUInt16(data, offset)
        return raw >= 0x8000 ? raw - 0x10000 : raw
    }

    /// BMF font structures are little-endian.
    private static func readUInt32LE(_ data: Data, _ offset: Int) -> UInt32 {
        let b = [UInt8](data)
        guard offset + 3 < b.count else { return 0 }
        return UInt32(b[offset]) | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16) | (UInt32(b[offset + 3]) << 24)
    }

    /// ICNS container fields and PNG IHDR dimensions are big-endian. Reading
    /// them as little-endian made every valid icon look like a size mismatch
    /// (and every PNG dimension look absurd), so the validator rejected all
    /// resources and OpenCanopy fell back to the text picker — the very bug
    /// this validator was supposed to prevent.
    private static func readUInt32BE(_ data: Data, _ offset: Int) -> UInt32 {
        let b = [UInt8](data)
        guard offset + 3 < b.count else { return 0 }
        return (UInt32(b[offset]) << 24) | (UInt32(b[offset + 1]) << 16)
            | (UInt32(b[offset + 2]) << 8) | UInt32(b[offset + 3])
    }

    /// Read the IHDR dimensions of a PNG slice.
    private static func pngDimensions(_ data: Data, from: Int, to: Int) -> (Int, Int)? {
        let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard to - from >= 24 else { return nil }
        let b = [UInt8](data)
        guard Array(b[from..<(from + 8)]) == magic else { return nil }
        guard b[from + 12] == 0x49, b[from + 13] == 0x48, b[from + 14] == 0x44, b[from + 15] == 0x52 else {
            return nil
        }
        let width = Int(readUInt32BE(data, from + 16))
        let height = Int(readUInt32BE(data, from + 20))
        guard width > 0, height > 0 else { return nil }
        return (width, height)
    }
}
