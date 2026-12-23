use thiserror::Error;

#[derive(Debug, Error)]
pub enum FolioError {
    #[error("PDFium library not found. Expected pdfium.dll/libpdfium.dylib next to executable or via FOLIOPDF_PDFIUM_PATH.")]
    PdfiumNotFound,

    #[error("PDFium error: {0}")]
    Pdfium(String),

    #[error("Invalid PDF data: {0}")]
    InvalidPdf(String),

    #[error("Page index {0} is out of bounds (page count: {1})")]
    PageOutOfBounds(usize, usize),

    #[error("Permanent redaction aborted: failed to strip underlying text operators from the PDF content stream.")]
    RedactionStripFailed,

    #[error("No suitable TrueType font found on this system for text rendering.")]
    FontNotFound,

    #[error("OCR error: {0}")]
    Ocr(String),

    #[error("Image processing error: {0}")]
    Image(String),

    #[error("Storage error: {0}")]
    Storage(String),

    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),

    #[error("JSON error: {0}")]
    Json(#[from] serde_json::Error),
}

pub type Result<T> = std::result::Result<T, FolioError>;
