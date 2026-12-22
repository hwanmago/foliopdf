import AppKit
import FolioPDFCore
import PDFKit
import SwiftUI

struct InteractivePDFCanvasView: NSViewRepresentable {
    @ObservedObject var controller: DocumentSessionController
    @Binding var pdfViewRef: PDFView?

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = false
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = NSColor.underPageBackgroundColor
        pdfView.displaysPageBreaks = true
        pdfView.pageBreakMargins = NSEdgeInsets(top: 16, left: 24, bottom: 16, right: 24)
        pdfView.pageOverlayViewProvider = context.coordinator
        context.coordinator.attach(to: pdfView)

        DispatchQueue.main.async {
            pdfViewRef = pdfView
            if let doc = pdfView.document, let first = doc.page(at: 0) {
                let pageW = first.bounds(for: .cropBox).width
                let availW = max(200, pdfView.bounds.width - 48)
                if pageW > 0 {
                    let fit = min(1.0, max(0.5, availW / pageW))
                    pdfView.scaleFactor = fit
                    controller.zoomFactor = fit
                }
            }
        }
        return pdfView
    }

    func updateNSView(_ pdfView: PDFView, context: Context) {
        context.coordinator.controller = controller

        if pdfView.document !== controller.document {
            context.coordinator.clearCachedOverlays()
            pdfView.document = controller.document
            if let doc = controller.document, let first = doc.page(at: min(controller.currentPageIndex, max(0, doc.pageCount - 1))) {
                pdfView.go(to: first)
                let pageW = first.bounds(for: .cropBox).width
                let availW = pdfView.bounds.width - 48
                if pageW > 0 && availW > 200 {
                    let fit = min(1.0, max(0.5, availW / pageW))
                    pdfView.scaleFactor = fit
                    DispatchQueue.main.async {
                        if abs(controller.zoomFactor - fit) > 0.01 {
                            controller.zoomFactor = fit
                        }
                    }
                } else {
                    pdfView.scaleFactor = controller.zoomFactor
                }
            } else {
                pdfView.scaleFactor = controller.zoomFactor
            }
        } else if abs(pdfView.scaleFactor - controller.zoomFactor) > 0.01 {
            pdfView.scaleFactor = controller.zoomFactor
        }

        if let doc = pdfView.document,
           controller.currentPageIndex >= 0,
           controller.currentPageIndex < doc.pageCount,
           let targetPage = doc.page(at: controller.currentPageIndex),
           pdfView.currentPage !== targetPage,
           !context.coordinator.isUpdatingPageFromNotification {
            pdfView.go(to: targetPage)
        }

        // Sync search highlights
        if controller.isSearchVisible && !controller.searchMatches.isEmpty {
            pdfView.highlightedSelections = controller.searchMatches
        } else {
            pdfView.highlightedSelections = nil
        }

        context.coordinator.syncVisibleOverlays()
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency PDFPageOverlayViewProvider {
        var controller: DocumentSessionController
        private weak var pdfView: PDFView?
        private var overlayViews: [ObjectIdentifier: PageOverlayNSView] = [:]
        var isUpdatingPageFromNotification = false

        init(controller: DocumentSessionController) {
            self.controller = controller
            super.init()
        }

        func attach(to pdfView: PDFView) {
            self.pdfView = pdfView
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handlePageChanged),
                name: .PDFViewPageChanged,
                object: pdfView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleScaleChanged),
                name: .PDFViewScaleChanged,
                object: pdfView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleSelectionChanged),
                name: .PDFViewSelectionChanged,
                object: pdfView
            )
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        func clearCachedOverlays() {
            overlayViews.removeAll()
        }

        func syncVisibleOverlays() {
            for overlay in overlayViews.values {
                if let page = overlay.page, let doc = pdfView?.document {
                    let idx = doc.index(for: page)
                    if idx != NSNotFound {
                        overlay.pageIndex = idx
                    }
                }
                overlay.syncState()
            }
        }

        func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
            let key = ObjectIdentifier(page)
            let pageIndex = view.document?.index(for: page) ?? 0
            if let existing = overlayViews[key] {
                existing.pageIndex = max(0, pageIndex)
                existing.syncState()
                return existing
            }
            let overlay = PageOverlayNSView(
                pdfView: view,
                page: page,
                pageIndex: max(0, pageIndex),
                controller: controller
            )
            overlayViews[key] = overlay
            overlay.syncState()
            return overlay
        }

        func pdfView(_ pdfView: PDFView, willDisplayOverlayView overlayView: NSView, for page: PDFPage) {
            if let overlay = overlayView as? PageOverlayNSView {
                overlay.syncState()
            }
        }

        func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) {
            overlayViews.removeValue(forKey: ObjectIdentifier(page))
        }

        @objc private func handlePageChanged() {
            guard let pdfView, let page = pdfView.currentPage, let doc = pdfView.document else { return }
            let idx = doc.index(for: page)
            guard idx != NSNotFound, idx != controller.currentPageIndex else { return }
            isUpdatingPageFromNotification = true
            controller.currentPageIndex = idx
            controller.ensureTextBlocksDetected(for: idx)
            isUpdatingPageFromNotification = false
        }

        @objc private func handleScaleChanged() {
            guard let pdfView else { return }
            let scale = pdfView.scaleFactor
            if abs(scale - controller.zoomFactor) > 0.01 {
                controller.zoomFactor = scale
            }
            syncVisibleOverlays()
        }

        @objc private func handleSelectionChanged() {
            guard let pdfView,
                  let markupKind = controller.activeTool.markupKind,
                  let selection = pdfView.currentSelection,
                  !(selection.string ?? "").isEmpty else {
                return
            }
            controller.applyMarkup(kind: markupKind, on: selection)
            pdfView.clearSelection()
        }
    }
}
