export interface Rect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface Point {
  x: number;
  y: number;
}

export interface RgbaColor {
  r: number;
  g: number;
  b: number;
  a: number;
}

export type TextSource = "pdfNative" | "pdfAnnotation" | "ocr" | "userAdded";
export type TextAlign = "left" | "center" | "right";

export interface TextStyle {
  fontName: string;
  fontSize: number;
  isBold: boolean;
  isItalic: boolean;
  color: RgbaColor;
  alignment: TextAlign;
  lineSpacing: number;
}

export interface EditableTextBlock {
  id: string;
  pageIndex: number;
  bounds: Rect;
  originalBounds: Rect;
  text: string;
  originalText: string;
  style: TextStyle;
  originalStyle: TextStyle;
  source: TextSource;
  backgroundColor: RgbaColor;
  isDeleted: boolean;
  isSingleLine: boolean;
  annotationIndex?: number | null;
}

export type OverlayKind =
  | "redact"
  | "highlight"
  | "underline"
  | "strikeout"
  | "ink"
  | "rectangle"
  | "ellipse"
  | "arrow"
  | "note"
  | "image";

export interface OverlayAnnotation {
  id: string;
  pageIndex: number;
  kind: OverlayKind;
  bounds: Rect;
  color: RgbaColor;
  strokeWidth: number;
  opacity: number;
  points: Point[];
  noteText?: string | null;
  imagePngBase64?: string | null;
}

export type EditorTool =
  | "select"
  | "editText"
  | "addText"
  | "redact"
  | "highlight"
  | "underline"
  | "strikeout"
  | "ink"
  | "rectangle"
  | "ellipse"
  | "arrow"
  | "note"
  | "placeImage";

export type StampShape = "circle" | "square" | "roundedSquare";

export interface SavedStamp {
  id: string;
  name: string;
  fileName: string;
  createdAt: string;
  pngBase64?: string | null;
}

export interface SavedSignature {
  id: string;
  name: string;
  fileName: string;
  createdAt: string;
  pngBase64?: string | null;
}

export interface PageInfo {
  index: number;
  width: number;
  height: number;
  rotation: number;
}

export interface DocumentMetadata {
  title: string;
  author: string;
  subject: string;
  keywords: string;
}

export interface DocumentSummary {
  filePath?: string | null;
  fileName: string;
  pages: PageInfo[];
  metadata: DocumentMetadata;
}

export interface RenderPageResult {
  pageIndex: number;
  widthPx: number;
  heightPx: number;
  pdfWidth: number;
  pdfHeight: number;
  rotation: number;
  pngBase64: string;
}

export interface SearchMatch {
  pageIndex: number;
  snippet: string;
  bounds: Rect;
}

export interface OcrStatus {
  available: boolean;
  languages: string[];
}

export interface SaveRequest {
  textBlocks: EditableTextBlock[];
  overlays: OverlayAnnotation[];
  metadata?: DocumentMetadata | null;
}

export type PageOperationPayload =
  | { op: "rotateLeft"; pageIndex: number }
  | { op: "rotateRight"; pageIndex: number }
  | { op: "insertBlank"; atIndex: number; width?: number; height?: number }
  | { op: "duplicate"; pageIndex: number }
  | { op: "delete"; pageIndex: number }
  | { op: "reorder"; fromIndex: number; toIndex: number };

export function rgbaToHex(c: RgbaColor): string {
  const clamp = (v: number) =>
    Math.round(Math.max(0, Math.min(1, v)) * 255)
      .toString(16)
      .padStart(2, "0");
  return `#${clamp(c.r)}${clamp(c.g)}${clamp(c.b)}`;
}

export function hexToRgba(hex: string, a = 1): RgbaColor {
  const clean = hex.replace("#", "");
  if (clean.length !== 6) return { r: 0, g: 0, b: 0, a };
  return {
    r: parseInt(clean.slice(0, 2), 16) / 255,
    g: parseInt(clean.slice(2, 4), 16) / 255,
    b: parseInt(clean.slice(4, 6), 16) / 255,
    a,
  };
}

export function isBlockModified(b: EditableTextBlock): boolean {
  return (
    b.isDeleted ||
    b.text !== b.originalText ||
    JSON.stringify(b.style) !== JSON.stringify(b.originalStyle) ||
    Math.abs(b.bounds.x - b.originalBounds.x) > 0.5 ||
    Math.abs(b.bounds.y - b.originalBounds.y) > 0.5 ||
    Math.abs(b.bounds.width - b.originalBounds.width) > 0.5 ||
    Math.abs(b.bounds.height - b.originalBounds.height) > 0.5
  );
}
