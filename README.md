# OC Theme Studio

**简体中文** · [English](README.en.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

原生 macOS 的 OpenCore 主题编辑器，使用 Swift / AppKit 编写，无第三方依赖、无 Xcode 工程文件，直接用 `swiftc` 编译。

## 功能

- **主题编辑**：可视化编辑 OpenCore 启动主题的图标、布局、背景与配色
- **EFI 识别**：读取本机或已挂载分区的 EFI，识别现有引导项与主题
- **图标工具**：ICNS ↔ PNG 转换与批量生成启动图标
- **素材库**：内置壁纸 / 界面元素 / 启动项图标可浏览预览，也能导入自己的图片；编辑主题时直接从中挑选背景和图标
- **AI 一键生成主题**：点一下或写一句提示词，自动设计配色与构图，本地渲染出整套可直接写入 EFI 的主题（壁纸、选中框、光标、图标、字体、安装清单齐全）
- **启动模拟**：主板/固件 Logo → OpenCore Picker（显示当前所选主题）→ 选择 macOS 回车后模拟 `-v` 跑码
- **真实 QEMU 引导**：把当前主题叠加到临时 EFI 副本，用内置 QEMU + OVMF 真实启动 OpenCore，不写入真机 EFI
- **主题商店**：按「完整主题 / 图标区 / 背景区 / 字体区 / EFI 配置包」分类浏览、筛选、下载与上传；服务器不可达时自动回退到内置离线示例
- **多语言界面**：简体中文 / English / 日本語 / 한국어，可跟随系统语言或手动切换（侧边栏「语言」或菜单「工具 → 语言」）
- **内置 OCAT**：随 App 附带 OCAuxiliaryTools（MIT），侧边栏「OCAT」按钮一键打开，用于编辑 config.plist 与更新 OpenCore
- **OCAT 工具集**：编辑器内可直接跑 ocvalidate 校验、从 config 一键生成 EFI 文件夹、套用 Intel/AMD Quirks 预设与基础配置，并有 ASCII ↔ HEX 和 Vault 密码 hash/salt 工具
- **Sync 与引导参数**：编辑器内可同步 OpenCore / Resources / Kext，编辑内核补丁、补齐缺失键；主界面 EFI 栏直接切换啰嗦模式 (-v)
- **config.plist 编辑器**：侧边栏「配置」直接在主窗口内打开，树形浏览所有设置项、搜索、编辑值，写回 EFI 时自动备份并可通过「备份 / 恢复」还原

## 多语言

界面文案以简体中文为源文，运行时按当前语言查表替换；缺失条目回落中文，因此新增文案不会显示成占位符。

- **跟随系统**：读取 `Locale.preferredLanguages`，中文 → 简中、`ja` → 日本語、`ko` → 한국어、其余 → English
- **手动切换**：侧边栏「语言」按钮，或菜单「工具 → 语言」，选择后立即重建主窗口并写入 `state.json` 的 `appLanguage`
- **翻译表**：`Sources/L10nTables.swift` 由 `tools/gen_l10n.py` 生成（中文原文即键，一行三语），不要手改生成文件
- **三个入口**：`L("中文")` 普通串；`LT("已加入 {0} 个启动项", "\(n)")` 带参数的模板（参数一律转成字符串传入，避免 `%@` / `%d` 类型错配）；`LF("已加入 %d 个启动项", n)` 走 `String(format:)` 的旧式模板
- **调试**：`OCTHEME_LANG=en` 可临时覆盖语言，便于截图与回归

```bash
python3 tools/gen_l10n.py    # 改完 tools/gen_l10n.py 里的词条后重新生成
```

## 构建

需要 macOS 11.0+ 和 Xcode Command Line Tools（提供 `swiftc`、`codesign`、`hdiutil`）。

```bash
bash build.sh            # 生成 ../OC Theme Studio (Swift).app
bash dmg/make_dmg.sh     # 生成 ../OC Theme Studio.dmg
```

`make_dmg.sh` 会把 dmgbuild 等 Python 依赖装进 `.cache/dmg`（不污染系统），自动生成带箭头的安装背景和 Applications 快捷方式。应用以 ad-hoc 签名（`codesign --sign -`）打包。

## 安装

从 [Releases](https://github.com/huangjinkun2006/oc-theme-studio/releases) 下载 DMG，把 `OC Theme Studio.app` 拖进 Applications。若首次打开被 Gatekeeper 拦截，可右键 → 打开，或执行：

```bash
xattr -cr "/Applications/OC Theme Studio.app"
```

如需彻底免提示，需要 Apple Developer ID 签名并公证。

## 主题商店

默认服务器地址 `https://mctop.top`（见 `Sources/StoreClient.swift`）。可在商店窗口顶部的「服务器地址」栏覆盖，配置保存在 `~/Library/Application Support/OCThemeStudio/state.json`。

商店支持 5 个分类：**完整主题（默认）、图标区、背景区、字体区、EFI 配置包**。窗口顶部「分类」下拉会读取服务端 `/api/categories` 显示各分类数量，上传面板可选择资源类型；列表通过 `GET /api/themes?category=...` 过滤。分类只影响商店展示与筛选，不改变 `.zip` 校验规则，纯字体包等资源可下载后手动取用。

### EFI 配置包（按分区上传 / 安装）

上传什么文件由**主窗口当前所选的 EFI 分区**决定：在商店上传面板把类型选为「EFI 配置包」后，按钮变为「从当前 EFI 分区生成…」，不再弹出文件选择框。App 直接读取该分区 `EFI/OC/Resources` 与 `config.plist`，生成可公开分享的脱敏包：

- 包内含 `oc-efi-manifest.json`、`EFI/OC/Resources`、`EFI/OC/config.plist` 的**最小版本**（只保留 `Misc → Boot → PickerMode / PickerVariant`）。
- 明确排除 `PlatformInfo`（序列号 / MLB / ROM / UUID）、`NVRAM`、`ACPI`、`Kernel`/Kexts、`Drivers`、`Tools`、`UEFI`、`DeviceProperties`、`Booter`。
- 网页手动上传的 EFI 包也必须带 `oc-efi-manifest.json`，否则 App 会拒绝安装。

安装同样按**主窗口当前所选的 EFI 分区**：EFI 分类的详情按钮是「下载并安装…」，下载后不进主题库，而是弹出确认框写入所选分区。安装只覆盖 `Resources/Image/<PickerVariant>` 与 `Font / Label / Sound`，并把 `PickerMode / PickerVariant` 合并进目标机自己的 `config.plist`，**不会覆盖目标机器的序列号、NVRAM、Kexts、Drivers**。写入前自动备份 `Resources` 与 `config.plist`，可在「备份」中一键还原。

> 使用前请先在右侧「EFI 分区」列表选择并挂载目标分区；未挂载时 App 会提示先挂载。写入需要管理员授权。

`Info.plist` 中 ATS 只允许本地网络 HTTP，公网连接强制 HTTPS；旧版本存的明文 IP 会在启动时自动升级为 HTTPS 域名。

后端是独立仓库：[huangjinkun2006/oc-theme-store](https://github.com/huangjinkun2006/oc-theme-store)（FastAPI + 网页商店 + 一键部署脚本）。网页商店同样支持简体中文 / English / 日本語 / 한국어 切换。

## 素材库（图标 / 壁纸）

入口：状态栏「🎨 素材库」、菜单「工具 → 图标 / 壁纸素材库…」（⌘K）。主题编辑器左栏另有「🎨 从素材库添加…」和「🎨 从素材库替换…」，可视化设计器顶栏有「🎨 素材库选图」。

- **内置素材**：`Presets/wallpapers`（6 张 1600×900 深色渐变壁纸）、`Presets/icons`（3 张壁纸 + 启动项图标与界面元素）、`Presets/defaults`（默认 UI 图），共 57 项素材、其中 10 张壁纸。随 App 打包，只读。
- **自定义素材**：窗口里「＋ 导入素材…」可多选图片或整个文件夹，副本存到 `~/Library/Application Support/OCThemeStudio/Assets`。
- **分类与搜索**：全部 / 壁纸 / 界面元素 / 图标 / 开机音效 / 自定义，加名称搜索；网格缩略图、大图预览、尺寸与文件大小。
- **写入主题**：选好素材后按用途自动命名——背景写 `Background.png`、选中框写 `Selected.png`、光标写 `Cursor.png`，启动项图标保留原文件名。同用途或同名资源会直接替换，不会生成重复文件。

## AI 一键生成主题

入口：主题库左侧「✨ AI 一键生成主题」或菜单「工具 → AI 一键生成主题…」（⌘G）。

- **开箱即用**：打开窗口就自动出一套预览。「🎲 一键灵感」随机换提示词，「✨ 生成预览」按提示词生成，「🔄 换个感觉」保持提示词换配色与构图，「💾 保存到主题库」生成真实主题并自动选中。
- **两种引擎**：默认**本地智能引擎**（12 种风格模板 + 中英文关键词解析，完全离线）；可选**大模型增强**——在「设置…」里填任意 OpenAI 兼容接口（内置 DeepSeek / OpenAI / 通义千问 / Moonshot / 本地 Ollama 预设），由模型输出结构化设计方案。模型不可用、超时或没填 Key 时自动回退本地引擎。
- **图标风格**：自动 / 圆角徽章 / 玻璃拟态 / 霓虹发光 / 圆形光环 / 原图染色，共 6 档；对内置 OpenCore 图标池里的真实系统图标按亮度映射重着色，保留 logo 造型与 alpha。
- **背景画面**：自动 / 山峦剪影 / 极光光带 / 透视网格 / 柔光雾面 / 纯色渐变，共 6 档，默认自动按主题风格绘制程序化场景，纯色渐变作为可选档位保留。
- **生成的是真资源**：`Background.png`（1600×900）、`Selected.png`、`Cursor.png`、`Dot.png`、`BtnFocus.png`、一套 `.icns` 启动项图标、真实 `Font.ttf`，全部写入主题目录并重建安装清单。
- **隐私**：API Key 只存在本机 `~/Library/Application Support/OCThemeStudio/ai.json`（权限 600）；不启用大模型时完全不联网。

## 目录结构

| 路径 | 说明 |
|---|---|
| `Sources/` | 全部 Swift 源码（`L10n.swift` 多语言框架，`L10nTables.swift` 为生成文件） |
| `tools/gen_l10n.py` | 三语翻译表生成器 |
| `Info.plist` | App 配置与 ATS 策略 |
| `Presets/` | 内置图标池、壁纸与预设定义 |
| `Store/` | 离线主题目录 |
| `Sources/ConfigEditor.swift` | 主窗口内嵌的 config.plist 编辑器 |

| `Vendor/` | 内置 OCAuxiliaryTools 与 MIT 许可证 |
| `dmg/` | DMG 打包脚本、布局与背景生成 |
| `build.sh` | 编译并组装 `.app` |

## 版本

- **2.9.10.7**：macOS 26 外观改为整个界面使用 Apple 官方 `NSGlassEffectView`（侧边栏、三栏主体、状态栏与内嵌面板），不再只是分组卡片。
- **2.9.10.6**：「使用说明」从不可滚动的弹窗改为带滚动条的独立窗口，长文档完整可读，标题分级排版，打开时定位到开头。
- **2.9.10.5**：把 OCAT 剩余高价值能力接进来：Sync 更新 OpenCore / Resources / Kext（GitHub 发布源、自动备份与回滚）、内核补丁编辑、对照模板补齐缺失键；主界面 EFI 栏新增啰嗦模式 (-v) 开关，写入 boot-args 时自动备份。
- **2.9.10.4**：把 OCAT 的高价值工具原生接入 config 编辑器：ocvalidate 1.0.8 校验、一键生成 EFI 文件夹、Intel/AMD Quirks 预设与基础配置库、ASCII ↔ HEX 转换、Vault 密码 hash/salt。
- **2.9.10.3**：新增原生内嵌的 config.plist 编辑器（侧边栏「配置」）。支持按 key path 浏览/搜索全部设置项，编辑字符串、整数、布尔值与字符串数组；保存复用现有事务写入与自动备份。
- **2.9.10.2**：把 OCAuxiliaryTools 整包内置到 `.app/Contents/Resources/`，侧边栏新增 OCAT 启动按钮（找不到内置副本时回退到 `/Applications`）。OCAT 为 MIT 许可，许可证原文随包附带。
- **2.9.10.1**：界面支持简体中文 / English / 日本語 / 한국어。侧边栏新增「语言」入口，可跟随系统或手动指定，切换后重建主窗口并持久化到 `state.json`。中文原文即翻译键，缺失回落中文；`LF()` 支持带数字/参数的模板（如「已加入 %d 个启动项」）按目标语言重排。官网商店与 README 同步提供四语版本。
- **2.9.9.21**：修复 AI 生成主题保存后背景被内置 GTA 图覆盖（`iconFiles()` 第二轮覆盖第一轮渲染结果）；修复 `state.json` 被整体覆盖导致外观主题丢失；主界面预览补上底部电源 / 重启控件。
- **2.9.9.15**：重做主窗口视觉层次，建立全局柔和按钮与预览卡片样式。
- **2.9.9.10**：可更换开机音效（WAV / MP3 / AIFF / M4A 统一转 44.1kHz 16-bit PCM），支持试听与恢复默认。
- **2.7.0**：主题商店支持多版本，详情页新增「版本历史」，作者可上传新版本。
- **2.6.0**：主题商店双端接入账号体系，支持头像、昵称、简介与公开主页。
- **2.4.0**：新增「AI 一键生成主题」。
- **2.3.3**：新增「图标 / 壁纸素材库」。
- **2.3.0**：新增「EFI 配置包」分类。
