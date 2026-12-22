import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// Closure allowing the serializer to draw annotation overlays on top of a
/// committed PDF page without creating circular dependencies across features.
public typealias PageOverlayDrawHandler = (_ context: CGContext, _ pageBounds: CGRect, _ pageIndex: Int) -> Void

/// Commits edited text blocks and permanent redactions into a real vector PDF:
/// 1. Normalizes edited pages into flat PDFs via `CGPDFContext`
/// 2. Strips old text operators overlapping modified/deleted/redacted regions
/// 3. Renders background patches (when requested or OCR) and permanent black redactions
/// 4. Renders edited/added text with CoreText so Korean and English remain crisp,
///    selectable, and searchable vector text with zero ghost text underneath.
public final class PDFTextCommitSerializer {
    private let stripper = PDFContentStreamTextStripper()

    public init() {}

    public func serialize(
        document: PDFDocument,
        textBlocksByPage: [Int: [EditableTextBlock]],
        redactionRectsByPage: [Int: [CGRect]],
        hasOverlaysForPage: (Int) -> Bool,
        drawOverlays: PageOverlayDrawHandler
    ) throws -> PDFDocument {
        let output = PDFDocument()
        // Copy metadata attributes from source document.
        if let attrs = document.documentAttributes {
            output.documentAttributes = attrs
        }

        for pageIndex in 0..<document.pageCount {
            guard let sourcePage = document.page(at: pageIndex) else { continue }
            let blocks = textBlocksByPage[pageIndex] ?? []
            let redactions = redactionRectsByPage[pageIndex] ?? []
            let needsCommit = blocks.contains(where: { $0.isModified })
                || !redactions.isEmpty
                || hasOverlaysForPage(pageIndex)

            if !needsCommit {
                if let copied = sourcePage.copy() as? PDFPage {
                    output.insert(copied, at: pageIndex)
                } else {
                    output.insert(sourcePage, at: pageIndex)
                }
                continue
            }

            if let committedPage = try buildCommittedPage(
                sourcePage: sourcePage,
                pageIndex: pageIndex,
                blocks: blocks,
                redactions: redactions,
                drawOverlays: drawOverlays
            ) {
                output.insert(committedPage, at: pageIndex)
            } else {
                output.insert(sourcePage, at: pageIndex)
            }
        }
        return output
    }

    private func buildCommittedPage(
        sourcePage: PDFPage,
        pageIndex: Int,
        blocks: [EditableTextBlock],
        redactions: [CGRect],
        drawOverlays: PageOverlayDrawHandler
    ) throws -> PDFPage? {
        let cropBounds = sourcePage.bounds(for: .cropBox)
        guard cropBounds.width > 1, cropBounds.height > 1 else { return nil }

        // Gather modified/deleted annotation regions so old widget/FreeText values are removed.
        let modifiedAnnotRegions = blocks
            .filter { $0.source == .pdfAnnotation && $0.isModified }
            .map(\.originalBounds)

        // Make a working copy when removing annotations so sourcePage stays pristine if undo/reload runs.
        var workingPage = sourcePage
        if !modifiedAnnotRegions.isEmpty, let copied = sourcePage.copy() as? PDFPage {
            for annot in copied.annotations {
                let t = annot.type ?? ""
                let isEditable = t == "Widget" || t == "/Widget" || t == "FreeText" || t == "/FreeText"
                guard isEditable else { continue }
                if modifiedAnnotRegions.contains(where: { $0.intersects(annot.bounds.standardized.insetBy(dx: -2, dy: -2)) }) {
                    copied.removeAnnotation(annot)
                }
            }
            workingPage = copied
        }

        // Gather all page-space regions whose underlying native/OCR text operators must be removed.
        var stripRegions = blocks.filter(\.requiresContentStreamStrip).map(\.originalBounds)
        stripRegions.append(contentsOf: redactions)

        var baseCGPage = workingPage.pageRef
        var normalizedDocHolder: PDFDocument?
        var strippedAnyOperator = false

        if !stripRegions.isEmpty {
            guard let normalizedData = normalizeSinglePageToPDF(sourcePage: workingPage, cropBounds: cropBounds),
                  let stripped = stripper.stripText(inPDFData: normalizedData, regions: stripRegions),
                  let strippedDoc = PDFDocument(data: stripped.data),
                  let strippedPage = strippedDoc.page(at: 0)?.pageRef else {
                if !redactions.isEmpty {
                    throw PDFDocumentError.redactionStripFailed(pageNumber: pageIndex + 1)
                }
                return nil
            }
            normalizedDocHolder = strippedDoc
            baseCGPage = strippedPage
            strippedAnyOperator = stripped.report.strippedOperatorCount > 0
        }
        _ = normalizedDocHolder // keep alive while drawing baseCGPage

        let targetData = NSMutableData()
        var targetBox = CGRect(origin: .zero, size: cropBounds.size)
        guard let consumer = CGDataConsumer(data: targetData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &targetBox, nil) else {
            if !redactions.isEmpty {
                throw PDFDocumentError.redactionStripFailed(pageNumber: pageIndex + 1)
            }
            return nil
        }

        ctx.beginPDFPage(nil)
        ctx.saveGState()
        // Translate so cropBox.origin maps to (0, 0) in unrotated PDF user space.
        ctx.translateBy(x: -cropBounds.minX, y: -cropBounds.minY)

        // 1. White canvas backdrop ensures transparent regions remain clean.
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(cropBounds)

        // 2. Draw the stripped unrotated vector page (preserving untouched text, vectors, and images).
        if let cgPage = baseCGPage {
            ctx.drawPDFPage(cgPage)
        } else {
            workingPage.draw(with: .cropBox, to: ctx)
        }

        // 2b. Always preserve remaining non-edited annotations after drawPDFPage,
        //     because CGPDFContext.drawPDFPage does not emit AcroForm widget appearances.
        for annot in workingPage.annotations {
            let t = annot.type ?? ""
            if t == "Widget" || t == "/Widget" || t == "FreeText" || t == "/FreeText" {
                annot.draw(with: .cropBox, in: ctx)
            }
        }

        // 3. Draw background patches for modified/deleted blocks where required
        //    (OCR/outlined/image glyphs, solid fill, annotation removals, or unstripped exotic text).
        for block in blocks where block.isModified {
            let needsSafetyPatch = block.source == .pdfNative && !strippedAnyOperator && block.requiresContentStreamStrip
            let needsAnnotPatch = block.source == .pdfAnnotation
            if block.needsBackgroundPatch || needsSafetyPatch || needsAnnotPatch {
                if let bg = block.backgroundFill.resolvedColor {
                    ctx.setFillColor(bg.cgColor)
                    ctx.fill(block.originalBounds.insetBy(dx: -2, dy: -2))
                }
            }
        }

        // 4. Draw permanent redaction boxes as opaque solid black rects.
        if !redactions.isEmpty {
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for rect in redactions {
                ctx.fill(rect)
            }
        }

        // 5. Render modified and newly added text blocks as real CoreText vector text.
        for block in blocks where !block.isDeleted && block.isModified && !block.text.isEmpty {
            if case .solid(let bg) = block.backgroundFill {
                ctx.setFillColor(bg.cgColor)
                ctx.fill(block.bounds.insetBy(dx: -1, dy: -1))
            }
            drawVectorText(block, pageBounds: cropBounds, in: ctx)
        }

        // 6. Render annotations (ink, shapes, sticky notes, signatures/images).
        drawOverlays(ctx, cropBounds, pageIndex)

        ctx.restoreGState()
        ctx.endPDFPage()
        ctx.closePDF()

        guard let finalDoc = PDFDocument(data: targetData as Data),
              let finalPage = finalDoc.page(at: 0) else {
            if !redactions.isEmpty {
                throw PDFDocumentError.redactionStripFailed(pageNumber: pageIndex + 1)
            }
            return nil
        }
        // Preserve original page rotation because content coordinates remained unrotated.
        finalPage.rotation = sourcePage.rotation
        return finalPage
    }

    private func normalizeSinglePageToPDF(sourcePage: PDFPage, cropBounds: CGRect) -> Data? {
        let data = NSMutableData()
        var outBox = cropBounds
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &outBox, nil) else {
            return nil
        }
        ctx.beginPDFPage(nil)
        if let cgPage = sourcePage.pageRef {
            // Always draw in raw unrotated PDF coordinates matching PDFKit's bounds/selection space.
            ctx.drawPDFPage(cgPage)
        } else {
            sourcePage.draw(with: .cropBox, to: ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    private func drawVectorText(_ block: EditableTextBlock, pageBounds: CGRect, in ctx: CGContext) {
        let attributed = block.style.makeAttributedString(text: block.text, scale: 1.0)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)

        // Single-line blocks (headings/labels) should expand horizontally up to the page margin
        // rather than aggressively wrapping onto the line below when font size increases or text grows.
        let isSingleLine = !block.text.contains("\n") && !block.originalText.contains("\n")
        let paddingX: CGFloat = 1
        let paddingTop: CGFloat = max(2, CGFloat(block.style.fontSize) * 0.25)
        let minHeight = max(block.bounds.height + paddingTop + 4, CGFloat(block.style.fontSize) * 1.45)

        let maxAllowedWidth: CGFloat
        if isSingleLine {
            let natural = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRangeMake(0, attributed.length),
                nil,
                CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                nil
            )
            let availableToMargin = max(block.bounds.width + paddingX * 2, pageBounds.maxX - block.bounds.minX - 16)
            maxAllowedWidth = min(max(block.bounds.width + paddingX * 2, ceil(natural.width) + 4), availableToMargin)
        } else {
            maxAllowedWidth = max(block.bounds.width + paddingX * 2, 16)
        }

        let measured = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRangeMake(0, attributed.length),
            nil,
            CGSize(width: maxAllowedWidth, height: .greatestFiniteMagnitude),
            nil
        )
        let drawHeight = max(minHeight, ceil(measured.height) + 4)
        let drawWidth = max(maxAllowedWidth, ceil(measured.width) + 2)
        // Keep the top edge anchored to the original block's top edge.
        let drawRect = CGRect(
            x: block.bounds.minX - paddingX,
            y: block.bounds.maxY + paddingTop * 0.5 - drawHeight,
            width: drawWidth,
            height: drawHeight
        )

        let path = CGPath(rect: drawRect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, attributed.length), path, nil)
        ctx.saveGState()
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }
}
