import Foundation

/// OpenCanopy 取图标有两层规则，主题包通常只满足其中一半：
///
/// 1. **按条目类型**取专用名：工具条目要 `ExtTool`、重置 NVRAM 要 `ExtResetNVRAM`、
///    切换 SIP 要 `ExtToggleSip`、固件设置要 `ExtFirmwareSettings`。
/// 2. **EFI 启动项统一加 `Ext` 前缀**：磁盘上的 `\EFI\BOOT\BOOTX64.EFI` 这类条目
///    （日志里 `T:1` / EFIBoot）会去找 `ExtHardDrive`、`ExtOpticalDrive`、`ExtOther`…
///    而不是通用的 `HardDrive` / `OpticalDrive` / `Other`。
///
/// 这些文件缺失不会让引导失败，但 OpenCanopy 只会在日志里写
/// `OCUI: Failed to load image ... - Not Found`，然后那条启动项**只剩文字、没有图标**
/// （实测：QEMU 里「Remove NVIDIA driver」这类工具条目和 VVFAT 磁盘条目就是这样丢的图）。
///
/// 主题包很少为每个变体单独出图，所以安装/引导前在这里按映射补一份同图不同名的副本。
enum CanopyIconFallback {

    /// 缺失名 → 可接受的替代来源（按顺序取第一个存在的）。
    /// 顺序有意义：通用名（OpticalDrive / Other）先补出来，后面的 Ext 变体才能引用它们。
    static let aliases: [(missing: String, sources: [String])] = [
        // 通用名：主题常常整组缺失，用同族的磁盘/工具图兜底。
        ("OpticalDrive", ["HardDrive", "Tool"]),
        ("Other", ["HardDrive", "Tool"]),
        // 按条目类型的专用名。
        ("ExtTool", ["Tool", "HardDrive"]),
        ("ExtResetNVRAM", ["ResetNVRAM", "Tool"]),
        ("ExtToggleSip", ["ToggleSIP", "ToggleSip", "Tool"]),
        ("ExtFirmwareSettings", ["Tool", "ResetNVRAM"]),
        // EFI 启动项的 Ext 变体。
        ("ExtOpticalDrive", ["OpticalDrive", "HardDrive"]),
        ("ExtOther", ["Other", "HardDrive"]),
        ("ExtHardDrive", ["HardDrive"]),
        ("ExtApple", ["Apple"]),
        ("ExtAppleRecv", ["AppleRecv", "Apple"]),
        ("ExtAppleTM", ["AppleTM", "Apple"]),
        ("ExtWindows", ["Windows"]),
        ("ExtLinux", ["Linux", "Other"]),
        ("ExtShell", ["Shell", "Tool"]),
    ]

    /// 在已经写好图标的目标目录里补齐缺失项，返回补出来的文件名。
    /// 幂等：已有同名文件（不区分大小写）时不动它。
    @discardableResult
    static func fill(in dir: URL) -> [String] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir,
                                                      includingPropertiesForKeys: nil)
        else { return [] }

        // stem（小写）→ 文件，用于大小写无关的查找。
        var byStem: [String: URL] = [:]
        for it in items where it.pathExtension.lowercased() == "icns" {
            byStem[(it.lastPathComponent as NSString).deletingPathExtension.lowercased()] = it
        }

        var added: [String] = []
        for alias in aliases {
            let key = alias.missing.lowercased()
            if byStem[key] != nil { continue }
            guard let src = alias.sources.lazy
                .compactMap({ byStem[$0.lowercased()] })
                .first else { continue }
            let dst = dir.appendingPathComponent(alias.missing + ".icns")
            guard (try? fm.copyItem(at: src, to: dst)) != nil else { continue }
            byStem[key] = dst
            added.append(dst.lastPathComponent)
        }
        return added
    }
}
