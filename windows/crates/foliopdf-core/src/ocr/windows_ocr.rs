use windows::core::HSTRING;
use windows::Globalization::Language;
use windows::Graphics::Imaging::{BitmapAlphaMode, BitmapPixelFormat, SoftwareBitmap};
use windows::Media::Ocr::OcrEngine;
use windows::Security::Cryptography::CryptographicBuffer;

use crate::error::{FolioError, Result};
use crate::models::Rect;
use crate::ocr::{OcrLine, OcrProvider};

/// Offline Windows built-in OCR provider powered by WinRT `Windows.Media.Ocr`.
/// Prefers Korean (`ko`) when installed, otherwise falls back to user profile languages.
pub struct WindowsOcrProvider;

impl Default for WindowsOcrProvider {
    fn default() -> Self {
        Self::new()
    }
}

impl WindowsOcrProvider {
    pub fn new() -> Self {
        Self
    }

    fn create_engine() -> Option<OcrEngine> {
        for tag in ["ko-KR", "ko", "en-US", "en"] {
            if let Ok(lang) = Language::CreateLanguage(&HSTRING::from(tag)) {
                if OcrEngine::IsLanguageSupported(&lang).unwrap_or(false) {
                    if let Ok(engine) = OcrEngine::TryCreateFromLanguage(&lang) {
                        return Some(engine);
                    }
                }
            }
        }
        OcrEngine::TryCreateFromUserProfileLanguages().ok()
    }
}

impl OcrProvider for WindowsOcrProvider {
    fn is_available(&self) -> bool {
        Self::create_engine().is_some()
    }

    fn recognized_languages(&self) -> Vec<String> {
        let mut langs = Vec::new();
        if let Ok(available) = OcrEngine::AvailableRecognizerLanguages() {
            if let Ok(size) = available.Size() {
                for i in 0..size {
                    if let Ok(lang) = available.GetAt(i) {
                        if let Ok(tag) = lang.LanguageTag() {
                            langs.push(tag.to_string_lossy());
                        }
                    }
                }
            }
        }
        langs
    }

    fn recognize_rgba(
        &self,
        rgba: &image::RgbaImage,
        pdf_width: f64,
        pdf_height: f64,
    ) -> Result<Vec<OcrLine>> {
        let Some(engine) = Self::create_engine() else {
            return Ok(Vec::new());
        };
        let (w, h) = rgba.dimensions();
        if w == 0 || h == 0 {
            return Ok(Vec::new());
        }

        // Windows.Media.Ocr requires Bgra8 (or Gray8) and rejects Rgba8 with E_INVALIDARG.
        // Convert straight RGBA pixels to premultiplied BGRA8 explicitly.
        let src = rgba.as_raw();
        let mut bgra = Vec::with_capacity(src.len());
        for px in src.chunks_exact(4) {
            let a = px[3] as f32 / 255.0;
            let b = (px[2] as f32 * a).round().clamp(0.0, 255.0) as u8;
            let g = (px[1] as f32 * a).round().clamp(0.0, 255.0) as u8;
            let r = (px[0] as f32 * a).round().clamp(0.0, 255.0) as u8;
            bgra.extend_from_slice(&[b, g, r, px[3]]);
        }

        let buf = CryptographicBuffer::CreateFromByteArray(&bgra)
            .map_err(|e| FolioError::Ocr(e.to_string()))?;
        let bitmap = SoftwareBitmap::CreateCopyWithAlphaFromBuffer(
            &buf,
            BitmapPixelFormat::Bgra8,
            w as i32,
            h as i32,
            BitmapAlphaMode::Premultiplied,
        )
        .map_err(|e| FolioError::Ocr(e.to_string()))?;

        let result = engine
            .RecognizeAsync(&bitmap)
            .map_err(|e| FolioError::Ocr(e.to_string()))?
            .get()
            .map_err(|e| FolioError::Ocr(e.to_string()))?;

        let lines = result.Lines().map_err(|e| FolioError::Ocr(e.to_string()))?;
        let count = lines.Size().map_err(|e| FolioError::Ocr(e.to_string()))?;

        let sx = pdf_width / w as f64;
        let sy = pdf_height / h as f64;
        let mut out = Vec::with_capacity(count as usize);

        for i in 0..count {
            let Ok(line) = lines.GetAt(i) else {
                continue;
            };
            let text = line.Text().map(|s| s.to_string_lossy()).unwrap_or_default();
            let trimmed = text.trim().to_string();
            if trimmed.is_empty() {
                continue;
            }
            let Ok(words) = line.Words() else {
                continue;
            };
            let word_count = words.Size().unwrap_or(0);
            let mut union_rect: Option<Rect> = None;

            for j in 0..word_count {
                if let Ok(word) = words.GetAt(j) {
                    if let Ok(r) = word.BoundingRect() {
                        // Flip Y from top-left image pixels to bottom-left PDF points.
                        let x = r.X as f64 * sx;
                        let width = r.Width as f64 * sx;
                        let y_top = r.Y as f64 * sy;
                        let height = r.Height as f64 * sy;
                        let y = (pdf_height - y_top - height).max(0.0);
                        let wr = Rect::new(x, y, width, height);
                        union_rect = Some(match union_rect {
                            Some(existing) => existing.union(&wr),
                            None => wr,
                        });
                    }
                }
            }

            if let Some(bounds) = union_rect {
                out.push(OcrLine {
                    text: trimmed,
                    bounds,
                });
            }
        }

        Ok(out)
    }
}
