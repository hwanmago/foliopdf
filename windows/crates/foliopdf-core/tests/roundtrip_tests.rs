use foliopdf_core::error::FolioError;
use foliopdf_core::font::find_system_font;
use foliopdf_core::models::{
    DocumentMetadata, OverlayAnnotation, OverlayKind, RgbaColor, SaveRequest,
};
use foliopdf_core::pdf::engine::PdfiumRuntime;
use foliopdf_core::pdf::extractor::extract_page_text_blocks;
use foliopdf_core::pdf::page_ops::{
    apply_page_operation, create_blank_pdf, extract_pages_to_pdf, get_document_metadata,
    list_pages, merge_pdfs, search_document, PageOperation,
};
use foliopdf_core::pdf::serializer::commit_document_bytes;
use pdfium_render::prelude::*;

fn make_sample_pdf(runtime: &PdfiumRuntime, lines: &[(&str, f32, f32)], rotation_deg: i32) -> Vec<u8> {
    let mut doc = runtime.inner().create_new_pdf().expect("create pdf");
    let font_bytes = find_system_font(false, false).expect("system korean font");
    let font = doc
        .fonts_mut()
        .load_true_type_from_bytes(&font_bytes, true)
        .expect("load ttf font");

    let mut page = doc
        .pages_mut()
        .create_page_at_end(PdfPagePaperSize::a4())
        .expect("create page");
    for (text, x, y) in lines {
        let mut obj = PdfPageTextObject::new(&doc, *text, font, PdfPoints::new(14.0)).expect("text obj");
        obj.translate(PdfPoints::new(*x), PdfPoints::new(*y)).expect("translate");
        page.objects_mut().add_text_object(obj).expect("add text");
    }
    page.regenerate_content().expect("regen");
    if rotation_deg != 0 {
        let rot = match rotation_deg {
            90 => PdfPageRenderRotation::Degrees90,
            180 => PdfPageRenderRotation::Degrees180,
            270 => PdfPageRenderRotation::Degrees270,
            _ => PdfPageRenderRotation::None,
        };
        let _ = page.set_rotation(rot);
    }
    doc.save_to_bytes().expect("save pdf")
}

fn full_page_text(runtime: &PdfiumRuntime, bytes: &[u8], page_idx: usize) -> String {
    let doc = runtime.load_document_bytes(bytes).expect("open pdf");
    let page = doc.pages().get(page_idx as u16).expect("get page");
    let text_page = page.text().expect("text");
    let text: String = text_page
        .chars()
        .iter()
        .filter_map(|c| c.unicode_char())
        .collect();
    text
}

#[test]
fn korean_and_english_in_place_replacement_leaves_no_ghost_text() {
    let runtime = PdfiumRuntime::bind().expect("bind pdfium");
    let pdf = make_sample_pdf(
        &runtime,
        &[("2025년 2월 15일", 60.0, 720.0), ("Hello FolioPDF", 60.0, 680.0)],
        0,
    );

    let mut blocks = extract_page_text_blocks(&runtime, &pdf, 0).expect("extract blocks");
    assert!(blocks.len() >= 2, "expected at least 2 extracted lines, got {:?}", blocks.iter().map(|b| &b.text).collect::<Vec<_>>());

    for b in &mut blocks {
        if b.text.contains("2025년") {
            b.text = "2026년 12월 23일".to_string();
        } else if b.text.contains("Hello") {
            b.text = "Updated Windows".to_string();
        }
    }

    let req = SaveRequest {
        text_blocks: blocks,
        overlays: Vec::new(),
        metadata: Some(DocumentMetadata {
            title: "FolioPDF Test".into(),
            author: "Tester".into(),
            subject: "RoundTrip".into(),
            keywords: "pdf,korean".into(),
        }),
    };

    let saved = commit_document_bytes(&runtime, &pdf, &req).expect("commit save");
    let reopened = full_page_text(&runtime, &saved, 0);
    assert!(reopened.contains("2026년 12월 23일"), "missing updated Korean date in: {reopened}");
    assert!(reopened.contains("Updated Windows"), "missing updated English text in: {reopened}");
    assert!(!reopened.contains("2025년 2월 15일"), "ghost old Korean date remained in: {reopened}");
    assert!(!reopened.contains("Hello FolioPDF"), "ghost old English text remained in: {reopened}");

    let meta = get_document_metadata(&runtime, &saved).expect("read metadata");
    assert_eq!(meta.title, "FolioPDF Test");
    assert_eq!(meta.author, "Tester");

    // Repeated save cycle
    let mut blocks2 = extract_page_text_blocks(&runtime, &saved, 0).expect("re-extract");
    for b in &mut blocks2 {
        if b.text.contains("Updated Windows") {
            b.style.is_bold = true;
            b.style.color = RgbaColor::RED;
        }
    }
    let saved2 = commit_document_bytes(
        &runtime,
        &saved,
        &SaveRequest {
            text_blocks: blocks2,
            overlays: Vec::new(),
            metadata: None,
        },
    )
    .expect("second save");
    let reopened2 = full_page_text(&runtime, &saved2, 0);
    assert!(reopened2.contains("Updated Windows"));
    assert!(reopened2.contains("2026년 12월 23일"));
}

#[test]
fn permanent_redaction_strips_secret_and_preserves_rotation() {
    let runtime = PdfiumRuntime::bind().expect("bind pdfium");
    let pdf = make_sample_pdf(
        &runtime,
        &[("PUBLIC_HEADER", 60.0, 740.0), ("TOP_SECRET_999", 60.0, 620.0)],
        90,
    );

    let blocks = extract_page_text_blocks(&runtime, &pdf, 0).expect("extract");
    let secret = blocks
        .iter()
        .find(|b| b.text.contains("TOP_SECRET_999"))
        .expect("should find secret block");

    let req = SaveRequest {
        text_blocks: Vec::new(),
        overlays: vec![OverlayAnnotation {
            id: "redact-1".into(),
            page_index: 0,
            kind: OverlayKind::Redact,
            bounds: secret.bounds,
            color: RgbaColor::BLACK,
            stroke_width: 0.0,
            opacity: 1.0,
            points: Vec::new(),
            note_text: None,
            image_png_base64: None,
        }],
        metadata: None,
    };

    let saved = commit_document_bytes(&runtime, &pdf, &req).expect("redact save");
    let pages = list_pages(&runtime, &saved).expect("list pages");
    assert_eq!(pages[0].rotation, 90, "page rotation must be preserved after redaction");

    let text = full_page_text(&runtime, &saved, 0);
    assert!(text.contains("PUBLIC_HEADER"), "public header should remain: {text}");
    assert!(!text.contains("TOP_SECRET_999"), "redacted secret must be gone: {text}");
}

#[test]
fn page_operations_and_search_work_end_to_end() {
    let runtime = PdfiumRuntime::bind().expect("bind pdfium");
    let base = make_sample_pdf(&runtime, &[("Alpha Page", 60.0, 700.0)], 0);
    let extra = create_blank_pdf(&runtime, 595.28, 841.89).expect("blank");

    let merged = merge_pdfs(&runtime, &base, &extra).expect("merge");
    assert_eq!(list_pages(&runtime, &merged).unwrap().len(), 2);

    let dup = apply_page_operation(&runtime, &merged, PageOperation::Duplicate { page_index: 0 }).unwrap();
    assert_eq!(list_pages(&runtime, &dup).unwrap().len(), 3);

    let rot = apply_page_operation(&runtime, &dup, PageOperation::RotateRight { page_index: 1 }).unwrap();
    assert_eq!(list_pages(&runtime, &rot).unwrap()[1].rotation, 90);

    let reord = apply_page_operation(
        &runtime,
        &rot,
        PageOperation::Reorder {
            from_index: 0,
            to_index: 2,
        },
    )
    .unwrap();
    assert!(full_page_text(&runtime, &reord, 2).contains("Alpha"));

    let del = apply_page_operation(&runtime, &reord, PageOperation::Delete { page_index: 0 }).unwrap();
    assert_eq!(list_pages(&runtime, &del).unwrap().len(), 2);

    let extracted = extract_pages_to_pdf(&runtime, &del, &[1]).unwrap();
    assert_eq!(list_pages(&runtime, &extracted).unwrap().len(), 1);

    let matches = search_document(&runtime, &extracted, "Alpha").unwrap();
    assert!(!matches.is_empty());

    let err = apply_page_operation(&runtime, &base, PageOperation::Delete { page_index: 0 });
    assert!(matches!(err, Err(FolioError::InvalidPdf(_))));
}

#[test]
fn redaction_aborts_if_stream_cannot_be_decoded() {
    use foliopdf_core::pdf::stripper::ContentStreamTextStripper;
    use foliopdf_core::pdf::tokenizer::{self, IndirectObject, ParsedDocument};
    use std::collections::HashMap;

    let mut doc = ParsedDocument {
        header: b"%PDF-1.4\n".to_vec(),
        objects: HashMap::new(),
        object_order: Vec::new(),
        trailer_dict_text: "<< /Size 5 /Root 1 0 R >>".into(),
    };
    for (num, dict, stream) in [
        (1usize, "<< /Type /Catalog /Pages 2 0 R >>".to_string(), None),
        (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".into(), None),
        (
            3,
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << >> >>".into(),
            None,
        ),
        (
            4,
            "<< /Filter /FlateDecode /DecodeParms << /Predictor 12 >> /Length 4 >>".into(),
            Some(b"junk".to_vec()),
        ),
    ] {
        let has_stream = stream.is_some();
        let non_stream_body = if has_stream { Vec::new() } else { dict.as_bytes().to_vec() };
        tokenizer::append_object(
            IndirectObject {
                number: num,
                generation: 0,
                dictionary_text: dict,
                stream_data: stream,
                has_stream,
                non_stream_body,
            },
            &mut doc,
        );
    }
    let pdf = tokenizer::serialize_document(&doc);
    let result = ContentStreamTextStripper::strip_text(&pdf, &[foliopdf_core::models::Rect::new(0.0, 0.0, 100.0, 100.0)]);
    assert!(result.is_none(), "undecodable stream must fail strip_text cleanly instead of leaking text");
}

#[test]
fn redaction_aborts_if_nested_form_xobject_cannot_be_decoded() {
    use foliopdf_core::pdf::stripper::ContentStreamTextStripper;
    use foliopdf_core::pdf::tokenizer::{self, IndirectObject, ParsedDocument};
    use std::collections::HashMap;

    let page_stream = b"q 1 0 0 1 0 0 cm /FmBad Do Q\n";
    let mut doc = ParsedDocument {
        header: b"%PDF-1.4\n".to_vec(),
        objects: HashMap::new(),
        object_order: Vec::new(),
        trailer_dict_text: "<< /Size 6 /Root 1 0 R >>".into(),
    };
    for (num, dict, stream) in [
        (1usize, "<< /Type /Catalog /Pages 2 0 R >>".to_string(), None),
        (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".into(), None),
        (
            3,
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /XObject << /FmBad 5 0 R >> >> >>".into(),
            None,
        ),
        (4, format!("<< /Length {} >>", page_stream.len()), Some(page_stream.to_vec())),
        (
            5,
            "<< /Type /XObject /Subtype /Form /BBox [0 0 200 40] /Filter /ASCII85Decode /Length 4 >>".into(),
            Some(b"junk".to_vec()),
        ),
    ] {
        let has_stream = stream.is_some();
        let non_stream_body = if has_stream { Vec::new() } else { dict.as_bytes().to_vec() };
        tokenizer::append_object(
            IndirectObject {
                number: num,
                generation: 0,
                dictionary_text: dict,
                stream_data: stream,
                has_stream,
                non_stream_body,
            },
            &mut doc,
        );
    }
    let pdf = tokenizer::serialize_document(&doc);
    let result = ContentStreamTextStripper::strip_text(&pdf, &[foliopdf_core::models::Rect::new(0.0, 0.0, 100.0, 100.0)]);
    assert!(result.is_none(), "undecodable nested Form XObject must fail strip_text closed");
}
