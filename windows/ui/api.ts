import { invoke } from "@tauri-apps/api/core";
import type {
  DocumentSummary,
  EditableTextBlock,
  OcrStatus,
  PageOperationPayload,
  Rect,
  RenderPageResult,
  RgbaColor,
  SaveRequest,
  SavedSignature,
  SavedStamp,
  SearchMatch,
  StampShape,
} from "./types";

export const api = {
  getInitialFileArg: () => invoke<string | null>("get_initial_file_arg"),
  openDocument: (path: string) => invoke<DocumentSummary>("open_document", { path }),
  newBlankDocument: () => invoke<DocumentSummary>("new_blank_document"),
  renderPage: (pageIndex: number, scale: number) =>
    invoke<RenderPageResult>("render_page", { pageIndex, scale }),
  extractPageBlocks: (pageIndex: number) =>
    invoke<EditableTextBlock[]>("extract_page_blocks", { pageIndex }),
  getOcrStatus: () => invoke<OcrStatus>("get_ocr_status"),
  runPageOcr: (pageIndex: number, existingBlocks: EditableTextBlock[]) =>
    invoke<EditableTextBlock[]>("run_page_ocr", { pageIndex, existingBlocks }),
  ocrDragRegion: (pageIndex: number, region: Rect) =>
    invoke<EditableTextBlock>("ocr_drag_region", { pageIndex, region }),
  saveDocument: (path: string, request: SaveRequest) =>
    invoke<DocumentSummary>("save_document", { path, request }),
  pageOperation: (operation: PageOperationPayload) =>
    invoke<DocumentSummary>("page_operation", { operation }),
  mergePdfFile: (path: string) => invoke<DocumentSummary>("merge_pdf_file", { path }),
  extractPagesToFile: (pageIndices: number[], destPath: string) =>
    invoke<void>("extract_pages_to_file", { pageIndices, destPath }),
  searchDocument: (query: string) => invoke<SearchMatch[]>("search_document", { query }),
  listSignatures: () => invoke<SavedSignature[]>("list_signatures"),
  saveSignature: (name: string, pngBase64: string) =>
    invoke<SavedSignature>("save_signature", { name, pngBase64 }),
  deleteSignature: (id: string) => invoke<void>("delete_signature", { id }),
  listStamps: () => invoke<SavedStamp[]>("list_stamps"),
  importStamp: (name: string, path: string, removeBg: boolean, sensitivity: number) =>
    invoke<SavedStamp>("import_stamp", { name, path, removeBg, sensitivity }),
  previewRemoveBg: (path: string, removeBg: boolean, sensitivity: number) =>
    invoke<string>("preview_remove_bg", { path, removeBg, sensitivity }),
  removeBgImageB64: (pngBase64: string, sensitivity: number) =>
    invoke<string>("remove_bg_image_b64", { pngBase64, sensitivity }),
  generateKoreanStamp: (name: string, shape: StampShape, color: RgbaColor) =>
    invoke<string>("generate_korean_stamp", { name, shape, color }),
  saveGeneratedStamp: (name: string, shape: StampShape, color: RgbaColor) =>
    invoke<SavedStamp>("save_generated_stamp", { name, shape, color }),
  renameStamp: (id: string, newName: string) =>
    invoke<void>("rename_stamp", { id, newName }),
  deleteStamp: (id: string) => invoke<void>("delete_stamp", { id }),
};
