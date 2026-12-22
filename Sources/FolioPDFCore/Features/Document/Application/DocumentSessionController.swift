import AppKit
import Combine
import CoreGraphics
import Foundation
import PDFKit

public struct EditorSnapshot: Equatable, Sendable {
    public var textBlocksByPage: [Int: [EditableTextBlock]]
    public var annotations: [AnnotationItem]
    public var metadata: DocumentMetadata
}

@MainActor
public final class DocumentSessionController: ObservableObject {
    @Published public private(set) var document: PDFDocument?
    @Published public private(set) var documentURL: URL?
    @Published public private(set) var pageCount: Int = 0
    @Published public var currentPageIndex: Int = 0
    @Published public var activeTool: EditorTool = .editText
    @Published public var zoomFactor: CGFloat = 1.0
    @Published public var isDirty: Bool = false
    @Published public var isBusy: Bool = false
    @Published public var statusMessage: String?
    @Published public var errorMessage: String?

    @Published public private(set) var textBlocksByPage: [Int: [EditableTextBlock]] = [:]
    @Published public var selectedTextBlockID: UUID?
    @Published public private(set) var activeEditingBlockID: UUID?
    @Published public private(set) var annotations: [AnnotationItem] = []
    @Published public var selectedAnnotationID: UUID?
    @Published public var metadata: DocumentMetadata = DocumentMetadata()

    @Published public var activeStrokeColor: RGBAColor = RGBAColor(red: 0.11, green: 0.35, blue: 0.90)
    @Published public var activeHighlightColor: RGBAColor = RGBAColor(red: 1.0, green: 0.91, blue: 0.35, alpha: 0.65)
    @Published public var activeLineWidth: Double = 2.5

    @Published public var searchQuery: String = ""
    @Published public private(set) var searchMatches: [PDFSelection] = []
    @Published public private(set) var activeSearchMatchIndex: Int = 0
    @Published public var isSearchVisible: Bool = false

    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    @Published public private(set) var revisionToken: Int = 0
    @Published public private(set) var thumbnailRevision: Int = 0

    public let assetLibrary = StampSignatureLibrary()
    public var pendingImageToPlace: Data?
    public var pendingImageIsSignature: Bool = false
    public var pendingImageDefaultWidth: CGFloat?

    private let docAdapter = PDFKitDocumentAdapter()
    private let textUseCase = TextEditingUseCase()
    private let annotationUseCase = AnnotationUseCase()
    private var history = UndoHistory<EditorSnapshot>()
    private var ocrCompletedPages = Set<Int>()
    private var ocrInFlightPages = Set<Int>()

    public init() {}

    public var displayTitle: String {
        documentURL?.lastPathComponent ?? (document != nil ? "Untitled.pdf" : "FolioPDF")
    }

    public var selectedTextBlock: EditableTextBlock? {
        guard let id = selectedTextBlockID else { return nil }
        for blocks in textBlocksByPage.values {
            if let found = blocks.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    public var selectedAnnotation: AnnotationItem? {
        guard let id = selectedAnnotationID else { return nil }
        return annotations.first(where: { $0.id == id })
    }

    // MARK: - Document Lifecycle

    public func openDocument(at url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let doc = try docAdapter.open(url: url)
            load(document: doc, url: url)
            statusMessage = "Opened \(url.lastPathComponent)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func newBlankDocument() {
        let doc = docAdapter.createBlankDocument()
        load(document: doc, url: nil)
        activeTool = .addText
        statusMessage = "Created blank PDF"
    }

    private func load(document doc: PDFDocument, url: URL?, preservePageIndex: Int? = nil) {
        document = doc
        documentURL = url
        pageCount = doc.pageCount
        let targetPage = preservePageIndex.map { max(0, min($0, max(0, doc.pageCount - 1))) } ?? 0
        currentPageIndex = targetPage
        textBlocksByPage = [:]
        annotations = []
        selectedTextBlockID = nil
        activeEditingBlockID = nil
        selectedAnnotationID = nil
        ocrCompletedPages.removeAll()
        ocrInFlightPages.removeAll()
        metadata = docAdapter.readMetadata(from: doc)
        history.clear()
        syncHistoryFlags()
        isBusy = false
        isDirty = false
        errorMessage = nil
        clearSearch()
        ensureTextBlocksDetected(for: targetPage)
        revisionToken += 1
        thumbnailRevision += 1
    }

    public func saveDocument() {
        if let url = documentURL { saveDocument(to: url) }
    }

    public func saveDocument(to url: URL) {
        guard let doc = document else { return }
        // Flush any active inline NSTextView (including in-progress Korean IME composition).
        NSApp?.keyWindow?.makeFirstResponder(nil)
        let savedPageIndex = currentPageIndex
        activeEditingBlockID = nil
        isBusy = true
        errorMessage = nil

        docAdapter.writeMetadata(metadata, to: doc)
        let redactionsByPage = Dictionary(grouping: annotations.compactMap { item -> RedactionBox? in
            if case .redaction(let box) = item { return box }
            return nil
        }, by: \.pageIndex).mapValues { $0.map(\.rect) }

        let overlaysByPage = Dictionary(grouping: annotations.filter { item in
            if case .redaction = item { return false }
            return true
        }, by: \.pageIndex)

        do {
            let committed = try textUseCase.commitDocument(
                doc,
                textBlocksByPage: textBlocksByPage,
                redactionRectsByPage: redactionsByPage,
                hasOverlaysForPage: { pageIndex in !(overlaysByPage[pageIndex] ?? []).isEmpty },
                drawOverlays: { [annotationUseCase] ctx, _, pageIndex in
                    let items = overlaysByPage[pageIndex] ?? []
                    annotationUseCase.drawOverlays(items, in: ctx)
                }
            )
            annotationUseCase.attachStickyNotePopups(from: annotations, to: committed)

            try docAdapter.save(committed, to: url)
            // Reload saved document so editor view matches the committed disk artifact directly.
            let reloaded = try docAdapter.open(url: url)
            load(document: reloaded, url: url, preservePageIndex: savedPageIndex)
            statusMessage = "Saved \(url.lastPathComponent)"
        } catch {
            errorMessage = error.localizedDescription
        }
        isBusy = false
    }

    // MARK: - Undo / Redo

    private func currentSnapshot() -> EditorSnapshot {
        EditorSnapshot(textBlocksByPage: textBlocksByPage, annotations: annotations, metadata: metadata)
    }

    private func recordHistoryBeforeMutation() {
        history.record(currentSnapshot())
        syncHistoryFlags()
    }

    public func undo() {
        guard let previous = history.undo(current: currentSnapshot()) else { return }
        textBlocksByPage = previous.textBlocksByPage
        annotations = previous.annotations
        metadata = previous.metadata
        activeEditingBlockID = nil
        isDirty = true
        syncHistoryFlags()
        revisionToken += 1
    }

    public func redo() {
        guard let next = history.redo(current: currentSnapshot()) else { return }
        textBlocksByPage = next.textBlocksByPage
        annotations = next.annotations
        metadata = next.metadata
        activeEditingBlockID = nil
        isDirty = true
        syncHistoryFlags()
        revisionToken += 1
    }

    private func syncHistoryFlags() {
        canUndo = history.canUndo
        canRedo = history.canRedo
    }

    // MARK: - Text Editing

    public func ensureTextBlocksDetected(for pageIndex: Int) {
        guard let doc = document,
              let page = doc.page(at: pageIndex) else {
            return
        }
        if textBlocksByPage[pageIndex] == nil {
            let detected = textUseCase.detectBlocks(on: page, pageIndex: pageIndex)
            textBlocksByPage[pageIndex] = detected
            revisionToken += 1
        }
        scheduleHybridOCR(for: pageIndex)
    }

    /// Runs a one-time background Vision OCR pass on pages that already have partial
    /// native text so bold/outlined/image dates and headings automatically become editable.
    private func scheduleHybridOCR(for pageIndex: Int) {
        guard let doc = document,
              let page = doc.page(at: pageIndex),
              !ocrCompletedPages.contains(pageIndex),
              !ocrInFlightPages.contains(pageIndex) else {
            return
        }
        let docIdentity = ObjectIdentifier(doc)
        ocrInFlightPages.insert(pageIndex)

        Task { [weak self] in
            defer {
                if let currentDoc = self?.document, ObjectIdentifier(currentDoc) == docIdentity {
                    self?.ocrInFlightPages.remove(pageIndex)
                }
            }
            guard let recognized = try? await self?.textUseCase.recognizeOCRBlocks(on: page, pageIndex: pageIndex),
                  let self,
                  let currentDoc = self.document,
                  ObjectIdentifier(currentDoc) == docIdentity else {
                return
            }
            self.ocrCompletedPages.insert(pageIndex)
            guard !recognized.isEmpty else { return }
            let existing = self.textBlocksByPage[pageIndex] ?? []
            let merged = self.textUseCase.mergeOCRBlocks(recognized, into: existing)
            if merged.count > existing.count {
                self.textBlocksByPage[pageIndex] = merged
                self.revisionToken += 1
            }
        }
    }

    /// Covers and OCR-reads any unboxed user-dragged region so dates, stamps,
    /// or graphic text can always be edited directly even if detection missed them.
    public func editUncoveredRegion(on pageIndex: Int, rect: CGRect) {
        guard let doc = document, let page = doc.page(at: pageIndex) else { return }
        let docIdentity = ObjectIdentifier(doc)
        isBusy = true
        statusMessage = "Reading selected text area..."
        Task { [weak self] in
            defer {
                if let currentDoc = self?.document, ObjectIdentifier(currentDoc) == docIdentity {
                    self?.isBusy = false
                }
            }
            guard let self else { return }
            let block = await self.textUseCase.createRegionEditBlock(on: page, pageIndex: pageIndex, rect: rect)
            guard let currentDoc = self.document, ObjectIdentifier(currentDoc) == docIdentity else { return }
            self.recordHistoryBeforeMutation()
            var list = self.textBlocksByPage[pageIndex] ?? []
            list.append(block)
            self.textBlocksByPage[pageIndex] = list
            self.selectedAnnotationID = nil
            self.selectedTextBlockID = block.id
            self.activeEditingBlockID = block.id
            self.statusMessage = block.text.isEmpty ? "Type replacement text." : "Detected text — ready to edit."
            self.revisionToken += 1
        }
    }

    public func textBlocks(for pageIndex: Int) -> [EditableTextBlock] {
        textBlocksByPage[pageIndex] ?? []
    }

    public func beginEditingTextBlock(_ id: UUID) {
        selectedAnnotationID = nil
        selectedTextBlockID = id
        activeEditingBlockID = id
        revisionToken += 1
    }

    public func endEditingTextBlock() {
        if activeEditingBlockID != nil {
            activeEditingBlockID = nil
            revisionToken += 1
        }
    }

    public func addTextBlock(on pageIndex: Int, at origin: CGPoint) {
        ensureTextBlocksDetected(for: pageIndex)
        recordHistoryBeforeMutation()
        let block = textUseCase.createAddedBlock(pageIndex: pageIndex, at: origin, defaultText: "Text")
        var list = textBlocksByPage[pageIndex] ?? []
        list.append(block)
        textBlocksByPage[pageIndex] = list
        selectedTextBlockID = block.id
        activeEditingBlockID = block.id
        selectedAnnotationID = nil
        isDirty = true
        revisionToken += 1
    }

    public func updateTextBlock(_ block: EditableTextBlock, recordUndo: Bool = true) {
        guard var list = textBlocksByPage[block.pageIndex],
              let idx = list.firstIndex(where: { $0.id == block.id }) else {
            return
        }
        if list[idx] == block { return }
        if recordUndo { recordHistoryBeforeMutation() }
        list[idx] = block
        textBlocksByPage[block.pageIndex] = list
        isDirty = true
        revisionToken += 1
    }

    public func updateSelectedTextBlock(_ transform: (inout EditableTextBlock) -> Void, recordUndo: Bool = true) {
        guard var block = selectedTextBlock else { return }
        transform(&block)
        updateTextBlock(block, recordUndo: recordUndo)
    }

    public func deleteSelectedItem() {
        if let textID = selectedTextBlockID {
            for (pageIdx, var list) in textBlocksByPage {
                if let idx = list.firstIndex(where: { $0.id == textID }) {
                    recordHistoryBeforeMutation()
                    if list[idx].source == .userAdded {
                        list.remove(at: idx)
                    } else {
                        list[idx].isDeleted = true
                    }
                    textBlocksByPage[pageIdx] = list
                    selectedTextBlockID = nil
                    activeEditingBlockID = nil
                    isDirty = true
                    revisionToken += 1
                    return
                }
            }
        }
        if let annotID = selectedAnnotationID {
            recordHistoryBeforeMutation()
            annotations.removeAll { $0.id == annotID }
            selectedAnnotationID = nil
            isDirty = true
            revisionToken += 1
        }
    }

    public func resetSelectedTextBlock() {
        updateSelectedTextBlock { $0.resetToOriginal() }
    }

    // MARK: - OCR

    public func runOCR(onCurrentPage: Bool = true) {
        guard let doc = document else { return }
        let targetIndex = currentPageIndex
        guard onCurrentPage, let page = doc.page(at: targetIndex) else { return }
        isBusy = true
        statusMessage = "Running Korean/English OCR on page \(targetIndex + 1)..."
        errorMessage = nil

        let docIdentity = ObjectIdentifier(doc)
        Task {
            do {
                let recognized = try await textUseCase.recognizeOCRBlocks(on: page, pageIndex: targetIndex)
                guard let currentDoc = document, ObjectIdentifier(currentDoc) == docIdentity else { return }
                let existing = textBlocksByPage[targetIndex] ?? []
                let merged = textUseCase.mergeOCRBlocks(recognized, into: existing)
                if merged.count > existing.count {
                    recordHistoryBeforeMutation()
                    textBlocksByPage[targetIndex] = merged
                }
                ocrCompletedPages.insert(targetIndex)
                activeTool = .editText
                let addedCount = max(0, merged.count - existing.count)
                statusMessage = recognized.isEmpty
                    ? "No text detected on page \(targetIndex + 1)."
                    : "OCR ready (\(addedCount) new editable blocks found)."
                revisionToken += 1
            } catch {
                if let currentDoc = document, ObjectIdentifier(currentDoc) == docIdentity {
                    errorMessage = "OCR failed: \(error.localizedDescription)"
                }
            }
            if let currentDoc = document, ObjectIdentifier(currentDoc) == docIdentity {
                isBusy = false
            }
        }
    }

    // MARK: - Annotations & Signatures

    public func annotations(for pageIndex: Int) -> [AnnotationItem] {
        annotations.filter { $0.pageIndex == pageIndex }
    }

    public func addAnnotation(_ item: AnnotationItem) {
        recordHistoryBeforeMutation()
        annotations.append(item)
        selectedAnnotationID = item.id
        selectedTextBlockID = nil
        activeEditingBlockID = nil
        isDirty = true
        revisionToken += 1
    }

    public func updateAnnotation(_ item: AnnotationItem, recordUndo: Bool = true) {
        guard let idx = annotations.firstIndex(where: { $0.id == item.id }) else { return }
        if annotations[idx] == item { return }
        if recordUndo { recordHistoryBeforeMutation() }
        annotations[idx] = item
        isDirty = true
        revisionToken += 1
    }

    public func applyMarkup(kind: MarkupKind, on selection: PDFSelection?) {
        guard let selection, selection.string?.isEmpty == false else {
            statusMessage = "Select text on the page first to apply \(kind.rawValue)."
            return
        }
        let color: RGBAColor
        switch kind {
        case .highlight: color = activeHighlightColor
        case .underline: color = RGBAColor(red: 0.12, green: 0.42, blue: 0.90)
        case .strikeOut: color = RGBAColor(red: 0.85, green: 0.18, blue: 0.18)
        }
        _ = annotationUseCase.addMarkup(kind: kind, on: selection, color: color)
        isDirty = true
        revisionToken += 1
    }

    public func queueAssetPlacement(pngData: Data, isSignature: Bool, defaultWidth: CGFloat? = nil) {
        pendingImageToPlace = pngData
        pendingImageIsSignature = isSignature
        pendingImageDefaultWidth = defaultWidth
        activeTool = isSignature ? .signature : .image
        statusMessage = isSignature
            ? "Click on the PDF page to place your signature."
            : "Click on the PDF page to place the stamp or image."
    }

    public func queueImagePlacement(from url: URL) {
        guard let nsImage = NSImage(contentsOf: url),
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            errorMessage = "Could not load image file."
            return
        }
        queueAssetPlacement(pngData: png, isSignature: false, defaultWidth: nil)
    }

    public func removeBackgroundFromSelectedImage(sensitivity: Double = 0.55) {
        guard case .image(var overlay) = selectedAnnotation,
              let cleaned = StampImageProcessor.removeLightBackground(from: overlay.pngData, sensitivity: sensitivity) else {
            if case .image = selectedAnnotation { errorMessage = "Could not remove background from this image." }
            return
        }
        if let img = NSImage(data: cleaned), img.size.width > 0, img.size.height > 0 {
            let newAspect = img.size.height / img.size.width
            let old = overlay.bounds
            let fitW = min(old.width, old.height / newAspect)
            let fitH = fitW * newAspect
            overlay.bounds = CGRect(x: old.midX - fitW / 2, y: old.midY - fitH / 2, width: fitW, height: fitH)
        }
        overlay.pngData = cleaned
        updateAnnotation(.image(overlay), recordUndo: true)
        statusMessage = "Removed image background."
    }

    // MARK: - Page Operations

    public func performPageOperation(_ operation: PageOperation) {
        guard let doc = document else { return }
        activeEditingBlockID = nil
        do {
            try docAdapter.apply(operation, to: doc)
            reindexStateAfterPageOperation(operation, newCount: doc.pageCount)
            pageCount = doc.pageCount
            currentPageIndex = max(0, min(currentPageIndex, pageCount - 1))
            if case .extract(_, let url) = operation {
                statusMessage = "Extracted pages to \(url.lastPathComponent)"
            } else {
                isDirty = true
            }
            revisionToken += 1
            thumbnailRevision += 1
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reindexStateAfterPageOperation(_ operation: PageOperation, newCount: Int) {
        switch operation {
        case .insertBlank(let afterIndex):
            let threshold = afterIndex + 1
            shiftPageIndices(atOrAbove: threshold, by: 1)
        case .duplicate(let index):
            shiftPageIndices(atOrAbove: index + 1, by: 1)
        case .delete(let index):
            textBlocksByPage.removeValue(forKey: index)
            annotations.removeAll { $0.pageIndex == index }
            shiftPageIndices(atOrAbove: index + 1, by: -1)
        case .move(let from, let to):
            remapPageIndex(from: from, to: to)
        case .rotateClockwise(let index), .rotateCounterClockwise(let index):
            // Rotation changes page coordinate box; re-detect untouched blocks cleanly.
            if let existing = textBlocksByPage[index], !existing.contains(where: { $0.isModified }) {
                textBlocksByPage.removeValue(forKey: index)
            }
        case .merge(_, let afterIndex):
            let insertedCount = newCount - pageCount
            if insertedCount > 0 {
                shiftPageIndices(atOrAbove: afterIndex + 1, by: insertedCount)
            }
        case .extract:
            break
        }
        ocrCompletedPages.removeAll()
        ocrInFlightPages.removeAll()
        selectedTextBlockID = nil
        selectedAnnotationID = nil
        history.clear()
        syncHistoryFlags()
    }

    private func shiftPageIndices(atOrAbove threshold: Int, by delta: Int) {
        let remapped = PageIndexRemapper.shift(blocks: textBlocksByPage, annotations: annotations, atOrAbove: threshold, by: delta)
        textBlocksByPage = remapped.0
        annotations = remapped.1
    }

    private func remapPageIndex(from: Int, to: Int) {
        let remapped = PageIndexRemapper.move(blocks: textBlocksByPage, annotations: annotations, from: from, to: to)
        textBlocksByPage = remapped.0
        annotations = remapped.1
    }

    public func thumbnail(forPageAt index: Int, size: CGSize = CGSize(width: 140, height: 180)) -> NSImage? {
        guard let page = document?.page(at: index) else { return nil }
        return docAdapter.thumbnail(for: page, size: size)
    }

    // MARK: - Search

    public func updateSearch(query: String) {
        searchQuery = query
        guard let doc = document, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            searchMatches = []
            activeSearchMatchIndex = 0
            return
        }
        searchMatches = doc.findString(query, withOptions: [.caseInsensitive])
        activeSearchMatchIndex = 0
    }

    public func stepSearch(forward: Bool) -> PDFSelection? {
        guard !searchMatches.isEmpty else { return nil }
        let count = searchMatches.count
        activeSearchMatchIndex = (activeSearchMatchIndex + (forward ? 1 : count - 1)) % count
        return searchMatches[activeSearchMatchIndex]
    }

    public func clearSearch() {
        searchQuery = ""
        searchMatches = []
        activeSearchMatchIndex = 0
    }

    public func updateMetadata(_ newMetadata: DocumentMetadata) {
        guard metadata != newMetadata else { return }
        recordHistoryBeforeMutation()
        metadata = newMetadata
        isDirty = true
    }

    public func zoomIn() { zoomFactor = min(zoomFactor * 1.25, 5.0) }
    public func zoomOut() { zoomFactor = max(zoomFactor / 1.25, 0.25) }
    public func resetZoom() { zoomFactor = 1.0 }
    public func clearMessages() { errorMessage = nil; statusMessage = nil }
}
