import { useState } from "react";
import {
  Copy,
  FileOutput,
  FilePlus,
  Merge,
  RotateCcw,
  RotateCw,
  Trash2,
} from "lucide-react";
import type { PageInfo, PageOperationPayload } from "../types";

interface PageSidebarProps {
  pages: PageInfo[];
  thumbnails: Record<number, string>;
  currentPage: number;
  onSelectPage: (index: number) => void;
  onPageOp: (op: PageOperationPayload) => void;
  onMergePdf: () => void;
  onExtractPage: () => void;
}

export function PageSidebar(props: PageSidebarProps) {
  const [dragIndex, setDragIndex] = useState<number | null>(null);

  return (
    <aside className="sidebar">
      <div className="sidebar-header">
        <span>Pages ({props.pages.length})</span>
      </div>
      <div className="sidebar-actions">
        <button
          className="tb-btn"
          title="Rotate Left"
          onClick={() => props.onPageOp({ op: "rotateLeft", pageIndex: props.currentPage })}
        >
          <RotateCcw size={14} />
        </button>
        <button
          className="tb-btn"
          title="Rotate Right"
          onClick={() => props.onPageOp({ op: "rotateRight", pageIndex: props.currentPage })}
        >
          <RotateCw size={14} />
        </button>
        <button
          className="tb-btn"
          title="Insert Blank Page"
          onClick={() =>
            props.onPageOp({ op: "insertBlank", atIndex: props.currentPage + 1 })
          }
        >
          <FilePlus size={14} />
        </button>
        <button
          className="tb-btn"
          title="Duplicate Page"
          onClick={() => props.onPageOp({ op: "duplicate", pageIndex: props.currentPage })}
        >
          <Copy size={14} />
        </button>
        <button className="tb-btn" title="Merge Another PDF" onClick={props.onMergePdf}>
          <Merge size={14} />
        </button>
        <button className="tb-btn" title="Extract Current Page" onClick={props.onExtractPage}>
          <FileOutput size={14} />
        </button>
        <button
          className="tb-btn danger-outline"
          title="Delete Current Page"
          disabled={props.pages.length <= 1}
          onClick={() => props.onPageOp({ op: "delete", pageIndex: props.currentPage })}
        >
          <Trash2 size={14} />
        </button>
      </div>

      <div className="thumb-list">
        {props.pages.map((p) => {
          const thumb = props.thumbnails[p.index];
          return (
            <div
              key={p.index}
              className={`thumb-card ${p.index === props.currentPage ? "active" : ""}`}
              draggable
              onClick={() => props.onSelectPage(p.index)}
              onDragStart={() => setDragIndex(p.index)}
              onDragOver={(e) => e.preventDefault()}
              onDrop={() => {
                if (dragIndex !== null && dragIndex !== p.index) {
                  props.onPageOp({
                    op: "reorder",
                    fromIndex: dragIndex,
                    toIndex: p.index,
                  });
                }
                setDragIndex(null);
              }}
            >
              {thumb ? (
                <img src={`data:image/png;base64,${thumb}`} alt={`Page ${p.index + 1}`} />
              ) : (
                <div
                  style={{
                    width: 112,
                    height: 150,
                    background: "#ffffff",
                    borderRadius: 3,
                    boxShadow: "0 2px 6px rgba(0,0,0,0.1)",
                  }}
                />
              )}
              <span className="thumb-label">
                {p.index + 1}
                {p.rotation ? ` (${p.rotation}°)` : ""}
              </span>
            </div>
          );
        })}
      </div>
    </aside>
  );
}
