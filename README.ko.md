# OC Theme Studio

[简体中文](README.md) · [English](README.en.md) · [日本語](README.ja.md) · **한국어**

Swift / AppKit으로 작성한 macOS 네이티브 OpenCore 테마 편집기입니다. 서드파티 의존성도, Xcode 프로젝트 파일도 없이 `swiftc`로 바로 빌드합니다.

## 기능

- **테마 편집** — OpenCore 부팅 테마의 아이콘, 레이아웃, 배경, 색상을 비주얼로 편집
- **EFI 인식** — 이 Mac 또는 마운트된 파티션의 EFI를 읽어 기존 부팅 항목과 테마를 감지
- **아이콘 도구** — ICNS ↔ PNG 변환과 부팅 아이콘 일괄 생성
- **소재 라이브러리** — 내장 배경 / UI 요소 / 부팅 항목 아이콘을 둘러보고 직접 가져온 이미지도 사용할 수 있습니다. 편집 중에 여기서 배경과 아이콘을 바로 고를 수 있습니다
- **AI 원클릭 생성** — 한 번 누르거나 한 문장만 쓰면 색상과 구성을 설계하고, EFI에 기록할 수 있는 완전한 테마를 로컬에서 렌더링합니다(배경, 선택 상자, 커서, 아이콘, 글꼴, 설치 manifest 포함)
- **부팅 시뮬레이션** — 펌웨어 로고 → OpenCore 선택 화면(선택한 테마 표시) → 시뮬레이션된 `-v` 부팅 로그
- **실제 QEMU 부팅** — 현재 테마를 임시 EFI 사본에 겹쳐 내장 QEMU + OVMF로 OpenCore를 실제 부팅합니다. 실기 EFI에는 쓰지 않습니다
- **테마 스토어** — 전체 테마 / 아이콘 / 배경 / 글꼴 / EFI 구성 패키지별로 둘러보고 필터링하고 내려받고 올리기. 서버에 닿지 않으면 내장 오프라인 예시로 자동 전환
- **다국어 UI** — 简体中文 / English / 日本語 / 한국어. 시스템 언어를 따르거나 직접 전환(사이드바 '언어' 또는 도구 → 언어)
- **OCAT 내장** — OCAuxiliaryTools(MIT)를 앱에 함께 제공하며 사이드바의 OCAT 버튼으로 실행해 config.plist를 편집하고 OpenCore를 업데이트할 수 있습니다
- **OCAT 도구 모음** — ocvalidate 검증, config에서 EFI 폴더 한 번에 생성, Intel/AMD Quirks 프리셋과 기본 설정, ASCII ↔ HEX 변환, Vault 비밀번호 hash/salt
- **Sync와 부팅 인자** — OpenCore / Resources / Kext 동기화, 커널 패치 편집, 누락 키 보완, 메인 EFI 패널에서 상세 부팅(-v) 전환
- **config.plist 편집기** — 사이드바 '설정'에서 메인 창 안에서 바로 편집합니다. 모든 설정 항목을 찾아보고 검색한 뒤 값을 바꾸고 자동 백업과 함께 저장할 수 있습니다

## 언어

UI 문구는 간체 중국어로 작성되어 있고, 그 문자열 자체가 실행 시 조회 키가 됩니다. 등록되지 않은 항목은 중국어로 표시되므로 새 문구가 원시 키로 노출되지 않습니다.

- **시스템 설정 따르기** — `Locale.preferredLanguages`를 읽어 `zh` → 간체 중국어, `ja` → 일본어, `ko` → 한국어, 그 외 → English
- **직접 전환** — 사이드바 '언어' 버튼 또는 도구 → 언어. 선택하면 메인 창을 다시 만들고 `state.json`의 `appLanguage`에 저장합니다
- **번역 테이블** — `Sources/L10nTables.swift`는 `tools/gen_l10n.py`가 생성합니다(중국어 원문이 키, 한 줄에 3개 언어). 생성 파일은 직접 편집하지 마세요
- **세 가지 진입점** — 일반 문자열은 `L("中文")`, 인자가 있는 템플릿은 `LT("已加入 {0} 个启动项", "\(n)")`(인자를 항상 문자열로 넘기므로 `%@` / `%d` 타입 불일치가 없습니다), 기존 `String(format:)` 방식은 `LF("已加入 %d 个启动项", n)`
- **디버그** — `OCTHEME_LANG=en`으로 언어를 임시로 덮어쓸 수 있습니다(스크린숏, 회귀 확인용)

```bash
python3 tools/gen_l10n.py    # tools/gen_l10n.py 의 항목을 고친 뒤 다시 생성
```

## 빌드

macOS 11.0 이상과 Xcode Command Line Tools(`swiftc`, `codesign`, `hdiutil`)가 필요합니다.

```bash
bash build.sh            # ../OC Theme Studio (Swift).app 생성
bash dmg/make_dmg.sh     # ../OC Theme Studio.dmg 생성
```

`make_dmg.sh`는 dmgbuild 같은 Python 의존성을 `.cache/dmg`에 설치하고(시스템을 건드리지 않음), 화살표가 있는 설치 배경과 Applications 바로가기를 만듭니다. 앱은 ad-hoc 서명(`codesign --sign -`)으로 패키징됩니다.

## 설치

[Releases](https://github.com/huangjinkun2006/oc-theme-studio/releases)에서 DMG를 내려받아 `OC Theme Studio.app`을 Applications로 끌어다 놓으세요. 첫 실행이 Gatekeeper에 막히면 우클릭 → 열기 또는 아래를 실행하세요:

```bash
xattr -cr "/Applications/OC Theme Studio.app"
```

경고를 완전히 없애려면 Apple Developer ID 서명과 공증이 필요합니다.

## 테마 스토어

기본 서버 주소는 `https://mctop.top`(`Sources/StoreClient.swift`)입니다. 스토어 창 상단의 '서버 주소' 칸에서 덮어쓸 수 있고, 설정은 `~/Library/Application Support/OCThemeStudio/state.json`에 저장됩니다.

분류는 5가지입니다: **전체 테마(기본), 아이콘, 배경, 글꼴, EFI 구성 패키지**. 분류 드롭다운은 `/api/categories`에서 개수를 읽고, 업로드 패널에서 리소스 유형을 고를 수 있으며, 목록은 `GET /api/themes?category=...`로 필터링합니다. 분류는 표시와 필터링에만 영향을 주고 `.zip` 검증 규칙은 바꾸지 않습니다.

### EFI 구성 패키지(파티션 단위 업로드 / 설치)

무엇을 올릴지는 **메인 창에서 현재 선택한 EFI 파티션**이 결정합니다. 업로드 패널에서 'EFI 구성 패키지'를 고르면 버튼이 '현재 EFI 파티션에서 생성…'으로 바뀌고 파일 선택 창이 뜨지 않습니다. 앱은 그 파티션의 `EFI/OC/Resources`와 `config.plist`를 읽어 공유 가능한 형태로 식별 정보를 제거한 패키지를 만듭니다:

- `oc-efi-manifest.json`, `EFI/OC/Resources`, **최소한의** `EFI/OC/config.plist`(`Misc → Boot → PickerMode / PickerVariant`만)를 포함합니다
- `PlatformInfo`(시리얼 / MLB / ROM / UUID), `NVRAM`, `ACPI`, `Kernel`/Kexts, `Drivers`, `Tools`, `UEFI`, `DeviceProperties`, `Booter`는 명시적으로 제외합니다
- 웹에서 직접 올리는 EFI 패키지에도 `oc-efi-manifest.json`이 있어야 하며, 없으면 앱이 설치를 거부합니다

설치 역시 **메인 창에서 선택한 EFI 파티션**을 대상으로 합니다. EFI 분류의 상세 버튼은 '내려받고 설치…'이며, 내려받은 뒤 테마 라이브러리에 들어가지 않고 확인 창을 거쳐 선택한 파티션에 기록합니다. 설치는 `Resources/Image/<PickerVariant>`와 `Font / Label / Sound`만 덮어쓰고, `PickerMode / PickerVariant`를 대상 기기의 `config.plist`에 병합합니다. **대상 기기의 시리얼, NVRAM, Kexts, Drivers는 덮어쓰지 않습니다**. 쓰기 전에 `Resources`와 `config.plist`를 자동 백업하며 '백업'에서 한 번에 복원할 수 있습니다.

> 사용 전에 오른쪽 'EFI 파티션'에서 대상을 선택하고 마운트하세요. 마운트되지 않았으면 앱이 안내합니다. 쓰기에는 관리자 권한이 필요합니다.

`Info.plist`의 ATS는 로컬 네트워크의 HTTP만 허용하고 공개 호스트에는 HTTPS를 강제합니다. 구버전이 저장한 평문 IP는 실행 시 HTTPS 도메인으로 자동 업그레이드됩니다.

백엔드는 별도 저장소입니다: [huangjinkun2006/oc-theme-store](https://github.com/huangjinkun2006/oc-theme-store)(FastAPI + 웹 스토어 + 원클릭 배포). 웹 스토어도 简体中文 / English / 日本語 / 한국어를 지원합니다.

## 소재 라이브러리(아이콘 / 배경)

입구: 상태 표시줄의 '🎨 소재', 메뉴 '도구 → 아이콘 / 배경 라이브러리…'(⌘K). 테마 편집기 왼쪽에는 '🎨 소재에서 추가…', '🎨 소재에서 교체…'가, 비주얼 디자이너 상단에는 '🎨 소재에서 선택'이 있습니다.

- **내장 소재** — `Presets/wallpapers`(1600×900 다크 그라데이션 6장), `Presets/icons`(배경 3장 + 부팅 항목 아이콘과 UI 요소), `Presets/defaults`(기본 UI 이미지). 총 57개, 그중 배경 10장. 앱에 포함되며 읽기 전용입니다
- **사용자 소재** — '＋ 소재 가져오기…'로 여러 이미지나 폴더를 선택할 수 있고, 복사본은 `~/Library/Application Support/OCThemeStudio/Assets`에 저장됩니다
- **분류와 검색** — 전체 / 배경 / UI 요소 / 아이콘 / 부팅 사운드 / 사용자 지정, 이름 검색, 격자 썸네일, 큰 미리보기, 크기와 파일 용량
- **테마에 기록** — 용도에 따라 자동으로 이름을 정합니다. 배경은 `Background.png`, 선택 상자는 `Selected.png`, 커서는 `Cursor.png`, 부팅 항목 아이콘은 원래 파일 이름을 유지합니다. 같은 용도나 같은 이름의 리소스는 중복 생성 없이 교체합니다

## AI 원클릭 생성

입구: 테마 라이브러리 왼쪽의 '✨ AI 원클릭 생성' 또는 메뉴 '도구 → AI 원클릭 생성…'(⌘G).

- **바로 사용 가능** — 창을 열면 미리보기가 나옵니다. '🎲 영감'은 프롬프트를 무작위로 바꾸고, '✨ 생성'은 입력한 프롬프트를 사용하며, '🔄 리롤'은 프롬프트는 그대로 두고 색상과 구성을 바꾸고, '💾 라이브러리에 저장'은 실제 테마를 만들어 선택합니다
- **두 가지 엔진** — 기본 **로컬 엔진**(12가지 스타일 템플릿 + 중국어/영어 키워드 해석, 완전 오프라인)과 **LLM 확장**('설정…'에서 OpenAI 호환 엔드포인트 지정, DeepSeek / OpenAI / Qwen / Moonshot / 로컬 Ollama 프리셋 내장). 모델을 쓸 수 없거나 시간 초과, 키 미입력이면 로컬 엔진으로 자동 전환됩니다
- **아이콘 스타일** — 자동 / 둥근 배지 / 글래스모피즘 / 네온 발광 / 원형 후광 / 원본 색상만 변경. 내장 OpenCore 아이콘 풀의 실제 시스템 아이콘을 픽셀 밝기로 다시 칠하며 로고 모양과 알파를 유지합니다
- **배경 장면** — 자동 / 산 실루엣 / 오로라 띠 / 원근 격자 / 부드러운 무광 / 단색 그라데이션. 자동은 테마 스타일에 맞춰 절차적으로 그리며, 단색 그라데이션은 깔끔한 배경을 원하는 사람을 위해 남겨 두었습니다
- **미리보기가 아니라 실제 리소스** — `Background.png`(1600×900), `Selected.png`, `Cursor.png`, `Dot.png`, `BtnFocus.png`, `.icns` 부팅 아이콘 세트, 실제 `Font.ttf`를 모두 테마 폴더에 기록하고 설치 manifest를 다시 만듭니다
- **개인정보** — API 키는 이 Mac의 `~/Library/Application Support/OCThemeStudio/ai.json`(권한 600)에만 저장됩니다. LLM을 끄면 네트워크에 전혀 접속하지 않습니다

## 디렉터리 구조

| 경로 | 설명 |
|---|---|
| `Sources/` | Swift 소스 전체(`L10n.swift`가 다국어 프레임워크, `L10nTables.swift`는 생성 파일) |
| `tools/gen_l10n.py` | 3개 언어 번역 테이블 생성기 |
| `Info.plist` | 앱 설정과 ATS 정책 |
| `Presets/` | 내장 아이콘 풀, 배경, 프리셋 정의 |
| `Store/` | 오프라인 테마 카탈로그 |
| `Sources/ConfigEditor.swift` | 메인 창에 내장된 config.plist 편집기 |

| `Vendor/` | 함께 제공되는 OCAuxiliaryTools와 MIT 라이선스 |
| `dmg/` | DMG 패키징 스크립트, 레이아웃, 배경 생성 |
| `build.sh` | `.app` 컴파일 및 조립 |

## 버전 기록

- **2.9.10.7** — macOS 26 테마를 앱 전체(사이드바, 3개 열, 상태 표시줄, 내장 패널)에서 Apple 공식 NSGlassEffectView를 사용하도록 변경했습니다.
- **2.9.10.6** — '사용 안내'를 스크롤되지 않는 얼럿에서 스크롤 가능한 전용 창으로 변경했습니다. 제목을 꾸미고 열면 처음부터 표시합니다.
- **2.9.10.5** — OCAT의 나머지 핵심 기능을 추가했습니다: GitHub 릴리스에서 OpenCore / Resources / Kext 동기화(백업 및 롤백 포함), 커널 패치 편집, 템플릿 기반 누락 키 보완, 메인 EFI 패널의 상세 부팅(-v) 스위치.
- **2.9.10.4** — OCAT의 핵심 도구를 네이티브 편집기에 연결했습니다: ocvalidate 1.0.8 검증, config에서 EFI 폴더 생성, Intel/AMD Quirks 프리셋과 기본 설정, ASCII ↔ HEX 변환, Vault 비밀번호 hash/salt 생성.
- **2.9.10.3** — 네이티브 내장 config.plist 편집기를 추가했습니다(사이드바 '설정'). 키 경로로 모든 설정을 찾아보고 검색하며 문자열/정수/불리언/문자열 배열을 편집할 수 있습니다. 저장은 기존 트랜잭션 기록과 자동 백업을 재사용합니다.
- **2.9.10.2** — OCAuxiliaryTools 전체를 `.app/Contents/Resources/`에 포함하고 사이드바에 OCAT 실행 버튼을 추가했습니다(내장 사본이 없으면 `/Applications`로 대체). OCAT는 MIT 라이선스이며 라이선스 원문도 함께 제공됩니다.
- **2.9.10.1** — UI가 简体中文 / English / 日本語 / 한국어를 지원합니다. 사이드바에 '언어'를 추가해 시스템을 따르거나 직접 지정할 수 있고, 전환하면 메인 창을 다시 만들고 `state.json`에 저장합니다. 중국어 원문이 번역 키이며 없는 항목은 중국어로 대체됩니다. `LF()`는 숫자와 인자가 있는 템플릿(예: '已加入 %d 个启动项')을 언어별 어순으로 재배치합니다. 웹 스토어와 README도 4개 언어 버전을 제공합니다.
- **2.9.9.21** — AI 테마를 저장한 뒤 배경이 내장 GTA 이미지로 덮어써지던 문제(`iconFiles()`의 2차 처리가 1차 결과를 덮어씀)를 수정했습니다. `state.json`이 통째로 덮어써져 앱 모양 테마가 사라지던 문제를 수정했습니다. 앱 내 미리보기에 하단 전원 / 재시작 버튼을 추가했습니다.
- **2.9.9.15** — 메인 창의 시각적 계층을 다시 만들고 전역 부드러운 버튼과 미리보기 카드를 도입했습니다.
- **2.9.9.10** — 부팅 사운드를 교체할 수 있습니다(WAV / MP3 / AIFF / M4A를 44.1kHz 16bit PCM으로 통일). 미리 듣기와 기본값 복원을 지원합니다.
- **2.7.0** — 스토어가 여러 버전을 지원하며 버전 기록과 작성자 업로드를 제공합니다.
- **2.6.0** — 앱과 웹 모두 계정 기능(프로필 사진, 닉네임, 소개, 공개 프로필)을 지원합니다.
- **2.4.0** — AI 원클릭 생성을 추가했습니다.
- **2.3.3** — 아이콘 / 배경 라이브러리를 추가했습니다.
- **2.3.0** — EFI 구성 패키지 분류를 추가했습니다.
