use foliopdf_core::models::Rect;
use foliopdf_core::pdf::lexer;
use foliopdf_core::pdf::stripper::ContentStreamTextStripper;
use foliopdf_core::pdf::tokenizer;

fn build_classic_pdf(objects: Vec<(usize, String, Option<Vec<u8>>)>, root_ref: usize) -> Vec<u8> {
    let mut doc = tokenizer::ParsedDocument {
        header: b"%PDF-1.4\n".to_vec(),
        objects: std::collections::HashMap::new(),
        object_order: Vec::new(),
        trailer_dict_text: format!("<< /Size {} /Root {} 0 R >>", objects.len() + 1, root_ref),
    };
    for (num, dict, stream) in objects {
        let has_stream = stream.is_some();
        let non_stream_body = if has_stream {
            Vec::new()
        } else {
            dict.as_bytes().to_vec()
        };
        tokenizer::append_object(
            tokenizer::IndirectObject {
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
    tokenizer::serialize_document(&doc)
}

#[test]
fn lexer_handles_malformed_trailing_backslash_without_panic() {
    let stream = b"BT /F1 12 Tf (broken trailing \\";
    let tokens = lexer::tokenize(stream);
    assert!(!tokens.is_empty());
}

#[test]
fn sequential_parser_ignores_fake_obj_header_inside_stream() {
    let fake_payload = b"BT /F1 12 Tf 50 500 Td (Hello) Tj 99 0 obj << /Fake true >> endobj ET";
    let pdf = build_classic_pdf(
        vec![
            (1, "<< /Type /Catalog /Pages 2 0 R >>".into(), None),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".into(), None),
            (
                3,
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << >> >>".into(),
                None,
            ),
            (4, format!("<< /Length {} >>", fake_payload.len()), Some(fake_payload.to_vec())),
        ],
        1,
    );

    let parsed = tokenizer::parse_document(&pdf).expect("should parse classic PDF");
    assert!(!parsed.objects.contains_key(&99), "fake object header inside stream must be ignored");
    assert!(parsed.objects.contains_key(&4));
}

#[test]
fn strip_text_removes_only_target_region_in_direct_stream() {
    let content = b"BT /F1 12 Tf 1 0 0 1 50 700 Tm (KEEP_ME) Tj ET\nBT /F1 12 Tf 1 0 0 1 50 500 Tm (REMOVE_ME) Tj ET\n";
    let pdf = build_classic_pdf(
        vec![
            (1, "<< /Type /Catalog /Pages 2 0 R >>".into(), None),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".into(), None),
            (
                3,
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << >> >>".into(),
                None,
            ),
            (4, format!("<< /Length {} >>", content.len()), Some(content.to_vec())),
        ],
        1,
    );

    let (stripped, report) =
        ContentStreamTextStripper::strip_text(&pdf, &[Rect::new(45.0, 495.0, 120.0, 20.0)])
            .expect("strip should succeed");
    assert_eq!(report.stripped_operator_count, 1);
    let text = String::from_utf8_lossy(&stripped);
    assert!(text.contains("KEEP_ME"));
    assert!(!text.contains("REMOVE_ME"));
}

#[test]
fn shared_form_xobject_clones_and_leaves_untouched_invocation_intact() {
    let form_content = b"BT /F1 12 Tf 1 0 0 1 0 0 Tm (SHARED_SECRET) Tj ET\n";
    let page_content = b"q 1 0 0 1 50 700 cm /Fm1 Do Q\nq 1 0 0 1 50 400 cm /Fm1 Do Q\n";
    let pdf = build_classic_pdf(
        vec![
            (1, "<< /Type /Catalog /Pages 2 0 R >>".into(), None),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".into(), None),
            (
                3,
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /XObject << /Fm1 5 0 R >> >> >>".into(),
                None,
            ),
            (4, format!("<< /Length {} >>", page_content.len()), Some(page_content.to_vec())),
            (
                5,
                format!("<< /Type /XObject /Subtype /Form /BBox [0 0 200 40] /Length {} >>", form_content.len()),
                Some(form_content.to_vec()),
            ),
        ],
        1,
    );

    let (stripped, report) =
        ContentStreamTextStripper::strip_text(&pdf, &[Rect::new(45.0, 395.0, 140.0, 25.0)])
            .expect("strip should succeed");
    assert_eq!(report.stripped_operator_count, 1);

    let parsed = tokenizer::parse_document(&stripped).expect("re-parse stripped PDF");
    // Original Form XObject (5) must still contain SHARED_SECRET for the untouched top invocation.
    let orig_form = String::from_utf8_lossy(parsed.objects.get(&5).unwrap().stream_data.as_deref().unwrap());
    assert!(orig_form.contains("SHARED_SECRET"));

    // Page stream must reference both `/Fm1` and the cloned XObject name.
    let page_stream = String::from_utf8_lossy(parsed.objects.get(&4).unwrap().stream_data.as_deref().unwrap());
    assert!(page_stream.contains("/Fm1 Do"));
    assert!(page_stream.contains("/FolioClone"));
}

#[test]
fn partial_right_side_redaction_strips_overlapping_operator() {
    let content = b"BT /F1 12 Tf 1 0 0 1 50 600 Tm (CONFIDENTIAL_TOKEN_12345) Tj ET\n";
    let pdf = build_classic_pdf(
        vec![
            (1, "<< /Type /Catalog /Pages 2 0 R >>".into(), None),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".into(), None),
            (
                3,
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << >> >>".into(),
                None,
            ),
            (4, format!("<< /Length {} >>", content.len()), Some(content.to_vec())),
        ],
        1,
    );

    // Redact only the right tail of the text run.
    let (stripped, report) =
        ContentStreamTextStripper::strip_text(&pdf, &[Rect::new(180.0, 595.0, 80.0, 22.0)])
            .expect("strip should succeed");
    assert_eq!(report.stripped_operator_count, 1);
    assert!(!String::from_utf8_lossy(&stripped).contains("CONFIDENTIAL_TOKEN_12345"));
}
