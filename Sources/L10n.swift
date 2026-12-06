import Foundation
import AppKit

// MARK: - App language
//
// The whole UI is authored in Simplified Chinese. Instead of extracting a
// .strings catalogue (which would mean touching 1500 call sites), every UI
// string is passed through L() at the point it reaches a control. Chinese
// source text doubles as the lookup key, so:
//
//   * missing translations degrade to Chinese instead of showing raw keys;
//   * new UI text needs no registration to keep working;
//   * translating a string is a one-line addition to a table.
//
// Two lookup passes are performed: an exact match first, then a "digit-masked"
// match so interpolated counters still translate. e.g. "已加入 3 个启动项"
// masks to "已加入 {n} 个启动项", hits the template, and the number is put
// back in the position the target language wants.

enum AppLanguage: String, CaseIterable {
    case system = "system"
    case zh = "zh"
    case ja = "ja"
    case ko = "ko"
    case en = "en"

    /// Name shown in the picker, always in that language's own script so a
    /// user who cannot read the current UI language can still find their own.
    var nativeLabel: String {
        switch self {
        case .system: return "跟随系统 · Follow System"
        case .zh: return "简体中文"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .en: return "English"
        }
    }

    /// Short badge for the sidebar / status bar ("中" / "日" / "한" / "EN").
    var shortLabel: String {
        switch self {
        case .system: return "A"
        case .zh: return "中"
        case .ja: return "日"
        case .ko: return "한"
        case .en: return "EN"
        }
    }

    /// Language tag for <html lang> / Foundation formatters.
    var code: String {
        switch self {
        case .system, .zh: return "zh-Hans"
        case .ja: return "ja"
        case .ko: return "ko"
        case .en: return "en"
        }
    }
}

final class L10n {
    static let shared = L10n()
    static let changedNotification = Notification.Name("OCAppLanguageChanged")

    /// What the user picked, including `.system`.
    private(set) var setting: AppLanguage
    /// What is actually rendered. Never `.system`.
    private(set) var resolved: AppLanguage

    private init() {
        // OCTHEME_LANG lets the build snapshot every language without driving
        // the picker; normal launches read state.json.
        let env = ProcessInfo.processInfo.environment["OCTHEME_LANG"] ?? ""
        let raw = env.isEmpty
            ? ((jsonRead(Paths.state)?["appLanguage"] as? String) ?? AppLanguage.system.rawValue)
            : env
        setting = AppLanguage(rawValue: raw) ?? .system
        resolved = L10n.resolve(setting)
    }

    /// Map `.system` onto one of the four supported languages. Anything we do
    /// not ship falls back to English, which is the least surprising default
    /// for a non-Chinese system.
    static func resolve(_ s: AppLanguage) -> AppLanguage {
        guard s == .system else { return s }
        for id in Locale.preferredLanguages {
            let low = id.lowercased()
            if low.hasPrefix("zh") { return .zh }
            if low.hasPrefix("ja") { return .ja }
            if low.hasPrefix("ko") { return .ko }
            if low.hasPrefix("en") { return .en }
        }
        return .en
    }

    func set(_ lang: AppLanguage, notify: Bool = true) {
        let changed = lang != setting
        setting = lang
        resolved = L10n.resolve(lang)
        var s = jsonRead(Paths.state) ?? [:]
        s["appLanguage"] = lang.rawValue
        try? jsonWrite(s, to: Paths.state)
        if notify && changed {
            NotificationCenter.default.post(name: L10n.changedNotification,
                                            object: resolved)
        }
    }

    // MARK: Translation

    func translate(_ source: String) -> String {
        if source.isEmpty { return source }
        if resolved == .zh { return source }
        let table = L10n.table(for: resolved)
        if let hit = table[source] { return hit }
        // Interpolated counters: mask digit runs, look the shape up, then put
        // the numbers back where the translation wants them.
        let masked = L10n.maskNumbers(source)
        if masked.text != source, let tpl = table[masked.text] {
            return L10n.fill(tpl, masked.numbers)
        }
        return source
    }

    /// "共 12 个" -> ("共 {n} 个", ["12"])
    static func maskNumbers(_ s: String) -> (text: String, numbers: [String]) {
        var out = ""
        var nums: [String] = []
        var run = ""
        for ch in s {
            if ch.isASCII, ch.isNumber {
                run.append(ch)
            } else {
                if !run.isEmpty { nums.append(run); out += "{n}"; run = "" }
                out.append(ch)
            }
        }
        if !run.isEmpty { nums.append(run); out += "{n}" }
        return (out, nums)
    }

    /// Substitute {n} placeholders left-to-right. Extra numbers are appended so
    /// no data is silently dropped if a translation uses fewer slots.
    static func fill(_ tpl: String, _ nums: [String]) -> String {
        guard !nums.isEmpty else { return tpl }
        var result = tpl
        var used = 0
        while used < nums.count, let r = result.range(of: "{n}") {
            result.replaceSubrange(r, with: nums[used])
            used += 1
        }
        if used < nums.count { result += " " + nums[used...].joined(separator: " ") }
        return result
    }

    static func table(for lang: AppLanguage) -> [String: String] {
        switch lang {
        case .ja: return L10nJapanese.table
        case .ko: return L10nKorean.table
        case .en: return L10nEnglish.table
        case .zh, .system: return [:]
        }
    }
}

// MARK: - Global shorthands

/// Translate a UI string. Safe to call twice: an already-translated string has
/// no entry in the table and passes through unchanged.
func L(_ source: String) -> String {
    L10n.shared.translate(source)
}

/// Translate then format. Use for strings that carry arguments, so word order
/// can differ per language: `LF("已加入 %d 个启动项", n)`.
func LF(_ source: String, _ args: CVarArg...) -> String {
    let fmt = L10n.shared.translate(source)
    return args.isEmpty ? fmt : String(format: fmt, arguments: args)
}

/// Translate a `{0}` / `{1}` template and substitute the arguments in order.
/// Arguments are passed as strings, so an `Int` never trips a `%@` vs `%d`
/// mismatch: `LT("已加入 {0} 个启动项", "\(n)")`.
func LT(_ source: String, _ args: String...) -> String {
    var out = L10n.shared.translate(source)
    guard !args.isEmpty else { return out }
    for (i, a) in args.enumerated() {
        out = out.replacingOccurrences(of: "{\(i)}", with: a)
    }
    return out
}

/// Language name for the picker, localised when the label is a plain word.
func LName(_ lang: AppLanguage) -> String {
    if lang == .system {
        switch L10n.shared.resolved {
        case .zh: return "跟随系统"
        case .ja: return "システムに従う"
        case .ko: return "시스템 설정"
        case .en: return "Follow System"
        case .system: return "跟随系统"
        }
    }
    return lang.nativeLabel
}

/// Compact label for the left rail. The rail is only ~76pt wide, so long
/// English / Japanese / Korean words would be truncated to "Workspa…".
/// These are deliberately short and only used by the sidebar.
func LS(_ source: String) -> String {
    let lang = L10n.shared.resolved
    guard lang != .zh else { return source }
    let table: [String: (en: String, ja: String, ko: String)] = [
        "工作台":   ("Studio", "ホーム", "홈"),
        "素材库":   ("Assets", "素材", "소재"),
        "主题商店": ("Store",  "ストア", "스토어"),
        "AI 生成":  ("AI",     "AI", "AI"),
        "主题轮放": ("Rotate", "ローテ", "순환"),
        "外观主题": ("Skin",   "外観", "모양"),
        "配置":     ("Cfg",    "設定", "설정"),
        "语言":     ("Lang",   "言語", "언어"),
        "批量删除": ("Bulk",   "一括", "일괄"),
        "使用说明": ("Help",   "ヘルプ", "도움말"),
        "真实 QEMU 引导": ("QEMU", "QEMU", "QEMU"),
        "开机主题轮放（可选）": ("Boot theme rotation (optional)",
                              "起動時テーマローテーション（任意）",
                              "부팅 테마 순환(선택)"),
        "切换界面语言": ("Switch interface language", "表示言語を切り替え", "인터페이스 언어 전환"),
        "切换软件外观：Frutiger Aero / macOS 26": ("Switch app appearance: Frutiger Aero / macOS 26",
                              "アプリの外観を切り替え：Frutiger Aero / macOS 26",
                              "앱 모양 전환: Frutiger Aero / macOS 26"),
        "勾选后一次移除多套主题": ("Select several themes to remove them at once",
                              "複数選択してまとめて削除", "여러 테마를 한 번에 제거"),
    ]
    guard let t = table[source] else { return L(source) }
    switch lang {
    case .en: return t.en
    case .ja: return t.ja
    case .ko: return t.ko
    default: return source
    }
}

// MARK: - Long-form help text
//
// The help sheet is one paragraph per numbered step, so it lives here as
// structured data instead of a single dictionary key. Keeping it out of the
// generated table leaves the generator holding short UI labels only.

extension L10n {
    private static let helpSections: [AppLanguage: [(String, String)]] = [
        .zh: [
            ("1. 导入主题", "左侧「＋ 导入主题包」选择 ZIP 或文件夹；也可以直接把 ZIP / 文件夹拖进窗口（或拖到 Dock 的应用图标上）安装。支持 EFI/OC/Resources、多变体 PickerVariant、Windows 反斜杠打包的 ZIP，一次可拖多个。"),
            ("2. 主题管理", "左栏第二行是「重命名 / 修复目录 / 识别启动项」，第三行是「转 ICNS / 更多」；右键任意主题也会弹出同样的菜单。「－ 删除」只删本机副本。批量删除：在主题列表里按 ⇧ 连选或 ⌘ 点选（⌘A 全选），第一行按钮会变成「－ 删除 N」，点一下按选区批量移除，主题会移到废纸篓可恢复。"),
            ("3. 新建主题", "点「＋ 新建」，输入名称后可选「标准启动项 / 极简四图标 / 多发行版」等预设，直接生成真实图标与背景，无需再手动拖图标；选「空白主题」则从零开始。"),
            ("4. 修复主题目录", "把误拖进来的嵌套 Resources 目录摊平到主题根目录，重建 manifest 索引，移除指向缺失文件的元素，并修正被压扁 / 越界的旧默认排版。"),
            ("5. 识别系统启动项", "扫描当前系统卷、已挂载分区和 EFI 分区里已有的启动加载器（macOS / Windows / 各 Linux 发行版），勾选后一键加入当前主题，自动补齐图标与标签。"),
            ("6. 主题编辑器", "可改名、设置 PickerVariant、添加 / 替换 / 删除资源、查看图片尺寸、改启动项预览名、导出 ZIP、另存副本。所有改动会重建安装清单，应用主题时真实写入 EFI。"),
            ("7. 图片转 ICNS", "左栏「⇄ 转 ICNS」或文件菜单打开；把 JPG / PNG 拖进去（也可直接拖到 Dock 图标），选图标 / 背景 / 原尺寸规格，实时预览后可保存 .icns，或在编辑器里直接加入主题 / 替换选中资源。生成的是 ic07(1x)+ic13(2x) 的真实 OpenCore 格式，不是 macOS 应用图标。"),
            ("8. 可视化设计", "选中主题后点预览区右上「✎ 可视化设计」（或文件菜单 ⌘D）。画布上可随意拖动元素并自动吸附网格 / 居中 / 相邻元素；拖八个白点缩放；双击文字就地编辑、双击图标换图；右键可替换资源、改字体与颜色、加粗、对齐、层级、隐藏、删除；右侧检查器可改字号 / 字体 / 颜色 / 对齐 / 不透明度，并可「替换主题字体文件」（.ttf / .otf / .ttc 直接嵌入主题）。设计坐标保存在 manifest 的 layout 字段，主窗口预览实时同步。"),
            ("9. 预览", "中间是 OpenCanopy Boot Picker 渲染，点击图标可切换选中项。底部「▶ 真实 QEMU 引导」会把当前主题叠加到临时 EFI 副本，用内置 QEMU + OVMF 真实启动 OpenCore；不会写入真机 EFI。QEMU 窗口用方向键选择、Enter 启动、Esc 返回，状态窗可打开日志与临时 EFI 目录。"),
            ("10. 挂载与应用", "右侧选分区 →「挂载」→「应用主题到 EFI」。自动备份 Resources 与 config.plist；「恢复选中备份」先清空再整体还原。"),
            ("注意", "OpenCanopy 菜单上的真实文字来自 Label 目录的 .lbl / .l2x 位图，编辑器里的显示名用于本软件预览。EFI 写入采用独立状态机：按卷锁定、记录阶段、写后读回验证；异常中断后下次启动会提示检查。"),
            ("数据位置", "~/Library/Application Support/OCThemeStudio\n本应用不依赖 Python、浏览器或本地 HTTP 服务。"),
        ],
        .en: [
            ("1. Import a theme", "Use “＋ Import Theme” on the left to pick a ZIP or folder, or drag a ZIP / folder straight into the window (or onto the Dock icon). EFI/OC/Resources layouts, multi-variant PickerVariant packages and ZIPs packed with Windows backslashes are all supported, and you can drop several at once."),
            ("2. Managing themes", "The second row in the left column is “Rename / Repair / Detect boot entries”, the third is “To ICNS / More”; right-clicking a theme shows the same menu. “－ Delete” only removes the local copy. Bulk delete: ⇧-click or ⌘-click themes (⌘A selects all), the first-row button turns into “－ Delete N”, and one click moves them to the Trash where they can be recovered."),
            ("3. New theme", "Click “＋ New”, enter a name and pick a preset such as “Standard / Minimal four icons / Multi-distro”. Presets generate real icons and a background, so nothing has to be dragged in by hand; “Blank theme” starts from nothing."),
            ("4. Repair theme folder", "Flattens a nested Resources folder that was dragged in by mistake, rebuilds the manifest index, drops elements pointing at missing files, and fixes old default layouts that were squashed or out of bounds."),
            ("5. Detect system boot entries", "Scans the current system volume, mounted partitions and EFI partitions for existing boot loaders (macOS / Windows / Linux distributions), then adds the ticked ones to the current theme with icons and labels filled in."),
            ("6. Theme editor", "Rename, set PickerVariant, add / replace / delete resources, inspect image sizes, edit boot entry preview names, export a ZIP and save a copy. Every change rebuilds the install manifest, so applying the theme writes the real files to EFI."),
            ("7. Image to ICNS", "Open from “⇄ To ICNS” in the left column or the File menu; drop a JPG / PNG in (or onto the Dock icon), pick the icon / background / original-size spec, preview live, then save the .icns or add it straight to a theme / replace the selected asset. The output is a real OpenCore ic07(1x)+ic13(2x) pair, not a macOS app icon."),
            ("8. Visual design", "Select a theme, then click “✎ Visual Design” at the top right of the preview (or ⌘D). Drag elements freely with snapping to grid / centre / neighbours; drag the eight handles to scale; double-click text to edit in place, double-click an icon to swap the image; right-click to replace assets, change font and colour, bold, align, reorder, hide or delete. The inspector on the right handles size, font, colour, alignment, opacity and “Replace theme font file” (.ttf / .otf / .ttc embedded directly). Coordinates are stored in the manifest's layout field and the main preview follows live."),
            ("9. Preview", "The middle column renders the OpenCanopy boot picker; click an icon to change the selection. “▶ Live QEMU Boot” overlays the current theme onto a temporary EFI copy and boots OpenCore for real with the bundled QEMU + OVMF; your machine's EFI is never touched. Use the arrow keys to select, Enter to boot and Esc to return; the status window opens the log and the temporary EFI folder."),
            ("10. Mount and apply", "Pick a partition on the right → “Mount” → “Apply Theme to EFI”. Resources and config.plist are backed up automatically; “Restore Selected Backup” clears the folder first and then restores everything."),
            ("Note", "The real text on the OpenCanopy menu comes from .lbl / .l2x bitmaps in the Label folder; the display names in the editor are only for this app's preview. EFI writes go through a dedicated state machine: per-volume locking, phase tracking and read-back verification, and the next launch warns you if a write was interrupted."),
            ("Data location", "~/Library/Application Support/OCThemeStudio\nThe app does not need Python, a browser or a local HTTP service."),
        ],
        .ja: [
            ("1. テーマの読み込み", "左側の「＋ テーマを読み込む」で ZIP またはフォルダを選択します。ZIP / フォルダをウインドウ（または Dock のアイコン）へ直接ドラッグしてもインストールできます。EFI/OC/Resources、複数バリアントの PickerVariant、Windows のバックスラッシュで圧縮された ZIP に対応し、複数まとめてドロップできます。"),
            ("2. テーマの管理", "左列の 2 行目が「名前変更 / フォルダ修復 / 起動項目の検出」、3 行目が「ICNS に変換 / その他」です。テーマを右クリックしても同じメニューが出ます。「－ 削除」はローカルのコピーのみ削除します。一括削除：⇧ クリックまたは ⌘ クリックで複数選択（⌘A で全選択）すると 1 行目のボタンが「－ N 件削除」に変わり、1 回のクリックでゴミ箱へ移動します（復元可能）。"),
            ("3. 新規テーマ", "「＋ 新規」を押し、名前を入力して「標準 / ミニマル 4 アイコン / 複数ディストリビューション」などのプリセットを選びます。プリセットは実際のアイコンと背景を生成するので、手動でドラッグする必要はありません。「空白テーマ」はゼロから作成します。"),
            ("4. テーマフォルダの修復", "誤ってドラッグした入れ子の Resources フォルダをテーマ直下に展開し、manifest の索引を再構築し、存在しないファイルを指す要素を削除し、潰れた / 範囲外の古い既定レイアウトを修正します。"),
            ("5. システム起動項目の検出", "現在のシステムボリューム、マウント済みパーティション、EFI パーティションにあるブートローダー（macOS / Windows / 各 Linux）をスキャンし、チェックしたものを現在のテーマに追加してアイコンとラベルを補完します。"),
            ("6. テーマエディタ", "名前の変更、PickerVariant の設定、リソースの追加 / 置換 / 削除、画像サイズの確認、起動項目のプレビュー名の変更、ZIP の書き出し、コピーの保存ができます。変更はインストール用マニフェストに反映され、テーマ適用時に実際の EFI へ書き込まれます。"),
            ("7. 画像を ICNS に変換", "左列の「⇄ ICNS に変換」またはファイルメニューから開きます。JPG / PNG をドロップし（Dock のアイコンへも可）、アイコン / 背景 / 元サイズの仕様を選んでプレビュー後に .icns を保存するか、テーマへ直接追加 / 選択中のリソースを置換します。出力は OpenCore 用の ic07(1x)+ic13(2x) で、macOS アプリのアイコンではありません。"),
            ("8. ビジュアルデザイン", "テーマを選択し、プレビュー右上の「✎ ビジュアルデザイン」（または ⌘D）を押します。要素は自由にドラッグでき、グリッド / 中央 / 隣接要素へスナップします。8 つのハンドルで拡大縮小、テキストはダブルクリックでその場編集、アイコンはダブルクリックで画像差し替え。右クリックでリソース置換、フォントと色、太字、整列、前後関係、非表示、削除ができます。右側のインスペクタではサイズ / フォント / 色 / 整列 / 不透明度を変更でき、「テーマのフォントファイルを置換」（.ttf / .otf / .ttc をテーマに直接埋め込み）も可能です。座標は manifest の layout に保存され、メイン画面のプレビューへ即時反映されます。"),
            ("9. プレビュー", "中央は OpenCanopy ブートピッカーの描画です。アイコンをクリックすると選択を切り替えられます。下部の「▶ 実 QEMU ブート」は現在のテーマを一時 EFI に重ね、内蔵 QEMU + OVMF で OpenCore を実際に起動します（実機の EFI には書き込みません）。矢印キーで選択、Enter で起動、Esc で戻ります。ステータスウインドウからログと一時 EFI フォルダを開けます。"),
            ("10. マウントと適用", "右側でパーティションを選択 →「マウント」→「EFI にテーマを適用」。Resources と config.plist は自動でバックアップされます。「選択したバックアップを復元」はまず空にしてから全体を復元します。"),
            ("注意", "OpenCanopy メニューに表示される実際の文字は Label フォルダの .lbl / .l2x ビットマップ由来です。エディタ上の表示名は本アプリのプレビュー用です。EFI への書き込みは専用のステートマシンで、ボリューム単位のロック、フェーズ記録、書き込み後の読み戻し検証を行い、中断された場合は次回起動時に確認を促します。"),
            ("データの場所", "~/Library/Application Support/OCThemeStudio\n本アプリは Python、ブラウザ、ローカル HTTP サービスを必要としません。"),
        ],
        .ko: [
            ("1. 테마 가져오기", "왼쪽의 '＋ 테마 가져오기'에서 ZIP 또는 폴더를 선택합니다. ZIP / 폴더를 창(또는 Dock 아이콘)으로 바로 끌어다 놓아도 설치됩니다. EFI/OC/Resources 구조, 여러 변형의 PickerVariant, Windows 역슬래시로 압축된 ZIP을 지원하며 한 번에 여러 개를 놓을 수 있습니다."),
            ("2. 테마 관리", "왼쪽 두 번째 줄은 '이름 변경 / 폴더 복구 / 부팅 항목 감지', 세 번째 줄은 'ICNS로 변환 / 더 보기'입니다. 테마를 우클릭해도 같은 메뉴가 나옵니다. '－ 삭제'는 로컬 복사본만 삭제합니다. 일괄 삭제: ⇧ 클릭 또는 ⌘ 클릭으로 여러 개를 선택하면(⌘A 전체 선택) 첫 줄 버튼이 '－ N개 삭제'로 바뀌고, 한 번에 휴지통으로 이동합니다(복구 가능)."),
            ("3. 새 테마", "'＋ 새로 만들기'를 누르고 이름을 입력한 뒤 '표준 / 미니멀 4 아이콘 / 다중 배포판' 같은 프리셋을 고릅니다. 프리셋은 실제 아이콘과 배경을 생성하므로 직접 끌어다 놓을 필요가 없습니다. '빈 테마'는 처음부터 만듭니다."),
            ("4. 테마 폴더 복구", "실수로 끌어온 중첩된 Resources 폴더를 테마 루트로 펼치고, manifest 색인을 다시 만들고, 없는 파일을 가리키는 요소를 제거하며, 찌그러지거나 범위를 벗어난 예전 기본 레이아웃을 수정합니다."),
            ("5. 시스템 부팅 항목 감지", "현재 시스템 볼륨, 마운트된 파티션, EFI 파티션의 부트 로더(macOS / Windows / 각 Linux 배포판)를 검사하고, 선택한 항목을 현재 테마에 추가하면서 아이콘과 라벨을 채웁니다."),
            ("6. 테마 편집기", "이름 변경, PickerVariant 설정, 리소스 추가 / 교체 / 삭제, 이미지 크기 확인, 부팅 항목 미리보기 이름 변경, ZIP 내보내기, 복사본 저장이 가능합니다. 모든 변경은 설치 manifest를 다시 만들며, 테마를 적용하면 실제 EFI에 기록됩니다."),
            ("7. 이미지를 ICNS로 변환", "왼쪽의 '⇄ ICNS로 변환' 또는 파일 메뉴에서 엽니다. JPG / PNG를 끌어다 놓고(Dock 아이콘도 가능) 아이콘 / 배경 / 원본 크기 사양을 고른 뒤 실시간으로 미리 보고 .icns로 저장하거나 테마에 바로 추가 / 선택한 리소스를 교체합니다. 결과물은 OpenCore용 ic07(1x)+ic13(2x)이며 macOS 앱 아이콘이 아닙니다."),
            ("8. 비주얼 디자인", "테마를 선택한 뒤 미리보기 오른쪽 위의 '✎ 비주얼 디자인'(또는 ⌘D)을 누릅니다. 요소를 자유롭게 끌 수 있고 격자 / 가운데 / 인접 요소에 스냅됩니다. 흰 핸들 8개로 크기를 조절하고, 텍스트는 더블클릭으로 바로 편집하며, 아이콘은 더블클릭으로 이미지를 교체합니다. 우클릭으로 리소스 교체, 글꼴과 색상, 굵게, 정렬, 순서, 숨기기, 삭제가 가능합니다. 오른쪽 검사기에서 크기 / 글꼴 / 색상 / 정렬 / 불투명도를 바꾸고 '테마 글꼴 파일 교체'(.ttf / .otf / .ttc를 테마에 직접 포함)도 할 수 있습니다. 좌표는 manifest의 layout에 저장되어 메인 창 미리보기에 즉시 반영됩니다."),
            ("9. 미리보기", "가운데는 OpenCanopy 부팅 선택 화면 렌더링이며, 아이콘을 클릭해 선택을 바꿀 수 있습니다. 아래의 '▶ 실제 QEMU 부팅'은 현재 테마를 임시 EFI 사본에 겹쳐 내장 QEMU + OVMF로 OpenCore를 실제 부팅합니다. 실기 EFI에는 쓰지 않습니다. 방향키로 선택, Enter로 부팅, Esc로 돌아갑니다. 상태 창에서 로그와 임시 EFI 폴더를 열 수 있습니다."),
            ("10. 마운트 및 적용", "오른쪽에서 파티션 선택 → '마운트' → 'EFI에 테마 적용'. Resources와 config.plist는 자동으로 백업됩니다. '선택한 백업 복원'은 먼저 비운 뒤 전체를 복원합니다."),
            ("참고", "OpenCanopy 메뉴의 실제 글자는 Label 폴더의 .lbl / .l2x 비트맵에서 옵니다. 편집기의 표시 이름은 이 앱의 미리보기용입니다. EFI 쓰기는 전용 상태 머신을 사용해 볼륨별 잠금, 단계 기록, 쓰기 후 다시 읽기 검증을 수행하며, 중단되면 다음 실행 시 확인을 안내합니다."),
            ("데이터 위치", "~/Library/Application Support/OCThemeStudio\n이 앱은 Python, 브라우저, 로컬 HTTP 서비스를 필요로 하지 않습니다."),
        ],
    ]

    /// Full body text for the help sheet in the active language.
    static func helpBody() -> String {
        let lang = shared.resolved
        guard let sections = helpSections[lang] ?? helpSections[.zh] else { return "" }
        return sections.map { "\($0.0)\n\($0.1)" }.joined(separator: "\n\n")
    }

    /// Section pairs, used by the scrollable help window to style headings.
    static func helpPairs() -> [(String, String)] {
        let lang = shared.resolved
        return helpSections[lang] ?? helpSections[.zh] ?? []
    }
}
