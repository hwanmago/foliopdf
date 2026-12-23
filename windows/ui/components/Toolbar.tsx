import {
  ArrowUpRight,
  Circle,
  EyeOff,
  FilePlus2,
  FolderOpen,
  Highlighter,
  Image as ImageIcon,
  Minus,
  MousePointer2,
  PenTool,
  Plus,
  Redo2,
  Save,
  SaveAll,
  ScanText,
  Search,
  Square,
  Stamp,
  StickyNote,
  Strikethrough,
  Type,
  Underline,
  Undo2,
  Wand2,
} from "lucide-react";
import type { EditorTool } from "../types";

interface ToolbarProps {
  hasDocument: boolean;
  isDirty: boolean;
  isBusy: boolean;
  activeTool: EditorTool;
  zoom: number;
  canUndo: boolean;
  canRedo: boolean;
  showSearch: boolean;
  onOpen: () => void;
  onNew: () => void;
  onSave: () => void;
  onSaveAs: () => void;
  onUndo: () => void;
  onRedo: () => void;
  onSelectTool: (tool: EditorTool) => void;
  onOpenSignature: () => void;
  onOpenStamp: () => void;
  onPickImage: () => void;
  onRunOcr: () => void;
  onZoomChange: (zoom: number) => void;
  onToggleSearch: () => void;
}

const TOOL_BUTTONS: Array<{ id: EditorTool; label: string; icon: React.ReactNode }> = [
  { id: "select", label: "Select", icon: <MousePointer2 size={16} /> },
  { id: "editText", label: "Edit Text (Ctrl+E)", icon: <Wand2 size={16} /> },
  { id: "addText", label: "Add Text (Ctrl+T)", icon: <Type size={16} /> },
  { id: "redact", label: "Redact", icon: <EyeOff size={16} /> },
  { id: "highlight", label: "Highlight", icon: <Highlighter size={16} /> },
  { id: "underline", label: "Underline", icon: <Underline size={16} /> },
  { id: "strikeout", label: "Strikeout", icon: <Strikethrough size={16} /> },
  { id: "ink", label: "Ink", icon: <PenTool size={16} /> },
  { id: "rectangle", label: "Rectangle", icon: <Square size={16} /> },
  { id: "ellipse", label: "Ellipse", icon: <Circle size={16} /> },
  { id: "arrow", label: "Arrow", icon: <ArrowUpRight size={16} /> },
  { id: "note", label: "Sticky Note", icon: <StickyNote size={16} /> },
];

export function Toolbar(props: ToolbarProps) {
  return (
    <header className="toolbar">
      <div className="toolbar-group">
        <button className="tb-btn" onClick={props.onOpen} title="Open PDF (Ctrl+O)">
          <FolderOpen size={16} />
          <span>Open</span>
        </button>
        <button className="tb-btn" onClick={props.onNew} title="New Blank PDF (Ctrl+N)">
          <FilePlus2 size={16} />
        </button>
        <button
          className="tb-btn primary"
          onClick={props.onSave}
          disabled={!props.hasDocument || props.isBusy}
          title="Save (Ctrl+S)"
        >
          <Save size={15} />
          <span>{props.isDirty ? "Save*" : "Save"}</span>
        </button>
        <button
          className="tb-btn"
          onClick={props.onSaveAs}
          disabled={!props.hasDocument || props.isBusy}
          title="Save As (Ctrl+Shift+S)"
        >
          <SaveAll size={16} />
        </button>
      </div>

      <div className="toolbar-divider" />

      <div className="toolbar-group">
        <button className="tb-btn" onClick={props.onUndo} disabled={!props.canUndo} title="Undo (Ctrl+Z)">
          <Undo2 size={16} />
        </button>
        <button className="tb-btn" onClick={props.onRedo} disabled={!props.canRedo} title="Redo (Ctrl+Y)">
          <Redo2 size={16} />
        </button>
      </div>

      <div className="toolbar-divider" />

      <div className="toolbar-group">
        {TOOL_BUTTONS.map((t) => (
          <button
            key={t.id}
            className={`tb-btn ${props.activeTool === t.id ? "active" : ""}`}
            onClick={() => props.onSelectTool(t.id)}
            disabled={!props.hasDocument}
            title={t.label}
          >
            {t.icon}
          </button>
        ))}
      </div>

      <div className="toolbar-divider" />

      <div className="toolbar-group">
        <button
          className="tb-btn"
          onClick={props.onOpenSignature}
          disabled={!props.hasDocument}
          title="Signature Library"
        >
          <PenTool size={15} />
          <span>Sign</span>
        </button>
        <button
          className="tb-btn"
          onClick={props.onOpenStamp}
          disabled={!props.hasDocument}
          title="Stamp Library & Seal Generator"
        >
          <Stamp size={15} />
          <span>Stamp</span>
        </button>
        <button
          className="tb-btn"
          onClick={props.onPickImage}
          disabled={!props.hasDocument}
          title="Insert Image"
        >
          <ImageIcon size={15} />
        </button>
        <button
          className="tb-btn"
          onClick={props.onRunOcr}
          disabled={!props.hasDocument || props.isBusy}
          title="Run Offline OCR on Current Page"
        >
          <ScanText size={15} />
          <span>OCR</span>
        </button>
      </div>

      <div className="toolbar-spacer" />

      <div className="toolbar-group">
        <button
          className="tb-btn"
          onClick={() => props.onZoomChange(Math.max(0.5, Number((props.zoom - 0.15).toFixed(2))))}
          disabled={!props.hasDocument}
          title="Zoom Out"
        >
          <Minus size={14} />
        </button>
        <button
          className="tb-btn"
          onClick={() => props.onZoomChange(1.0)}
          disabled={!props.hasDocument}
          title="Reset Zoom (Ctrl+0)"
        >
          <span style={{ fontSize: 12, minWidth: 38, textAlign: "center" }}>
            {Math.round(props.zoom * 100)}%
          </span>
        </button>
        <button
          className="tb-btn"
          onClick={() => props.onZoomChange(Math.min(3.0, Number((props.zoom + 0.15).toFixed(2))))}
          disabled={!props.hasDocument}
          title="Zoom In"
        >
          <Plus size={14} />
        </button>
        <button
          className={`tb-btn ${props.showSearch ? "active" : ""}`}
          onClick={props.onToggleSearch}
          disabled={!props.hasDocument}
          title="Find Text (Ctrl+F)"
        >
          <Search size={15} />
        </button>
      </div>
    </header>
  );
}
