use std::io::Cursor;

use ab_glyph::{Font, FontRef, PxScale, ScaleFont};
use image::{ImageFormat, RgbaImage};
use tiny_skia::{Color, FillRule, Paint, PathBuilder, Pixmap, Stroke, Transform};

use crate::error::{FolioError, Result};
use crate::font::find_system_font;
use crate::models::{RgbaColor, StampShape};

/// Removes white and slightly shadowed/gray paper backgrounds while protecting colored
/// stamp ink (red, vermilion, blue, etc.), feathers anti-aliased edges, and trims
/// excess transparent margins with a 4px pad.
pub fn remove_light_background(image_bytes: &[u8], sensitivity: f64) -> Result<Vec<u8>> {
    let mut rgba = image::load_from_memory(image_bytes)
        .map_err(|e| FolioError::Image(e.to_string()))?
        .into_rgba8();

    let (width, height) = rgba.dimensions();
    if width == 0 || height == 0 {
        return Err(FolioError::Image("Image has zero dimensions.".to_string()));
    }

    let clamped = sensitivity.clamp(0.0, 1.0);
    let cutoff = 0.94 - clamped * 0.28; // default ~0.786 at 0.55
    let feather = 0.14;

    let mut min_x = width;
    let mut max_x = 0u32;
    let mut min_y = height;
    let mut max_y = 0u32;
    let mut any_opaque = false;

    for y in 0..height {
        for x in 0..width {
            let p = rgba.get_pixel_mut(x, y);
            if p[3] == 0 {
                continue;
            }
            let r = p[0] as f64 / 255.0;
            let g = p[1] as f64 / 255.0;
            let b = p[2] as f64 / 255.0;
            let a = p[3] as f64 / 255.0;

            let max_c = r.max(g.max(b));
            let min_c = r.min(g.min(b));
            let chroma = max_c - min_c;
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;

            let factor = if chroma > 0.16 {
                1.0
            } else if lum >= cutoff {
                0.0
            } else if lum > cutoff - feather {
                (cutoff - lum) / feather
            } else {
                1.0
            };

            let final_a = a * factor;
            if final_a < 0.015 {
                *p = image::Rgba([0, 0, 0, 0]);
            } else {
                p[3] = (final_a * 255.0).round().clamp(0.0, 255.0) as u8;
                any_opaque = true;
                if x < min_x {
                    min_x = x;
                }
                if x > max_x {
                    max_x = x;
                }
                if y < min_y {
                    min_y = y;
                }
                if y > max_y {
                    max_y = y;
                }
            }
        }
    }

    let final_img: RgbaImage = if any_opaque && max_x >= min_x && max_y >= min_y {
        let pad = 4u32;
        let crop_x = min_x.saturating_sub(pad);
        let crop_y = min_y.saturating_sub(pad);
        let crop_w = ((max_x - min_x + 1) + pad * 2).min(width - crop_x);
        let crop_h = ((max_y - min_y + 1) + pad * 2).min(height - crop_y);
        image::imageops::crop_imm(&rgba, crop_x, crop_y, crop_w, crop_h).to_image()
    } else {
        rgba
    };

    let mut out = Vec::new();
    image::DynamicImage::ImageRgba8(final_img)
        .write_to(&mut Cursor::new(&mut out), ImageFormat::Png)
        .map_err(|e| FolioError::Image(e.to_string()))?;
    Ok(out)
}

/// Generates a crisp transparent Korean seal PNG with border shape and balanced glyph layout.
pub fn render_korean_stamp_png(
    name: &str,
    shape: StampShape,
    color: RgbaColor,
    pixel_size: u32,
) -> Result<Vec<u8>> {
    let trimmed = name.trim();
    if trimmed.is_empty() || pixel_size < 32 {
        return Err(FolioError::Image(
            "Stamp name must be non-empty and pixel size >= 32.".to_string(),
        ));
    }

    let mut pixmap = Pixmap::new(pixel_size, pixel_size)
        .ok_or_else(|| FolioError::Image("Failed to allocate stamp canvas.".to_string()))?;
    pixmap.fill(Color::TRANSPARENT);

    let size = pixel_size as f32;
    let border_w = (size * 0.048).max(4.0);
    let inset = border_w * 0.9;
    let rect_size = size - inset * 2.0;

    let (cr, cg, cb, ca) = color.to_u8();
    let mut paint = Paint::default();
    paint.set_color_rgba8(cr, cg, cb, ca);
    paint.anti_alias = true;

    let stroke = Stroke {
        width: border_w,
        ..Stroke::default()
    };

    if let Some(path) = build_border_path(shape, inset, inset, rect_size, rect_size, size * 0.14) {
        pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
    }

    let font_bytes = find_system_font(true, true)?;
    let font = FontRef::try_from_slice(&font_bytes)
        .map_err(|e| FolioError::Image(format!("Invalid font data: {e}")))?;

    let lines = layout_stamp_lines(trimmed);
    let max_line_len = lines.iter().map(|l| l.chars().count()).max().unwrap_or(1);
    let line_count = lines.len().max(1);
    let inner_size = size - inset * 3.8;
    let font_size = (inner_size / (max_line_len.max(line_count) as f32) * 0.88)
        .min(size * 0.42)
        .max(12.0);
    let scale = PxScale::from(font_size);
    let scaled_font = font.as_scaled(scale);

    let row_height = inner_size / line_count as f32;
    let start_top_y = (size - inner_size) / 2.0;
    let start_left_x = (size - inner_size) / 2.0;
    let pw = pixmap.width() as i32;
    let ph = pixmap.height() as i32;
    let pixels = pixmap.pixels_mut();

    for (row_idx, line) in lines.iter().enumerate() {
        let chars: Vec<char> = line.chars().collect();
        let col_count = chars.len().max(1);
        let cell_width = inner_size / col_count as f32;
        let row_center_y = start_top_y + row_height * (row_idx as f32 + 0.5);

        for (col_idx, ch) in chars.iter().enumerate() {
            let glyph_id = scaled_font.glyph_id(*ch);
            let h_adv = scaled_font.h_advance(glyph_id);
            let ascent = scaled_font.ascent();
            let descent = scaled_font.descent();
            let col_center_x = start_left_x + cell_width * (col_idx as f32 + 0.5);
            let baseline_y = row_center_y + (ascent + descent) / 2.0;
            let glyph = glyph_id.with_scale_and_position(
                scale,
                ab_glyph::point(col_center_x - h_adv / 2.0, baseline_y),
            );
            if let Some(outlined) = font.outline_glyph(glyph) {
                let bounds = outlined.px_bounds();
                outlined.draw(|gx, gy, cov| {
                    let px = bounds.min.x as i32 + gx as i32;
                    let py = bounds.min.y as i32 + gy as i32;
                    if px >= 0 && px < pw && py >= 0 && py < ph && cov > 0.01 {
                        let idx = (py * pw + px) as usize;
                        blend_pixel(&mut pixels[idx], cr, cg, cb, (cov * ca as f32) as u8);
                    }
                });
            }
        }
    }

    let _ = FillRule::Winding;
    pixmap
        .encode_png()
        .map_err(|e| FolioError::Image(e.to_string()))
}

fn blend_pixel(dst: &mut tiny_skia::PremultipliedColorU8, r: u8, g: u8, b: u8, a: u8) {
    let sa = a as f32 / 255.0;
    let da = dst.alpha() as f32 / 255.0;
    let out_a = sa + da * (1.0 - sa);
    if out_a <= 0.0 {
        return;
    }
    let out_r = (r as f32 * sa + dst.red() as f32 * (1.0 - sa)).clamp(0.0, 255.0) as u8;
    let out_g = (g as f32 * sa + dst.green() as f32 * (1.0 - sa)).clamp(0.0, 255.0) as u8;
    let out_b = (b as f32 * sa + dst.blue() as f32 * (1.0 - sa)).clamp(0.0, 255.0) as u8;
    let out_au = (out_a * 255.0).round().clamp(0.0, 255.0) as u8;
    if let Some(c) = tiny_skia::PremultipliedColorU8::from_rgba(
        out_r.min(out_au),
        out_g.min(out_au),
        out_b.min(out_au),
        out_au,
    ) {
        *dst = c;
    }
}

fn build_border_path(
    shape: StampShape,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    radius: f32,
) -> Option<tiny_skia::Path> {
    let mut pb = PathBuilder::new();
    match shape {
        StampShape::Circle => {
            pb.push_circle(x + w / 2.0, y + h / 2.0, w.min(h) / 2.0);
        }
        StampShape::Square => {
            if let Some(rect) = tiny_skia::Rect::from_xywh(x, y, w, h) {
                pb.push_rect(rect);
            }
        }
        StampShape::RoundedSquare => {
            let r = radius.min(w / 2.0).min(h / 2.0);
            let k = 0.5522847 * r;
            pb.move_to(x + r, y);
            pb.line_to(x + w - r, y);
            pb.cubic_to(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
            pb.line_to(x + w, y + h - r);
            pb.cubic_to(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
            pb.line_to(x + r, y + h);
            pb.cubic_to(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
            pb.line_to(x, y + r);
            pb.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
            pb.close();
        }
    }
    pb.finish()
}

fn layout_stamp_lines(text: &str) -> Vec<String> {
    let chars: Vec<char> = text.chars().filter(|c| !c.is_whitespace()).collect();
    if chars.is_empty() {
        return vec![text.to_string()];
    }
    match chars.len() {
        1 | 2 => vec![chars.into_iter().collect()],
        3 => chars.into_iter().map(|c| c.to_string()).collect(),
        4 => vec![
            chars[0..2].iter().collect(),
            chars[2..4].iter().collect(),
        ],
        _ => {
            let per_row = (chars.len() as f64).sqrt().ceil() as usize;
            let mut rows = Vec::new();
            let mut idx = 0;
            while idx < chars.len() {
                let end = (idx + per_row).min(chars.len());
                rows.push(chars[idx..end].iter().collect());
                idx = end;
            }
            rows
        }
    }
}
