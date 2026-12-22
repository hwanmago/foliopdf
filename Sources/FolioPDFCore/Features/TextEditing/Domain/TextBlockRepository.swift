import CoreGraphics
import Foundation
import PDFKit

public protocol TextBlockExtracting {
    func extractBlocks(from page: PDFPage, pageIndex: Int) -> [EditableTextBlock]
}

public protocol OCRTextExtracting {
    func recognizeTextBlocks(from page: PDFPage, pageIndex: Int) async throws -> [EditableTextBlock]
    func recognizeText(in cropRect: CGRect, on page: PDFPage, pageIndex: Int) async -> EditableTextBlock
}
