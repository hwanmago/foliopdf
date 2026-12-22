import AppKit
import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import FolioPDFCore

final class AnnotationAndRedactionTests: XCTestCase {
    func testPermanentRedactionStripsUnderlyingTextFromSavedPDF() throws {
        let data = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("SECRET_SSN_12345 기밀번호", 700, 18, true),
            ("PUBLIC_TEXT 공개문장", 610, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))

        let blocks = PDFKitTextBlockExtractor().extractBlocks(from: page, pageIndex: 0)
        let secretBlock = try XCTUnwrap(blocks.first(where: { $0.text.contains("SECRET_SSN_12345") }))

        let textUseCase = TextEditingUseCase()
        let committed = try textUseCase.commitDocument(
            doc,
            textBlocksByPage: [:],
            redactionRectsByPage: [0: [secretBlock.originalBounds]],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )

        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let text = reopened.page(at: 0)?.string ?? ""
        XCTAssertFalse(text.contains("SECRET_SSN_12345"), "Redacted text must be stripped permanently; got:\n\(text)")
        XCTAssertFalse(text.contains("기밀번호"), "Redacted Korean text must be stripped permanently; got:\n\(text)")
        XCTAssertTrue(text.contains("PUBLIC_TEXT"), "Non-redacted text must survive; got:\n\(text)")
    }

    func testOverlaysAndSignatureStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("foliopdf_sigs_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SignatureFileStore(directoryURL: tempDir)
        let img = NSImage(size: NSSize(width: 120, height: 40))
        img.lockFocus()
        NSColor.black.setStroke()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 10, y: 10))
        path.line(to: NSPoint(x: 110, y: 30))
        path.lineWidth = 3
        path.stroke()
        img.unlockFocus()

        let pngData = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(img.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let saved = try store.save(pngData: pngData)
        XCTAssertEqual(store.loadAll().count, 1)
        XCTAssertEqual(store.loadAll().first?.id, saved.id)

        let doc = PDFKitDocumentAdapter().createBlankDocument()
        let annots: [AnnotationItem] = [
            .ink(InkStrokeOverlay(pageIndex: 0, points: [CGPoint(x: 40, y: 40), CGPoint(x: 120, y: 80)])),
            .shape(ShapeOverlay(pageIndex: 0, kind: .rectangle, startPoint: CGPoint(x: 50, y: 100), endPoint: CGPoint(x: 200, y: 180))),
            .shape(ShapeOverlay(pageIndex: 0, kind: .arrow, startPoint: CGPoint(x: 50, y: 220), endPoint: CGPoint(x: 180, y: 260))),
            .stickyNote(StickyNoteOverlay(pageIndex: 0, origin: CGPoint(x: 220, y: 300), text: "Check clause 4")),
            .image(ImageOverlay(pageIndex: 0, bounds: CGRect(x: 300, y: 100, width: 120, height: 40), pngData: pngData, isSignature: true))
        ]
        let annotationUseCase = AnnotationUseCase()
        let committed = try TextEditingUseCase().commitDocument(
            doc,
            textBlocksByPage: [:],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { $0 == 0 },
            drawOverlays: { ctx, _, pageIdx in
                if pageIdx == 0 { annotationUseCase.drawOverlays(annots, in: ctx) }
            }
        )
        annotationUseCase.attachStickyNotePopups(from: annots, to: committed)

        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let page = try XCTUnwrap(reopened.page(at: 0))
        XCTAssertTrue(page.annotations.contains(where: { $0.contents == "Check clause 4" }))

        try store.delete(saved)
        XCTAssertEqual(store.loadAll().count, 0)
    }

    func testRotatedPageEditAndRedactionPreservesRotationAndStripsSecret() throws {
        let data = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("제목 Alpha Heading", 700, 20, true),
            ("수정 대상 Edit Target", 620, 16, false),
            ("기밀정보 SECRET_TOKEN_98765", 540, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.rotation = 90

        var blocks = PDFKitTextBlockExtractor().extractBlocks(from: page, pageIndex: 0)
        let editIdx = try XCTUnwrap(blocks.firstIndex(where: { $0.text.contains("수정 대상") }))
        blocks[editIdx].text = "새로운 본문 Replaced Rotated"
        let secretBlock = try XCTUnwrap(blocks.first(where: { $0.text.contains("SECRET_TOKEN_98765") }))

        let committed = try TextEditingUseCase().commitDocument(
            doc,
            textBlocksByPage: [0: blocks],
            redactionRectsByPage: [0: [secretBlock.originalBounds]],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )

        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let reopenedPage = try XCTUnwrap(reopened.page(at: 0))
        XCTAssertEqual(reopenedPage.rotation, 90, "Page rotation must be preserved after commit")
        let text = reopenedPage.string ?? ""
        XCTAssertTrue(text.contains("제목 Alpha Heading"), "Untouched heading must survive on rotated page; got:\n\(text)")
        XCTAssertTrue(text.contains("새로운 본문"), "Replacement Korean text must appear; got:\n\(text)")
        XCTAssertFalse(text.contains("SECRET_TOKEN_98765"), "Redacted secret must be stripped on rotated page; got:\n\(text)")
        XCTAssertFalse(text.contains("기밀정보"), "Redacted Korean text must be stripped on rotated page; got:\n\(text)")
    }

    func testPartialRightSideRedactionStripsOverlappingOperator() throws {
        let data = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("Prefix PublicName: PRIVATE_PART_555", 700, 16, false),
            ("UNRELATED_SAFE_LINE", 600, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))
        let blocks = PDFKitTextBlockExtractor().extractBlocks(from: page, pageIndex: 0)
        let fullLine = try XCTUnwrap(blocks.first(where: { $0.text.contains("PRIVATE_PART_555") }))
        // Redact only the right half of the line.
        let rightHalf = CGRect(
            x: fullLine.originalBounds.midX,
            y: fullLine.originalBounds.minY,
            width: fullLine.originalBounds.width * 0.55,
            height: fullLine.originalBounds.height
        )

        let committed = try TextEditingUseCase().commitDocument(
            doc,
            textBlocksByPage: [:],
            redactionRectsByPage: [0: [rightHalf]],
            hasOverlaysForPage: { _ in false },
            drawOverlays: { _, _, _ in }
        )
        let reopened = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(committed.dataRepresentation())))
        let text = reopened.page(at: 0)?.string ?? ""
        XCTAssertFalse(text.contains("PRIVATE_PART_555"), "Partial right-side redaction must never leak secret; got:\n\(text)")
        XCTAssertTrue(text.contains("UNRELATED_SAFE_LINE"), "Unrelated line must remain intact; got:\n\(text)")
    }
}
