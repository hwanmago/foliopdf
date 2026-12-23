import { Bold, Italic, Search, Sparkles, Trash2 } from "lucide-react";
import {
  hexToRgba,
  rgbaToHex,
  type DocumentMetadata,
  type EditableTextBlock,
  type OverlayAnnotation,
  type SearchMatch,
  type TextAlign,
} from "../types";

interface InspectorPanelProps {
  selectedBlock: EditableTextBlock | null;
  selectedOverlay: OverlayAnnotation | null;
  metadata: DocumentMetadata;
  showSearch: boolean;
  searchQuery: string;
  searchMatches: SearchMatch[];
  ocrStatusText: string;
  onUpdateBlock: (id: string, patch: Partial<EditableTextBlock>) => void;
  onDeleteBlock: (id: string) => void;
  onResizeOverlayWidth: (id: string, newWidth: number) => void;
  onRemoveOverlayBg: (id: string) => void;
  onDeleteOverlay: (id: string) => void;
  onUpdateMetadata: (meta: DocumentMetadata) => void;
  onSearchChange: (q: string) => void;
  onRunSearch: () => void;
  onJumpToMatch: (m: SearchMatch) => void;
}

export function InspectorPanel(props: InspectorPanelProps) {
  const { selectedBlock, selectedOverlay } = props;

  return (
    <aside className="inspector">
      {props.showSearch && (
        <div className="inspector-section">
          <div className="section-title">Find in Document</div>
          <div className="field-row">
            <input
              className="text-input"
              placeholder="Search text..."
              value={props.searchQuery}
              onChange={(e) => props.onSearchChange(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter") props.onRunSearch();
              }}
            />
            <button className="action-btn" onClick={props.onRunSearch} title="Search">
              <Search size={14} />
            </button>
          </div>
          {props.searchMatches.length > 0 && (
            <div style={{ display: "flex", flexDirection: "column", gap: 4, maxHeight: 160, overflowY: "auto" }}>
              {props.searchMatches.map((m, idx) => (
                <button
                  key={`${m.pageIndex}-${idx}`}
                  className="action-btn"
                  style={{ justifyContent: "flex-start", fontSize: 11, height: 26, overflow: "hidden", textOverflow: "ellipsis" }}
                  onClick={() => props.onJumpToMatch(m)}
                >
                  P{m.pageIndex + 1}: {m.snippet}
                </button>
              ))}
            </div>
          )}
        </div>
      )}

      {selectedBlock && (
        <div className="inspector-section">
          <div className="section-title">Text Style ({selectedBlock.source})</div>
          <div className="field-row">
            <span className="field-label">Size</span>
            <input
              className="text-input"
              type="number"
              min={6}
              max={96}
              step={0.5}
              value={selectedBlock.style.fontSize}
              onChange={(e) =>
                props.onUpdateBlock(selectedBlock.id, {
                  style: { ...selectedBlock.style, fontSize: Math.max(6, Number(e.target.value) || 12) },
                })
              }
            />
            <button
              className={`tb-btn ${selectedBlock.style.isBold ? "active" : ""}`}
              onClick={() =>
                props.onUpdateBlock(selectedBlock.id, {
                  style: { ...selectedBlock.style, isBold: !selectedBlock.style.isBold },
                })
              }
              title="Bold"
            >
              <Bold size={14} />
            </button>
            <button
              className={`tb-btn ${selectedBlock.style.isItalic ? "active" : ""}`}
              onClick={() =>
                props.onUpdateBlock(selectedBlock.id, {
                  style: { ...selectedBlock.style, isItalic: !selectedBlock.style.isItalic },
                })
              }
              title="Italic"
            >
              <Italic size={14} />
            </button>
          </div>
          <div className="field-row">
            <span className="field-label">Color</span>
            <input
              type="color"
              value={rgbaToHex(selectedBlock.style.color)}
              onChange={(e) =>
                props.onUpdateBlock(selectedBlock.id, {
                  style: { ...selectedBlock.style, color: hexToRgba(e.target.value) },
                })
              }
            />
            <select
              className="select-input"
              value={selectedBlock.style.alignment}
              onChange={(e) =>
                props.onUpdateBlock(selectedBlock.id, {
                  style: { ...selectedBlock.style, alignment: e.target.value as TextAlign },
                })
              }
            >
              <option value="left">Left</option>
              <option value="center">Center</option>
              <option value="right">Right</option>
            </select>
          </div>
          <button
            className="action-btn danger"
            onClick={() => props.onDeleteBlock(selectedBlock.id)}
          >
            <Trash2 size={14} />
            <span>Delete Text Block</span>
          </button>
        </div>
      )}

      {selectedOverlay && (
        <div className="inspector-section">
          <div className="section-title">Selected Item ({selectedOverlay.kind})</div>
          {selectedOverlay.kind === "image" && (
            <>
              <div className="field-row">
                <span className="field-label">Size</span>
                <input
                  type="range"
                  min={20}
                  max={360}
                  value={Math.round(selectedOverlay.bounds.width)}
                  onChange={(e) =>
                    props.onResizeOverlayWidth(selectedOverlay.id, Number(e.target.value))
                  }
                  style={{ flex: 1 }}
                />
              </div>
              <div style={{ fontSize: 11, color: "var(--text-muted)" }}>
                {Math.round(selectedOverlay.bounds.width)} × {Math.round(selectedOverlay.bounds.height)} pt
              </div>
              <button
                className="action-btn"
                onClick={() => props.onRemoveOverlayBg(selectedOverlay.id)}
              >
                <Sparkles size={14} />
                <span>Remove Light Background</span>
              </button>
            </>
          )}
          <button
            className="action-btn danger"
            onClick={() => props.onDeleteOverlay(selectedOverlay.id)}
          >
            <Trash2 size={14} />
            <span>Delete Item</span>
          </button>
        </div>
      )}

      <div className="inspector-section">
        <div className="section-title">Document Metadata</div>
        {(["title", "author", "subject", "keywords"] as const).map((field) => (
          <div className="field-row" key={field}>
            <span className="field-label" style={{ textTransform: "capitalize" }}>
              {field}
            </span>
            <input
              className="text-input"
              value={props.metadata[field]}
              onChange={(e) =>
                props.onUpdateMetadata({ ...props.metadata, [field]: e.target.value })
              }
            />
          </div>
        ))}
      </div>

      <div className="inspector-section">
        <div className="section-title">Quick Tips</div>
        <div style={{ fontSize: 11.5, color: "var(--text-secondary)", lineHeight: 1.5 }}>
          • In <b>Edit Text</b> mode, click any dashed box to edit Korean/English directly.<br />
          • Drag across any unboxed area to OCR and replace it.<br />
          • Drag stamp/signature corners to resize (hold <b>Shift</b> for free ratio).<br />
          • OCR Engine: {props.ocrStatusText}
        </div>
      </div>
    </aside>
  );
}
