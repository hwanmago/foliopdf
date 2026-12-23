use std::path::PathBuf;

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use image::ImageFormat;
use pdfium_render::prelude::*;

use crate::error::{FolioError, Result};
use crate::models::RenderPageResult;

/// Wraps a `Pdfium` instance bound dynamically to `pdfium.dll` (Windows) or
/// `libpdfium.dylib` / `libpdfium.so` (macOS/Linux dev & tests).
pub struct PdfiumRuntime {
    pdfium: Pdfium,
}

// Safe when protected by a Mutex and compiled with pdfium-render's `thread_safe` feature,
// which serializes underlying PDFium C calls.
unsafe impl Send for PdfiumRuntime {}

impl PdfiumRuntime {
    pub fn bind() -> Result<Self> {
        let mut candidates = Vec::new();

        if let Ok(env_path) = std::env::var("FOLIOPDF_PDFIUM_PATH") {
            let trimmed = env_path.trim();
            if !trimmed.is_empty() {
                candidates.push(PathBuf::from(trimmed));
            }
        }

        if let Ok(exe) = std::env::current_exe() {
            if let Some(dir) = exe.parent() {
                #[cfg(target_os = "windows")]
                {
                    candidates.push(dir.join("pdfium.dll"));
                    candidates.push(dir.join("resources").join("pdfium.dll"));
                }
                #[cfg(target_os = "macos")]
                {
                    candidates.push(dir.join("libpdfium.dylib"));
                    candidates.push(dir.join("../Resources/libpdfium.dylib"));
                }
                #[cfg(target_os = "linux")]
                {
                    candidates.push(dir.join("libpdfium.so"));
                }
            }
        }

        // Local workspace cache used during development and tests.
        let lib_name = Pdfium::pdfium_platform_library_name_at_path("./");
        let cache_rel = [
            "windows/.pdfium-cache/mac-arm64/lib",
            "windows/.pdfium-cache/win-x64/bin",
            ".pdfium-cache/mac-arm64/lib",
            ".pdfium-cache/win-x64/bin",
            "../../.pdfium-cache/mac-arm64/lib",
            "../../.pdfium-cache/win-x64/bin",
            "../../../windows/.pdfium-cache/mac-arm64/lib",
            "../../../windows/.pdfium-cache/win-x64/bin",
        ];
        for rel in cache_rel {
            let base = PathBuf::from(rel);
            candidates.push(base.join(lib_name.file_name().unwrap_or_default()));
        }

        for path in &candidates {
            if path.is_file() {
                if let Ok(bindings) = Pdfium::bind_to_library(path) {
                    return Ok(Self {
                        pdfium: Pdfium::new(bindings),
                    });
                }
            }
        }

        if let Ok(bindings) = Pdfium::bind_to_system_library() {
            return Ok(Self {
                pdfium: Pdfium::new(bindings),
            });
        }

        Err(FolioError::PdfiumNotFound)
    }

    pub fn inner(&self) -> &Pdfium {
        &self.pdfium
    }

    pub fn load_document_bytes<'a>(&'a self, bytes: &'a [u8]) -> Result<PdfDocument<'a>> {
        self.pdfium
            .load_pdf_from_byte_slice(bytes, None)
            .map_err(|e| FolioError::Pdfium(e.to_string()))
    }

    /// Renders a page as PNG bytes matching its displayed rotation (or unrotated if `ignore_rotation`).
    pub fn render_page_rgba(
        &self,
        doc: &PdfDocument<'_>,
        page_index: usize,
        scale: f32,
        ignore_rotation: bool,
    ) -> Result<(image::RgbaImage, f64, f64, i32)> {
        let count = doc.pages().len() as usize;
        let page = doc
            .pages()
            .get(page_index as u16)
            .map_err(|_| FolioError::PageOutOfBounds(page_index, count))?;

        let rot_deg = rotation_to_degrees(page.rotation().unwrap_or(PdfPageRenderRotation::None));
        let pdf_w = page.width().value as f64;
        let pdf_h = page.height().value as f64;

        let clamped_scale = scale.clamp(0.2, 4.0);
        let (eff_w, _eff_h) = if !ignore_rotation && (rot_deg == 90 || rot_deg == 270) {
            (pdf_h, pdf_w)
        } else {
            (pdf_w, pdf_h)
        };
        let target_w = (eff_w * clamped_scale as f64).round().clamp(16.0, 4096.0) as i32;

        let mut config = PdfRenderConfig::new()
            .set_target_width(target_w)
            .render_form_data(true)
            .render_annotations(true);
        if ignore_rotation {
            config = config.use_print_quality(false);
        }

        let bitmap = page
            .render_with_config(&config)
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;

        let rgba = bitmap.as_image().into_rgba8();
        Ok((rgba, pdf_w, pdf_h, rot_deg))
    }

    pub fn render_page_result(
        &self,
        bytes: &[u8],
        page_index: usize,
        scale: f32,
    ) -> Result<RenderPageResult> {
        let doc = self.load_document_bytes(bytes)?;
        let (rgba, pdf_w, pdf_h, rotation) = self.render_page_rgba(&doc, page_index, scale, false)?;
        let (width_px, height_px) = rgba.dimensions();

        let mut png_bytes = Vec::new();
        image::DynamicImage::ImageRgba8(rgba)
            .write_to(&mut std::io::Cursor::new(&mut png_bytes), ImageFormat::Png)
            .map_err(|e| FolioError::Image(e.to_string()))?;

        Ok(RenderPageResult {
            page_index,
            width_px,
            height_px,
            pdf_width: pdf_w,
            pdf_height: pdf_h,
            rotation,
            png_base64: BASE64.encode(png_bytes),
        })
    }

    /// Exports a single page from `doc` as a standalone unrotated 1-page PDF buffer,
    /// returning `(flat_pdf_bytes, original_rotation_degrees)`.
    pub fn export_single_page_unrotated(
        &self,
        src_doc: &PdfDocument<'_>,
        page_index: usize,
    ) -> Result<(Vec<u8>, i32)> {
        let src_count = src_doc.pages().len() as usize;
        if page_index >= src_count {
            return Err(FolioError::PageOutOfBounds(page_index, src_count));
        }
        let orig_rotation = src_doc
            .pages()
            .get(page_index as u16)
            .ok()
            .and_then(|p| p.rotation().ok())
            .map(rotation_to_degrees)
            .unwrap_or(0);

        let mut single = self
            .pdfium
            .create_new_pdf()
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        single
            .pages_mut()
            .copy_page_from_document(src_doc, page_index as u16, 0)
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        if let Ok(mut page) = single.pages_mut().get(0) {
            let _ = page.set_rotation(PdfPageRenderRotation::None);
        }
        let out = single
            .save_to_bytes()
            .map_err(|e| FolioError::Pdfium(e.to_string()))?;
        Ok((out, orig_rotation))
    }
}

pub fn rotation_to_degrees(rot: PdfPageRenderRotation) -> i32 {
    match rot {
        PdfPageRenderRotation::None => 0,
        PdfPageRenderRotation::Degrees90 => 90,
        PdfPageRenderRotation::Degrees180 => 180,
        PdfPageRenderRotation::Degrees270 => 270,
    }
}

pub fn degrees_to_rotation(deg: i32) -> PdfPageRenderRotation {
    match deg.rem_euclid(360) {
        90 => PdfPageRenderRotation::Degrees90,
        180 => PdfPageRenderRotation::Degrees180,
        270 => PdfPageRenderRotation::Degrees270,
        _ => PdfPageRenderRotation::None,
    }
}
