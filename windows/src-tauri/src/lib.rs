mod commands;

use std::sync::Mutex;

use foliopdf_core::pdf::engine::PdfiumRuntime;
use foliopdf_core::DocumentMetadata;

pub struct DocumentState {
    pub file_path: Option<String>,
    pub file_name: String,
    pub pdf_bytes: Vec<u8>,
    pub metadata: DocumentMetadata,
}

pub struct AppState {
    pub runtime: Mutex<PdfiumRuntime>,
    pub doc: Mutex<Option<DocumentState>>,
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let runtime = PdfiumRuntime::bind().expect("Failed to load PDFium library");
    let state = AppState {
        runtime: Mutex::new(runtime),
        doc: Mutex::new(None),
    };

    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(state)
        .invoke_handler(tauri::generate_handler![
            commands::get_initial_file_arg,
            commands::open_document,
            commands::new_blank_document,
            commands::render_page,
            commands::extract_page_blocks,
            commands::run_page_ocr,
            commands::ocr_drag_region,
            commands::save_document,
            commands::page_operation,
            commands::merge_pdf_file,
            commands::extract_pages_to_file,
            commands::search_document,
            commands::get_ocr_status,
            commands::list_signatures,
            commands::save_signature,
            commands::delete_signature,
            commands::list_stamps,
            commands::import_stamp,
            commands::preview_remove_bg,
            commands::remove_bg_image_b64,
            commands::generate_korean_stamp,
            commands::save_generated_stamp,
            commands::rename_stamp,
            commands::delete_stamp,
        ])
        .run(tauri::generate_context!())
        .expect("Error while running FolioPDF");
}
