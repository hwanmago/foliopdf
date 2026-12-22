import Foundation
import PDFKit
import XCTest
@testable import FolioPDFCore

final class VisionOCRTests: XCTestCase {
    func testRasterOnlyKoreanEnglishPDFBecomesEditableAndSearchable() async throws {
        let vectorData = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("Invoice Report 2026", 700, 24, true),
            ("안녕하세요 테스트", 620, 22, false)
        ])
        let rasterData = PDFTestFixtures.makeRasterizedPDFData(from: vectorData, scale: 2.0)
        let rasterDoc = try XCTUnwrap(PDFDocument(data: rasterData))
        let page = try XCTUnwrap(rasterDoc.page(at: 0))

        // Confirm raster PDF has no native text before OCR.
        XCTAssertTrue((page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        let useCase = TextEditingUseCase()
        var blocks = try await useCase.recognizeOCRBlocks(on: page, pageIndex: 0)
        XCTAssertGreaterThanOrEqual(blocks.count, 1, "Vision OCR must recognize text from raster page")

        let firstIndex = try XCTUnwrap(blocks.firstIndex(where: { $0.text.contains("Invoice") || $0.text.contains("2026") }))
        blocks[firstIndex].text = "Updated Invoice 2027"

        let committed = try useCase.commitDocument(
            rasterDoc,
            textBlocksByPage: [0: blocks],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )
        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let text = reopened.page(at: 0)?.string ?? ""
        XCTAssertTrue(text.contains("Updated Invoice 2027"), "Edited OCR block must be searchable in saved PDF; got:\n\(text)")
    }

    private func makeHybridNativeAndImageBoldPDF() -> (data: Data, dateRect: CGRect) {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        // Render bold Korean heading + date into a raster bitmap (simulating vector outline / image text).
        let scale: CGFloat = 2.0
        let w = Int(bounds.width * scale)
        let h = Int(bounds.height * scale)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let bmp = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        bmp.clear(CGRect(x: 0, y: 0, width: w, height: h))
        bmp.scaleBy(x: scale, y: scale)
        let boldFont = CTFontCreateWithName("AppleSDGothicNeo-Bold" as CFString, 22, nil)
        let boldAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): boldFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        ]
        bmp.textMatrix = .identity
        bmp.textPosition = CGPoint(x: 72, y: 660)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "제9조 (분쟁 해결)", attributes: boldAttrs)), bmp)

        bmp.textMatrix = .identity
        bmp.textPosition = CGPoint(x: 200, y: 500)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "2025년 2월 15일", attributes: boldAttrs)), bmp)
        let rasterOverlay = bmp.makeImage()!

        let out = NSMutableData()
        var box = bounds
        let pdf = CGContext(consumer: CGDataConsumer(data: out as CFMutableData)!, mediaBox: &box, nil)!
        pdf.beginPDFPage(nil)
        pdf.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        pdf.fill(bounds)

        // Native regular Korean body line (selectable in PDFKit).
        let regFont = CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, 14, nil)
        let regAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): regFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        ]
        pdf.textMatrix = .identity
        pdf.textPosition = CGPoint(x: 72, y: 600)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "본 확인서에 관한 사항을 확인하고, 양 당사자가 서명한다.", attributes: regAttrs)), pdf)

        // Draw the rasterized bold heading & date overlay.
        pdf.draw(rasterOverlay, in: bounds)
        pdf.endPDFPage()
        pdf.closePDF()

        return (out as Data, CGRect(x: 190, y: 492, width: 190, height: 36))
    }

    func testHybridNativeAndOutlinedBoldDateAutoOCRMergeAndReplace() async throws {
        let fixture = makeHybridNativeAndImageBoldPDF()
        let doc = try XCTUnwrap(PDFDocument(data: fixture.data))
        let page = try XCTUnwrap(doc.page(at: 0))

        let useCase = TextEditingUseCase()
        let nativeBlocks = useCase.detectBlocks(on: page, pageIndex: 0)
        XCTAssertTrue(nativeBlocks.contains(where: { $0.text.contains("본 확인서에 관한") }))
        XCTAssertFalse(nativeBlocks.contains(where: { $0.text.contains("2025") }), "Date is image-only before OCR")

        let ocrBlocks = try await useCase.recognizeOCRBlocks(on: page, pageIndex: 0)
        var merged = useCase.mergeOCRBlocks(ocrBlocks, into: nativeBlocks)

        XCTAssertTrue(merged.contains(where: { $0.source == .pdfNative && $0.text.contains("본 확인서에 관한") }), "Native block must stay untouched")
        XCTAssertTrue(merged.contains(where: { $0.source == .visionOCR && $0.text.contains("2025") }), "Hybrid OCR must catch image bold date; got: \(merged.map(\.text))")
        XCTAssertTrue(merged.contains(where: { $0.source == .visionOCR && $0.text.contains("제9조") }), "Hybrid OCR must catch image bold heading; got: \(merged.map(\.text))")

        let dateIdx = try XCTUnwrap(merged.firstIndex(where: { $0.source == .visionOCR && $0.text.contains("2025") }))
        merged[dateIdx].text = "2026년 12월 22일"

        let committed = try useCase.commitDocument(
            doc,
            textBlocksByPage: [0: merged],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )
        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let savedText = reopened.page(at: 0)?.string ?? ""
        XCTAssertTrue(savedText.contains("2026년 12월 22일"), "Replaced bold date must be searchable; got:\n\(savedText)")
        XCTAssertTrue(savedText.contains("본 확인서에 관한"), "Native body text must remain intact; got:\n\(savedText)")
    }

    func testDragRegionEditCreatesPatchedEditableDateBlock() async throws {
        let fixture = makeHybridNativeAndImageBoldPDF()
        let doc = try XCTUnwrap(PDFDocument(data: fixture.data))
        let page = try XCTUnwrap(doc.page(at: 0))

        let useCase = TextEditingUseCase()
        let block = await useCase.createRegionEditBlock(on: page, pageIndex: 0, rect: fixture.dateRect)
        XCTAssertEqual(block.source, .visionOCR)
        XCTAssertTrue(block.text.contains("2025"), "Targeted crop OCR must recognize date inside dragged rect; got: '\(block.text)'")
        XCTAssertNotNil(block.backgroundFill.resolvedColor)
    }

    func testRotatedPageVisionOCRReturnsHorizontalUnrotatedBounds() async throws {
        let fixture = makeHybridNativeAndImageBoldPDF()
        let doc = try XCTUnwrap(PDFDocument(data: fixture.data))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.rotation = 90

        let ocrBlocks = try await TextEditingUseCase().recognizeOCRBlocks(on: page, pageIndex: 0)
        let dateBlock = try XCTUnwrap(ocrBlocks.first(where: { $0.text.contains("2025") }))
        XCTAssertGreaterThan(dateBlock.bounds.width, dateBlock.bounds.height, "OCR bounds on 90°-rotated page must stay horizontal (unrotated PDF space); got \(dateBlock.bounds)")
    }

    @MainActor
    func testSwitchingDocumentDuringOCRResetsIsBusy() async throws {
        let fixture = makeHybridNativeAndImageBoldPDF()
        let urlA = FileManager.default.temporaryDirectory.appendingPathComponent("foliopdf_swA_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: urlA) }
        try fixture.data.write(to: urlA)

        let controller = DocumentSessionController()
        controller.openDocument(at: urlA)
        controller.runOCR(onCurrentPage: true)
        XCTAssertTrue(controller.isBusy)

        // Immediately switch to a fresh blank document while Doc A's OCR is in flight.
        controller.newBlankDocument()
        XCTAssertFalse(controller.isBusy, "Switching documents during OCR must reset isBusy immediately")

        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertFalse(controller.isBusy, "Stale OCR completion must not leave isBusy stuck true")
    }
}
