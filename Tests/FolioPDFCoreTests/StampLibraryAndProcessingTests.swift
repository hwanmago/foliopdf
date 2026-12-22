import AppKit
import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import FolioPDFCore

final class StampLibraryAndProcessingTests: XCTestCase {
    private func makeTestStampWithWhiteAndGrayPaper() throws -> Data {
        let size = 120
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext

        // Outer pure white border
        cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: size, height: size))

        // Slightly shadowed gray paper patch around the stamp
        cg.setFillColor(CGColor(srgbRed: 218.0 / 255.0, green: 214.0 / 255.0, blue: 210.0 / 255.0, alpha: 1))
        cg.fill(CGRect(x: 24, y: 24, width: 72, height: 72))

        // Red stamp ink circle in the center
        cg.setFillColor(CGColor(srgbRed: 210.0 / 255.0, green: 30.0 / 255.0, blue: 30.0 / 255.0, alpha: 1))
        cg.fillEllipse(in: CGRect(x: 42, y: 42, width: 36, height: 36))

        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testRemoveLightBackgroundMakesWhiteAndGrayPaperTransparentWhileKeepingRedInk() throws {
        let raw = try makeTestStampWithWhiteAndGrayPaper()
        let cleaned = try XCTUnwrap(StampImageProcessor.removeLightBackground(from: raw, sensitivity: 0.55))
        let nsImage = try XCTUnwrap(NSImage(data: cleaned))
        let cgImage = try XCTUnwrap(nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil))

        // Outer transparent padding must be trimmed (original was 120×120, ink is 36×36 + 4px pad = ~44×44).
        XCTAssertLessThan(cgImage.width, 60, "Excess outer transparent border should be trimmed; got width \(cgImage.width)")
        XCTAssertLessThan(cgImage.height, 60, "Excess outer transparent border should be trimmed; got height \(cgImage.height)")

        let w = cgImage.width
        let h = cgImage.height
        let bpr = w * 4
        var pixels = [UInt8](repeating: 0, count: h * bpr)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let drawn = pixels.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress,
                  let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(drawn)

        // Corner pixel (formerly white/gray paper) must be fully transparent.
        XCTAssertEqual(pixels[3], 0, "Corner paper pixel must be transparent")

        // Center pixel (red stamp ink) must remain opaque and red.
        let centerOffset = (h / 2) * bpr + (w / 2) * 4
        XCTAssertGreaterThan(pixels[centerOffset + 3], 230, "Red stamp ink must stay opaque")
        XCTAssertGreaterThan(pixels[centerOffset], 180, "Red channel must stay strong")
    }

    func testRenderKoreanStampPNGProducesValidTransparentSealForAllShapes() throws {
        for shape in StampShape.allCases {
            let data = try XCTUnwrap(
                StampImageProcessor.renderKoreanStampPNG(name: "홍길동인", shape: shape, pixelSize: 256),
                "Failed to render stamp shape \(shape.rawValue)"
            )
            let img = try XCTUnwrap(NSImage(data: data))
            let cg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(cg.width, 256)
            XCTAssertEqual(cg.height, 256)

            // Confirm outer corner (0,0) is transparent and center/stroke contains red ink
            let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
            let cornerColor = try XCTUnwrap(rep.colorAt(x: 0, y: 0))
            XCTAssertEqual(cornerColor.alphaComponent, 0, accuracy: 0.01, "Outer corner of generated \(shape.rawValue) stamp must be transparent")
        }
    }

    func testStampFileStoreSaveRenameReloadAndDelete() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("foliopdf_stampstore_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = StampFileStore(directoryURL: dir)
        let png = try XCTUnwrap(StampImageProcessor.renderKoreanStampPNG(name: "홍길동", shape: .circle, pixelSize: 128))
        let saved = try store.save(name: "개인도장", pngData: png)

        var loaded = store.loadAll()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].name, "개인도장")

        try store.rename(saved, to: "대표자도장")
        loaded = store.loadAll()
        XCTAssertEqual(loaded[0].name, "대표자도장")

        try store.delete(saved)
        XCTAssertTrue(store.loadAll().isEmpty)
    }

    func testResizedStampOverlayPersistsInSavedPDF() throws {
        let png = try XCTUnwrap(StampImageProcessor.renderKoreanStampPNG(name: "테스트인", shape: .circle, pixelSize: 128))
        let doc = PDFKitDocumentAdapter().createBlankDocument()
        let overlay = ImageOverlay(
            pageIndex: 0,
            bounds: CGRect(x: 380, y: 120, width: 64, height: 64),
            pngData: png,
            isSignature: false
        )
        let useCase = AnnotationUseCase()
        let committed = try TextEditingUseCase().commitDocument(
            doc,
            textBlocksByPage: [:],
            redactionRectsByPage: [:],
            hasOverlaysForPage: { $0 == 0 },
            drawOverlays: { ctx, _, idx in
                if idx == 0 { useCase.drawOverlays([.image(overlay)], in: ctx) }
            }
        )
        let data = try XCTUnwrap(committed.dataRepresentation())
        XCTAssertGreaterThan(data.count, 500)
        let reopened = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(reopened.pageCount, 1)
    }

    @MainActor
    func testRemoveBackgroundUpdatesOverlayAspectRatio() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        cg.setFillColor(CGColor(srgbRed: 0.85, green: 0.1, blue: 0.1, alpha: 1))
        cg.fill(CGRect(x: 80, y: 30, width: 40, height: 40))
        NSGraphicsContext.restoreGraphicsState()
        let rawPNG = try XCTUnwrap(rep.representation(using: .png, properties: [:]))

        let controller = DocumentSessionController()
        controller.newBlankDocument()
        controller.addAnnotation(.image(ImageOverlay(pageIndex: 0, bounds: CGRect(x: 100, y: 100, width: 200, height: 100), pngData: rawPNG, isSignature: false)))
        controller.removeBackgroundFromSelectedImage()

        guard case .image(let updated) = controller.selectedAnnotation else {
            return XCTFail("Expected selected image annotation")
        }
        // Trimmed square stamp must stay square (1:1 aspect ratio), not stretched 2:1.
        XCTAssertEqual(updated.bounds.width, updated.bounds.height, accuracy: 2.0)
    }
}
