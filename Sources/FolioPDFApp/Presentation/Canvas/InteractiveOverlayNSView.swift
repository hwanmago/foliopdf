import AppKit
import FolioPDFCore
import PDFKit

/// Per-page interactive AppKit overlay hosted by `PDFPageOverlayViewProvider`.
/// Coordinates strictly convert through `pdfView.convert(_:from:page)` so zoom,
/// scroll, rotation, and CropBox offsets always stay pixel-accurate.
@MainActor
final class PageOverlayNSView: NSView {
    weak var pdfView: PDFView?
    weak var page: PDFPage?
    weak var controller: DocumentSessionController?
    var pageIndex: Int = 0

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    private var hoveredTextBlockID: UUID?
    private var trackingArea: NSTrackingArea?
    private var inlineEditor: InlineTextEditorControl?
    private var editingBlockID: UUID?
    private var dragRecordedUndo = false

    private enum DragMode {
        case none
        case drawInk([CGPoint])
        case drawShape(start: CGPoint, current: CGPoint, kind: ShapeKind)
        case drawRedact(start: CGPoint, current: CGPoint)
        case drawEditRegion(start: CGPoint, current: CGPoint)
        case pendingTextBlockClick(id: UUID, startViewPt: CGPoint, originOffset: CGPoint, initialBlock: EditableTextBlock)
        case moveTextBlock(id: UUID, originOffset: CGPoint, initialBlock: EditableTextBlock)
        case resizeTextBlock(id: UUID, handle: ResizeHandle, initialBlock: EditableTextBlock)
        case moveAnnotation(id: UUID, lastPoint: CGPoint, initialItem: AnnotationItem)
    }

    private enum ResizeHandle {
        case bottomRight
        case rightEdge
    }

    private var dragMode: DragMode = .none

    init(pdfView: PDFView, page: PDFPage, pageIndex: Int, controller: DocumentSessionController) {
        self.pdfView = pdfView
        self.page = page
        self.pageIndex = pageIndex
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Coordinate Conversion

    private func viewRect(fromPDF pdfRect: CGRect) -> CGRect {
        guard let pdfView, let page else { return pdfRect }
        return convert(pdfView.convert(pdfRect, from: page), from: pdfView)
    }

    private func pdfPoint(fromView viewPoint: CGPoint) -> CGPoint {
        guard let pdfView, let page else { return viewPoint }
        return pdfView.convert(convert(viewPoint, to: pdfView), to: page)
    }

    private func viewPoint(fromPDF pdfPt: CGPoint) -> CGPoint {
        guard let pdfView, let page else { return pdfPt }
        return convert(pdfView.convert(pdfPt, from: page), from: pdfView)
    }

    private func currentScale() -> CGFloat {
        max(0.25, viewRect(fromPDF: CGRect(x: 0, y: 0, width: 100, height: 100)).width / 100.0)
    }

    // MARK: - Hit Testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let controller else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }

        if let editor = inlineEditor {
            let inEditor = editor.convert(local, from: self)
            if editor.bounds.contains(inEditor) {
                return editor.hitTest(local) ?? editor
            }
        }

        if controller.activeTool == .select || controller.activeTool.isMarkupSelectionTool {
            return hitAnnotation(at: pdfPoint(fromView: local)) != nil ? self : nil
        }
        return self
    }

    private func hitTextBlock(at pdfPt: CGPoint) -> EditableTextBlock? {
        guard let controller else { return nil }
        return controller.textBlocks(for: pageIndex).reversed()
            .first { !$0.isDeleted && $0.bounds.insetBy(dx: -3, dy: -3).contains(pdfPt) }
    }

    private func hitResizeHandle(for block: EditableTextBlock, viewPt: CGPoint) -> ResizeHandle? {
        let rect = viewRect(fromPDF: block.bounds)
        if CGRect(x: rect.maxX - 8, y: rect.minY - 8, width: 16, height: 16).contains(viewPt) { return .bottomRight }
        if CGRect(x: rect.maxX - 6, y: rect.midY - 10, width: 12, height: 20).contains(viewPt) { return .rightEdge }
        return nil
    }

    private func hitAnnotation(at pdfPt: CGPoint) -> AnnotationItem? {
        guard let controller else { return nil }
        return controller.annotations(for: pageIndex).reversed()
            .first { $0.bounds.insetBy(dx: -5, dy: -5).contains(pdfPt) }
    }

    // MARK: - Sync

    func syncState() {
        guard let controller else { return }
        if controller.activeTool == .editText || controller.activeTool == .addText {
            controller.ensureTextBlocksDetected(for: pageIndex)
        }
        syncInlineEditor()
        needsDisplay = true
    }

    private func syncInlineEditor() {
        guard let controller,
              let targetID = controller.activeEditingBlockID,
              let block = controller.textBlocks(for: pageIndex).first(where: { $0.id == targetID && !$0.isDeleted }) else {
            removeInlineEditor()
            return
        }

        let scale = currentScale()
        let vRect = viewRect(fromPDF: block.bounds)
        let minWidth: CGFloat = max(vRect.width + 12, 64)
        let minHeight: CGFloat = max(vRect.height + 6, CGFloat(block.style.fontSize) * scale * 1.45)
        let editorFrame = CGRect(x: vRect.minX - 2, y: vRect.maxY - minHeight + 2, width: minWidth, height: minHeight)

        if let editor = inlineEditor, editingBlockID == targetID {
            if editor.frame != editorFrame { editor.frame = editorFrame }
            editor.apply(text: block.text, style: block.style, backgroundFill: block.backgroundFill, scale: scale)
            return
        }

        removeInlineEditor()
        var recordedInitialUndo = false
        let editor = InlineTextEditorControl(
            frame: editorFrame,
            initialText: block.text,
            style: block.style,
            backgroundFill: block.backgroundFill,
            scale: scale,
            onTextChange: { [weak self, weak controller] newText in
                guard let self, let controller,
                      var current = controller.textBlocks(for: self.pageIndex).first(where: { $0.id == targetID }) else {
                    return
                }
                current.text = newText
                controller.updateTextBlock(current, recordUndo: !recordedInitialUndo)
                recordedInitialUndo = true
            },
            onCommit: { [weak controller] in controller?.endEditingTextBlock() }
        )
        addSubview(editor)
        inlineEditor = editor
        editingBlockID = targetID
        DispatchQueue.main.async { [weak editor] in editor?.focusAndSelectAll() }
    }

    private func removeInlineEditor() {
        inlineEditor?.removeFromSuperview()
        inlineEditor = nil
        editingBlockID = nil
    }

    // MARK: - Events

    override func mouseMoved(with event: NSEvent) {
        guard let controller, controller.activeTool == .editText else {
            if hoveredTextBlockID != nil { hoveredTextBlockID = nil; needsDisplay = true }
            return
        }
        let hit = hitTextBlock(at: pdfPoint(fromView: convert(event.locationInWindow, from: nil)))?.id
        if hit != hoveredTextBlockID {
            hoveredTextBlockID = hit
            (hit != nil ? NSCursor.iBeam : NSCursor.arrow).set()
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredTextBlockID != nil { hoveredTextBlockID = nil; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        window?.makeFirstResponder(self)
        dragRecordedUndo = false
        let viewPt = convert(event.locationInWindow, from: nil)
        let pdfPt = pdfPoint(fromView: viewPt)

        switch controller.activeTool {
        case .editText:
            handleEditTextMouseDown(controller: controller, event: event, viewPt: viewPt, pdfPt: pdfPt)
        case .addText:
            controller.addTextBlock(on: pageIndex, at: pdfPt)
        case .ink:
            dragMode = .drawInk([pdfPt])
        case .rectangle:
            dragMode = .drawShape(start: pdfPt, current: pdfPt, kind: .rectangle)
        case .ellipse:
            dragMode = .drawShape(start: pdfPt, current: pdfPt, kind: .ellipse)
        case .arrow:
            dragMode = .drawShape(start: pdfPt, current: pdfPt, kind: .arrow)
        case .redact:
            dragMode = .drawRedact(start: pdfPt, current: pdfPt)
        case .stickyNote:
            controller.addAnnotation(.stickyNote(StickyNoteOverlay(pageIndex: pageIndex, origin: pdfPt, text: "New note")))
        case .signature, .image:
            placePendingImageIfAny(controller: controller, at: pdfPt)
        default:
            if let hit = hitAnnotation(at: pdfPt) {
                controller.endEditingTextBlock()
                controller.selectedTextBlockID = nil
                controller.selectedAnnotationID = hit.id
                dragMode = .moveAnnotation(id: hit.id, lastPoint: pdfPt, initialItem: hit)
            }
        }
        needsDisplay = true
    }

    private func handleEditTextMouseDown(controller: DocumentSessionController, event: NSEvent, viewPt: CGPoint, pdfPt: CGPoint) {
        if let selected = controller.selectedTextBlock,
           selected.pageIndex == pageIndex, !selected.isDeleted,
           let handle = hitResizeHandle(for: selected, viewPt: viewPt) {
            controller.endEditingTextBlock()
            dragMode = .resizeTextBlock(id: selected.id, handle: handle, initialBlock: selected)
            return
        }
        if let hit = hitTextBlock(at: pdfPt) {
            if event.clickCount >= 2 {
                controller.beginEditingTextBlock(hit.id)
            } else {
                controller.endEditingTextBlock()
                controller.selectedAnnotationID = nil
                controller.selectedTextBlockID = hit.id
                dragMode = .pendingTextBlockClick(
                    id: hit.id,
                    startViewPt: viewPt,
                    originOffset: CGPoint(x: pdfPt.x - hit.bounds.minX, y: pdfPt.y - hit.bounds.minY),
                    initialBlock: hit
                )
            }
            return
        }
        controller.endEditingTextBlock()
        controller.selectedTextBlockID = nil
        dragMode = .drawEditRegion(start: pdfPt, current: pdfPt)
    }

    private func placePendingImageIfAny(controller: DocumentSessionController, at pdfPt: CGPoint) {
        guard let data = controller.pendingImageToPlace, let nsImage = NSImage(data: data) else { return }
        let isSig = controller.pendingImageIsSignature
        let width: CGFloat = isSig ? 150 : min(220, max(80, nsImage.size.width))
        let aspect = nsImage.size.width > 0 ? nsImage.size.height / nsImage.size.width : 0.4
        let height = max(24, width * aspect)
        let rect = CGRect(x: pdfPt.x - width / 2, y: pdfPt.y - height / 2, width: width, height: height)
        controller.addAnnotation(.image(ImageOverlay(pageIndex: pageIndex, bounds: rect, pngData: data, isSignature: isSig)))
        controller.pendingImageToPlace = nil
        controller.activeTool = .select
    }

    override func mouseDragged(with event: NSEvent) {
        guard let controller else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let pdfPt = pdfPoint(fromView: viewPt)

        switch dragMode {
        case .none:
            break
        case .drawInk(var pts):
            pts.append(pdfPt)
            dragMode = .drawInk(pts)
        case .drawShape(let start, _, let kind):
            dragMode = .drawShape(start: start, current: pdfPt, kind: kind)
        case .drawRedact(let start, _):
            dragMode = .drawRedact(start: start, current: pdfPt)
        case .drawEditRegion(let start, _):
            dragMode = .drawEditRegion(start: start, current: pdfPt)
        case .pendingTextBlockClick(let id, let startViewPt, let offset, var block):
            if hypot(viewPt.x - startViewPt.x, viewPt.y - startViewPt.y) >= 4.0 {
                block.bounds.origin = CGPoint(x: pdfPt.x - offset.x, y: pdfPt.y - offset.y)
                dragMode = .moveTextBlock(id: id, originOffset: offset, initialBlock: block)
                controller.updateTextBlock(block, recordUndo: !dragRecordedUndo)
                dragRecordedUndo = true
            }
        case .moveTextBlock(let id, let offset, var block):
            block.bounds.origin = CGPoint(x: pdfPt.x - offset.x, y: pdfPt.y - offset.y)
            dragMode = .moveTextBlock(id: id, originOffset: offset, initialBlock: block)
            controller.updateTextBlock(block, recordUndo: !dragRecordedUndo)
            dragRecordedUndo = true
        case .resizeTextBlock(let id, let handle, var block):
            let newW = max(28, pdfPt.x - block.bounds.minX)
            if handle == .rightEdge {
                block.bounds.size.width = newW
            } else {
                let top = block.bounds.maxY
                let newH = max(16, top - pdfPt.y)
                block.bounds = CGRect(x: block.bounds.minX, y: top - newH, width: newW, height: newH)
            }
            dragMode = .resizeTextBlock(id: id, handle: handle, initialBlock: block)
            controller.updateTextBlock(block, recordUndo: !dragRecordedUndo)
            dragRecordedUndo = true
        case .moveAnnotation(let id, let lastPt, var item):
            let dx = pdfPt.x - lastPt.x
            let dy = pdfPt.y - lastPt.y
            switch item {
            case .ink(var s): s.translate(dx: dx, dy: dy); item = .ink(s)
            case .shape(var s): s.translate(dx: dx, dy: dy); item = .shape(s)
            case .stickyNote(var n): n.origin = CGPoint(x: n.origin.x + dx, y: n.origin.y + dy); item = .stickyNote(n)
            case .redaction(var r): r.rect = r.rect.offsetBy(dx: dx, dy: dy); item = .redaction(r)
            case .image(var img): img.bounds = img.bounds.offsetBy(dx: dx, dy: dy); item = .image(img)
            }
            dragMode = .moveAnnotation(id: id, lastPoint: pdfPt, initialItem: item)
            controller.updateAnnotation(item, recordUndo: !dragRecordedUndo)
            dragRecordedUndo = true
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let controller else { dragMode = .none; return }
        switch dragMode {
        case .drawInk(let pts) where pts.count >= 2:
            controller.addAnnotation(.ink(InkStrokeOverlay(pageIndex: pageIndex, points: pts, color: controller.activeStrokeColor, lineWidth: controller.activeLineWidth)))
        case .drawShape(let start, let end, let kind) where hypot(end.x - start.x, end.y - start.y) > 4:
            controller.addAnnotation(.shape(ShapeOverlay(pageIndex: pageIndex, kind: kind, startPoint: start, endPoint: end, strokeColor: controller.activeStrokeColor, lineWidth: controller.activeLineWidth)))
        case .drawRedact(let start, let end):
            let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            if rect.width > 4 && rect.height > 4 {
                controller.addAnnotation(.redaction(RedactionBox(pageIndex: pageIndex, rect: rect)))
            }
        case .drawEditRegion(let start, let end):
            let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            if rect.width >= 10 && rect.height >= 6 {
                controller.editUncoveredRegion(on: pageIndex, rect: rect)
            }
        case .pendingTextBlockClick(let id, _, _, _):
            controller.beginEditingTextBlock(id)
        default:
            break
        }
        dragMode = .none
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 {
            controller?.deleteSelectedItem()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76,
           let controller,
           controller.activeTool == .editText,
           let selectedID = controller.selectedTextBlockID,
           controller.activeEditingBlockID == nil {
            controller.beginEditingTextBlock(selectedID)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let controller, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let scale = currentScale()

        PageOverlayRenderer.drawTextBlocks(
            controller.textBlocks(for: pageIndex),
            showOutlines: controller.activeTool == .editText || controller.activeTool == .addText,
            selectedID: controller.selectedTextBlockID,
            hoveredID: hoveredTextBlockID,
            editingID: editingBlockID,
            scale: scale,
            viewRect: viewRect(fromPDF:),
            in: ctx
        )
        PageOverlayRenderer.drawAnnotations(
            controller.annotations(for: pageIndex),
            selectedID: controller.selectedAnnotationID,
            scale: scale,
            viewRect: viewRect(fromPDF:),
            viewPoint: viewPoint(fromPDF:),
            in: ctx
        )

        switch dragMode {
        case .drawInk(let pts):
            PageOverlayRenderer.drawInk(pts.map(viewPoint(fromPDF:)), color: controller.activeStrokeColor.cgColor, width: CGFloat(controller.activeLineWidth) * scale, in: ctx)
        case .drawShape(let start, let end, let kind):
            PageOverlayRenderer.drawShape(kind: kind, start: viewPoint(fromPDF: start), end: viewPoint(fromPDF: end), color: controller.activeStrokeColor.cgColor, lineWidth: CGFloat(controller.activeLineWidth) * scale, in: ctx)
        case .drawRedact(let start, let end):
            let p1 = viewPoint(fromPDF: start)
            let p2 = viewPoint(fromPDF: end)
            let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.7).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(NSColor.systemRed.cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(rect)
            ctx.restoreGState()
        case .drawEditRegion(let start, let end):
            let p1 = viewPoint(fromPDF: start)
            let p2 = viewPoint(fromPDF: end)
            let rect = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            if rect.width > 2 && rect.height > 2 {
                ctx.saveGState()
                ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.10).cgColor)
                ctx.fill(rect)
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [5, 3])
                ctx.stroke(rect)
                ctx.restoreGState()
            }
        default:
            break
        }
    }
}
