import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import FolioPDFCore

final class PageOperationsTests: XCTestCase {
    private func makeMultiPagePDF(labels: [String]) -> PDFDocument {
        let doc = PDFDocument()
        for (idx, label) in labels.enumerated() {
            let data = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
                (label, 700, 20, true)
            ])
            let single = PDFDocument(data: data)!
            doc.insert(single.page(at: 0)!, at: idx)
        }
        return doc
    }

    func testRotateDuplicateInsertMoveDeleteAndExtract() throws {
        let adapter = PDFKitDocumentAdapter()
        let doc = makeMultiPagePDF(labels: ["PAGE_ONE", "PAGE_TWO"])
        XCTAssertEqual(doc.pageCount, 2)

        try adapter.apply(.rotateClockwise(pageIndex: 0), to: doc)
        XCTAssertEqual(doc.page(at: 0)?.rotation, 90)
        try adapter.apply(.rotateCounterClockwise(pageIndex: 0), to: doc)
        XCTAssertEqual(doc.page(at: 0)?.rotation, 0)

        try adapter.apply(.duplicate(pageIndex: 0), to: doc)
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertTrue(doc.page(at: 1)?.string?.contains("PAGE_ONE") == true)

        try adapter.apply(.insertBlank(afterIndex: 2), to: doc)
        XCTAssertEqual(doc.pageCount, 4)

        try adapter.apply(.move(fromIndex: 2, toIndex: 0), to: doc)
        XCTAssertTrue(doc.page(at: 0)?.string?.contains("PAGE_TWO") == true)

        try adapter.apply(.delete(pageIndex: 3), to: doc)
        XCTAssertEqual(doc.pageCount, 3)

        let extractURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("foliopdf_extract_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: extractURL) }

        try adapter.apply(.extract(indices: [0, 1], to: extractURL), to: doc)
        let extracted = try XCTUnwrap(PDFDocument(url: extractURL))
        XCTAssertEqual(extracted.pageCount, 2)
        XCTAssertTrue(extracted.page(at: 0)?.string?.contains("PAGE_TWO") == true)
    }

    func testMergeAndMetadataRoundTrip() throws {
        let adapter = PDFKitDocumentAdapter()
        let docA = makeMultiPagePDF(labels: ["DOC_A"])
        let docB = makeMultiPagePDF(labels: ["DOC_B_1", "DOC_B_2"])

        let mergeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("foliopdf_merge_\(UUID().uuidString).pdf")
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("foliopdf_merged_out_\(UUID().uuidString).pdf")
        defer {
            try? FileManager.default.removeItem(at: mergeURL)
            try? FileManager.default.removeItem(at: outURL)
        }

        try adapter.save(docB, to: mergeURL)
        try adapter.apply(.merge(url: mergeURL, afterIndex: 0), to: docA)
        XCTAssertEqual(docA.pageCount, 3)
        XCTAssertTrue(docA.page(at: 1)?.string?.contains("DOC_B_1") == true)
        XCTAssertTrue(docA.page(at: 2)?.string?.contains("DOC_B_2") == true)

        let meta = DocumentMetadata(title: "Merged Deck", author: "FolioPDF", subject: "QA", keywords: "pdf, test")
        adapter.writeMetadata(meta, to: docA)
        try adapter.save(docA, to: outURL)

        let reopened = try adapter.open(url: outURL)
        let readMeta = adapter.readMetadata(from: reopened)
        XCTAssertEqual(readMeta.title, "Merged Deck")
        XCTAssertEqual(readMeta.author, "FolioPDF")
        XCTAssertEqual(readMeta.subject, "QA")
    }

    func testCannotDeleteLastRemainingPage() throws {
        let adapter = PDFKitDocumentAdapter()
        let doc = adapter.createBlankDocument()
        XCTAssertThrowsError(try adapter.apply(.delete(pageIndex: 0), to: doc))
    }
}
