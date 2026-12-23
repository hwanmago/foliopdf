use image::RgbaImage;
use pdfium_render::prelude::*;
use uuid::Uuid;

use crate::error::{FolioError, Result};
use crate::font::{font_name_looks_bold, font_name_looks_italic, sanitize_font_name};
use crate::models::{EditableTextBlock, Rect, RgbaColor, TextAlign, TextSource, TextStyle};
use crate::pdf::engine::PdfiumRuntime;

#[derive(Debug, Clone)]
struct CharRun {
    ch: char,
    bounds: Rect,
    font_name: String,
    font_size: f64,
    is_bold: bool,
    is_italic: bool,
    color: RgbaColor,
}

/// Extracts editable text blocks from a PDF page using full character-level PDFium geometry,
/// horizontal table-gap splitting, pixel-sampled background/foreground colors, and
/// AcroForm/FreeText annotation extraction.
pub fn extract_page_text_blocks(
    runtime: &PdfiumRuntime,
    pdf_bytes: &[u8],
    page_index: usize,
) -> Result<Vec<EditableTextBlock>> {
    let doc = runtime.load_document_bytes(pdf_bytes)?;
    let count = doc.pages().len() as usize;
    let page = doc
        .pages()
        .get(page_index as u16)
        .map_err(|_| FolioError::PageOutOfBounds(page_index, count))?;

    let pdf_w = page.width().value as f64;
    let pdf_h = page.height().value as f64;
    let sample_img = runtime
        .render_page_rgba(&doc, page_index, 1.5, true)
        .ok()
        .map(|(img, _, _, _)| img);

    let mut blocks = extract_native_lines(&page, page_index, pdf_w, pdf_h, sample_img.as_ref());
    let annots = extract_annotation_blocks(&page, page_index, pdf_w, pdf_h, sample_img.as_ref());
    blocks.extend(annots);
    Ok(blocks)
}

fn extract_native_lines(
    page: &PdfPage<'_>,
    page_index: usize,
    pdf_w: f64,
    pdf_h: f64,
    sample_img: Option<&RgbaImage>,
) -> Vec<EditableTextBlock> {
    let Ok(text_page) = page.text() else {
        return Vec::new();
    };

    let mut chars: Vec<CharRun> = Vec::new();
    for ch in text_page.chars().iter() {
        let Some(c) = ch.unicode_char() else {
            continue;
        };
        if c == '\r' || c == '\n' {
            if !chars.is_empty() {
                chars.push(CharRun {
                    ch: '\n',
                    bounds: Rect::new(0.0, 0.0, 0.0, 0.0),
                    font_name: String::new(),
                    font_size: 12.0,
                    is_bold: false,
                    is_italic: false,
                    color: RgbaColor::BLACK,
                });
            }
            continue;
        }
        let rect = ch
            .loose_bounds()
            .or_else(|_| ch.tight_bounds())
            .map(pdf_rect_to_model)
            .unwrap_or(Rect::new(0.0, 0.0, 0.0, 0.0));
        if c.is_whitespace() && rect.is_empty() {
            chars.push(CharRun {
                ch: ' ',
                bounds: rect,
                font_name: String::new(),
                font_size: 12.0,
                is_bold: false,
                is_italic: false,
                color: RgbaColor::BLACK,
            });
            continue;
        }
        let raw_font = ch.font_name();
        let font_name = sanitize_font_name(&raw_font);
        let font_size = ch.unscaled_font_size().value.max(4.0) as f64;
        let is_bold = font_name_looks_bold(&font_name) || ch.font_is_bold_hint();
        let is_italic = font_name_looks_italic(&font_name) || ch.font_is_italic_hint();
        let color = ch
            .fill_color()
            .map(|c| {
                RgbaColor::rgba(
                    c.red() as f64 / 255.0,
                    c.green() as f64 / 255.0,
                    c.blue() as f64 / 255.0,
                    c.alpha() as f64 / 255.0,
                )
            })
            .unwrap_or(RgbaColor::BLACK);

        chars.push(CharRun {
            ch: c,
            bounds: rect,
            font_name,
            font_size,
            is_bold,
            is_italic,
            color,
        });
    }

    // Group characters into visual lines by baseline Y proximity and split large table gaps.
    let mut segments: Vec<Vec<CharRun>> = Vec::new();
    let mut current: Vec<CharRun> = Vec::new();

    for run in chars {
        if run.ch == '\n' {
            if !current.is_empty() {
                segments.push(std::mem::take(&mut current));
            }
            continue;
        }
        if let Some(prev) = current.iter().rev().find(|c| !c.bounds.is_empty()) {
            if !run.bounds.is_empty() {
                let y_tol = prev.font_size.max(run.font_size) * 0.65;
                let gap = run.bounds.min_x() - prev.bounds.max_x();
                let split_gap = prev.font_size.max(run.font_size) * 1.45;
                let same_line = (run.bounds.min_y() - prev.bounds.min_y()).abs() <= y_tol;
                if !same_line || gap > split_gap.max(14.0) {
                    segments.push(std::mem::take(&mut current));
                }
            }
        }
        current.push(run);
    }
    if !current.is_empty() {
        segments.push(current);
    }

    let mut blocks = Vec::new();
    for seg in segments {
        let trimmed: String = seg.iter().map(|c| c.ch).collect::<String>().trim().to_string();
        if trimmed.is_empty() {
            continue;
        }
        let non_empty: Vec<&CharRun> = seg.iter().filter(|c| !c.ch.is_whitespace() && !c.bounds.is_empty()).collect();
        if non_empty.is_empty() {
            continue;
        }
        let mut bounds = non_empty[0].bounds;
        for c in &non_empty[1..] {
            bounds = bounds.union(&c.bounds);
        }
        if bounds.is_empty() {
            continue;
        }
        let first = non_empty[0];
        let font_size = (first.font_size.clamp(6.0, 96.0) * 2.0).round() / 2.0;
        let bg = sample_img
            .map(|img| sample_background_color(img, &bounds, pdf_w, pdf_h))
            .unwrap_or(RgbaColor::WHITE);
        let fg = if first.color.a < 0.1 {
            sample_img
                .map(|img| sample_foreground_color(img, &bounds, pdf_w, pdf_h, bg))
                .unwrap_or(RgbaColor::BLACK)
        } else {
            first.color
        };

        let style = TextStyle {
            font_name: first.font_name.clone(),
            font_size,
            is_bold: first.is_bold,
            is_italic: first.is_italic,
            color: fg,
            alignment: TextAlign::Left,
            line_spacing: 1.18,
        };

        let padded = Rect::new(
            (bounds.x - 1.5).max(0.0),
            (bounds.y - 1.5).max(0.0),
            (bounds.width + 3.0).min(pdf_w),
            (bounds.height + 3.0).min(pdf_h),
        );

        blocks.push(EditableTextBlock {
            id: Uuid::new_v4().to_string(),
            page_index,
            bounds: padded,
            original_bounds: padded,
            text: trimmed.clone(),
            original_text: trimmed,
            style: style.clone(),
            original_style: style,
            source: TextSource::PdfNative,
            background_color: bg,
            is_deleted: false,
            is_single_line: true,
            annotation_index: None,
        });
    }

    blocks
}

fn extract_annotation_blocks(
    page: &PdfPage<'_>,
    page_index: usize,
    pdf_w: f64,
    pdf_h: f64,
    sample_img: Option<&RgbaImage>,
) -> Vec<EditableTextBlock> {
    let mut blocks = Vec::new();
    for (idx, annot) in page.annotations().iter().enumerate() {
        let kind = annot.annotation_type();
        if !matches!(kind, PdfPageAnnotationType::FreeText | PdfPageAnnotationType::Widget) {
            continue;
        }
        let text = annot
            .contents()
            .unwrap_or_default()
            .trim()
            .to_string();
        if text.is_empty() {
            continue;
        }
        let Ok(raw_rect) = annot.bounds() else {
            continue;
        };
        let bounds = pdf_rect_to_model(raw_rect);
        if bounds.is_empty() {
            continue;
        }
        let bg = sample_img
            .map(|img| sample_background_color(img, &bounds, pdf_w, pdf_h))
            .unwrap_or(RgbaColor::WHITE);
        let fg = sample_img
            .map(|img| sample_foreground_color(img, &bounds, pdf_w, pdf_h, bg))
            .unwrap_or(RgbaColor::BLACK);
        let font_size = (bounds.height * 0.62).clamp(8.0, 32.0);
        let style = TextStyle {
            font_name: "Malgun Gothic".to_string(),
            font_size,
            is_bold: false,
            is_italic: false,
            color: fg,
            alignment: TextAlign::Left,
            line_spacing: 1.15,
        };
        blocks.push(EditableTextBlock {
            id: Uuid::new_v4().to_string(),
            page_index,
            bounds,
            original_bounds: bounds,
            text: text.clone(),
            original_text: text,
            style: style.clone(),
            original_style: style,
            source: TextSource::PdfAnnotation,
            background_color: bg,
            is_deleted: false,
            is_single_line: !bounds.height.is_finite() || bounds.height < font_size * 2.2,
            annotation_index: Some(idx),
        });
    }
    blocks
}

fn pdf_rect_to_model(r: PdfRect) -> Rect {
    let x0 = r.left().value as f64;
    let y0 = r.bottom().value as f64;
    let x1 = r.right().value as f64;
    let y1 = r.top().value as f64;
    Rect::new(x0.min(x1), y0.min(y1), (x1 - x0).abs(), (y1 - y0).abs())
}

/// Samples perimeter pixels around `bounds` to estimate the background color behind text.
pub fn sample_background_color(img: &RgbaImage, bounds: &Rect, pdf_w: f64, pdf_h: f64) -> RgbaColor {
    let (iw, ih) = img.dimensions();
    if iw == 0 || ih == 0 || pdf_w <= 0.0 || pdf_h <= 0.0 {
        return RgbaColor::WHITE;
    }
    let sx = iw as f64 / pdf_w;
    let sy = ih as f64 / pdf_h;
    let x0 = ((bounds.min_x() - 2.0) * sx).round().clamp(0.0, (iw - 1) as f64) as u32;
    let x1 = ((bounds.max_x() + 2.0) * sx).round().clamp(0.0, (iw - 1) as f64) as u32;
    // Flip Y: PDF origin is bottom-left, image origin is top-left.
    let y0 = ((pdf_h - bounds.max_y() - 2.0) * sy).round().clamp(0.0, (ih - 1) as f64) as u32;
    let y1 = ((pdf_h - bounds.min_y() + 2.0) * sy).round().clamp(0.0, (ih - 1) as f64) as u32;

    let mut r_sum = 0u64;
    let mut g_sum = 0u64;
    let mut b_sum = 0u64;
    let mut n = 0u64;

    let step = ((x1.saturating_sub(x0)) / 12).max(1);
    for x in (x0..=x1).step_by(step as usize) {
        for y in [y0, y1] {
            let p = img.get_pixel(x, y);
            r_sum += p[0] as u64;
            g_sum += p[1] as u64;
            b_sum += p[2] as u64;
            n += 1;
        }
    }
    if n == 0 {
        return RgbaColor::WHITE;
    }
    RgbaColor::rgb(
        (r_sum as f64 / n as f64) / 255.0,
        (g_sum as f64 / n as f64) / 255.0,
        (b_sum as f64 / n as f64) / 255.0,
    )
}

/// Samples the highest-contrast pixels inside `bounds` relative to `bg` for foreground ink color.
pub fn sample_foreground_color(
    img: &RgbaImage,
    bounds: &Rect,
    pdf_w: f64,
    pdf_h: f64,
    bg: RgbaColor,
) -> RgbaColor {
    let (iw, ih) = img.dimensions();
    if iw == 0 || ih == 0 || pdf_w <= 0.0 || pdf_h <= 0.0 {
        return RgbaColor::BLACK;
    }
    let sx = iw as f64 / pdf_w;
    let sy = ih as f64 / pdf_h;
    let x0 = (bounds.min_x() * sx).round().clamp(0.0, (iw - 1) as f64) as u32;
    let x1 = (bounds.max_x() * sx).round().clamp(0.0, (iw - 1) as f64) as u32;
    let y0 = ((pdf_h - bounds.max_y()) * sy).round().clamp(0.0, (ih - 1) as f64) as u32;
    let y1 = ((pdf_h - bounds.min_y()) * sy).round().clamp(0.0, (ih - 1) as f64) as u32;

    let (br, bg_g, bb, _) = bg.to_u8();
    let mut best_dist = 0f64;
    let mut best_rgb = (0u8, 0u8, 0u8);

    let x_step = (x1.saturating_sub(x0) / 24).max(1) as usize;
    let y_step = (y1.saturating_sub(y0) / 16).max(1) as usize;
    for y in (y0..=y1).step_by(y_step) {
        for x in (x0..=x1).step_by(x_step) {
            let p = img.get_pixel(x, y);
            let dr = p[0] as f64 - br as f64;
            let dg = p[1] as f64 - bg_g as f64;
            let db = p[2] as f64 - bb as f64;
            let dist = dr * dr + dg * dg + db * db;
            if dist > best_dist {
                best_dist = dist;
                best_rgb = (p[0], p[1], p[2]);
            }
        }
    }
    if best_dist < 400.0 {
        return RgbaColor::BLACK;
    }
    RgbaColor::rgb(
        best_rgb.0 as f64 / 255.0,
        best_rgb.1 as f64 / 255.0,
        best_rgb.2 as f64 / 255.0,
    )
}

trait FontHintExt {
    fn font_is_bold_hint(&self) -> bool;
    fn font_is_italic_hint(&self) -> bool;
}

impl FontHintExt for PdfPageTextChar<'_> {
    fn font_is_bold_hint(&self) -> bool {
        self.font_weight()
            .map(|w| matches!(w, PdfFontWeight::Weight700Bold | PdfFontWeight::Weight800 | PdfFontWeight::Weight900))
            .unwrap_or(false)
    }

    fn font_is_italic_hint(&self) -> bool {
        self.font_is_italic()
    }
}
