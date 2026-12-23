use pdfium_render::prelude::*;
use serde::{Deserialize, Serialize};

use crate::error::{FolioError, Result};
use crate::models::{DocumentMetadata, PageInfo, Rect, SearchMatch};
use crate::pdf::engine::{degrees_to_rotation, rotation_to_degrees, PdfiumRuntime};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "camelCase")]
pub enum PageOperation {
    RotateLeft { page_index: usize },
    RotateRight { page_index: usize },
    InsertBlank { at_index: usize, width: Option<f64>, height: Option<f64> },
    Duplicate { page_index: usize },
    Delete { page_index: usize },
    Reorder { from_index: usize, to_index: usize },
}

pub fn create_blank_pdf(runtime: &PdfiumRuntime, width: f64, height: f64) -> Result<Vec<u8>> {
    let mut doc = runtime
        .inner()
        .create_new_pdf()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    doc.pages_mut()
        .create_page_at_end(PdfPagePaperSize::Custom(
            PdfPoints::new(width.max(72.0) as f32),
            PdfPoints::new(height.max(72.0) as f32),
        ))
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    doc.save_to_bytes()
        .map_err(|e| FolioError::Pdfium(e.to_string()))
}

pub fn list_pages(runtime: &PdfiumRuntime, pdf_bytes: &[u8]) -> Result<Vec<PageInfo>> {
    let doc = runtime.load_document_bytes(pdf_bytes)?;
    let mut pages = Vec::new();
    for (idx, page) in doc.pages().iter().enumerate() {
        pages.push(PageInfo {
            index: idx,
            width: page.width().value as f64,
            height: page.height().value as f64,
            rotation: rotation_to_degrees(page.rotation().unwrap_or(PdfPageRenderRotation::None)),
        });
    }
    Ok(pages)
}

pub fn get_document_metadata(runtime: &PdfiumRuntime, pdf_bytes: &[u8]) -> Result<DocumentMetadata> {
    let doc = runtime.load_document_bytes(pdf_bytes)?;
    let meta = doc.metadata();
    let get = |tag: PdfDocumentMetadataTagType| {
        meta.get(tag).map(|t| t.value().to_string()).unwrap_or_default()
    };
    Ok(DocumentMetadata {
        title: get(PdfDocumentMetadataTagType::Title),
        author: get(PdfDocumentMetadataTagType::Author),
        subject: get(PdfDocumentMetadataTagType::Subject),
        keywords: get(PdfDocumentMetadataTagType::Keywords),
    })
}

pub fn apply_page_operation(
    runtime: &PdfiumRuntime,
    pdf_bytes: &[u8],
    op: PageOperation,
) -> Result<Vec<u8>> {
    let src = runtime.load_document_bytes(pdf_bytes)?;
    let count = src.pages().len() as usize;

    let mut out = runtime
        .inner()
        .create_new_pdf()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;

    match op {
        PageOperation::RotateLeft { page_index } => {
            if page_index >= count {
                return Err(FolioError::PageOutOfBounds(page_index, count));
            }
            copy_all_pages(&src, &mut out)?;
            if let Ok(mut page) = out.pages_mut().get(page_index as u16) {
                let deg = rotation_to_degrees(page.rotation().unwrap_or(PdfPageRenderRotation::None));
                let _ = page.set_rotation(degrees_to_rotation(deg - 90));
            }
        }
        PageOperation::RotateRight { page_index } => {
            if page_index >= count {
                return Err(FolioError::PageOutOfBounds(page_index, count));
            }
            copy_all_pages(&src, &mut out)?;
            if let Ok(mut page) = out.pages_mut().get(page_index as u16) {
                let deg = rotation_to_degrees(page.rotation().unwrap_or(PdfPageRenderRotation::None));
                let _ = page.set_rotation(degrees_to_rotation(deg + 90));
            }
        }
        PageOperation::InsertBlank {
            at_index,
            width,
            height,
        } => {
            let insert_at = at_index.min(count);
            let w = width.unwrap_or(595.28) as f32; // A4 default
            let h = height.unwrap_or(841.89) as f32;
            copy_all_pages(&src, &mut out)?;
            out.pages_mut()
                .create_page_at_index(PdfPagePaperSize::Custom(PdfPoints::new(w), PdfPoints::new(h)), insert_at as u16)
                .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        }
        PageOperation::Duplicate { page_index } => {
            if page_index >= count {
                return Err(FolioError::PageOutOfBounds(page_index, count));
            }
            copy_all_pages(&src, &mut out)?;
            out.pages_mut()
                .copy_page_from_document(&src, page_index as u16, (page_index + 1) as u16)
                .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        }
        PageOperation::Delete { page_index } => {
            if page_index >= count {
                return Err(FolioError::PageOutOfBounds(page_index, count));
            }
            if count <= 1 {
                return Err(FolioError::InvalidPdf(
                    "Cannot delete the last remaining page.".to_string(),
                ));
            }
            let mut dst_idx = 0u16;
            for i in 0..count {
                if i == page_index {
                    continue;
                }
                out.pages_mut()
                    .copy_page_from_document(&src, i as u16, dst_idx)
                    .map_err(|e| FolioError::Pdfium(e.to_string()))?;
                dst_idx += 1;
            }
        }
        PageOperation::Reorder {
            from_index,
            to_index,
        } => {
            if from_index >= count || to_index >= count {
                return Err(FolioError::PageOutOfBounds(from_index.max(to_index), count));
            }
            let mut order: Vec<usize> = (0..count).collect();
            let item = order.remove(from_index);
            order.insert(to_index, item);
            for (dst_idx, src_idx) in order.into_iter().enumerate() {
                out.pages_mut()
                    .copy_page_from_document(&src, src_idx as u16, dst_idx as u16)
                    .map_err(|e| FolioError::Pdfium(e.to_string()))?;
            }
        }
    }

    out.save_to_bytes()
        .map_err(|e| FolioError::Pdfium(e.to_string()))
}

pub fn merge_pdfs(
    runtime: &PdfiumRuntime,
    base_bytes: &[u8],
    append_bytes: &[u8],
) -> Result<Vec<u8>> {
    let base = runtime.load_document_bytes(base_bytes)?;
    let extra = runtime.load_document_bytes(append_bytes)?;
    let mut out = runtime
        .inner()
        .create_new_pdf()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    copy_all_pages(&base, &mut out)?;
    let start = out.pages().len();
    for i in 0..extra.pages().len() {
        out.pages_mut()
            .copy_page_from_document(&extra, i, start + i)
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    }
    out.save_to_bytes()
        .map_err(|e| FolioError::Pdfium(e.to_string()))
}

pub fn extract_pages_to_pdf(
    runtime: &PdfiumRuntime,
    pdf_bytes: &[u8],
    page_indices: &[usize],
) -> Result<Vec<u8>> {
    if page_indices.is_empty() {
        return Err(FolioError::InvalidPdf("No pages selected to extract.".to_string()));
    }
    let src = runtime.load_document_bytes(pdf_bytes)?;
    let count = src.pages().len() as usize;
    let mut out = runtime
        .inner()
        .create_new_pdf()
        .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    for (dst_idx, &src_idx) in page_indices.iter().enumerate() {
        if src_idx >= count {
            return Err(FolioError::PageOutOfBounds(src_idx, count));
        }
        out.pages_mut()
            .copy_page_from_document(&src, src_idx as u16, dst_idx as u16)
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    }
    out.save_to_bytes()
        .map_err(|e| FolioError::Pdfium(e.to_string()))
}

pub fn search_document(
    runtime: &PdfiumRuntime,
    pdf_bytes: &[u8],
    query: &str,
) -> Result<Vec<SearchMatch>> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    let needle = trimmed.to_lowercase();
    let doc = runtime.load_document_bytes(pdf_bytes)?;
    let mut matches = Vec::new();

    for (page_idx, page) in doc.pages().iter().enumerate() {
        let Ok(text_page) = page.text() else {
            continue;
        };
        let options = PdfSearchOptions::new();
        let Ok(search) = text_page.search(trimmed, &options) else {
            continue;
        };
        for segs in search.iter(PdfSearchDirection::SearchForward) {
            let mut rect: Option<Rect> = None;
            let mut snippet = String::new();
            for seg in segs.iter() {
                snippet.push_str(&seg.text());
                let r = seg.bounds();
                let m = Rect::new(
                    r.left().value as f64,
                    r.bottom().value as f64,
                    (r.right().value - r.left().value).abs() as f64,
                    (r.top().value - r.bottom().value).abs() as f64,
                );
                rect = Some(match rect {
                    Some(existing) => existing.union(&m),
                    None => m,
                });
            }
            if let Some(bounds) = rect {
                matches.push(SearchMatch {
                    page_index: page_idx,
                    snippet: if snippet.trim().is_empty() {
                        needle.clone()
                    } else {
                        snippet
                    },
                    bounds,
                });
            }
        }
    }

    Ok(matches)
}

/// Applies document metadata (`Title`, `Author`, `Subject`, `Keywords`) using `lopdf`.
pub fn write_metadata_with_lopdf(pdf_bytes: &[u8], meta: &DocumentMetadata) -> Vec<u8> {
    let Ok(mut doc) = lopdf::Document::load_mem(pdf_bytes) else {
        return pdf_bytes.to_vec();
    };
    let info_id = if let Ok(existing) = doc.trailer.get(b"Info").and_then(|o| o.as_reference()) {
        existing
    } else {
        let id = doc.add_object(lopdf::Object::Dictionary(lopdf::Dictionary::new()));
        doc.trailer.set("Info", lopdf::Object::Reference(id));
        id
    };
    if let Ok(dict) = doc.get_dictionary_mut(info_id) {
        let set_field = |d: &mut lopdf::Dictionary, key: &str, val: &str| {
            d.set(key, lopdf::Object::string_literal(val.as_bytes().to_vec()));
        };
        set_field(dict, "Title", &meta.title);
        set_field(dict, "Author", &meta.author);
        set_field(dict, "Subject", &meta.subject);
        set_field(dict, "Keywords", &meta.keywords);
    }
    let mut out = Vec::new();
    if doc.save_to(&mut out).is_ok() {
        out
    } else {
        pdf_bytes.to_vec()
    }
}

fn copy_all_pages(src: &PdfDocument<'_>, dst: &mut PdfDocument<'_>) -> Result<()> {
    for i in 0..src.pages().len() {
        dst.pages_mut()
            .copy_page_from_document(src, i, i)
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
    }
    Ok(())
}
