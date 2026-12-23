use std::collections::HashSet;
use std::path::Path;

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use pdfium_render::prelude::*;

use crate::error::{FolioError, Result};
use crate::font::find_system_font;
use crate::models::{
    EditableTextBlock, OverlayAnnotation, OverlayKind, Rect, RgbaColor,
    SaveRequest, TextAlign, TextSource,
};
use crate::pdf::engine::{degrees_to_rotation, PdfiumRuntime};
use crate::pdf::page_ops::write_metadata_with_lopdf;
use crate::pdf::stripper::ContentStreamTextStripper;

/// Commits modified text blocks, redactions, annotations, signatures, stamps, and metadata
/// into new PDF bytes. Uses content-stream stripping for zero ghost text and aborts with
/// `FolioError::RedactionStripFailed` if a redaction cannot be stripped cleanly.
pub fn commit_document_bytes(
    runtime: &PdfiumRuntime,
    source_bytes: &[u8],
    request: &SaveRequest,
) -> Result<Vec<u8>> {
    let src_doc = runtime.load_document_bytes(source_bytes)?;
    let page_count = src_doc.pages().len() as usize;

    let mut dirty_pages = HashSet::new();
    for b in &request.text_blocks {
        if b.is_modified() && b.page_index < page_count {
            dirty_pages.insert(b.page_index);
        }
    }
    for o in &request.overlays {
        if o.page_index < page_count {
            dirty_pages.insert(o.page_index);
        }
    }

    if dirty_pages.is_empty() && request.metadata.is_none() {
        return Ok(source_bytes.to_vec());
    }

    let mut out_doc = runtime
        .inner()
        .create_new_pdf()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;

    for page_idx in 0..page_count {
        if !dirty_pages.contains(&page_idx) {
            out_doc
                .pages_mut()
                .copy_page_from_document(&src_doc, page_idx as u16, page_idx as u16)
                .map_err(|e| FolioError::Pdfium(e.to_string()))?;
            continue;
        }

        let page_blocks: Vec<&EditableTextBlock> = request
            .text_blocks
            .iter()
            .filter(|b| b.page_index == page_idx)
            .collect();
        let page_overlays: Vec<&OverlayAnnotation> = request
            .overlays
            .iter()
            .filter(|o| o.page_index == page_idx)
            .collect();

        let rebuilt_page_bytes =
            rebuild_single_page(runtime, &src_doc, page_idx, &page_blocks, &page_overlays)?;
        let rebuilt_doc = runtime.load_document_bytes(&rebuilt_page_bytes)?;
        out_doc
            .pages_mut()
            .copy_page_from_document(&rebuilt_doc, 0, page_idx as u16)
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    }

    let mut bytes = out_doc
        .save_to_bytes()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;

    if let Some(ref meta) = request.metadata {
        bytes = write_metadata_with_lopdf(&bytes, meta);
    }

    Ok(bytes)
}

/// Atomically commits and saves to `dest_path` using a sibling temporary file rename.
pub fn commit_and_save_pdf(
    runtime: &PdfiumRuntime,
    source_bytes: &[u8],
    request: &SaveRequest,
    dest_path: &Path,
) -> Result<Vec<u8>> {
    let bytes = commit_document_bytes(runtime, source_bytes, request)?;
    let file_name = dest_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("output.pdf");
    let tmp_path = dest_path.with_file_name(format!(".{file_name}.foliopdf.tmp"));
    std::fs::write(&tmp_path, &bytes)?;
    if let Err(err) = std::fs::rename(&tmp_path, dest_path) {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(FolioError::Io(err));
    }
    Ok(bytes)
}

fn rebuild_single_page(
    runtime: &PdfiumRuntime,
    src_doc: &PdfDocument<'_>,
    page_idx: usize,
    blocks: &[&EditableTextBlock],
    overlays: &[&OverlayAnnotation],
) -> Result<Vec<u8>> {
    let (flat_bytes, orig_rotation) = runtime.export_single_page_unrotated(src_doc, page_idx)?;

    // Gather content-stream strip regions from modified native text blocks + redactions.
    let mut strip_regions: Vec<Rect> = Vec::new();
    let has_redactions = overlays.iter().any(|o| o.kind == OverlayKind::Redact);

    for b in blocks {
        if b.is_modified() && b.source == TextSource::PdfNative {
            strip_regions.push(b.original_bounds);
        }
    }
    for o in overlays {
        if o.kind == OverlayKind::Redact {
            strip_regions.push(o.bounds);
        }
    }

    let working_bytes = if !strip_regions.is_empty() {
        match ContentStreamTextStripper::strip_text(&flat_bytes, &strip_regions) {
            Some((stripped, _report)) => stripped,
            None if has_redactions => return Err(FolioError::RedactionStripFailed),
            None => flat_bytes,
        }
    } else {
        flat_bytes
    };

    let mut page_doc = runtime.load_document_bytes(&working_bytes)?;
    let needs_fonts = blocks
        .iter()
        .any(|b| b.is_modified() && !b.is_deleted && !b.text.is_empty());
    let (regular_token, bold_token) = if needs_fonts {
        let regular_font_bytes = find_system_font(false, false)?;
        let bold_font_bytes =
            find_system_font(true, false).unwrap_or_else(|_| regular_font_bytes.clone());
        let reg = page_doc
            .fonts_mut()
            .load_true_type_from_bytes(&regular_font_bytes, true)
            .map_err(|e| FolioError::Pdfium(format!("Failed to load regular TTF font: {e}")))?;
        let bold = page_doc
            .fonts_mut()
            .load_true_type_from_bytes(&bold_font_bytes, true)
            .unwrap_or(reg);
        (Some(reg), Some(bold))
    } else {
        (None, None)
    };

    let mut page = page_doc
        .pages_mut()
        .get(0)
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    let page_w = page.width().value as f64;
    let page_h = page.height().value as f64;

    // Remove edited/deleted PDF annotations (reverse index order keeps indices stable).
    let mut remove_indices: Vec<usize> = blocks
        .iter()
        .filter(|b| b.is_modified() && b.source == TextSource::PdfAnnotation)
        .filter_map(|b| b.annotation_index)
        .collect();
    remove_indices.sort_unstable();
    remove_indices.dedup();
    for idx in remove_indices.into_iter().rev() {
        if let Ok(annot) = page.annotations_mut().get(idx) {
            let _ = page.annotations_mut().delete_annotation(annot);
        }
    }

    // 1. Background patches for modified OCR/Annotation blocks.
    for b in blocks {
        if b.needs_background_patch() {
            let patch = b.original_bounds.inset_by(-1.0, -1.0);
            add_filled_rect(&page_doc, &mut page, patch, b.background_color, 1.0)?;
        }
    }

    // 2. Replacement / newly added vector text blocks.
    for b in blocks {
        if !b.is_modified() || b.is_deleted || b.text.is_empty() {
            continue;
        }
        let font = if b.style.is_bold {
            bold_token.ok_or(FolioError::FontNotFound)?
        } else {
            regular_token.ok_or(FolioError::FontNotFound)?
        };
        draw_text_block(&page_doc, &mut page, b, font, page_w, page_h)?;
    }

    // 3. Overlays: highlights, shapes, ink, notes, images (stamps/signatures), redactions.
    for o in overlays {
        draw_overlay(&page_doc, &mut page, o)?;
    }

    page.regenerate_content()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    let _ = page.set_rotation(degrees_to_rotation(orig_rotation));

    page_doc
        .save_to_bytes()
        .map_err(|e| FolioError::Pdfium(e.to_string()))
}

fn draw_text_block<'a>(
    doc: &PdfDocument<'a>,
    page: &mut PdfPage<'a>,
    block: &EditableTextBlock,
    font: PdfFontToken,
    page_w: f64,
    _page_h: f64,
) -> Result<()> {
    let font_size = block.style.font_size.clamp(4.0, 144.0) as f32;
    let line_height = (font_size as f64) * block.style.line_spacing.clamp(1.0, 2.5);
    let max_width = if block.is_single_line {
        (page_w - block.bounds.x - 16.0).max(block.bounds.width).max(20.0)
    } else {
        block.bounds.width.max(20.0)
    };

    let lines = if block.is_single_line && !block.text.contains('\n') {
        vec![block.text.clone()]
    } else {
        wrap_lines(&block.text, max_width, font_size as f64)
    };

    let (r, g, b, a) = block.style.color.to_u8();
    let top_y = block.bounds.max_y();

    for (i, line) in lines.iter().enumerate() {
        if line.is_empty() {
            continue;
        }
        let mut text_obj = PdfPageTextObject::new(doc, line.as_str(), font, PdfPoints::new(font_size))
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        text_obj
            .set_fill_color(PdfColor::new(r, g, b, a))
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;

        let approx_w = estimate_line_width(line, font_size as f64);
        let x = match block.style.alignment {
            TextAlign::Left => block.bounds.x,
            TextAlign::Center => block.bounds.x + (block.bounds.width - approx_w).max(0.0) / 2.0,
            TextAlign::Right => block.bounds.x + (block.bounds.width - approx_w).max(0.0),
        };
        let baseline_y = top_y - (font_size as f64 * 0.88) - (i as f64) * line_height;
        text_obj
            .translate(PdfPoints::new(x as f32), PdfPoints::new(baseline_y as f32))
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        page.objects_mut()
            .add_text_object(text_obj)
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    }

    Ok(())
}

fn draw_overlay<'a>(
    doc: &PdfDocument<'a>,
    page: &mut PdfPage<'a>,
    o: &OverlayAnnotation,
) -> Result<()> {
    let rect = o.bounds.normalized();
    let alpha = o.opacity.clamp(0.05, 1.0);
    let sw = o.stroke_width.clamp(0.5, 24.0) as f32;

    match o.kind {
        OverlayKind::Redact => {
            add_filled_rect(doc, page, rect, RgbaColor::BLACK, 1.0)?;
        }
        OverlayKind::Highlight => {
            add_filled_rect(doc, page, rect, o.color, (alpha * 0.35).clamp(0.15, 0.5))?;
        }
        OverlayKind::Underline => {
            let y = rect.min_y();
            add_line(doc, page, rect.min_x(), y, rect.max_x(), y, o.color, sw, alpha)?;
        }
        OverlayKind::Strikeout => {
            let y = rect.min_y() + rect.height / 2.0;
            add_line(doc, page, rect.min_x(), y, rect.max_x(), y, o.color, sw, alpha)?;
        }
        OverlayKind::Rectangle => {
            add_stroked_rect(doc, page, rect, o.color, sw, alpha)?;
        }
        OverlayKind::Ellipse => {
            let (r, g, b, _) = o.color.to_u8();
            let a = (alpha * 255.0).round() as u8;
            let pdf_rect = to_pdf_rect(rect);
            let obj = PdfPagePathObject::new_ellipse(
                doc,
                pdf_rect,
                Some(PdfColor::new(r, g, b, a)),
                Some(PdfPoints::new(sw)),
                None,
            )
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
            page.objects_mut()
                .add_path_object(obj)
                .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        }
        OverlayKind::Arrow => {
            let (x0, y0, x1, y1) = if o.points.len() >= 2 {
                let p0 = o.points[0];
                let p1 = o.points[o.points.len() - 1];
                (p0.x, p0.y, p1.x, p1.y)
            } else {
                (rect.min_x(), rect.min_y(), rect.max_x(), rect.max_y())
            };
            add_line(doc, page, x0, y0, x1, y1, o.color, sw, alpha)?;
            let angle = (y1 - y0).atan2(x1 - x0);
            let head = (sw as f64 * 4.0).max(8.0);
            for offset in [0.45_f64, -0.45_f64] {
                let hx = x1 - head * (angle + offset).cos();
                let hy = y1 - head * (angle + offset).sin();
                add_line(doc, page, x1, y1, hx, hy, o.color, sw, alpha)?;
            }
        }
        OverlayKind::Ink => {
            if o.points.len() >= 2 {
                for win in o.points.windows(2) {
                    add_line(doc, page, win[0].x, win[0].y, win[1].x, win[1].y, o.color, sw, alpha)?;
                }
            }
        }
        OverlayKind::Note => {
            let note_bg = RgbaColor::rgb(1.0, 0.96, 0.62);
            add_filled_rect(doc, page, rect, note_bg, 0.95)?;
            add_stroked_rect(doc, page, rect, RgbaColor::rgb(0.82, 0.65, 0.12), 1.0, 1.0)?;
            if let Some(ref text) = o.note_text {
                if !text.trim().is_empty() {
                    if let Ok(mut annot) = page.annotations_mut().create_text_annotation(text.as_str()) {
                        let _ = annot.set_bounds(to_pdf_rect(rect));
                    }
                }
            }
        }
        OverlayKind::Image => {
            if let Some(ref b64) = o.image_png_base64 {
                let raw = BASE64
                    .decode(b64.trim())
                    .map_err(|e| FolioError::Image(format!("Invalid image base64: {e}")))?;
                let dyn_img = image::load_from_memory(&raw)
                    .map_err(|e| FolioError::Image(format!("Failed to decode image: {e}")))?;
                let mut img_obj = PdfPageImageObject::new_with_width(
                    doc,
                    &dyn_img,
                    PdfPoints::new(rect.width.max(4.0) as f32),
                )
                .map_err(|e| FolioError::Pdfium(e.to_string()))?;
                // Scale vertically to exact requested height when user resized freely.
                let cur_h = img_obj
                    .bounds()
                    .map(|b| (b.top().value - b.bottom().value).abs())
                    .unwrap_or(rect.height as f32);
                if cur_h > 0.1 && (cur_h - rect.height as f32).abs() > 0.5 {
                    let sy = (rect.height as f32 / cur_h).max(0.05);
                    let _ = img_obj.scale(1.0, sy);
                }
                img_obj
                    .translate(PdfPoints::new(rect.min_x() as f32), PdfPoints::new(rect.min_y() as f32))
                    .map_err(|e| FolioError::Pdfium(e.to_string()))?;
                page.objects_mut()
                    .add_image_object(img_obj)
                    .map_err(|e| FolioError::Pdfium(e.to_string()))?;
            }
        }
    }
    Ok(())
}

fn add_filled_rect<'a>(
    doc: &PdfDocument<'a>,
    page: &mut PdfPage<'a>,
    rect: Rect,
    color: RgbaColor,
    alpha: f64,
) -> Result<()> {
    let n = rect.normalized();
    let (r, g, b, _) = color.to_u8();
    let a = (alpha.clamp(0.0, 1.0) * 255.0).round() as u8;
    let fill = PdfColor::new(r, g, b, a);
    let mut obj = PdfPagePathObject::new(
        doc,
        PdfPoints::new(n.min_x() as f32),
        PdfPoints::new(n.min_y() as f32),
        None,
        None,
        Some(fill),
    )
    .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.line_to(PdfPoints::new(n.max_x() as f32), PdfPoints::new(n.min_y() as f32))
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.line_to(PdfPoints::new(n.max_x() as f32), PdfPoints::new(n.max_y() as f32))
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.line_to(PdfPoints::new(n.min_x() as f32), PdfPoints::new(n.max_y() as f32))
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.close_path()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    page.objects_mut()
        .add_path_object(obj)
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    Ok(())
}

fn add_stroked_rect<'a>(
    doc: &PdfDocument<'a>,
    page: &mut PdfPage<'a>,
    rect: Rect,
    color: RgbaColor,
    stroke_width: f32,
    alpha: f64,
) -> Result<()> {
    let n = rect.normalized();
    let (r, g, b, _) = color.to_u8();
    let a = (alpha.clamp(0.0, 1.0) * 255.0).round() as u8;
    let stroke = PdfColor::new(r, g, b, a);
    let mut obj = PdfPagePathObject::new(
        doc,
        PdfPoints::new(n.min_x() as f32),
        PdfPoints::new(n.min_y() as f32),
        Some(stroke),
        Some(PdfPoints::new(stroke_width)),
        None,
    )
    .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.line_to(PdfPoints::new(n.max_x() as f32), PdfPoints::new(n.min_y() as f32))
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.line_to(PdfPoints::new(n.max_x() as f32), PdfPoints::new(n.max_y() as f32))
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.line_to(PdfPoints::new(n.min_x() as f32), PdfPoints::new(n.max_y() as f32))
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    obj.close_path()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    page.objects_mut()
        .add_path_object(obj)
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn add_line<'a>(
    doc: &PdfDocument<'a>,
    page: &mut PdfPage<'a>,
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
    color: RgbaColor,
    stroke_width: f32,
    alpha: f64,
) -> Result<()> {
    let (r, g, b, _) = color.to_u8();
    let a = (alpha.clamp(0.0, 1.0) * 255.0).round() as u8;
    let obj = PdfPagePathObject::new_line(
        doc,
        PdfPoints::new(x0 as f32),
        PdfPoints::new(y0 as f32),
        PdfPoints::new(x1 as f32),
        PdfPoints::new(y1 as f32),
        PdfColor::new(r, g, b, a),
        PdfPoints::new(stroke_width),
    )
    .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    page.objects_mut()
        .add_path_object(obj)
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    Ok(())
}

fn to_pdf_rect(rect: Rect) -> PdfRect {
    let n = rect.normalized();
    PdfRect::new(
        PdfPoints::new(n.min_y() as f32),
        PdfPoints::new(n.min_x() as f32),
        PdfPoints::new(n.max_y() as f32),
        PdfPoints::new(n.max_x() as f32),
    )
}

fn wrap_lines(text: &str, max_width: f64, font_size: f64) -> Vec<String> {
    let mut result = Vec::new();
    for para in text.split('\n') {
        if para.is_empty() {
            result.push(String::new());
            continue;
        }
        let mut current = String::new();
        let mut current_w = 0.0;
        for ch in para.chars() {
            let cw = approx_char_width(ch, font_size);
            if !current.is_empty() && current_w + cw > max_width {
                result.push(current);
                current = String::new();
                current_w = 0.0;
            }
            current.push(ch);
            current_w += cw;
        }
        if !current.is_empty() {
            result.push(current);
        }
    }
    result
}

fn estimate_line_width(line: &str, font_size: f64) -> f64 {
    line.chars().map(|c| approx_char_width(c, font_size)).sum()
}

fn approx_char_width(ch: char, font_size: f64) -> f64 {
    if ch.is_ascii() {
        if ch == ' ' {
            font_size * 0.28
        } else {
            font_size * 0.56
        }
    } else {
        font_size * 0.96
    }
}
