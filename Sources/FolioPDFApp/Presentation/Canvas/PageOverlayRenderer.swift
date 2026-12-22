import AppKit
import CoreGraphics
import FolioPDFCore

/// Pure rendering collaborator for `PageOverlayNSView` (keeps interaction/hit-testing
/// and canvas drawing cleanly separated by responsibility).
@MainActor
enum PageOverlayRenderer {
    static func drawTextBlocks(
        _ blocks: [EditableTextBlock],
        showOutlines: Bool,
        selectedID: UUID?,
        hoveredID: UUID?,
        editingID: UUID?,
        scale: CGFloat,
        viewRect: (CGRect) -> CGRect,
        in ctx: CGContext
    ) {
        for block in blocks {
            if block.requiresContentStreamStrip || block.needsBackgroundPatch {
                let origRect = viewRect(block.originalBounds).insetBy(dx: -1, dy: -1)
                let maskColor = block.backgroundFill.resolvedColor?.nsColor ?? .white
                ctx.saveGState()
                ctx.setFillColor(maskColor.cgColor)
                ctx.fill(origRect)
                ctx.restoreGState()
            }

            if !block.isDeleted && block.isModified && block.id != editingID {
                let rect = viewRect(block.bounds)
                if case .solid(let bg) = block.backgroundFill {
                    ctx.saveGState()
                    ctx.setFillColor(bg.cgColor)
                    ctx.fill(rect.insetBy(dx: -1, dy: -1))
                    ctx.restoreGState()
                }
                let attr = block.style.makeAttributedString(text: block.text, scale: scale)
                let minH = max(rect.height, CGFloat(block.style.fontSize) * scale * 1.45)
                let topAlignedRect = CGRect(
                    x: rect.minX,
                    y: rect.maxY - minH,
                    width: max(rect.width + 6, 40),
                    height: minH + 8
                )
                attr.draw(with: topAlignedRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            }

            if block.isDeleted { continue }

            let vRect = viewRect(block.bounds)
            if block.id == selectedID {
                ctx.saveGState()
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(1.5)
                ctx.stroke(vRect.insetBy(dx: -2, dy: -2))
                ctx.setFillColor(NSColor.controlAccentColor.cgColor)
                ctx.fill(CGRect(x: vRect.maxX - 4, y: vRect.minY - 6, width: 8, height: 8))
                ctx.fill(CGRect(x: vRect.maxX - 2, y: vRect.midY - 4, width: 6, height: 8))
                ctx.restoreGState()
            } else if showOutlines {
                ctx.saveGState()
                let alpha: CGFloat = (block.id == hoveredID) ? 0.85 : 0.30
                ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(alpha).cgColor)
                ctx.setLineWidth((block.id == hoveredID) ? 1.2 : 0.75)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(vRect.insetBy(dx: -1.5, dy: -1.5))
                ctx.restoreGState()
            }
        }
    }

    static func drawAnnotations(
        _ items: [AnnotationItem],
        selectedID: UUID?,
        scale: CGFloat,
        viewRect: (CGRect) -> CGRect,
        viewPoint: (CGPoint) -> CGPoint,
        in ctx: CGContext
    ) {
        for item in items {
            switch item {
            case .ink(let stroke):
                drawInk(stroke.points.map(viewPoint), color: stroke.color.cgColor, width: CGFloat(stroke.lineWidth) * scale, alpha: stroke.opacity, in: ctx)
            case .shape(let shape):
                drawShape(kind: shape.kind, start: viewPoint(shape.startPoint), end: viewPoint(shape.endPoint), color: shape.strokeColor.cgColor, lineWidth: CGFloat(shape.lineWidth) * scale, in: ctx)
            case .stickyNote(let note):
                let rect = viewRect(note.iconBounds)
                ctx.saveGState()
                let path = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
                ctx.setFillColor(note.color.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(NSColor.brown.withAlphaComponent(0.5).cgColor)
                ctx.setLineWidth(1)
                ctx.addPath(path)
                ctx.strokePath()
                ctx.restoreGState()
            case .redaction(let box):
                let rect = viewRect(box.rect)
                ctx.saveGState()
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fill(rect)
                ctx.setStrokeColor(NSColor.systemRed.cgColor)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [3, 2])
                ctx.stroke(rect)
                ctx.restoreGState()
            case .image(let overlay):
                guard let image = NSImage(data: overlay.pngData),
                      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    continue
                }
                ctx.saveGState()
                ctx.draw(cgImage, in: viewRect(overlay.bounds))
                ctx.restoreGState()
            }

            if item.id == selectedID {
                let selRect = viewRect(item.bounds).insetBy(dx: -3, dy: -3)
                ctx.saveGState()
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [4, 2])
                ctx.stroke(selRect)

                if case .image = item {
                    ctx.setLineDash(phase: 0, lengths: [])
                    let handleSize: CGFloat = 8
                    let corners = [
                        CGPoint(x: selRect.minX, y: selRect.minY),
                        CGPoint(x: selRect.maxX, y: selRect.minY),
                        CGPoint(x: selRect.minX, y: selRect.maxY),
                        CGPoint(x: selRect.maxX, y: selRect.maxY)
                    ]
                    for corner in corners {
                        let hr = CGRect(x: corner.x - handleSize / 2, y: corner.y - handleSize / 2, width: handleSize, height: handleSize)
                        ctx.setFillColor(NSColor.white.cgColor)
                        ctx.fillEllipse(in: hr)
                        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                        ctx.setLineWidth(1.5)
                        ctx.strokeEllipse(in: hr)
                    }
                }
                ctx.restoreGState()
            }
        }
    }

    static func drawInk(_ viewPts: [CGPoint], color: CGColor, width: CGFloat, alpha: Double = 1.0, in ctx: CGContext) {
        guard viewPts.count >= 2 else { return }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        ctx.move(to: viewPts[0])
        for pt in viewPts.dropFirst() { ctx.addLine(to: pt) }
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func drawShape(
        kind: ShapeKind,
        start: CGPoint,
        end: CGPoint,
        color: CGColor,
        lineWidth: CGFloat,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch kind {
        case .rectangle:
            ctx.stroke(rect)
        case .ellipse:
            ctx.strokeEllipse(in: rect)
        case .arrow:
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > 1 else { ctx.restoreGState(); return }
            let head = min(max(10, lineWidth * 4.5), length * 0.45)
            let angle = atan2(dy, dx)
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()
            ctx.beginPath()
            ctx.move(to: CGPoint(x: end.x - head * cos(angle - .pi / 6), y: end.y - head * sin(angle - .pi / 6)))
            ctx.addLine(to: end)
            ctx.addLine(to: CGPoint(x: end.x - head * cos(angle + .pi / 6), y: end.y - head * sin(angle + .pi / 6)))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}
