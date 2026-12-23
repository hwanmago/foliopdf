#[cfg(target_os = "windows")]
pub mod windows_ocr;

use uuid::Uuid;

use crate::error::Result;
use crate::models::{EditableTextBlock, Rect, TextAlign, TextSource, TextStyle};
use crate::pdf::engine::PdfiumRuntime;
use crate::pdf::extractor::{sample_background_color, sample_foreground_color};

#[derive(Debug, Clone)]
pub struct OcrLine {
    pub text: String,
    /// Bounding rectangle in unrotated PDF user-space points (origin bottom-left).
    pub bounds: Rect,
}

pub trait OcrProvider: Send + Sync {
    fn is_available(&self) -> bool;
    fn recognized_languages(&self) -> Vec<String>;
    fn recognize_rgba(
        &self,
        rgba: &image::RgbaImage,
        pdf_width: f64,
        pdf_height: f64,
    ) -> Result<Vec<OcrLine>>;
}

pub fn default_ocr_provider() -> Box<dyn OcrProvider> {
    #[cfg(target_os = "windows")]
    {
        Box::new(windows_ocr::WindowsOcrProvider::new())
    }
    #[cfg(not(target_os = "windows"))]
    {
        Box::new(UnavailableOcrProvider)
    }
}

pub struct UnavailableOcrProvider;

impl OcrProvider for UnavailableOcrProvider {
    fn is_available(&self) -> bool {
        false
    }

    fn recognized_languages(&self) -> Vec<String> {
        Vec::new()
    }

    fn recognize_rgba(
        &self,
        _rgba: &image::RgbaImage,
        _pdf_width: f64,
        _pdf_height: f64,
    ) -> Result<Vec<OcrLine>> {
        Ok(Vec::new())
    }
}

/// Runs OCR on the given page (unrotated) and converts recognized lines into editable blocks.
pub fn recognize_page_blocks(
    runtime: &PdfiumRuntime,
    provider: &dyn OcrProvider,
    pdf_bytes: &[u8],
    page_index: usize,
) -> Result<Vec<EditableTextBlock>> {
    if !provider.is_available() {
        return Ok(Vec::new());
    }
    let doc = runtime.load_document_bytes(pdf_bytes)?;
    let (rgba, pdf_w, pdf_h, _) = runtime.render_page_rgba(&doc, page_index, 2.0, true)?;
    let lines = provider.recognize_rgba(&rgba, pdf_w, pdf_h)?;

    let mut out = Vec::new();
    for line in lines {
        let trimmed = line.text.trim();
        if trimmed.is_empty() || line.bounds.is_empty() {
            continue;
        }
        let bg = sample_background_color(&rgba, &line.bounds, pdf_w, pdf_h);
        let fg = sample_foreground_color(&rgba, &line.bounds, pdf_w, pdf_h, bg);
        let font_size = (line.bounds.height * 0.78).clamp(7.0, 72.0);
        let style = TextStyle {
            font_name: "Malgun Gothic".to_string(),
            font_size,
            is_bold: false,
            is_italic: false,
            color: fg,
            alignment: TextAlign::Left,
            line_spacing: 1.18,
        };
        out.push(EditableTextBlock {
            id: Uuid::new_v4().to_string(),
            page_index,
            bounds: line.bounds,
            original_bounds: line.bounds,
            text: trimmed.to_string(),
            original_text: trimmed.to_string(),
            style: style.clone(),
            original_style: style,
            source: TextSource::Ocr,
            background_color: bg,
            is_deleted: false,
            is_single_line: true,
            annotation_index: None,
        });
    }
    Ok(out)
}

/// Merges OCR blocks into existing native/annotation blocks, dropping OCR lines that
/// substantially overlap already-extracted blocks.
pub fn merge_ocr_blocks(
    existing: &[EditableTextBlock],
    ocr_blocks: Vec<EditableTextBlock>,
) -> Vec<EditableTextBlock> {
    let mut merged = existing.to_vec();
    for candidate in ocr_blocks {
        let cand_area = candidate.bounds.area().max(0.01);
        let covered = existing.iter().any(|b| {
            let inter = b.bounds.intersection_area(&candidate.bounds);
            let b_area = b.bounds.area().max(0.01);
            inter / cand_area > 0.45 || inter / b_area > 0.55
        });
        if !covered {
            merged.push(candidate);
        }
    }
    merged
}

/// Creates an editable block over a user-dragged unboxed region (runs OCR inside the crop when available).
pub fn create_region_edit_block(
    runtime: &PdfiumRuntime,
    provider: &dyn OcrProvider,
    pdf_bytes: &[u8],
    page_index: usize,
    region: Rect,
) -> Result<EditableTextBlock> {
    let doc = runtime.load_document_bytes(pdf_bytes)?;
    let (rgba, pdf_w, pdf_h, _) = runtime.render_page_rgba(&doc, page_index, 2.5, true)?;
    let rect = region.normalized();
    let (iw, ih) = rgba.dimensions();
    let sx = iw as f64 / pdf_w.max(1.0);
    let sy = ih as f64 / pdf_h.max(1.0);

    let px0 = (rect.min_x() * sx).floor().clamp(0.0, iw.saturating_sub(1) as f64) as u32;
    let px1 = (rect.max_x() * sx).ceil().clamp(0.0, iw as f64) as u32;
    let py0 = ((pdf_h - rect.max_y()) * sy).floor().clamp(0.0, ih.saturating_sub(1) as f64) as u32;
    let py1 = ((pdf_h - rect.min_y()) * sy).ceil().clamp(0.0, ih as f64) as u32;

    let mut detected_text = String::new();
    if provider.is_available() && px1 > px0 + 4 && py1 > py0 + 4 {
        let crop = image::imageops::crop_imm(&rgba, px0, py0, px1 - px0, py1 - py0).to_image();
        if let Ok(lines) = provider.recognize_rgba(&crop, rect.width.max(1.0), rect.height.max(1.0)) {
            detected_text = lines
                .into_iter()
                .map(|l| l.text.trim().to_string())
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join("\n");
        }
    }

    let bg = sample_background_color(&rgba, &rect, pdf_w, pdf_h);
    let fg = sample_foreground_color(&rgba, &rect, pdf_w, pdf_h, bg);
    let line_count = detected_text.lines().count().max(1) as f64;
    let font_size = (rect.height / line_count * 0.72).clamp(8.0, 48.0);
    let style = TextStyle {
        font_name: "Malgun Gothic".to_string(),
        font_size,
        is_bold: false,
        is_italic: false,
        color: fg,
        alignment: TextAlign::Left,
        line_spacing: 1.18,
    };

    Ok(EditableTextBlock {
        id: Uuid::new_v4().to_string(),
        page_index,
        bounds: rect,
        original_bounds: rect,
        text: detected_text.clone(),
        original_text: detected_text,
        style: style.clone(),
        original_style: style,
        source: TextSource::Ocr,
        background_color: bg,
        is_deleted: false,
        is_single_line: line_count <= 1.0,
        annotation_index: None,
    })
}
