import React, { useEffect, useRef, useState } from "react";
import {
  isBlockModified,
  rgbaToHex,
  type EditableTextBlock,
  type EditorTool,
  type OverlayAnnotation,
  type Point,
  type Rect,
  type RenderPageResult,
} from "../types";

interface PdfCanvasProps {
  page: RenderPageResult | null;
  zoom: number;
  activeTool: EditorTool;
  blocks: EditableTextBlock[];
  overlays: OverlayAnnotation[];
  selectedBlockId: string | null;
  selectedOverlayId: string | null;
  editingBlockId: string | null;
  pendingImageB64: string | null;
  pendingImageWidth: number;
  onSelectBlock: (id: string | null) => void;
  onStartEditBlock: (id: string | null) => void;
  onUpdateBlockText: (id: string, text: string) => void;
  onSelectOverlay: (id: string | null) => void;
  onUpdateOverlayBounds: (id: string, bounds: Rect, commitHistory: boolean) => void;
  onAddTextBlockAt: (rect: Rect) => void;
  onDragRegionEdit: (rect: Rect) => void;
  onAddOverlay: (overlay: Omit<OverlayAnnotation, "id" | "pageIndex">) => void;
  onPlacePendingImage: (pdfX: number, pdfY: number, widthPt: number) => void;
  editorFlushRef: React.MutableRefObject<(() => void) | null>;
}

type ResizeCorner = "nw" | "ne" | "sw" | "se";

export function PdfCanvas(props: PdfCanvasProps) {
  const layerRef = useRef<HTMLDivElement | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement | null>(null);
  const isComposingRef = useRef(false);
  const [draftText, setDraftText] = useState("");

  const [dragStart, setDragStart] = useState<Point | null>(null);
  const [dragCurrent, setDragCurrent] = useState<Point | null>(null);
  const [inkPoints, setInkPoints] = useState<Point[]>([]);
  const [moveState, setMoveState] = useState<{
    id: string;
    startPdf: Point;
    orig: Rect;
  } | null>(null);
  const [resizeState, setResizeState] = useState<{
    id: string;
    corner: ResizeCorner;
    startPdf: Point;
    orig: Rect;
  } | null>(null);

  const page = props.page;
  const displayW = page ? page.pdfWidth * props.zoom : 0;
  const displayH = page ? page.pdfHeight * props.zoom : 0;

  const editingBlock = props.blocks.find((b) => b.id === props.editingBlockId) ?? null;

  useEffect(() => {
    if (editingBlock) {
      setDraftText(editingBlock.text);
      requestAnimationFrame(() => textareaRef.current?.focus());
    }
  }, [editingBlock?.id]);

  useEffect(() => {
    props.editorFlushRef.current = () => {
      if (editingBlock) {
        props.onUpdateBlockText(editingBlock.id, draftText);
        props.onStartEditBlock(null);
      }
    };
  }, [editingBlock, draftText, props.onUpdateBlockText, props.onStartEditBlock]);

  if (!page) {
    return null;
  }

  // Convert PDF bottom-left points to CSS top-left pixels.
  const pdfToCss = (r: Rect) => ({
    left: r.x * props.zoom,
    top: (page.pdfHeight - (r.y + r.height)) * props.zoom,
    width: Math.max(4, r.width * props.zoom),
    height: Math.max(4, r.height * props.zoom),
  });

  // Convert mouse event client coords into PDF bottom-left user-space points.
  const clientToPdf = (clientX: number, clientY: number): Point => {
    const rect = layerRef.current?.getBoundingClientRect();
    if (!rect) return { x: 0, y: 0 };
    const cx = Math.max(0, Math.min(rect.width, clientX - rect.left));
    const cy = Math.max(0, Math.min(rect.height, clientY - rect.top));
    return {
      x: cx / props.zoom,
      y: page.pdfHeight - cy / props.zoom,
    };
  };

  const makeRect = (a: Point, b: Point): Rect => ({
    x: Math.min(a.x, b.x),
    y: Math.min(a.y, b.y),
    width: Math.abs(b.x - a.x),
    height: Math.abs(b.y - a.y),
  });

  const handleLayerPointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (e.target !== layerRef.current) return;
    if (editingBlock) {
      props.onUpdateBlockText(editingBlock.id, draftText);
      props.onStartEditBlock(null);
    }

    const pt = clientToPdf(e.clientX, e.clientY);

    if (props.activeTool === "placeImage" && props.pendingImageB64) {
      props.onPlacePendingImage(pt.x, pt.y, props.pendingImageWidth);
      return;
    }

    if (props.activeTool === "addText") {
      props.onAddTextBlockAt({ x: pt.x, y: pt.y - 20, width: 180, height: 24 });
      return;
    }

    if (props.activeTool === "note") {
      props.onAddOverlay({
        kind: "note",
        bounds: { x: pt.x, y: pt.y - 28, width: 28, height: 28 },
        color: { r: 1, g: 0.92, b: 0.35, a: 1 },
        strokeWidth: 1,
        opacity: 1,
        points: [],
        noteText: "Note",
      });
      return;
    }

    if (props.activeTool === "ink") {
      setInkPoints([pt]);
      return;
    }

    if (
      props.activeTool === "editText" ||
      props.activeTool === "redact" ||
      props.activeTool === "highlight" ||
      props.activeTool === "underline" ||
      props.activeTool === "strikeout" ||
      props.activeTool === "rectangle" ||
      props.activeTool === "ellipse" ||
      props.activeTool === "arrow"
    ) {
      setDragStart(pt);
      setDragCurrent(pt);
      return;
    }

    props.onSelectBlock(null);
    props.onSelectOverlay(null);
  };

  const handleLayerPointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const pt = clientToPdf(e.clientX, e.clientY);

    if (resizeState) {
      const { orig, corner, startPdf } = resizeState;
      const dx = pt.x - startPdf.x;
      const dy = pt.y - startPdf.y;
      const aspect = orig.width / Math.max(1, orig.height);

      let x = orig.x;
      let y = orig.y;
      let w = orig.width;
      let h = orig.height;

      if (corner === "se") {
        w = Math.max(16, orig.width + dx);
        h = e.shiftKey ? Math.max(16, orig.height - dy) : w / aspect;
        y = orig.y + orig.height - h;
      } else if (corner === "ne") {
        w = Math.max(16, orig.width + dx);
        h = e.shiftKey ? Math.max(16, orig.height + dy) : w / aspect;
      } else if (corner === "sw") {
        w = Math.max(16, orig.width - dx);
        h = e.shiftKey ? Math.max(16, orig.height - dy) : w / aspect;
        x = orig.x + orig.width - w;
        y = orig.y + orig.height - h;
      } else if (corner === "nw") {
        w = Math.max(16, orig.width - dx);
        h = e.shiftKey ? Math.max(16, orig.height + dy) : w / aspect;
        x = orig.x + orig.width - w;
      }
      props.onUpdateOverlayBounds(resizeState.id, { x, y, width: w, height: h }, false);
      return;
    }

    if (moveState) {
      const dx = pt.x - moveState.startPdf.x;
      const dy = pt.y - moveState.startPdf.y;
      props.onUpdateOverlayBounds(
        moveState.id,
        {
          x: moveState.orig.x + dx,
          y: moveState.orig.y + dy,
          width: moveState.orig.width,
          height: moveState.orig.height,
        },
        false
      );
      return;
    }

    if (inkPoints.length > 0) {
      setInkPoints((prev) => [...prev, pt]);
      return;
    }

    if (dragStart) {
      setDragCurrent(pt);
    }
  };

  const handleLayerPointerUp = () => {
    if (resizeState) {
      const target = props.overlays.find((o) => o.id === resizeState.id);
      if (target) props.onUpdateOverlayBounds(target.id, target.bounds, true);
      setResizeState(null);
      return;
    }
    if (moveState) {
      const target = props.overlays.find((o) => o.id === moveState.id);
      if (target) props.onUpdateOverlayBounds(target.id, target.bounds, true);
      setMoveState(null);
      return;
    }
    if (inkPoints.length >= 2) {
      const xs = inkPoints.map((p) => p.x);
      const ys = inkPoints.map((p) => p.y);
      const bounds = {
        x: Math.min(...xs),
        y: Math.min(...ys),
        width: Math.max(4, Math.max(...xs) - Math.min(...xs)),
        height: Math.max(4, Math.max(...ys) - Math.min(...ys)),
      };
      props.onAddOverlay({
        kind: "ink",
        bounds,
        color: { r: 0.1, g: 0.25, b: 0.85, a: 1 },
        strokeWidth: 2,
        opacity: 1,
        points: inkPoints,
      });
      setInkPoints([]);
      return;
    }
    setInkPoints([]);

    if (dragStart && dragCurrent) {
      const rect = makeRect(dragStart, dragCurrent);
      setDragStart(null);
      setDragCurrent(null);
      if (rect.width < 8 && rect.height < 8) return;

      if (props.activeTool === "editText") {
        props.onDragRegionEdit(rect);
      } else if (
        props.activeTool === "redact" ||
        props.activeTool === "highlight" ||
        props.activeTool === "underline" ||
        props.activeTool === "strikeout" ||
        props.activeTool === "rectangle" ||
        props.activeTool === "ellipse" ||
        props.activeTool === "arrow"
      ) {
        const defaultColor =
          props.activeTool === "redact"
            ? { r: 0, g: 0, b: 0, a: 1 }
            : props.activeTool === "highlight"
              ? { r: 1, g: 0.92, b: 0.2, a: 1 }
              : { r: 0.86, g: 0.15, b: 0.15, a: 1 };
        props.onAddOverlay({
          kind: props.activeTool,
          bounds: rect,
          color: defaultColor,
          strokeWidth: 2,
          opacity: 1,
          points: props.activeTool === "arrow" ? [dragStart, dragCurrent] : [],
        });
      }
    }
  };

  const commitAndCloseEditor = () => {
    if (editingBlock) {
      props.onUpdateBlockText(editingBlock.id, draftText);
      props.onStartEditBlock(null);
    }
  };

  return (
    <div
      className="paper-frame"
      style={{
        width: displayW,
        height: displayH,
        cursor: props.activeTool === "placeImage" ? "crosshair" : "default",
      }}
    >
      <img src={`data:image/png;base64,${page.pngBase64}`} alt={`Page ${page.pageIndex + 1}`} />
      <div
        ref={layerRef}
        className="overlay-layer"
        onPointerDown={handleLayerPointerDown}
        onPointerMove={handleLayerPointerMove}
        onPointerUp={handleLayerPointerUp}
      >
        {/* Editable text blocks */}
        {props.blocks
          .filter((b) => !b.isDeleted)
          .map((b) => {
            const css = pdfToCss(b.bounds);
            const modified = isBlockModified(b);
            const isSelected = props.selectedBlockId === b.id;
            const isEditing = props.editingBlockId === b.id;
            const showDashed = props.activeTool === "editText" || modified || isSelected;
            if (!showDashed && !isEditing) return null;

            return (
              <div
                key={b.id}
                className={`text-block-box ${modified ? "modified" : ""} ${isSelected ? "selected" : ""}`}
                style={{
                  ...css,
                  background:
                    modified && !isEditing ? rgbaToHex(b.backgroundColor) : "transparent",
                  color: rgbaToHex(b.style.color),
                  fontSize: b.style.fontSize * props.zoom,
                  fontWeight: b.style.isBold ? 700 : 400,
                  fontStyle: b.style.isItalic ? "italic" : "normal",
                  lineHeight: b.style.lineSpacing,
                  textAlign: b.style.alignment,
                  whiteSpace: b.isSingleLine ? "nowrap" : "pre-wrap",
                  display: isEditing ? "none" : "block",
                  overflow: "visible",
                }}
                onPointerDown={(e) => {
                  e.stopPropagation();
                  if (props.activeTool === "editText") {
                    props.onSelectBlock(b.id);
                    props.onSelectOverlay(null);
                    props.onStartEditBlock(b.id);
                  } else {
                    props.onSelectBlock(b.id);
                    props.onSelectOverlay(null);
                  }
                }}
              >
                {modified ? b.text : ""}
              </div>
            );
          })}

        {/* Active inline textarea with Korean IME guard */}
        {editingBlock && (
          <textarea
            ref={textareaRef}
            className="inline-editor"
            value={draftText}
            onChange={(e) => setDraftText(e.target.value)}
            onCompositionStart={() => {
              isComposingRef.current = true;
            }}
            onCompositionEnd={(e) => {
              isComposingRef.current = false;
              setDraftText(e.currentTarget.value);
            }}
            onBlur={() => commitAndCloseEditor()}
            onKeyDown={(e) => {
              if (e.key === "Escape") {
                e.preventDefault();
                if (!isComposingRef.current) commitAndCloseEditor();
              }
            }}
            style={{
              ...pdfToCss(editingBlock.bounds),
              minWidth: Math.max(80, editingBlock.bounds.width * props.zoom + 36),
              minHeight: Math.max(22, editingBlock.bounds.height * props.zoom + 6),
              fontSize: editingBlock.style.fontSize * props.zoom,
              fontWeight: editingBlock.style.isBold ? 700 : 400,
              fontStyle: editingBlock.style.isItalic ? "italic" : "normal",
              color: rgbaToHex(editingBlock.style.color),
              textAlign: editingBlock.style.alignment,
              background: rgbaToHex(editingBlock.backgroundColor),
            }}
          />
        )}

        {/* Placed overlays (stamps, signatures, redactions, shapes, ink) */}
        {props.overlays.map((o) => {
          const css = pdfToCss(o.bounds);
          const selected = props.selectedOverlayId === o.id;
          const isImage = o.kind === "image" && o.imagePngBase64;
          const colorHex = rgbaToHex(o.color);

          return (
            <div
              key={o.id}
              className={`overlay-item ${selected ? "selected" : ""}`}
              style={{
                ...css,
                background:
                  o.kind === "redact"
                    ? "#000000"
                    : o.kind === "highlight"
                      ? `${colorHex}55`
                      : o.kind === "note"
                        ? "#fef08a"
                        : "transparent",
                border:
                  o.kind === "rectangle"
                    ? `${o.strokeWidth}px solid ${colorHex}`
                    : o.kind === "ellipse"
                      ? `${o.strokeWidth}px solid ${colorHex}`
                      : o.kind === "note"
                        ? "1px solid #ca8a04"
                        : undefined,
                borderRadius: o.kind === "ellipse" ? "9999px" : o.kind === "note" ? 4 : 0,
              }}
              onPointerDown={(e) => {
                e.stopPropagation();
                props.onSelectOverlay(o.id);
                props.onSelectBlock(null);
                setMoveState({
                  id: o.id,
                  startPdf: clientToPdf(e.clientX, e.clientY),
                  orig: o.bounds,
                });
              }}
            >
              {isImage && (
                <img
                  src={`data:image/png;base64,${o.imagePngBase64}`}
                  alt="stamp"
                  draggable={false}
                  style={{ width: "100%", height: "100%", objectFit: "fill", pointerEvents: "none" }}
                />
              )}
              {o.kind === "underline" && (
                <div style={{ position: "absolute", left: 0, right: 0, bottom: 0, height: o.strokeWidth, background: colorHex }} />
              )}
              {o.kind === "strikeout" && (
                <div style={{ position: "absolute", left: 0, right: 0, top: "50%", height: o.strokeWidth, background: colorHex }} />
              )}
              {o.kind === "ink" && o.points.length >= 2 && (
                <svg
                  style={{ position: "absolute", inset: 0, width: "100%", height: "100%", overflow: "visible", pointerEvents: "none" }}
                >
                  <polyline
                    fill="none"
                    stroke={colorHex}
                    strokeWidth={o.strokeWidth * props.zoom}
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    points={o.points
                      .map((p) => `${(p.x - o.bounds.x) * props.zoom},${(o.bounds.y + o.bounds.height - p.y) * props.zoom}`)
                      .join(" ")}
                  />
                </svg>
              )}
              {selected && o.kind === "image" && (["nw", "ne", "sw", "se"] as ResizeCorner[]).map((c) => (
                <div
                  key={c}
                  className={`resize-handle ${c}`}
                  onPointerDown={(e) => {
                    e.stopPropagation();
                    setResizeState({
                      id: o.id,
                      corner: c,
                      startPdf: clientToPdf(e.clientX, e.clientY),
                      orig: o.bounds,
                    });
                  }}
                />
              ))}
            </div>
          );
        })}

        {/* Active drag preview */}
        {dragStart && dragCurrent && (
          <div
            style={{
              position: "absolute",
              ...pdfToCss(makeRect(dragStart, dragCurrent)),
              border: `1.5px dashed ${props.activeTool === "redact" ? "#dc2626" : "#2563eb"}`,
              background:
                props.activeTool === "redact"
                  ? "rgba(0,0,0,0.35)"
                  : "rgba(37,99,235,0.12)",
              pointerEvents: "none",
            }}
          />
        )}
      </div>
    </div>
  );
}
