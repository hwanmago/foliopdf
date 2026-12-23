use std::path::{Path, PathBuf};

use crate::error::{FolioError, Result};

/// Strips PDF font subset prefixes (`ABCDEF+FontName`) and macOS internal leading dots.
pub fn sanitize_font_name(raw: &str) -> String {
    let trimmed = raw.trim();
    let without_subset = if trimmed.len() > 7
        && trimmed.as_bytes()[6] == b'+'
        && trimmed.as_bytes()[..6].iter().all(|b| b.is_ascii_uppercase())
    {
        &trimmed[7..]
    } else {
        trimmed
    };
    let cleaned = without_subset.trim_start_matches('.');
    if cleaned.is_empty() {
        "Malgun Gothic".to_string()
    } else {
        cleaned.to_string()
    }
}

pub fn font_name_looks_bold(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    lower.contains("bold")
        || lower.contains("heavy")
        || lower.contains("black")
        || lower.contains("semibold")
        || lower.contains("demi")
        || lower.ends_with("-b")
        || lower.ends_with("bd")
}

pub fn font_name_looks_italic(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    lower.contains("italic") || lower.contains("oblique")
}

/// Discovers a TrueType (.ttf) font supporting Korean + Latin glyphs for vector PDF writing
/// and Korean stamp rendering.
pub fn find_system_font(bold: bool, serif: bool) -> Result<Vec<u8>> {
    let candidates = candidate_font_paths(bold, serif);
    for path in &candidates {
        if path.is_file() {
            if let Ok(bytes) = std::fs::read(path) {
                return Ok(bytes);
            }
        }
    }
    Err(FolioError::FontNotFound)
}

pub fn find_system_font_path(bold: bool, serif: bool) -> Option<PathBuf> {
    candidate_font_paths(bold, serif)
        .into_iter()
        .find(|p| p.is_file())
}

fn candidate_font_paths(bold: bool, serif: bool) -> Vec<PathBuf> {
    let mut paths = Vec::new();

    if let Ok(custom) = std::env::var("FOLIOPDF_FONT_PATH") {
        if !custom.trim().is_empty() {
            paths.push(PathBuf::from(custom));
        }
    }

    #[cfg(target_os = "windows")]
    {
        let windir = std::env::var("WINDIR").unwrap_or_else(|_| r"C:\Windows".to_string());
        let fonts = Path::new(&windir).join("Fonts");
        if bold {
            paths.push(fonts.join("malgunbd.ttf"));
            paths.push(fonts.join("malgun.ttf"));
            paths.push(fonts.join("segoeuib.ttf"));
            paths.push(fonts.join("arialbd.ttf"));
        } else if serif {
            paths.push(fonts.join("malgun.ttf"));
            paths.push(fonts.join("times.ttf"));
            paths.push(fonts.join("arial.ttf"));
        } else {
            paths.push(fonts.join("malgun.ttf"));
            paths.push(fonts.join("segoeui.ttf"));
            paths.push(fonts.join("arial.ttf"));
        }
        paths.push(fonts.join("seguisym.ttf"));
    }

    #[cfg(target_os = "macos")]
    {
        let supp = Path::new("/System/Library/Fonts/Supplemental");
        if serif {
            paths.push(supp.join("AppleMyungjo.ttf"));
            paths.push(supp.join("AppleGothic.ttf"));
        } else {
            paths.push(supp.join("AppleGothic.ttf"));
            paths.push(supp.join("AppleMyungjo.ttf"));
        }
        if bold {
            paths.push(supp.join("Arial Bold.ttf"));
        }
        paths.push(supp.join("Arial.ttf"));
    }

    #[cfg(target_os = "linux")]
    {
        let dirs = [
            "/usr/share/fonts/truetype/noto",
            "/usr/share/fonts/opentype/noto",
            "/usr/share/fonts/truetype/nanum",
            "/usr/share/fonts/truetype/dejavu",
        ];
        for dir in dirs {
            let d = Path::new(dir);
            if bold {
                paths.push(d.join("NotoSansCJK-Bold.ttf"));
                paths.push(d.join("NanumGothicBold.ttf"));
                paths.push(d.join("DejaVuSans-Bold.ttf"));
            }
            paths.push(d.join("NotoSansCJK-Regular.ttf"));
            paths.push(d.join("NanumGothic.ttf"));
            paths.push(d.join("NanumMyeongjo.ttf"));
            paths.push(d.join("DejaVuSans.ttf"));
        }
    }

    paths
}
