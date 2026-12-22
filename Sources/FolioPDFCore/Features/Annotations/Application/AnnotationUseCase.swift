import AppKit
import CoreGraphics
import Foundation
import PDFKit

public enum MarkupKind: String, Sendable {
    case highlight
    case underline
    case strikeOut
}

/// Manages vector/image annotation rendering onto committed PDF pages and
/// native PDFKit text-markup annotations (highlight, underline, strikethrough).
public final class AnnotationUseCase {
    public init() {}

    public func addMarkup(
        kind: MarkupKind,
        on selection: PDFSelection,
        color: RGBAColor
    ) -> [PDFAnnotation] {
        var created: [PDFAnnotation] = []
        let lines = selection.selectionsByLine()
        for line in lines {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 0.5, bounds.height > 0.5 else { continue }
                let subtype: PDFAnnotationSubtype
                switch kind {
                case .highlight: subtype = .highlight
                case .underline: subtype = .underline
                case .strikeOut: subtype = .strikeOut
                }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = color.nsColor
                page.addAnnotation(annotation)
                created.append(annotation)
            }
        }
        return created
    }

    public func drawOverlays(_ items: [AnnotationItem], in ctx: CGContext) {
        for item in items {
            switch item {
            case .ink(let stroke):
                drawInk(stroke, in: ctx)
            case .shape(let shape):
                drawShape(shape, in: ctx)
            case .stickyNote(let note):
                drawStickyNote(note, in: ctx)
            case .redaction:
                // Permanent redactions are stripped and filled before overlays in PDFTextCommitSerializer.
                continue
            case .image(let imageOverlay):
                drawImage(imageOverlay, in: ctx)
            }
        }
    }

    private func drawInk(_ stroke: InkStrokeOverlay, in ctx: CGContext) {
        guard stroke.points.count >= 2 else { return }
        ctx.saveGState()
        ctx.setAlpha(stroke.opacity)
        ctx.setStrokeColor(stroke.color.cgColor)
        ctx.setLineWidth(CGFloat(stroke.lineWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        ctx.move(to: stroke.points[0])
        for point in stroke.points.dropFirst() {
            ctx.addLine(to: point)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawShape(_ shape: ShapeOverlay, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(shape.strokeColor.cgColor)
        ctx.setLineWidth(CGFloat(shape.lineWidth))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch shape.kind {
        case .rectangle:
            let rect = shape.bounds
            if let fill = shape.fillColor, fill.alpha > 0 {
                ctx.setFillColor(fill.cgColor)
                ctx.fill(rect)
            }
            ctx.stroke(rect)
        case .ellipse:
            let rect = shape.bounds
            if let fill = shape.fillColor, fill.alpha > 0 {
                ctx.setFillColor(fill.cgColor)
                ctx.fillEllipse(in: rect)
            }
            ctx.strokeEllipse(in: rect)
        case .arrow:
            drawArrow(from: shape.startPoint, to: shape.endPoint, lineWidth: CGFloat(shape.lineWidth), in: ctx)
        }
        ctx.restoreGState()
    }

    private func drawArrow(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat, in ctx: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }
        let headLength = min(max(10, lineWidth * 4.5), length * 0.45)
        let angle = atan2(dy, dx)
        let wingAngle: CGFloat = .pi / 6

        ctx.beginPath()
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()

        let leftWing = CGPoint(
            x: end.x - headLength * cos(angle - wingAngle),
            y: end.y - headLength * sin(angle - wingAngle)
        )
        let rightWing = CGPoint(
            x: end.x - headLength * cos(angle + wingAngle),
            y: end.y - headLength * sin(angle + wingAngle)
        )
        ctx.beginPath()
        ctx.move(to: leftWing)
        ctx.addLine(to: end)
        ctx.addLine(to: rightWing)
        ctx.strokePath()
    }

    private func drawStickyNote(_ note: StickyNoteOverlay, in ctx: CGContext) {
        let rect = note.iconBounds
        ctx.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(note.color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.45, green: 0.34, blue: 0.06, alpha: 0.5))
        ctx.setLineWidth(1)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.25, green: 0.20, blue: 0.05, alpha: 0.8))
        ctx.setLineWidth(1.2)
        for offset in [7, 12, 17] {
            let y = rect.maxY - CGFloat(offset)
            ctx.move(to: CGPoint(x: rect.minX + 5, y: y))
            ctx.addLine(to: CGPoint(x: rect.maxX - 5, y: y))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawImage(_ overlay: ImageOverlay, in ctx: CGContext) {
        guard let nsImage = NSImage(data: overlay.pngData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        ctx.saveGState()
        ctx.draw(cgImage, in: overlay.bounds)
        ctx.restoreGState()
    }

    /// Converts overlays into `PDFAnnotation` sticky-note popups only when exporting note text.
    public func attachStickyNotePopups(from items: [AnnotationItem], to document: PDFDocument) {
        for item in items {
            guard case .stickyNote(let note) = item,
                  let page = document.page(at: note.pageIndex) else {
                continue
            }
            let annot = PDFAnnotation(bounds: note.iconBounds, forType: .text, withProperties: nil)
            annot.color = note.color.nsColor
            annot.contents = note.text
            annot.shouldDisplay = true
            annot.shouldPrint = true
            page.addAnnotation(annot)
        }
    }
}
