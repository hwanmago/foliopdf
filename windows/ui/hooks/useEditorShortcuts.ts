import { useEffect } from "react";
import type { EditorTool } from "../types";

interface ShortcutHandlers {
  openPdf: () => void;
  newBlankPdf: () => void;
  savePdf: (forceSaveAs: boolean) => void;
  setShowSearch: (v: boolean) => void;
  setActiveTool: (tool: EditorTool) => void;
  setZoom: (fn: (prev: number) => number) => void;
  undo: () => void;
  redo: () => void;
  selectedOverlayId: string | null;
  selectedBlockId: string | null;
  deleteOverlay: (id: string) => void;
  deleteBlock: (id: string) => void;
}

export function useEditorShortcuts(h: ShortcutHandlers) {
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const mod = e.ctrlKey || e.metaKey;
      const inInput =
        document.activeElement?.tagName === "INPUT" ||
        document.activeElement?.tagName === "TEXTAREA";

      if (mod && e.key.toLowerCase() === "o") {
        e.preventDefault();
        h.openPdf();
      } else if (mod && e.key.toLowerCase() === "n") {
        e.preventDefault();
        h.newBlankPdf();
      } else if (mod && e.shiftKey && e.key.toLowerCase() === "s") {
        e.preventDefault();
        h.savePdf(true);
      } else if (mod && e.key.toLowerCase() === "s") {
        e.preventDefault();
        h.savePdf(false);
      } else if (mod && e.key.toLowerCase() === "f") {
        e.preventDefault();
        h.setShowSearch(true);
      } else if (mod && e.key.toLowerCase() === "e") {
        e.preventDefault();
        h.setActiveTool("editText");
      } else if (mod && e.key.toLowerCase() === "t") {
        e.preventDefault();
        h.setActiveTool("addText");
      } else if (mod && e.key === "0") {
        e.preventDefault();
        h.setZoom(() => 1.0);
      } else if (mod && (e.key === "=" || e.key === "+")) {
        e.preventDefault();
        h.setZoom((z) => Math.min(3.0, Number((z + 0.15).toFixed(2))));
      } else if (mod && e.key === "-") {
        e.preventDefault();
        h.setZoom((z) => Math.max(0.5, Number((z - 0.15).toFixed(2))));
      } else if (!inInput && mod && e.shiftKey && e.key.toLowerCase() === "z") {
        e.preventDefault();
        h.redo();
      } else if (!inInput && mod && e.key.toLowerCase() === "y") {
        e.preventDefault();
        h.redo();
      } else if (!inInput && mod && e.key.toLowerCase() === "z") {
        e.preventDefault();
        h.undo();
      } else if (!inInput && (e.key === "Delete" || e.key === "Backspace")) {
        if (h.selectedOverlayId) h.deleteOverlay(h.selectedOverlayId);
        else if (h.selectedBlockId) h.deleteBlock(h.selectedBlockId);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [h]);
}
