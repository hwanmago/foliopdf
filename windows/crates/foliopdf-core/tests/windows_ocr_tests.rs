#![cfg(target_os = "windows")]

use foliopdf_core::font::find_system_font;
use foliopdf_core::ocr::{default_ocr_provider, recognize_page_blocks};
use foliopdf_core::pdf::engine::PdfiumRuntime;
use pdfium_render::prelude::*;

#[test]
fn windows_ocr_provider_initializes_and_runs_smoke_test() {
    let provider = default_ocr_provider();
    let langs = provider.recognized_languages();
    println!("Windows OCR installed languages: {langs:?}");

    if !provider.is_available() {
        println!("No Windows OCR language pack installed on this runner; skipping recognition assertion.");
        return;
    }

    let runtime = PdfiumRuntime::bind().expect("bind pdfium");
    let mut doc = runtime.inner().create_new_pdf().expect("new pdf");
    let font_bytes = find_system_font(false, false).expect("windows font");
    let font = doc
        .fonts_mut()
        .load_true_type_from_bytes(&font_bytes, true)
        .expect("load font");
    let mut page = doc
        .pages_mut()
        .create_page_at_end(PdfPagePaperSize::a4())
        .expect("page");
    let mut text = PdfPageTextObject::new(&doc, "HELLO FOLIO 2026", font, PdfPoints::new(28.0)).expect("text");
    text.translate(PdfPoints::new(72.0), PdfPoints::new(700.0)).expect("move");
    page.objects_mut().add_text_object(text).expect("add");
    page.regenerate_content().expect("regen");
    let bytes = doc.save_to_bytes().expect("save");

    let blocks = recognize_page_blocks(&runtime, provider.as_ref(), &bytes, 0).expect("ocr run");
    println!("Recognized OCR blocks: {:?}", blocks.iter().map(|b| &b.text).collect::<Vec<_>>());
    if langs.iter().any(|l| l.starts_with("en") || l.starts_with("ko")) {
        assert!(!blocks.is_empty(), "expected at least one recognized line on rendered PDF");
    }
}
