# Changelog

All notable changes to **FolioPDF** are documented in this file.

## [1.2.0] - 2026-12-23

### Added
- **FolioPDF for Windows (Portable x64)**: Added a full cross-platform Rust Core + PDFium + `Windows.Media.Ocr` + Tauri 2 desktop app under `windows/` with full feature parity:
  - In-place Korean & English text editing with content-stream & shared Form XObject stripping (zero ghost text), Korean IME composition guards, and style-only/repeated save cycles.
  - Permanent redaction (including partial right-side redactions and rotated pages) with strict abort (`RedactionStripFailed`) if any content stream cannot be decoded/stripped.
  - Offline Windows OCR (`Windows.Media.Ocr`) preferring Korean (`ko-KR`/`ko`) with hybrid merge and drag-to-edit region support.
  - Reusable local signature pad, stamp library with smart white/gray paper background removal + live checkerboard preview, built-in Korean seal generator, and 4-corner resize handles + Inspector size slider.
  - Page organizer (drag-to-reorder, rotate, insert blank, duplicate, delete, merge, extract), annotations, document search, metadata editing, and multi-step undo/redo.
  - Metadata-free Windows `.ico` and Tauri icons generated from the Stamping Desk Cat mascot (`windows/src-tauri/icons/`).
- **Automated Windows CI**: Added `.github/workflows/build-windows.yml` to fetch pinned PDFium (`chromium/8218`), run the Rust/PDFium/Windows OCR test suite, build the stripped release binary, run a privacy/secret gate, and publish `FolioPDF-v1.2.0-windows-x64.zip`.

### 한국어 업데이트 노트 (v1.2.0)
- **Windows용 FolioPDF 추가 (포터블 x64)**: `windows/` 폴더에 **Rust 코어 + PDFium + `Windows.Media.Ocr` + Tauri 2** 기반 Windows 네이티브 PDF 편집기를 추가했습니다.
  - 잔상 없는 한국어/영어 텍스트 직접 수정(스트림·공유 Form XObject 제거, 한글 IME 조합 보호, 반복 저장).
  - 영구 가림 처리(우측 부분 가림, 회전 페이지 보존, 스트림 디코딩 실패 시 저장 중단 보호).
  - 오프라인 Windows 내장 OCR(`Windows.Media.Ocr`, 한국어 우선) 및 빈 영역 드래그 수정.
  - 로컬 서명·도장 보관함, 도장 배경 자동 투명화(실시간 미리보기·민감도 슬라이더), 한글 인감 생성기, 4모서리 크기 조절 핸들.
  - 페이지 관리(순서 변경·회전·빈 페이지·복제·삭제·병합·추출), 주석, 검색, 메타데이터 편집, 실행 취소/다시 실행.
  - 도장 찍는 고양이 마스코트 기반 메타데이터 없는 Windows `.ico` 아이콘 적용.
- **Windows 자동 빌드 파이프라인**: GitHub Actions(`windows-latest`)에서 PDFium(`chromium/8218`) 다운로드 → 전체 테스트(PDFium 라운드트립 + Windows OCR) → 릴리스 빌드 → 개인정보 스캔 → `FolioPDF-v1.2.0-windows-x64.zip` 패키징까지 자동화했습니다.

---

## [1.1.1] - 2026-12-22

### Changed
- **New macOS App Icon (Stamping Desk Cat)**: Replaced the procedural blue square icon with a tactile 3D white cat mascot stamping a red circular seal onto a document sheet (`Assets/AppIcon-source.png`), masked to Apple macOS HIG squircle proportions with subtle drop shadow and inner rim highlight across all `16×16`–`1024×1024` `.icns` sizes.
- **Build Pipeline & README Preview**: Updated `scripts/build_app.sh` to generate `AppIcon.icns` from `Assets/AppIcon-source.png`, touch the installed `.app` bundle before `lsregister` refresh, and added a squircle preview badge (`Assets/AppIcon-preview.png`) to `README.md`.

### 한국어 업데이트 노트 (v1.1.1)
- **새 macOS 앱 아이콘 적용 (도장 찍는 고양이)**: 기존 파란 문서 아이콘을 종이에 빨간 인감을 꾹 찍는 3D 흰 고양이 마스코트 아이콘(`Assets/AppIcon-source.png`)으로 교체했습니다. Apple macOS HIG 스쿼클 비율, 은은한 그림자, 림 하이라이트를 적용해 `16×16`~`1024×1024` 전체 `.icns` 해상도로 생성합니다.
- **빌드 스크립트 & README 개선**: `scripts/build_app.sh`가 `Assets/AppIcon-source.png`에서 아이콘을 생성하고 설치 직후 `touch` 및 `lsregister`로 아이콘 캐시 갱신을 돕도록 개선했으며, `README.md` 상단에 아이콘 미리보기(`Assets/AppIcon-preview.png`)를 추가했습니다.

---

## [1.1.0] - 2026-12-22

### Added
- **Reusable Stamp Library**: Import PNG, JPEG, TIFF, or HEIC stamp images with custom names, store them locally under `~/Library/Application Support/FolioPDF/stamps/`, place them with one click, and delete them anytime. Nothing is stored inside the repository or sent over the network.
- **Smart Background Removal**: Luminance + chroma background cutout removes both pure white and slightly shadowed/gray paper backgrounds while keeping red/blue/black stamp ink crisp and trimming excess transparent padding. Available both with a live checkerboard preview & sensitivity slider when importing stamps and as a one-click **Remove Light Background** button in the Inspector for already-placed images.
- **Built-in Korean Stamp Generator**: Create transparent red/crimson/blue/black Korean seals (`Circle`, `Square`, or `Rounded`) straight from text (e.g., `홍길동인`, `홍길동`) and save them to the local library.
- **Corner Resize Handles & Inspector Size Slider**: Resize placed signatures, stamps, and images directly on the PDF from all 4 corners (aspect-ratio-locked by default, hold `Shift` for free resize) or via the Inspector size slider.

### Improved
- Signatures and stamps now share a dedicated `StampSignatureLibrary`, keeping `DocumentSessionController` modular and clean.
- Newly placed stamps default to a realistic `72 pt` width (`150 pt` for signatures) and stay selected so corner resize handles appear immediately.
- Fixed an edge case where background OCR tasks from a closed document could clear `isBusy` on a newly opened document.

### 한국어 업데이트 노트 (v1.1.0)
- **로컬 도장 보관함 추가**: PNG/JPG/HEIC 도장 이미지를 이름 붙여서 로컬(`~/Library/Application Support/FolioPDF/stamps/`)에 저장하고 클릭 한 번으로 재사용할 수 있습니다.
- **도장 배경 자동 제거 (흰 배경·회색 종이 배경 날리기)**: 빨간/파란/검정 도장 잉크는 보호하면서 흰색과 살짝 어두운 종이 배경을 투명하게 제거하고 여백을 자동 트리밍합니다. 불러오기 시 실시간 미리보기·민감도 슬라이더를 제공하며, 이미 배치한 이미지에도 인스펙터의 **Remove Light Background** 버튼으로 바로 적용할 수 있습니다.
- **한글 도장 직접 생성**: 원형·사각·둥근사각 모양과 잉크 색상을 선택하고 이름만 입력하면 투명 배경 도장을 생성해 보관함에 저장·배치할 수 있습니다.
- **싸인·도장 모서리 크기 조절**: 배치된 싸인·도장·이미지의 4개 모서리 핸들 드래그(비율 유지, `Shift` 자유 변형) 또는 우측 인스펙터 크기 슬라이더로 크기를 미세 조정할 수 있습니다.
- **사용성 개선**: 도장은 기본 `72pt`, 싸인은 `150pt`로 배치되며 배치 직후 선택 상태를 유지해 바로 크기를 조절할 수 있습니다. 문서 전환 중 이전 OCR 작업이 `isBusy` 상태를 해제하던 엣지 케이스도 함께 수정했습니다.

---

## [1.0.0] - 2026-12-22

### Added
- Initial open-source release of **FolioPDF** — 100% offline native macOS PDF editor (`SwiftUI` + `PDFKit` + `CoreGraphics` + `CoreText` + `Vision`, zero external dependencies).
- In-place Korean & English text editing with content-stream & Form XObject stripping (zero ghost text), full Hangul IME support, style-only edits, and repeated save cycles.
- Hybrid automatic Vision OCR (`ko-KR`, `en-US`) for bold, outlined, and scanned text, AcroForm/FreeText annotation extraction, horizontal table-gap splitting, single-click editing, and drag-to-edit over any unboxed region.
- Permanent redaction (including partial-line right-side redactions and 90°/270° rotated pages) with strict error propagation if stripping fails.
- Page organizer (reorder, rotate, duplicate, insert blank, delete, merge, extract), annotations (highlight, underline, strikeout, ink, shapes, sticky notes), reusable trackpad/mouse signature pad, image placement, metadata editing, search (`⌘F`), and undo/redo (`⌘Z` / `⇧⌘Z`).
- Build and release scripts with debug-path stripping and automated privacy/secret gates.

### 한국어 릴리스 노트 (v1.0.0)
- 100% 오프라인 macOS 네이티브 PDF 편집기 최초 공개 (`SwiftUI`, `PDFKit`, `CoreGraphics`, `CoreText`, `Vision`, 외부 의존성 없음).
- 한국어/영어 기존 글자 직접 수정(잔상 없는 스트림 제거, 한글 IME 지원), 볼드/외곽선/스캔 글자 자동 하이브리드 OCR, 빈 영역 드래그 수정, 영구 가림 처리, 페이지 관리, 주석, 서명 패드, 검색(`⌘F`), 실행 취소/다시 실행 지원.
