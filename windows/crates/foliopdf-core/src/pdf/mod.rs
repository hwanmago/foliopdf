pub mod engine;
pub mod extractor;
pub mod lexer;
pub mod page_ops;
pub mod serializer;
pub mod stripper;
mod stripper_bounds;
pub mod tokenizer;

pub use engine::PdfiumRuntime;
pub use extractor::{extract_page_text_blocks, sample_background_color, sample_foreground_color};
pub use page_ops::{
    apply_page_operation, extract_pages_to_pdf, get_document_metadata, list_pages,
    merge_pdfs, search_document, PageOperation,
};
pub use serializer::{commit_and_save_pdf, commit_document_bytes};
pub use stripper::{ContentStreamTextStripper, StripReport};
