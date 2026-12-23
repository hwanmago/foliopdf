<img src="Assets/AppIcon-preview.png" width="96" alt="FolioPDF app icon" />

# FolioPDF

A fast, 100% offline native desktop PDF editor for **macOS** (SwiftUI + PDFKit + Vision) and **Windows** (Rust + PDFium + Windows OCR + Tauri 2). No Electron, no local web server, and zero cloud uploads.

## Features

- **In-Place PDF Text Editing (Korean & English)**: Click any detected text block to edit directly in place with full Korean Hangul IME composition. On save, old text operators are stripped directly from the PDF content stream (including nested and shared Form XObjects) and replaced with crisp vector text — leaving zero ghost text behind.
- **Hybrid Detection for Bold / Outlined / Scanned Text**: Combines full character-range PDFKit extraction, horizontal table-gap splitting, AcroForm/FreeText annotation extraction, and automatic offline Vision OCR (`ko-KR`, `en-US`) so bold headings, dates, and scanned lines become editable automatically. You can also drag a rectangle over any unboxed area in **Edit Text** mode to OCR and replace it directly.
- **Permanent Redaction**: Removes underlying text operators (including partial-line right-side redactions and 90°/270° rotated pages) and paints solid black over the redacted area. Save aborts with an error instead of silently writing unstripped text.
- **Page Organizer**: Drag-to-reorder thumbnails, rotate left/right, insert blank pages, duplicate, delete, merge another PDF, and extract pages.
- **Annotations, Signatures & Reusable Stamps**: Highlight, underline, strikeout, freehand ink, rectangles, ellipses, arrows, sticky notes, a reusable trackpad/mouse signature pad, a **local stamp library**, **smart light/gray background removal** (with sensitivity slider & live preview), a **built-in Korean seal generator**, and **4-corner drag resize handles** + Inspector size slider for placed signatures, stamps, and images.
- **Search, Metadata & Undo/Redo**: Find text (`⌘F`), edit PDF title/author/subject/keywords, and undo/redo (`⌘Z` / `⇧⌘Z`) with atomic saves that preserve the current page.

## Requirements

- **macOS**: macOS 14.0 (Sonoma) or later (Apple Silicon binary on Releases; Intel supported from source), Xcode Command Line Tools if building from source
- **Windows**: Windows 10 (1809+) or Windows 11 (x64) with Microsoft Edge WebView2 Runtime (pre-installed on Windows 11)

## Installation

### macOS — Download from GitHub Releases (No Xcode needed)

1. Download `FolioPDF-v1.2.0-macos-arm64.zip` from the **Releases** page.
2. Double-click the `.zip` file to extract `FolioPDF.app`.
3. Move `FolioPDF.app` to `/Applications` (or `~/Applications`).
4. **First launch (ad-hoc signed build)**: If macOS Gatekeeper shows a warning because the build is not notarized with a paid Apple Developer ID, either right-click `FolioPDF.app` → **Open** → **Open**, or run:
   ```bash
   xattr -cr /Applications/FolioPDF.app
   ```

### Windows — Download from GitHub Releases (Portable, No installer needed)

1. Download `FolioPDF-v1.2.0-windows-x64.zip` from the **Releases** page.
2. Extract the `.zip` folder (keep `FolioPDF.exe` and `pdfium.dll` in the same folder).
3. Double-click `FolioPDF.exe`.
4. **First launch (unsigned open-source build)**: If Windows SmartScreen appears, click **More info** → **Run anyway**.
5. *Optional Korean OCR*: Install the Korean Language Pack in **Settings → Time & language → Language & region** for offline Korean recognition in scanned PDFs.

### Build & Install from Source

**macOS:**
```bash
git clone https://github.com/hwanmago/foliopdf.git
cd foliopdf
./scripts/build_app.sh
```

This compiles the release binary, generates the app icon, ad-hoc signs the bundle, and installs it to `~/Applications/FolioPDF.app`.

Launch it from Spotlight (`FolioPDF`), Finder, or Terminal:

```bash
open ~/Applications/FolioPDF.app
```

You can also right-click any `.pdf` file in Finder → **Open With** → **FolioPDF**.

**Windows** (requires Node.js 22+, Rust stable, and MSVC Build Tools):
```powershell
git clone https://github.com/hwanmago/foliopdf.git
cd foliopdf
# Download pinned PDFium (chromium/8218) win-x64 and extract bin/pdfium.dll next to the exe
cd windows
npm install
npm run build
cargo build --release --manifest-path src-tauri/Cargo.toml
```

## Keyboard Shortcuts

| Action | Shortcut |
|---|---|
| Open PDF | `⌘O` |
| New Blank PDF | `⌘N` |
| Save | `⌘S` |
| Save As… | `⇧⌘S` |
| Edit Text Mode | `⌘E` |
| Add Text Mode | `⌘T` |
| Find | `⌘F` |
| Undo / Redo | `⌘Z` / `⇧⌘Z` |
| Zoom In / Out / Actual Size | `⌘+` / `⌘-` / `⌘0` |
| Finish Inline Edit | `Esc` |
| Delete Selected Block or Item | `Delete` |

## Packaging a Release Zip

```bash
./scripts/package_release.sh
```

Outputs `dist/FolioPDF-v1.2.0-macos-arm64.zip` along with its SHA-256 checksum for uploading to GitHub Releases. Windows portable zips are built automatically by `.github/workflows/build-windows.yml`.

## Privacy & Offline Guarantee

FolioPDF makes zero network requests and sends zero telemetry. PDF parsing, text editing, redaction, offline Korean/English Vision OCR, saved signatures (`~/Library/Application Support/FolioPDF/signatures`), and saved stamps (`~/Library/Application Support/FolioPDF/stamps`) stay entirely on your Mac.

## Architecture & Testing

FolioPDF follows a clean, feature-first structure with zero third-party packages:

- `Sources/FolioPDFCore/` — Domain, Application, and Infrastructure layers (`Document`, `TextEditing`, `Annotations`)
- `Sources/FolioPDFApp/` — SwiftUI + AppKit presentation layer
- `Tests/FolioPDFCoreTests/` — Real PDF round-trip tests (Korean/English text replacement, Form XObject stripping, rotated pages, partial redaction, AcroForm/FreeText dates, hybrid Vision OCR, and page operations)

Run the test suite with:

```bash
swift test
```

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for English and Korean release notes.

## License

MIT License — see [LICENSE](LICENSE).

---

## 한국어 빠른 안내

**FolioPDF**는 100% 오프라인으로 동작하는 **macOS · Windows** 네이티브 PDF 편집기입니다. 외부 서버나 클라우드 업로드 없이 각 OS 기본 엔진과 PDFium만 사용합니다.

### 설치 방법
1. **macOS (Releases 다운로드)**: `FolioPDF-v1.2.0-macos-arm64.zip` 압축 해제 → `FolioPDF.app`을 `Applications` 폴더로 이동 → 첫 실행 시 경고가 뜨면 우클릭 **열기** 또는 `xattr -cr /Applications/FolioPDF.app` 실행
2. **Windows (Releases 다운로드, 포터블)**: `FolioPDF-v1.2.0-windows-x64.zip` 압축 해제(`FolioPDF.exe`와 `pdfium.dll`을 같은 폴더에 유지) → `FolioPDF.exe` 실행 → 첫 실행 시 SmartScreen 경고가 뜨면 **추가 정보 → 실행** 클릭 *(스캔 PDF 한국어 OCR은 Windows 설정 → 시간 및 언어 → 한국어 언어 팩 설치 시 동작)*
3. **macOS 소스에서 직접 빌드** (macOS 14+, Xcode Command Line Tools 필요):
   ```bash
   git clone https://github.com/hwanmago/foliopdf.git
   cd foliopdf
   ./scripts/build_app.sh
   ```

### 사용 팁
- **기존 글자 수정**: `Edit Text` (`⌘E`) 모드에서 점선 박스를 **한 번 클릭**해 바로 수정 → `Esc` → **`Save` (`⌘S`)**
- **박스가 안 뜨는 날짜/제목/이미지 글자**: 빈 영역을 마우스로 드래그하면 해당 영역만 고해상도 OCR로 읽어 바로 수정할 수 있습니다.
- **싸인·도장 보관함**: 상단 툴바의 서명 아이콘(직접 그리기/재사용) 또는 도장 아이콘(이미지 불러오기 + 흰/회색 배경 자동 투명화 + 한글 도장 직접 생성) 클릭 후 PDF의 원하는 위치를 클릭하세요. 배치된 싸인·도장은 4개 모서리 드래그 또는 우측 인스펙터 슬라이더로 크기를 조절할 수 있습니다.
