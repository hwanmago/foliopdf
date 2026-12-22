import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import XCTest
@testable import FolioPDFCore

enum PDFTestFixtures {
    static func makeKoreanEnglishPDFData(lines: [(text: String, y: CGFloat, fontSize: CGFloat, bold: Bool)]) -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)!
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(mediaBox)

        for item in lines {
            let fontName = item.bold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular"
            let font = CTFontCreateWithName(fontName as CFString, item.fontSize, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            ]
            let attr = NSAttributedString(string: item.text, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attr)
            ctx.saveGState()
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: 72, y: item.y)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }

        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    static func makeRasterizedPDFData(from vectorData: Data, scale: CGFloat = 2.0) -> Data {
        let doc = PDFDocument(data: vectorData)!
        let page = doc.page(at: 0)!
        let bounds = page.bounds(for: .mediaBox)
        let w = Int(bounds.width * scale)
        let h = Int(bounds.height * scale)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let bmpCtx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        bmpCtx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        bmpCtx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        bmpCtx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: bmpCtx)
        let image = bmpCtx.makeImage()!

        let out = NSMutableData()
        var box = bounds
        let consumer = CGDataConsumer(data: out as CFMutableData)!
        let pdfCtx = CGContext(consumer: consumer, mediaBox: &box, nil)!
        pdfCtx.beginPDFPage(nil)
        pdfCtx.draw(image, in: bounds)
        pdfCtx.endPDFPage()
        pdfCtx.closePDF()
        return out as Data
    }

    static func makeFormXObjectWrappedPDF(from innerData: Data) -> Data {
        let doc = PDFDocument(data: innerData)!
        let page = doc.page(at: 0)!
        var box = page.bounds(for: .mediaBox)
        let out = NSMutableData()
        let consumer = CGDataConsumer(data: out as CFMutableData)!
        let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        ctx.drawPDFPage(page.pageRef!)
        ctx.endPDFPage()
        ctx.closePDF()
        return out as Data
    }
}

final class PDFContentStreamTextStripperTests: XCTestCase {
    func testStripTextFromDirectPDFRemovesOnlyTargetRegion() throws {
        let data = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("OLD_HEADLINE_ALPHA", 700, 20, true),
            ("KEEP_LINE_BETA", 620, 14, false)
        ])
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(doc.page(at: 0))
        let extractor = PDFKitTextBlockExtractor()
        let blocks = extractor.extractBlocks(from: page, pageIndex: 0)
        let oldBlock = try XCTUnwrap(blocks.first(where: { $0.text.contains("OLD_HEADLINE_ALPHA") }))

        let stripper = PDFContentStreamTextStripper()
        let result = try XCTUnwrap(stripper.stripText(inPDFData: data, regions: [oldBlock.originalBounds]))
        XCTAssertGreaterThan(result.report.strippedOperatorCount, 0)

        let reopened = try XCTUnwrap(PDFDocument(data: result.data))
        let reopenedText = reopened.page(at: 0)?.string ?? ""
        XCTAssertFalse(reopenedText.contains("OLD_HEADLINE_ALPHA"), "Old headline must be removed; got: \(reopenedText)")
        XCTAssertTrue(reopenedText.contains("KEEP_LINE_BETA"), "Untouched line must remain; got: \(reopenedText)")
    }

    func testStripTextTraversesNestedFormXObjectCreatedByCGPDFContext() throws {
        let inner = PDFTestFixtures.makeKoreanEnglishPDFData(lines: [
            ("FORM_REMOVE_ME", 700, 20, true),
            ("FORM_KEEP_ME", 600, 14, false)
        ])
        let wrapped = PDFTestFixtures.makeFormXObjectWrappedPDF(from: inner)
        let doc = try XCTUnwrap(PDFDocument(data: wrapped))
        let page = try XCTUnwrap(doc.page(at: 0))
        let blocks = PDFKitTextBlockExtractor().extractBlocks(from: page, pageIndex: 0)
        let target = try XCTUnwrap(blocks.first(where: { $0.text.contains("FORM_REMOVE_ME") }))

        let stripper = PDFContentStreamTextStripper()
        let result = try XCTUnwrap(stripper.stripText(inPDFData: wrapped, regions: [target.originalBounds]))
        XCTAssertGreaterThan(result.report.strippedOperatorCount, 0)

        let reopened = try XCTUnwrap(PDFDocument(data: result.data))
        let reopenedText = reopened.page(at: 0)?.string ?? ""
        XCTAssertFalse(reopenedText.contains("FORM_REMOVE_ME"), "Nested Form XObject text must be stripped; got: \(reopenedText)")
        XCTAssertTrue(reopenedText.contains("FORM_KEEP_ME"), "Sibling Form XObject text must stay; got: \(reopenedText)")
    }

    func testFontSanitizerStripsSubsetPrefixAndLeadingDot() {
        let subset = TextStyle.sanitizeFontName("ABCDEF+NanumGothic-Bold")
        XCTAssertEqual(subset.family, "NanumGothic")
        XCTAssertTrue(subset.isBold)

        let dotGothic = TextStyle.sanitizeFontName(".AppleSDGothicNeoI-Bold")
        XCTAssertEqual(dotGothic.family, "AppleSDGothicNeo")
        XCTAssertTrue(dotGothic.isBold)

        let dotSF = TextStyle.sanitizeFontName(".SFNS-Regular_wdth_opsz120000")
        XCTAssertEqual(dotSF.family, "HelveticaNeue")
        XCTAssertFalse(dotSF.isBold)
    }

    func testSharedFormXObjectStripsOnlyTargetedInvocation() throws {
        // Build a minimal flat PDF where /Fm1 draws SHARED_XOBJ_TEXT at (72, 0),
        // invoked twice: once translated to y=700 and once translated to y=400.
        let formStream = "BT /F1 16 Tf 72 0 Td (SHARED_XOBJ_TEXT) Tj ET"
        let pageStream = "q 1 0 0 1 0 700 cm /Fm1 Do Q\nq 1 0 0 1 0 400 cm /Fm1 Do Q"
        let pdfString = """
        %PDF-1.4
        1 0 obj
        << /Type /Catalog /Pages 2 0 R >>
        endobj
        2 0 obj
        << /Type /Pages /Kids [3 0 R] /Count 1 >>
        endobj
        3 0 obj
        << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /XObject << /Fm1 5 0 R >> >> >>
        endobj
        4 0 obj
        << /Length \(pageStream.utf8.count) >>
        stream
        \(pageStream)
        endstream
        endobj
        5 0 obj
        << /Type /XObject /Subtype /Form /BBox [0 0 612 100] /Resources << /Font << /F1 6 0 R >> >> /Length \(formStream.utf8.count) >>
        stream
        \(formStream)
        endstream
        endobj
        6 0 obj
        << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>
        endobj
        trailer
        << /Size 7 /Root 1 0 R >>
        %%EOF
        """
        let stripper = PDFContentStreamTextStripper()
        let result = try XCTUnwrap(stripper.stripText(
            inPDFData: Data(pdfString.utf8),
            regions: [CGRect(x: 65, y: 390, width: 220, height: 30)]
        ))
        XCTAssertEqual(result.report.strippedOperatorCount, 1)

        let reopened = try XCTUnwrap(PDFDocument(data: result.data))
        let text = reopened.page(at: 0)?.string ?? ""
        let occurrences = text.components(separatedBy: "SHARED_XOBJ_TEXT").count - 1
        XCTAssertEqual(occurrences, 1, "Only targeted invocation of shared Form XObject must be stripped; got:\n\(text)")
    }

    func testMalformedLiteralStringWithTrailingBackslashDoesNotCrash() {
        let stream = Data("BT /F1 12 Tf 72 700 Td (unterminated\\".utf8)
        let tokens = PDFStreamLexer.tokenize([UInt8](stream))
        XCTAssertFalse(tokens.isEmpty)
    }

    func testSequentialObjectParserIgnoresFakeObjectHeaderInsideStream() throws {
        let payload = "hello\n99 0 obj\n<< /Fake true >>\nendobj\nworld"
        let pdf = """
        %PDF-1.4
        1 0 obj
        << /Type /Catalog /Pages 2 0 R >>
        endobj
        2 0 obj
        << /Length \(payload.utf8.count) >>
        stream
        \(payload)
        endstream
        endobj
        trailer
        << /Size 3 /Root 1 0 R >>
        %%EOF
        """
        let parsed = try XCTUnwrap(PDFContentStreamTokenizer.parseDocument(Data(pdf.utf8)))
        XCTAssertNil(parsed.objects[99], "Fake object header inside raw stream must not be parsed")
        XCTAssertEqual(parsed.objects.count, 2)
    }
}
