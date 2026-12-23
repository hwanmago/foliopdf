use std::path::{Path, PathBuf};

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use foliopdf_core::ocr::{
    create_region_edit_block, default_ocr_provider, merge_ocr_blocks, recognize_page_blocks,
};
use foliopdf_core::pdf::page_ops::{
    apply_page_operation, create_blank_pdf, extract_pages_to_pdf, get_document_metadata,
    list_pages, merge_pdfs, search_document as core_search, PageOperation,
};
use foliopdf_core::pdf::serializer::commit_and_save_pdf;
use foliopdf_core::stamp::{
    remove_light_background, render_korean_stamp_png, SignatureStore, StampStore,
};
use foliopdf_core::{
    DocumentMetadata, EditableTextBlock, PageInfo, Rect, RenderPageResult, RgbaColor,
    SaveRequest, SavedSignature, SavedStamp, SearchMatch, StampShape,
};
use serde::Serialize;
use tauri::{AppHandle, Manager, State};

use crate::{AppState, DocumentState};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentSummary {
    pub file_path: Option<String>,
    pub file_name: String,
    pub pages: Vec<PageInfo>,
    pub metadata: DocumentMetadata,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OcrStatus {
    pub available: bool,
    pub languages: Vec<String>,
}

fn app_data_dir(app: &AppHandle) -> Result<PathBuf, String> {
    app.path()
        .app_data_dir()
        .map_err(|e| format!("Failed to resolve app data directory: {e}"))
}

fn summarize(state: &AppState, doc: &DocumentState) -> Result<DocumentSummary, String> {
    let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
    let pages = list_pages(&runtime, &doc.pdf_bytes).map_err(|e| e.to_string())?;
    Ok(DocumentSummary {
        file_path: doc.file_path.clone(),
        file_name: doc.file_name.clone(),
        pages,
        metadata: doc.metadata.clone(),
    })
}

fn with_doc_bytes<T, F>(state: &AppState, f: F) -> Result<T, String>
where
    F: FnOnce(&[u8]) -> Result<T, String>,
{
    let guard = state.doc.lock().map_err(|_| "State lock poisoned".to_string())?;
    let doc = guard
        .as_ref()
        .ok_or_else(|| "No PDF document is currently open.".to_string())?;
    f(&doc.pdf_bytes)
}

#[tauri::command]
pub fn get_initial_file_arg() -> Option<String> {
    std::env::args()
        .skip(1)
        .find(|arg| arg.to_lowercase().ends_with(".pdf") && Path::new(arg).is_file())
}

#[tauri::command]
pub fn open_document(state: State<'_, AppState>, path: String) -> Result<DocumentSummary, String> {
    let bytes = std::fs::read(&path).map_err(|e| format!("Failed to read PDF: {e}"))?;
    let metadata = {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        get_document_metadata(&runtime, &bytes).map_err(|e| e.to_string())?
    };
    let file_name = Path::new(&path)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("Document.pdf")
        .to_string();

    let doc_state = DocumentState {
        file_path: Some(path),
        file_name,
        pdf_bytes: bytes,
        metadata,
    };
    let summary = summarize(&state, &doc_state)?;
    let mut guard = state.doc.lock().map_err(|_| "State lock poisoned".to_string())?;
    *guard = Some(doc_state);
    Ok(summary)
}

#[tauri::command]
pub fn new_blank_document(state: State<'_, AppState>) -> Result<DocumentSummary, String> {
    let bytes = {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        create_blank_pdf(&runtime, 595.28, 841.89).map_err(|e| e.to_string())?
    };
    let doc_state = DocumentState {
        file_path: None,
        file_name: "Untitled.pdf".to_string(),
        pdf_bytes: bytes,
        metadata: DocumentMetadata::default(),
    };
    let summary = summarize(&state, &doc_state)?;
    let mut guard = state.doc.lock().map_err(|_| "State lock poisoned".to_string())?;
    *guard = Some(doc_state);
    Ok(summary)
}

#[tauri::command]
pub fn render_page(
    state: State<'_, AppState>,
    page_index: usize,
    scale: f32,
) -> Result<RenderPageResult, String> {
    with_doc_bytes(&state, |bytes| {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        runtime
            .render_page_result(bytes, page_index, scale)
            .map_err(|e| e.to_string())
    })
}

#[tauri::command]
pub fn extract_page_blocks(
    state: State<'_, AppState>,
    page_index: usize,
) -> Result<Vec<EditableTextBlock>, String> {
    with_doc_bytes(&state, |bytes| {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        foliopdf_core::pdf::extract_page_text_blocks(&runtime, bytes, page_index)
            .map_err(|e| e.to_string())
    })
}

#[tauri::command]
pub fn get_ocr_status() -> OcrStatus {
    let provider = default_ocr_provider();
    OcrStatus {
        available: provider.is_available(),
        languages: provider.recognized_languages(),
    }
}

#[tauri::command]
pub async fn run_page_ocr(
    app: AppHandle,
    page_index: usize,
    existing_blocks: Vec<EditableTextBlock>,
) -> Result<Vec<EditableTextBlock>, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
        let provider = default_ocr_provider();
        with_doc_bytes(&state, |bytes| {
            let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
            let ocr_blocks =
                recognize_page_blocks(&runtime, provider.as_ref(), bytes, page_index)
                    .map_err(|e| e.to_string())?;
            Ok(merge_ocr_blocks(&existing_blocks, ocr_blocks))
        })
    })
    .await
    .map_err(|e| format!("OCR task failed: {e}"))?
}

#[tauri::command]
pub async fn ocr_drag_region(
    app: AppHandle,
    page_index: usize,
    region: Rect,
) -> Result<EditableTextBlock, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
        let provider = default_ocr_provider();
        with_doc_bytes(&state, |bytes| {
            let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
            create_region_edit_block(&runtime, provider.as_ref(), bytes, page_index, region)
                .map_err(|e| e.to_string())
        })
    })
    .await
    .map_err(|e| format!("OCR region task failed: {e}"))?
}

#[tauri::command]
pub fn save_document(
    state: State<'_, AppState>,
    path: String,
    request: SaveRequest,
) -> Result<DocumentSummary, String> {
    let mut guard = state.doc.lock().map_err(|_| "State lock poisoned".to_string())?;
    let doc = guard
        .as_mut()
        .ok_or_else(|| "No PDF document is currently open.".to_string())?;

    let saved_bytes = {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        commit_and_save_pdf(&runtime, &doc.pdf_bytes, &request, Path::new(&path))
            .map_err(|e| e.to_string())?
    };

    doc.pdf_bytes = saved_bytes;
    doc.file_path = Some(path.clone());
    doc.file_name = Path::new(&path)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("Document.pdf")
        .to_string();
    if let Some(meta) = request.metadata {
        doc.metadata = meta;
    }

    summarize(&state, doc)
}

#[tauri::command]
pub fn page_operation(
    state: State<'_, AppState>,
    operation: PageOperation,
) -> Result<DocumentSummary, String> {
    let mut guard = state.doc.lock().map_err(|_| "State lock poisoned".to_string())?;
    let doc = guard
        .as_mut()
        .ok_or_else(|| "No PDF document is currently open.".to_string())?;
    doc.pdf_bytes = {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        apply_page_operation(&runtime, &doc.pdf_bytes, operation).map_err(|e| e.to_string())?
    };
    summarize(&state, doc)
}

#[tauri::command]
pub fn merge_pdf_file(
    state: State<'_, AppState>,
    path: String,
) -> Result<DocumentSummary, String> {
    let extra_bytes = std::fs::read(&path).map_err(|e| format!("Failed to read PDF to merge: {e}"))?;
    let mut guard = state.doc.lock().map_err(|_| "State lock poisoned".to_string())?;
    let doc = guard
        .as_mut()
        .ok_or_else(|| "No PDF document is currently open.".to_string())?;
    doc.pdf_bytes = {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        merge_pdfs(&runtime, &doc.pdf_bytes, &extra_bytes).map_err(|e| e.to_string())?
    };
    summarize(&state, doc)
}

#[tauri::command]
pub fn extract_pages_to_file(
    state: State<'_, AppState>,
    page_indices: Vec<usize>,
    dest_path: String,
) -> Result<(), String> {
    let extracted = with_doc_bytes(&state, |bytes| {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        extract_pages_to_pdf(&runtime, bytes, &page_indices).map_err(|e| e.to_string())
    })?;
    std::fs::write(&dest_path, extracted).map_err(|e| format!("Failed to write extracted PDF: {e}"))
}

#[tauri::command]
pub fn search_document(
    state: State<'_, AppState>,
    query: String,
) -> Result<Vec<SearchMatch>, String> {
    with_doc_bytes(&state, |bytes| {
        let runtime = state.runtime.lock().map_err(|_| "PDFium lock poisoned".to_string())?;
        core_search(&runtime, bytes, &query).map_err(|e| e.to_string())
    })
}

#[tauri::command]
pub fn list_signatures(app: AppHandle) -> Result<Vec<SavedSignature>, String> {
    SignatureStore::new(&app_data_dir(&app)?)
        .list()
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn save_signature(
    app: AppHandle,
    name: String,
    png_base64: String,
) -> Result<SavedSignature, String> {
    let bytes = BASE64
        .decode(png_base64.trim())
        .map_err(|e| format!("Invalid PNG base64: {e}"))?;
    SignatureStore::new(&app_data_dir(&app)?)
        .save(&name, &bytes)
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn delete_signature(app: AppHandle, id: String) -> Result<(), String> {
    SignatureStore::new(&app_data_dir(&app)?)
        .delete(&id)
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn list_stamps(app: AppHandle) -> Result<Vec<SavedStamp>, String> {
    StampStore::new(&app_data_dir(&app)?)
        .list()
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn import_stamp(
    app: AppHandle,
    name: String,
    path: String,
    remove_bg: bool,
    sensitivity: f64,
) -> Result<SavedStamp, String> {
    let raw = std::fs::read(&path).map_err(|e| format!("Failed to read image file: {e}"))?;
    let processed = if remove_bg {
        remove_light_background(&raw, sensitivity).map_err(|e| e.to_string())?
    } else {
        let img = image::load_from_memory(&raw).map_err(|e| format!("Invalid image: {e}"))?;
        let mut out = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png)
            .map_err(|e| format!("Failed to encode PNG: {e}"))?;
        out
    };
    StampStore::new(&app_data_dir(&app)?)
        .save(&name, &processed)
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn preview_remove_bg(
    path: String,
    remove_bg: bool,
    sensitivity: f64,
) -> Result<String, String> {
    let raw = std::fs::read(&path).map_err(|e| format!("Failed to read image file: {e}"))?;
    let bytes = if remove_bg {
        remove_light_background(&raw, sensitivity).map_err(|e| e.to_string())?
    } else {
        let img = image::load_from_memory(&raw).map_err(|e| format!("Invalid image: {e}"))?;
        let mut out = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png)
            .map_err(|e| format!("Failed to encode PNG: {e}"))?;
        out
    };
    Ok(BASE64.encode(bytes))
}

#[tauri::command]
pub fn remove_bg_image_b64(png_base64: String, sensitivity: f64) -> Result<String, String> {
    let raw = BASE64
        .decode(png_base64.trim())
        .map_err(|e| format!("Invalid base64: {e}"))?;
    let cleaned = remove_light_background(&raw, sensitivity).map_err(|e| e.to_string())?;
    Ok(BASE64.encode(cleaned))
}

#[tauri::command]
pub fn generate_korean_stamp(
    name: String,
    shape: StampShape,
    color: RgbaColor,
) -> Result<String, String> {
    let png = render_korean_stamp_png(&name, shape, color, 256).map_err(|e| e.to_string())?;
    Ok(BASE64.encode(png))
}

#[tauri::command]
pub fn save_generated_stamp(
    app: AppHandle,
    name: String,
    shape: StampShape,
    color: RgbaColor,
) -> Result<SavedStamp, String> {
    let png = render_korean_stamp_png(&name, shape, color, 256).map_err(|e| e.to_string())?;
    StampStore::new(&app_data_dir(&app)?)
        .save(&name, &png)
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn rename_stamp(app: AppHandle, id: String, new_name: String) -> Result<(), String> {
    StampStore::new(&app_data_dir(&app)?)
        .rename(&id, &new_name)
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub fn delete_stamp(app: AppHandle, id: String) -> Result<(), String> {
    StampStore::new(&app_data_dir(&app)?)
        .delete(&id)
        .map_err(|e| e.to_string())
}
