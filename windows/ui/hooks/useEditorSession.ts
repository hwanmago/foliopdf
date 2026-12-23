import { useCallback, useEffect, useRef, useState } from "react";
import { open, save } from "@tauri-apps/plugin-dialog";
import { api } from "../api";
import { useEditorShortcuts } from "./useEditorShortcuts";
import { useImagePlacement } from "./useImagePlacement";
import {
  isBlockModified,
  type DocumentMetadata,
  type DocumentSummary,
  type EditableTextBlock,
  type EditorTool,
  type OverlayAnnotation,
  type PageOperationPayload,
  type Rect,
  type RenderPageResult,
  type SearchMatch,
} from "../types";

interface Snapshot {
  blocksByPage: Record<number, EditableTextBlock[]>;
  overlays: OverlayAnnotation[];
}

export function useEditorSession() {
  const [doc, setDoc] = useState<DocumentSummary | null>(null);
  const [currentPage, setCurrentPage] = useState(0);
  const [renderedPage, setRenderedPage] = useState<RenderPageResult | null>(null);
  const [thumbnails, setThumbnails] = useState<Record<number, string>>({});
  const [zoom, setZoom] = useState(1.2);
  const [activeTool, setActiveTool] = useState<EditorTool>("editText");
  const [blocksByPage, setBlocksByPage] = useState<Record<number, EditableTextBlock[]>>({});
  const [overlays, setOverlays] = useState<OverlayAnnotation[]>([]);
  const [metadata, setMetadata] = useState<DocumentMetadata>({
    title: "",
    author: "",
    subject: "",
    keywords: "",
  });

  const [selectedBlockId, setSelectedBlockId] = useState<string | null>(null);
  const [selectedOverlayId, setSelectedOverlayId] = useState<string | null>(null);
  const [editingBlockId, setEditingBlockId] = useState<string | null>(null);

  const [undoStack, setUndoStack] = useState<Snapshot[]>([]);
  const [redoStack, setRedoStack] = useState<Snapshot[]>([]);
  const [isDirty, setIsDirty] = useState(false);
  const [isBusy, setIsBusy] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const [statusMessage, setStatusMessage] = useState("Ready");
  const [ocrStatusText, setOcrStatusText] = useState("Checking...");

  const [showSearch, setShowSearch] = useState(false);
  const [searchQuery, setSearchQuery] = useState("");
  const [searchMatches, setSearchMatches] = useState<SearchMatch[]>([]);

  const docGenRef = useRef(0);
  const editorFlushRef = useRef<(() => void) | null>(null);

  const pushUndo = useCallback(() => {
    setUndoStack((prev) => [...prev.slice(-39), { blocksByPage, overlays }]);
    setRedoStack([]);
  }, [blocksByPage, overlays]);

  const loadPageAssets = useCallback(
    async (pageIdx: number, gen: number, currentZoom: number) => {
      try {
        const rendered = await api.renderPage(pageIdx, Math.max(1.5, currentZoom * 1.5));
        if (docGenRef.current !== gen) return;
        setRenderedPage(rendered);

        const extracted = await api.extractPageBlocks(pageIdx);
        if (docGenRef.current !== gen) return;
        setBlocksByPage((prev) => (prev[pageIdx] ? prev : { ...prev, [pageIdx]: extracted }));
      } catch (err) {
        if (docGenRef.current === gen) {
          setErrorMessage(String(err));
        }
      }
    },
    []
  );

  const refreshThumbnails = useCallback(async (pageCount: number, gen: number) => {
    const map: Record<number, string> = {};
    for (let i = 0; i < Math.min(pageCount, 40); i++) {
      try {
        const res = await api.renderPage(i, 0.25);
        if (docGenRef.current !== gen) return;
        map[i] = res.pngBase64;
      } catch {
        // Skip thumbnail error for individual page
      }
    }
    if (docGenRef.current === gen) {
      setThumbnails(map);
    }
  }, []);

  const applyNewDocument = useCallback(
    async (summary: DocumentSummary, keepPage = 0) => {
      docGenRef.current += 1;
      const gen = docGenRef.current;
      const safePage = Math.max(0, Math.min(keepPage, summary.pages.length - 1));
      setDoc(summary);
      setMetadata(summary.metadata);
      setCurrentPage(safePage);
      setBlocksByPage({});
      setOverlays([]);
      setUndoStack([]);
      setRedoStack([]);
      setSelectedBlockId(null);
      setSelectedOverlayId(null);
      setEditingBlockId(null);
      setIsDirty(false);
      setIsBusy(false);
      setErrorMessage(null);
      setStatusMessage(`Opened ${summary.fileName}`);
      await loadPageAssets(safePage, gen, zoom);
      void refreshThumbnails(summary.pages.length, gen);
    },
    [loadPageAssets, refreshThumbnails, zoom]
  );

  useEffect(() => {
    api
      .getOcrStatus()
      .then((s) =>
        setOcrStatusText(
          s.available
            ? `Windows OCR (${s.languages.join(", ") || "ready"})`
            : "Offline OCR unavailable (install Windows language pack)"
        )
      )
      .catch(() => setOcrStatusText("Unavailable"));

    api
      .getInitialFileArg()
      .then(async (argPath) => {
        if (argPath) {
          const summary = await api.openDocument(argPath);
          await applyNewDocument(summary);
        }
      })
      .catch(() => {});
  }, []);

  const openPdf = useCallback(async () => {
    const selected = await open({
      multiple: false,
      filters: [{ name: "PDF Document", extensions: ["pdf"] }],
    });
    if (typeof selected === "string") {
      setIsBusy(true);
      try {
        const summary = await api.openDocument(selected);
        await applyNewDocument(summary);
      } catch (err) {
        setErrorMessage(String(err));
        setIsBusy(false);
      }
    }
  }, [applyNewDocument]);

  const newBlankPdf = useCallback(async () => {
    setIsBusy(true);
    try {
      const summary = await api.newBlankDocument();
      await applyNewDocument(summary);
    } catch (err) {
      setErrorMessage(String(err));
      setIsBusy(false);
    }
  }, [applyNewDocument]);

  const selectPage = useCallback(
    async (pageIdx: number) => {
      if (!doc) return;
      editorFlushRef.current?.();
      setCurrentPage(pageIdx);
      setSelectedBlockId(null);
      setSelectedOverlayId(null);
      setEditingBlockId(null);
      await loadPageAssets(pageIdx, docGenRef.current, zoom);
    },
    [doc, loadPageAssets, zoom]
  );

  const savePdf = useCallback(
    async (forceSaveAs = false) => {
      if (!doc) return;
      editorFlushRef.current?.();
      let dest = forceSaveAs ? null : doc.filePath ?? null;
      if (!dest) {
        const picked = await save({
          defaultPath: doc.fileName || "Untitled.pdf",
          filters: [{ name: "PDF Document", extensions: ["pdf"] }],
        });
        if (!picked) return;
        dest = picked;
      }

      setIsBusy(true);
      setErrorMessage(null);
      setStatusMessage("Saving PDF...");
      try {
        const allBlocks = Object.values(blocksByPage).flat();
        const summary = await api.saveDocument(dest, {
          textBlocks: allBlocks,
          overlays,
          metadata,
        });
        await applyNewDocument(summary, currentPage);
        setStatusMessage(`Saved to ${summary.fileName}`);
      } catch (err) {
        setErrorMessage(String(err));
        setStatusMessage("Save failed");
      } finally {
        setIsBusy(false);
      }
    },
    [applyNewDocument, blocksByPage, currentPage, doc, metadata, overlays]
  );

  const currentBlocks = blocksByPage[currentPage] ?? [];
  const currentOverlays = overlays.filter((o) => o.pageIndex === currentPage);

  const updateBlockText = useCallback(
    (id: string, text: string) => {
      setBlocksByPage((prev) => {
        const list = prev[currentPage] ?? [];
        const target = list.find((b) => b.id === id);
        if (!target || target.text === text) return prev;
        pushUndo();
        setIsDirty(true);
        return {
          ...prev,
          [currentPage]: list.map((b) => (b.id === id ? { ...b, text } : b)),
        };
      });
    },
    [currentPage, pushUndo]
  );

  const updateBlock = useCallback(
    (id: string, patch: Partial<EditableTextBlock>) => {
      pushUndo();
      setIsDirty(true);
      setBlocksByPage((prev) => ({
        ...prev,
        [currentPage]: (prev[currentPage] ?? []).map((b) =>
          b.id === id ? { ...b, ...patch } : b
        ),
      }));
    },
    [currentPage, pushUndo]
  );

  const deleteBlock = useCallback(
    (id: string) => {
      pushUndo();
      setIsDirty(true);
      setBlocksByPage((prev) => ({
        ...prev,
        [currentPage]: (prev[currentPage] ?? []).map((b) =>
          b.id === id ? { ...b, isDeleted: true } : b
        ),
      }));
      setSelectedBlockId(null);
      setEditingBlockId(null);
    },
    [currentPage, pushUndo]
  );

  const addTextBlockAt = useCallback(
    (rect: Rect) => {
      pushUndo();
      const id = crypto.randomUUID();
      const block: EditableTextBlock = {
        id,
        pageIndex: currentPage,
        bounds: rect,
        originalBounds: rect,
        text: "New Text",
        originalText: "",
        style: {
          fontName: "Malgun Gothic",
          fontSize: 13,
          isBold: false,
          isItalic: false,
          color: { r: 0, g: 0, b: 0, a: 1 },
          alignment: "left",
          lineSpacing: 1.18,
        },
        originalStyle: {
          fontName: "Malgun Gothic",
          fontSize: 13,
          isBold: false,
          isItalic: false,
          color: { r: 0, g: 0, b: 0, a: 1 },
          alignment: "left",
          lineSpacing: 1.18,
        },
        source: "userAdded",
        backgroundColor: { r: 1, g: 1, b: 1, a: 1 },
        isDeleted: false,
        isSingleLine: false,
      };
      setBlocksByPage((prev) => ({
        ...prev,
        [currentPage]: [...(prev[currentPage] ?? []), block],
      }));
      setSelectedBlockId(id);
      setEditingBlockId(id);
      setIsDirty(true);
    },
    [currentPage, pushUndo]
  );

  const dragRegionEdit = useCallback(
    async (rect: Rect) => {
      setIsBusy(true);
      try {
        const block = await api.ocrDragRegion(currentPage, rect);
        pushUndo();
        setBlocksByPage((prev) => ({
          ...prev,
          [currentPage]: [...(prev[currentPage] ?? []), block],
        }));
        setSelectedBlockId(block.id);
        setEditingBlockId(block.id);
        setIsDirty(true);
      } catch (err) {
        setErrorMessage(String(err));
      } finally {
        setIsBusy(false);
      }
    },
    [currentPage, pushUndo]
  );

  const runOcrOnCurrentPage = useCallback(async () => {
    if (!doc) return;
    setIsBusy(true);
    setStatusMessage("Running offline OCR...");
    try {
      const merged = await api.runPageOcr(currentPage, currentBlocks);
      setBlocksByPage((prev) => ({ ...prev, [currentPage]: merged }));
      setStatusMessage(`OCR complete (${merged.length} text blocks)`);
    } catch (err) {
      setErrorMessage(String(err));
    } finally {
      setIsBusy(false);
    }
  }, [currentBlocks, currentPage, doc]);

  const addOverlay = useCallback(
    (payload: Omit<OverlayAnnotation, "id" | "pageIndex">) => {
      pushUndo();
      const id = crypto.randomUUID();
      setOverlays((prev) => [...prev, { ...payload, id, pageIndex: currentPage }]);
      setSelectedOverlayId(id);
      setSelectedBlockId(null);
      setIsDirty(true);
    },
    [currentPage, pushUndo]
  );

  const updateOverlayBounds = useCallback(
    (id: string, bounds: Rect, commitHistory: boolean) => {
      if (commitHistory) pushUndo();
      setIsDirty(true);
      setOverlays((prev) => prev.map((o) => (o.id === id ? { ...o, bounds } : o)));
    },
    [pushUndo]
  );

  const {
    pendingImageB64,
    pendingImageWidth,
    resizeOverlayWidth,
    removeOverlayBg,
    queueImagePlacement,
    placePendingImage,
    pickAndQueueImage,
  } = useImagePlacement({
    overlays,
    pushUndo,
    setOverlays,
    addOverlay,
    setActiveTool,
    setIsDirty,
    setIsBusy,
    setStatusMessage,
    setErrorMessage,
  });

  const deleteOverlay = useCallback(
    (id: string) => {
      pushUndo();
      setOverlays((prev) => prev.filter((o) => o.id !== id));
      setSelectedOverlayId(null);
      setIsDirty(true);
    },
    [pushUndo]
  );

  const handlePageOp = useCallback(
    async (operation: PageOperationPayload) => {
      if (!doc) return;
      setIsBusy(true);
      try {
        const summary = await api.pageOperation(operation);
        await applyNewDocument(summary, Math.min(currentPage, summary.pages.length - 1));
      } catch (err) {
        setErrorMessage(String(err));
        setIsBusy(false);
      }
    },
    [applyNewDocument, currentPage, doc]
  );

  const mergePdf = useCallback(async () => {
    const selected = await open({
      multiple: false,
      filters: [{ name: "PDF Document", extensions: ["pdf"] }],
    });
    if (typeof selected === "string") {
      setIsBusy(true);
      try {
        const summary = await api.mergePdfFile(selected);
        await applyNewDocument(summary, currentPage);
      } catch (err) {
        setErrorMessage(String(err));
        setIsBusy(false);
      }
    }
  }, [applyNewDocument, currentPage]);

  const extractCurrentPage = useCallback(async () => {
    const dest = await save({
      defaultPath: `Page_${currentPage + 1}.pdf`,
      filters: [{ name: "PDF Document", extensions: ["pdf"] }],
    });
    if (dest) {
      try {
        await api.extractPagesToFile([currentPage], dest);
        setStatusMessage(`Extracted page ${currentPage + 1}`);
      } catch (err) {
        setErrorMessage(String(err));
      }
    }
  }, [currentPage]);

  const runSearch = useCallback(async () => {
    if (!doc || !searchQuery.trim()) return;
    try {
      const results = await api.searchDocument(searchQuery);
      setSearchMatches(results);
      setStatusMessage(`${results.length} matches found`);
    } catch (err) {
      setErrorMessage(String(err));
    }
  }, [doc, searchQuery]);

  const undo = useCallback(() => {
    if (undoStack.length === 0) return;
    const prev = undoStack[undoStack.length - 1];
    setRedoStack((r) => [...r, { blocksByPage, overlays }]);
    setUndoStack((u) => u.slice(0, -1));
    setBlocksByPage(prev.blocksByPage);
    setOverlays(prev.overlays);
    setIsDirty(true);
  }, [blocksByPage, overlays, undoStack]);

  const redo = useCallback(() => {
    if (redoStack.length === 0) return;
    const next = redoStack[redoStack.length - 1];
    setUndoStack((u) => [...u, { blocksByPage, overlays }]);
    setRedoStack((r) => r.slice(0, -1));
    setBlocksByPage(next.blocksByPage);
    setOverlays(next.overlays);
    setIsDirty(true);
  }, [blocksByPage, overlays, redoStack]);

  useEditorShortcuts({
    openPdf,
    newBlankPdf,
    savePdf,
    setShowSearch,
    setActiveTool,
    setZoom,
    undo,
    redo,
    selectedOverlayId,
    selectedBlockId,
    deleteOverlay,
    deleteBlock,
  });

  const modifiedCount =
    Object.values(blocksByPage).flat().filter(isBlockModified).length + overlays.length;

  return {
    doc,
    currentPage,
    renderedPage,
    thumbnails,
    zoom,
    setZoom,
    activeTool,
    setActiveTool,
    currentBlocks,
    currentOverlays,
    metadata,
    setMetadata: (m: DocumentMetadata) => {
      setMetadata(m);
      setIsDirty(true);
    },
    selectedBlockId,
    setSelectedBlockId,
    selectedOverlayId,
    setSelectedOverlayId,
    editingBlockId,
    setEditingBlockId,
    pendingImageB64,
    pendingImageWidth,
    canUndo: undoStack.length > 0,
    canRedo: redoStack.length > 0,
    isDirty,
    isBusy,
    errorMessage,
    setErrorMessage,
    statusMessage,
    ocrStatusText,
    showSearch,
    setShowSearch,
    searchQuery,
    setSearchQuery,
    searchMatches,
    modifiedCount,
    editorFlushRef,
    openPdf,
    newBlankPdf,
    selectPage,
    savePdf,
    undo,
    redo,
    updateBlockText,
    updateBlock,
    deleteBlock,
    addTextBlockAt,
    dragRegionEdit,
    runOcrOnCurrentPage,
    addOverlay,
    updateOverlayBounds,
    resizeOverlayWidth,
    removeOverlayBg,
    deleteOverlay,
    queueImagePlacement,
    placePendingImage,
    pickAndQueueImage,
    handlePageOp,
    mergePdf,
    extractCurrentPage,
    runSearch,
  };
}
