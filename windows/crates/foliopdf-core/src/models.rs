use serde::{Deserialize, Serialize};

/// PDF user-space rectangle with origin at the bottom-left of the unrotated page.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    pub fn min_x(&self) -> f64 {
        self.x.min(self.x + self.width)
    }

    pub fn max_x(&self) -> f64 {
        self.x.max(self.x + self.width)
    }

    pub fn min_y(&self) -> f64 {
        self.y.min(self.y + self.height)
    }

    pub fn max_y(&self) -> f64 {
        self.y.max(self.y + self.height)
    }

    pub fn normalized(&self) -> Self {
        Self {
            x: self.min_x(),
            y: self.min_y(),
            width: self.width.abs(),
            height: self.height.abs(),
        }
    }

    pub fn inset_by(&self, dx: f64, dy: f64) -> Self {
        let n = self.normalized();
        Self {
            x: n.x + dx,
            y: n.y + dy,
            width: (n.width - dx * 2.0).max(0.0),
            height: (n.height - dy * 2.0).max(0.0),
        }
    }

    pub fn intersects(&self, other: &Rect) -> bool {
        let a = self.normalized();
        let b = other.normalized();
        a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y
    }

    pub fn union(&self, other: &Rect) -> Self {
        let a = self.normalized();
        let b = other.normalized();
        let x0 = a.x.min(b.x);
        let y0 = a.y.min(b.y);
        let x1 = (a.x + a.width).max(b.x + b.width);
        let y1 = (a.y + a.height).max(b.y + b.height);
        Self::new(x0, y0, x1 - x0, y1 - y0)
    }

    pub fn area(&self) -> f64 {
        self.width.abs() * self.height.abs()
    }

    pub fn intersection_area(&self, other: &Rect) -> f64 {
        let a = self.normalized();
        let b = other.normalized();
        let ix = (a.x + a.width).min(b.x + b.width) - a.x.max(b.x);
        let iy = (a.y + a.height).min(b.y + b.height) - a.y.max(b.y);
        if ix > 0.0 && iy > 0.0 {
            ix * iy
        } else {
            0.0
        }
    }

    pub fn is_empty(&self) -> bool {
        self.width.abs() < 0.01 || self.height.abs() < 0.01
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct RgbaColor {
    pub r: f64,
    pub g: f64,
    pub b: f64,
    #[serde(default = "default_alpha")]
    pub a: f64,
}

fn default_alpha() -> f64 {
    1.0
}

impl RgbaColor {
    pub const BLACK: Self = Self { r: 0.0, g: 0.0, b: 0.0, a: 1.0 };
    pub const WHITE: Self = Self { r: 1.0, g: 1.0, b: 1.0, a: 1.0 };
    pub const RED: Self = Self { r: 0.82, g: 0.12, b: 0.12, a: 1.0 };

    pub fn rgb(r: f64, g: f64, b: f64) -> Self {
        Self { r, g, b, a: 1.0 }
    }

    pub fn rgba(r: f64, g: f64, b: f64, a: f64) -> Self {
        Self { r, g, b, a }
    }

    pub fn to_u8(&self) -> (u8, u8, u8, u8) {
        (
            (self.r.clamp(0.0, 1.0) * 255.0).round() as u8,
            (self.g.clamp(0.0, 1.0) * 255.0).round() as u8,
            (self.b.clamp(0.0, 1.0) * 255.0).round() as u8,
            (self.a.clamp(0.0, 1.0) * 255.0).round() as u8,
        )
    }

    pub fn to_hex(&self) -> String {
        let (r, g, b, _) = self.to_u8();
        format!("#{r:02x}{g:02x}{b:02x}")
    }
}

impl Default for RgbaColor {
    fn default() -> Self {
        Self::BLACK
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TextSource {
    PdfNative,
    PdfAnnotation,
    Ocr,
    UserAdded,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum TextAlign {
    Left,
    Center,
    Right,
}

impl Default for TextAlign {
    fn default() -> Self {
        Self::Left
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TextStyle {
    pub font_name: String,
    pub font_size: f64,
    #[serde(default)]
    pub is_bold: bool,
    #[serde(default)]
    pub is_italic: bool,
    #[serde(default)]
    pub color: RgbaColor,
    #[serde(default)]
    pub alignment: TextAlign,
    #[serde(default = "default_line_spacing")]
    pub line_spacing: f64,
}

fn default_line_spacing() -> f64 {
    1.18
}

impl Default for TextStyle {
    fn default() -> Self {
        Self {
            font_name: "Malgun Gothic".to_string(),
            font_size: 12.0,
            is_bold: false,
            is_italic: false,
            color: RgbaColor::BLACK,
            alignment: TextAlign::Left,
            line_spacing: 1.18,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EditableTextBlock {
    pub id: String,
    pub page_index: usize,
    pub bounds: Rect,
    pub original_bounds: Rect,
    pub text: String,
    pub original_text: String,
    pub style: TextStyle,
    pub original_style: TextStyle,
    pub source: TextSource,
    #[serde(default = "default_bg")]
    pub background_color: RgbaColor,
    #[serde(default)]
    pub is_deleted: bool,
    #[serde(default)]
    pub is_single_line: bool,
    #[serde(default)]
    pub annotation_index: Option<usize>,
}

fn default_bg() -> RgbaColor {
    RgbaColor::WHITE
}

impl EditableTextBlock {
    pub fn is_modified(&self) -> bool {
        self.is_deleted
            || self.text != self.original_text
            || self.style != self.original_style
            || (self.bounds.x - self.original_bounds.x).abs() > 0.5
            || (self.bounds.y - self.original_bounds.y).abs() > 0.5
            || (self.bounds.width - self.original_bounds.width).abs() > 0.5
            || (self.bounds.height - self.original_bounds.height).abs() > 0.5
    }

    pub fn needs_background_patch(&self) -> bool {
        self.is_modified()
            && matches!(self.source, TextSource::Ocr | TextSource::PdfAnnotation)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum OverlayKind {
    Redact,
    Highlight,
    Underline,
    Strikeout,
    Ink,
    Rectangle,
    Ellipse,
    Arrow,
    Note,
    Image,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OverlayAnnotation {
    pub id: String,
    pub page_index: usize,
    pub kind: OverlayKind,
    pub bounds: Rect,
    #[serde(default)]
    pub color: RgbaColor,
    #[serde(default = "default_stroke_width")]
    pub stroke_width: f64,
    #[serde(default = "default_alpha")]
    pub opacity: f64,
    #[serde(default)]
    pub points: Vec<Point>,
    #[serde(default)]
    pub note_text: Option<String>,
    /// Base64-encoded PNG bytes for `OverlayKind::Image`.
    #[serde(default)]
    pub image_png_base64: Option<String>,
}

fn default_stroke_width() -> f64 {
    2.0
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum StampShape {
    Circle,
    Square,
    RoundedSquare,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SavedStamp {
    pub id: String,
    pub name: String,
    pub file_name: String,
    pub created_at: String,
    #[serde(default)]
    pub png_base64: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SavedSignature {
    pub id: String,
    pub name: String,
    pub file_name: String,
    pub created_at: String,
    #[serde(default)]
    pub png_base64: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PageInfo {
    pub index: usize,
    /// Unrotated PDF user-space width (points).
    pub width: f64,
    /// Unrotated PDF user-space height (points).
    pub height: f64,
    /// Page rotation in degrees (0, 90, 180, 270).
    pub rotation: i32,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentMetadata {
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub author: String,
    #[serde(default)]
    pub subject: String,
    #[serde(default)]
    pub keywords: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchMatch {
    pub page_index: usize,
    pub snippet: String,
    pub bounds: Rect,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveRequest {
    pub text_blocks: Vec<EditableTextBlock>,
    pub overlays: Vec<OverlayAnnotation>,
    #[serde(default)]
    pub metadata: Option<DocumentMetadata>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RenderPageResult {
    pub page_index: usize,
    pub width_px: u32,
    pub height_px: u32,
    pub pdf_width: f64,
    pub pdf_height: f64,
    pub rotation: i32,
    pub png_base64: String,
}
