use std::io::Cursor;

use foliopdf_core::models::{EditableTextBlock, Rect, RgbaColor, StampShape, TextAlign, TextSource, TextStyle};
use foliopdf_core::ocr::merge_ocr_blocks;
use foliopdf_core::stamp::{remove_light_background, render_korean_stamp_png, SignatureStore, StampStore};
use image::{ImageFormat, Rgba, RgbaImage};
use uuid::Uuid;

fn make_red_stamp_on_offwhite_paper() -> Vec<u8> {
    let mut img = RgbaImage::from_pixel(120, 120, Rgba([242, 240, 236, 255]));
    for y in 40..80 {
        for x in 40..80 {
            if x < 48 || x >= 72 || y < 48 || y >= 72 {
                img.put_pixel(x, y, Rgba([210, 32, 32, 255]));
            }
        }
    }
    let mut bytes = Vec::new();
    image::DynamicImage::ImageRgba8(img)
        .write_to(&mut Cursor::new(&mut bytes), ImageFormat::Png)
        .unwrap();
    bytes
}

#[test]
fn remove_light_background_clears_paper_preserves_ink_and_trims() {
    let input = make_red_stamp_on_offwhite_paper();
    let cleaned = remove_light_background(&input, 0.55).expect("remove bg");
    let img = image::load_from_memory(&cleaned).expect("decode cleaned").into_rgba8();

    // Should trim excess margins (original was 120x120, red square is 40x40 + 4px pad = ~48x48).
    assert!(img.width() < 64 && img.height() < 64, "expected trimmed output, got {}x{}", img.width(), img.height());
    // Corner pixel should be transparent.
    assert_eq!(img.get_pixel(0, 0)[3], 0);
    // Ink pixels must remain opaque red.
    let mut opaque_red = 0usize;
    for p in img.pixels() {
        if p[3] > 200 && p[0] > 160 && p[1] < 80 {
            opaque_red += 1;
        }
    }
    assert!(opaque_red > 400, "red stamp ink should be preserved, found {opaque_red}");
}

#[test]
fn render_korean_stamp_png_supports_all_shapes_and_lengths() {
    for shape in [StampShape::Circle, StampShape::Square, StampShape::RoundedSquare] {
        for name in ["인", "홍길동", "홍길동인", "주식회사도장"] {
            let png = render_korean_stamp_png(name, shape, RgbaColor::RED, 256)
                .expect("render korean stamp");
            let img = image::load_from_memory(&png).expect("decode").into_rgba8();
            assert_eq!(img.dimensions(), (256, 256));
            // Top-left corner must be transparent.
            assert_eq!(img.get_pixel(0, 0)[3], 0);
            // Must contain visible red ink pixels.
            let red_count = img.pixels().filter(|p| p[3] > 150 && p[0] > 150).count();
            assert!(red_count > 500, "stamp {name} ({shape:?}) should have ink pixels");
        }
    }
}

#[test]
fn stamp_and_signature_stores_crud_roundtrip() {
    let temp = std::env::temp_dir().join(format!("foliopdf_store_test_{}", Uuid::new_v4()));
    let stamp_store = StampStore::new(&temp);
    let sig_store = SignatureStore::new(&temp);

    let png = render_korean_stamp_png("검증인", StampShape::Circle, RgbaColor::RED, 128).unwrap();
    let saved_stamp = stamp_store.save("내 도장", &png).unwrap();
    assert_eq!(stamp_store.list().unwrap().len(), 1);

    stamp_store.rename(&saved_stamp.id, "법인인감").unwrap();
    assert_eq!(stamp_store.list().unwrap()[0].name, "법인인감");

    stamp_store.delete(&saved_stamp.id).unwrap();
    assert!(stamp_store.list().unwrap().is_empty());

    let saved_sig = sig_store.save("내 서명", &png).unwrap();
    assert_eq!(sig_store.list().unwrap().len(), 1);
    sig_store.delete(&saved_sig.id).unwrap();
    assert!(sig_store.list().unwrap().is_empty());

    let _ = std::fs::remove_dir_all(&temp);
}

#[test]
fn hybrid_ocr_merge_drops_duplicate_covered_blocks() {
    let make_block = |text: &str, rect: Rect, source: TextSource| EditableTextBlock {
        id: Uuid::new_v4().to_string(),
        page_index: 0,
        bounds: rect,
        original_bounds: rect,
        text: text.to_string(),
        original_text: text.to_string(),
        style: TextStyle {
            font_name: "Malgun Gothic".into(),
            font_size: 12.0,
            is_bold: false,
            is_italic: false,
            color: RgbaColor::BLACK,
            alignment: TextAlign::Left,
            line_spacing: 1.18,
        },
        original_style: TextStyle::default(),
        source,
        background_color: RgbaColor::WHITE,
        is_deleted: false,
        is_single_line: true,
        annotation_index: None,
    };

    let existing = vec![make_block("Native", Rect::new(50.0, 700.0, 100.0, 16.0), TextSource::PdfNative)];
    let ocr = vec![
        make_block("Native dup", Rect::new(52.0, 701.0, 96.0, 14.0), TextSource::Ocr),
        make_block("Bold Date 2025", Rect::new(50.0, 620.0, 120.0, 18.0), TextSource::Ocr),
    ];

    let merged = merge_ocr_blocks(&existing, ocr);
    assert_eq!(merged.len(), 2);
    assert!(merged.iter().any(|b| b.text == "Native"));
    assert!(merged.iter().any(|b| b.text == "Bold Date 2025"));
}
