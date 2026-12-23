import { useState } from "react";
import { FilePlus2, FolderOpen } from "lucide-react";
import { InspectorPanel } from "./components/InspectorPanel";
import { PageSidebar } from "./components/PageSidebar";
import { PdfCanvas } from "./components/PdfCanvas";
import { SignaturePadModal } from "./components/SignaturePadModal";
import { StampLibraryModal } from "./components/StampLibraryModal";
import { Toolbar } from "./components/Toolbar";
import { useEditorSession } from "./hooks/useEditorSession";

export default function App() {
  const s = useEditorSession();
  const [showSignModal, setShowSignModal] = useState(false);
  const [showStampModal, setShowStampModal] = useState(false);

  const selectedBlock = s.currentBlocks.find((b) => b.id === s.selectedBlockId) ?? null;
  const selectedOverlay = s.currentOverlays.find((o) => o.id === s.selectedOverlayId) ?? null;

  return (
    <div className="app-shell">
      <Toolbar
        hasDocument={Boolean(s.doc)}
        isDirty={s.isDirty}
        isBusy={s.isBusy}
        activeTool={s.activeTool}
        zoom={s.zoom}
        canUndo={s.canUndo}
        canRedo={s.canRedo}
        showSearch={s.showSearch}
        onOpen={s.openPdf}
        onNew={s.newBlankPdf}
        onSave={() => s.savePdf(false)}
        onSaveAs={() => s.savePdf(true)}
        onUndo={s.undo}
        onRedo={s.redo}
        onSelectTool={s.setActiveTool}
        onOpenSignature={() => setShowSignModal(true)}
        onOpenStamp={() => setShowStampModal(true)}
        onPickImage={s.pickAndQueueImage}
        onRunOcr={s.runOcrOnCurrentPage}
        onZoomChange={s.setZoom}
        onToggleSearch={() => s.setShowSearch((v) => !v)}
      />

      <main className="workspace">
        {s.doc ? (
          <>
            <PageSidebar
              pages={s.doc.pages}
              thumbnails={s.thumbnails}
              currentPage={s.currentPage}
              onSelectPage={s.selectPage}
              onPageOp={s.handlePageOp}
              onMergePdf={s.mergePdf}
              onExtractPage={s.extractCurrentPage}
            />

            <section className="canvas-viewport">
              <PdfCanvas
                page={s.renderedPage}
                zoom={s.zoom}
                activeTool={s.activeTool}
                blocks={s.currentBlocks}
                overlays={s.currentOverlays}
                selectedBlockId={s.selectedBlockId}
                selectedOverlayId={s.selectedOverlayId}
                editingBlockId={s.editingBlockId}
                pendingImageB64={s.pendingImageB64}
                pendingImageWidth={s.pendingImageWidth}
                onSelectBlock={s.setSelectedBlockId}
                onStartEditBlock={s.setEditingBlockId}
                onUpdateBlockText={s.updateBlockText}
                onSelectOverlay={s.setSelectedOverlayId}
                onUpdateOverlayBounds={s.updateOverlayBounds}
                onAddTextBlockAt={s.addTextBlockAt}
                onDragRegionEdit={s.dragRegionEdit}
                onAddOverlay={s.addOverlay}
                onPlacePendingImage={s.placePendingImage}
                editorFlushRef={s.editorFlushRef}
              />
            </section>

            <InspectorPanel
              selectedBlock={selectedBlock}
              selectedOverlay={selectedOverlay}
              metadata={s.metadata}
              showSearch={s.showSearch}
              searchQuery={s.searchQuery}
              searchMatches={s.searchMatches}
              ocrStatusText={s.ocrStatusText}
              onUpdateBlock={s.updateBlock}
              onDeleteBlock={s.deleteBlock}
              onResizeOverlayWidth={s.resizeOverlayWidth}
              onRemoveOverlayBg={s.removeOverlayBg}
              onDeleteOverlay={s.deleteOverlay}
              onUpdateMetadata={s.setMetadata}
              onSearchChange={s.setSearchQuery}
              onRunSearch={s.runSearch}
              onJumpToMatch={(m) => s.selectPage(m.pageIndex)}
            />
          </>
        ) : (
          <div className="empty-state">
            <h2 style={{ margin: 0, fontSize: 20 }}>FolioPDF for Windows</h2>
            <p style={{ margin: 0, maxWidth: 420, lineHeight: 1.55 }}>
              100% offline native PDF editor with zero-ghost-text stream replacement, Korean/English
              editing, Windows OCR, permanent redaction, and reusable stamp library.
            </p>
            <div style={{ display: "flex", gap: 8 }}>
              <button className="action-btn primary" onClick={s.openPdf}>
                <FolderOpen size={15} />
                <span>Open PDF…</span>
              </button>
              <button className="action-btn" onClick={s.newBlankPdf}>
                <FilePlus2 size={15} />
                <span>New Blank PDF</span>
              </button>
            </div>
          </div>
        )}
      </main>

      <footer className="status-bar">
        <span className={s.errorMessage ? "status-error" : ""}>
          {s.errorMessage ?? s.statusMessage}
        </span>
        <span>
          {s.doc
            ? `${s.doc.fileName} · Page ${s.currentPage + 1}/${s.doc.pages.length} · ${s.modifiedCount} edit(s)`
            : "100% Offline"}
        </span>
      </footer>

      {showSignModal && (
        <SignaturePadModal
          onClose={() => setShowSignModal(false)}
          onPlaceSignature={(b64) => s.queueImagePlacement(b64, 150)}
        />
      )}

      {showStampModal && (
        <StampLibraryModal
          onClose={() => setShowStampModal(false)}
          onPlaceStamp={(b64) => s.queueImagePlacement(b64, 72)}
        />
      )}
    </div>
  );
}
