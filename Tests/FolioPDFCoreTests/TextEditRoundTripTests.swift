import Foundation
import PDFKit
import XCTest
@testable import FolioPDFCore

final class TextEditRoundTripTests: XCTestCase {
    func testReplaceKoreanAndEnglishTextLeavesZeroGhostText() throws {
        let sourceData = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("기존 제목 Old Title", 700, 20, true),
            ("유지되는 본문 Kept Body", 610, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: sourceData))
        let page = try XCTUnwrap(doc.page(at: 0))

        let useCase = TextEditingUseCase()
        var blocks = useCase.detectBlocks(on: page, pageIndex: 0)
        XCTAssertGreaterThanOrEqual(blocks.count, 2, "Expected at least 2 distinct blocks; got \(blocks.map(\.text))")

        let editIndex = try XCTUnwrap(blocks.firstIndex(where: { $0.text.contains("기존 제목") }))
        blocks[editIndex].text = "수정된 제목 Updated Heading"

        let committed = try useCase.commitDocument(
            doc,
            textBlocksByPage: [0: blocks],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("foliopdf_test_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        XCTAssertTrue(committed.write(to: tempURL))

        let reopened = try XCTUnwrap(PDFDocument(url: tempURL))
        let text = reopened.page(at: 0)?.string ?? ""

        XCTAssertFalse(text.contains("기존 제목"), "Old Korean text must be gone; got:\n\(text)")
        XCTAssertFalse(text.contains("Old Title"), "Old English text must be gone; got:\n\(text)")
        XCTAssertTrue(text.contains("수정된 제목"), "New Korean text must be present; got:\n\(text)")
        XCTAssertTrue(text.contains("Updated Heading"), "New English text must be present; got:\n\(text)")
        XCTAssertTrue(text.contains("유지되는 본문"), "Untouched Korean line must remain; got:\n\(text)")
        XCTAssertTrue(text.contains("Kept Body"), "Untouched English line must remain; got:\n\(text)")
        XCTAssertFalse(reopened.findString("수정된 제목").isEmpty)
        XCTAssertTrue(reopened.findString("Old Title").isEmpty)
    }

    func testDeleteTextBlockRemovesOnlyThatBlock() throws {
        let sourceData = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("DELETE_TARGET 삭제대상", 700, 18, true),
            ("SURVIVE_LINE 유지문장", 600, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: sourceData))
        let page = try XCTUnwrap(doc.page(at: 0))

        let useCase = TextEditingUseCase()
        var blocks = useCase.detectBlocks(on: page, pageIndex: 0)
        let targetIndex = try XCTUnwrap(blocks.firstIndex(where: { $0.text.contains("DELETE_TARGET") }))
        blocks[targetIndex].isDeleted = true

        let committed = try useCase.commitDocument(
            doc,
            textBlocksByPage: [0: blocks],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )

        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let text = reopened.page(at: 0)?.string ?? ""

        XCTAssertFalse(text.contains("DELETE_TARGET"), "Deleted English text must vanish; got:\n\(text)")
        XCTAssertFalse(text.contains("삭제대상"), "Deleted Korean text must vanish; got:\n\(text)")
        XCTAssertTrue(text.contains("SURVIVE_LINE"), "Surviving English line must stay; got:\n\(text)")
        XCTAssertTrue(text.contains("유지문장"), "Surviving Korean line must stay; got:\n\(text)")
    }

    @MainActor
    func testStyleOnlyEditAndRepeatedEditSaveCycle() throws {
        let p1 = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("첫 번째 페이지 Page One", 700, 18, true)
        ])
        let p2 = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("초기 문구 Initial Text", 700, 16, false),
            ("유지 문구 Kept Footer", 610, 14, false)
        ])
        let combined = PDFDocument()
        combined.insert(try XCTUnwrap(PDFDocument(data: p1)?.page(at: 0)), at: 0)
        combined.insert(try XCTUnwrap(PDFDocument(data: p2)?.page(at: 0)), at: 1)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("foliopdf_cycle_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(combined.write(to: url))

        let controller = DocumentSessionController()
        controller.openDocument(at: url)
        controller.currentPageIndex = 1
        controller.ensureTextBlocksDetected(for: 1)

        // 1. Edit Korean text on Page 2 -> Save -> stays on Page 2, zero ghost text.
        var block = try XCTUnwrap(controller.textBlocks(for: 1).first(where: { $0.text.contains("초기 문구") }))
        block.text = "첫 수정 First Edit"
        controller.updateTextBlock(block)
        XCTAssertTrue(controller.isDirty)
        controller.saveDocument(to: url)

        XCTAssertFalse(controller.isDirty)
        XCTAssertEqual(controller.currentPageIndex, 1, "Save must preserve current page index")

        let afterFirstSave = try XCTUnwrap(PDFDocument(url: url)?.page(at: 1)?.string)
        XCTAssertFalse(afterFirstSave.contains("초기 문구"))
        XCTAssertTrue(afterFirstSave.contains("첫 수정"))
        XCTAssertTrue(afterFirstSave.contains("유지 문구"))

        // 2. Style-only edit (fontSize + textColor, same text) -> must mark modified and commit.
        var styleBlock = try XCTUnwrap(controller.textBlocks(for: 1).first(where: { $0.text.contains("첫 수정") }))
        styleBlock.style.fontSize = 24
        styleBlock.style.textColor = RGBAColor(red: 0.85, green: 0.1, blue: 0.1)
        XCTAssertTrue(styleBlock.isModified, "Style-only edit must mark block modified")
        XCTAssertTrue(styleBlock.requiresContentStreamStrip, "Style-only edit must strip old native text")
        controller.updateTextBlock(styleBlock)
        XCTAssertTrue(controller.isDirty)
        controller.saveDocument(to: url)
        XCTAssertFalse(controller.isDirty)
        XCTAssertEqual(controller.currentPageIndex, 1)

        let afterStyleSave = try XCTUnwrap(PDFDocument(url: url)?.page(at: 1)?.string)
        XCTAssertTrue(afterStyleSave.contains("첫 수정"))
        XCTAssertTrue(afterStyleSave.contains("유지 문구"))

        // 3. Second text edit on the already-edited line -> Save -> intermediate text gone.
        var secondBlock = try XCTUnwrap(controller.textBlocks(for: 1).first(where: { $0.text.contains("첫 수정") }))
        secondBlock.text = "최종 수정 Final Edit"
        controller.updateTextBlock(secondBlock)
        controller.saveDocument(to: url)

        let afterSecondSave = try XCTUnwrap(PDFDocument(url: url)?.page(at: 1)?.string)
        XCTAssertFalse(afterSecondSave.contains("첫 수정"), "Intermediate text must be stripped; got:\n\(afterSecondSave)")
        XCTAssertTrue(afterSecondSave.contains("최종 수정"), "Final Korean text must be present; got:\n\(afterSecondSave)")
        XCTAssertTrue(afterSecondSave.contains("Final Edit"), "Final English text must be present; got:\n\(afterSecondSave)")
        XCTAssertTrue(afterSecondSave.contains("유지 문구"), "Kept footer must survive; got:\n\(afterSecondSave)")
    }

    func testFormWidgetAndFreeTextDateExtractionAndReplacement() throws {
        let baseData = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("계약서 본문 Contract Body", 700, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: baseData))
        let page = try XCTUnwrap(doc.page(at: 0))

        let widget = PDFAnnotation(bounds: CGRect(x: 72, y: 620, width: 160, height: 24), forType: .widget, withProperties: nil)
        widget.widgetFieldType = .text
        widget.fieldName = "contractDate"
        widget.widgetStringValue = "2026-09-30"
        widget.font = NSFont(name: "HelveticaNeue", size: 14)
        widget.fontColor = .black
        page.addAnnotation(widget)

        let freeText = PDFAnnotation(bounds: CGRect(x: 72, y: 570, width: 160, height: 24), forType: .freeText, withProperties: nil)
        freeText.contents = "2026.10.01"
        freeText.font = NSFont(name: "HelveticaNeue", size: 14)
        freeText.fontColor = .black
        page.addAnnotation(freeText)

        let useCase = TextEditingUseCase()
        var blocks = useCase.detectBlocks(on: page, pageIndex: 0)
        let wIdx = try XCTUnwrap(blocks.firstIndex(where: { $0.source == .pdfAnnotation && $0.text.contains("2026-09-30") }))
        let fIdx = try XCTUnwrap(blocks.firstIndex(where: { $0.source == .pdfAnnotation && $0.text.contains("2026.10.01") }))

        blocks[wIdx].text = "2026-12-22"
        blocks[fIdx].text = "2026.12.25"

        let committed = try useCase.commitDocument(
            doc,
            textBlocksByPage: [0: blocks],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )
        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let savedPage = try XCTUnwrap(reopened.page(at: 0))
        let text = savedPage.string ?? ""

        XCTAssertFalse(text.contains("2026-09-30"), "Old widget date must be replaced; got:\n\(text)")
        XCTAssertFalse(text.contains("2026.10.01"), "Old FreeText date must be replaced; got:\n\(text)")
        XCTAssertTrue(text.contains("2026-12-22"), "New widget date must appear; got:\n\(text)")
        XCTAssertTrue(text.contains("2026.12.25"), "New FreeText date must appear; got:\n\(text)")
        XCTAssertTrue(text.contains("계약서 본문"), "Body text must stay intact; got:\n\(text)")
    }

    func testHorizontalTableGapSplitsDateIntoSeparateBlock() throws {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)!
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(mediaBox)

        let font = CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, 14, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        ]
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "작성일자", attributes: attrs)), ctx)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 420, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "2026-09-30", attributes: attrs)), ctx)
        ctx.endPDFPage()
        ctx.closePDF()

        let doc = try XCTUnwrap(PDFDocument(data: data as Data))
        let page = try XCTUnwrap(doc.page(at: 0))
        let blocks = PDFKitTextBlockExtractor().extractBlocks(from: page, pageIndex: 0)

        XCTAssertTrue(blocks.contains(where: { $0.text == "작성일자" }), "Label must be its own block; got \(blocks.map(\.text))")
        XCTAssertTrue(blocks.contains(where: { $0.text == "2026-09-30" }), "Date must be split into its own block; got \(blocks.map(\.text))")
    }

    func testMultiLineExtractionDoesNotDuplicateTrailingCharsOrEmoji() throws {
        let data = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("서명한다.", 700, 14, false),
            ("📅 작성일", 650, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))
        let blocks = PDFKitTextBlockExtractor().extractBlocks(from: page, pageIndex: 0)
        let joined = blocks.map(\.text).joined(separator: "\n")

        XCTAssertFalse(joined.contains("서명한다.."), "Trailing period before newline must not duplicate; got:\n\(joined)")
        XCTAssertTrue(joined.contains("서명한다."), "Expected exact line text; got:\n\(joined)")
        XCTAssertFalse(joined.contains("📅📅"), "Emoji surrogate pair must not duplicate; got:\n\(joined)")
    }

    func testNativeOnlyEditPreservesUnmodifiedWidgets() throws {
        let baseData = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("원본 본문입니다.", 700, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: baseData))
        let page = try XCTUnwrap(doc.page(at: 0))

        let w1 = PDFAnnotation(bounds: CGRect(x: 72, y: 620, width: 160, height: 24), forType: .widget, withProperties: nil)
        w1.widgetFieldType = .text
        w1.fieldName = "date1"
        w1.widgetStringValue = "2026-09-30"
        w1.font = NSFont(name: "HelveticaNeue", size: 14)
        w1.fontColor = .black
        page.addAnnotation(w1)

        let w2 = PDFAnnotation(bounds: CGRect(x: 72, y: 570, width: 160, height: 24), forType: .widget, withProperties: nil)
        w2.widgetFieldType = .text
        w2.fieldName = "date2"
        w2.widgetStringValue = "2024-01-01"
        w2.font = NSFont(name: "HelveticaNeue", size: 14)
        w2.fontColor = .black
        page.addAnnotation(w2)

        let useCase = TextEditingUseCase()
        var blocks = useCase.detectBlocks(on: page, pageIndex: 0)
        let bodyIdx = try XCTUnwrap(blocks.firstIndex(where: { $0.source == .pdfNative && $0.text.contains("원본 본문") }))
        blocks[bodyIdx].text = "수정된 본문입니다."

        // Verify P1-3: modified pdfAnnotation must report needsBackgroundPatch == true
        var annotBlock = try XCTUnwrap(blocks.first(where: { $0.source == .pdfAnnotation }))
        annotBlock.text = "changed"
        XCTAssertTrue(annotBlock.needsBackgroundPatch, "Modified pdfAnnotation must mask old widget text on canvas")

        let committed = try useCase.commitDocument(
            doc,
            textBlocksByPage: [0: blocks],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )
        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let text = reopened.page(at: 0)?.string ?? ""

        XCTAssertTrue(text.contains("수정된 본문입니다."), "Edited native text must appear; got:\n\(text)")
        XCTAssertTrue(text.contains("2026-09-30"), "Unmodified widget 1 must survive; got:\n\(text)")
        XCTAssertTrue(text.contains("2024-01-01"), "Unmodified widget 2 must survive; got:\n\(text)")
    }
}
