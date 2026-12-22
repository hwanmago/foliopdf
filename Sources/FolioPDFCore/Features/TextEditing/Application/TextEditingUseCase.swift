import CoreGraphics
import Foundation
import PDFKit

public final class TextEditingUseCase {
    private let extractor: TextBlockExtracting
    private let ocrExtractor: OCRTextExtracting
    private let serializer: PDFTextCommitSerializer

    public init(
        extractor: TextBlockExtracting = PDFKitTextBlockExtractor(),
        ocrExtractor: OCRTextExtracting = VisionOCRTextExtractor(),
        serializer: PDFTextCommitSerializer = PDFTextCommitSerializer()
    ) {
        self.extractor = extractor
        self.ocrExtractor = ocrExtractor
        self.serializer = serializer
    }

    public func detectBlocks(on page: PDFPage, pageIndex: Int) -> [EditableTextBlock] {
        extractor.extractBlocks(from: page, pageIndex: pageIndex)
    }

    public func recognizeOCRBlocks(on page: PDFPage, pageIndex: Int) async throws -> [EditableTextBlock] {
        try await ocrExtractor.recognizeTextBlocks(from: page, pageIndex: pageIndex)
    }

    /// Merges Vision OCR blocks into existing blocks without overwriting native,
    /// annotation, or user-edited blocks. Appends any OCR block whose overlap with
    /// existing blocks is below 30% of its area (catching bold/outlined/image dates & headings).
    public func mergeOCRBlocks(_ ocrBlocks: [EditableTextBlock], into existing: [EditableTextBlock]) -> [EditableTextBlock] {
        var merged = existing
        for candidate in ocrBlocks {
            let area = candidate.bounds.width * candidate.bounds.height
            guard area > 1 else { continue }
            let overlapsExisting = existing.contains { current in
                let inter = current.bounds.intersection(candidate.bounds)
                if inter.isNull { return false }
                let interArea = inter.width * inter.height
                return (interArea / area) >= 0.30
            }
            if !overlapsExisting {
                merged.append(candidate)
            }
        }
        return merged
    }

    public func createRegionEditBlock(on page: PDFPage, pageIndex: Int, rect: CGRect) async -> EditableTextBlock {
        await ocrExtractor.recognizeText(in: rect, on: page, pageIndex: pageIndex)
    }

    public func createAddedBlock(
        pageIndex: Int,
        at origin: CGPoint,
        defaultText: String = "New text",
        style: TextStyle = TextStyle()
    ) -> EditableTextBlock {
        let rect = CGRect(x: origin.x, y: origin.y - 24, width: 180, height: 28)
        return EditableTextBlock(
            pageIndex: pageIndex,
            originalBounds: rect,
            bounds: rect,
            originalText: "",
            text: defaultText,
            style: style,
            backgroundFill: .transparent,
            source: .userAdded
        )
    }

    public func commitDocument(
        _ document: PDFDocument,
        textBlocksByPage: [Int: [EditableTextBlock]],
        redactionRectsByPage: [Int: [CGRect]],
        hasOverlaysForPage: (Int) -> Bool,
        drawOverlays: PageOverlayDrawHandler
    ) throws -> PDFDocument {
        try serializer.serialize(
            document: document,
            textBlocksByPage: textBlocksByPage,
            redactionRectsByPage: redactionRectsByPage,
            hasOverlaysForPage: hasOverlaysForPage,
            drawOverlays: drawOverlays
        )
    }
}
