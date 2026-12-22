import CoreGraphics
import Foundation
import PDFKit
import Vision

/// Runs offline Korean + English Vision OCR on a PDF page (ideal for scanned PDFs)
/// and converts recognized text regions into `EditableTextBlock`s with sampled
/// foreground and background colors.
public final class VisionOCRTextExtractor: OCRTextExtracting {
    public init() {}

    public func recognizeTextBlocks(from page: PDFPage, pageIndex: Int) async throws -> [EditableTextBlock] {
        let cropBox = page.bounds(for: .cropBox)
        guard cropBox.width > 1, cropBox.height > 1 else { return [] }

        let targetScale: CGFloat = min(2.5, 2600 / max(cropBox.width, cropBox.height))
        guard let cgImage = renderPageImage(page: page, cropBox: cropBox, scale: targetScale) else {
            return []
        }

        let observations = try await performOCR(on: cgImage)
        guard !observations.isEmpty else { return [] }

        let sampler = PageColorSampler(page: page, scale: min(2.0, targetScale))

        return observations.compactMap { obs -> EditableTextBlock? in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            let recognized = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !recognized.isEmpty else { return nil }

            let pdfRect = CoordinateMapper.visionBoxToPDFRect(obs.boundingBox, pageBounds: cropBox)
            let bgColor = sampler?.sampleBackgroundColor(around: pdfRect) ?? .white
            let fgColor = sampler?.sampleForegroundColor(in: pdfRect, background: bgColor) ?? .black
            let isBold = sampler?.estimateIsBold(in: pdfRect, background: bgColor) ?? false
            let estFontSize = Double(max(7, min(pdfRect.height * 0.82, 96)))
            let family = TextStyle.containsHangul(recognized) ? "AppleSDGothicNeo" : "HelveticaNeue"

            return EditableTextBlock(
                pageIndex: pageIndex,
                originalBounds: pdfRect,
                bounds: pdfRect,
                originalText: recognized,
                text: recognized,
                style: TextStyle(
                    fontFamily: family,
                    fontSize: estFontSize,
                    isBold: isBold,
                    isItalic: false,
                    textColor: fgColor
                ),
                backgroundFill: .autoSampled(bgColor),
                source: .visionOCR
            )
        }.sorted { lhs, rhs in
            if abs(lhs.bounds.midY - rhs.bounds.midY) > max(lhs.bounds.height, rhs.bounds.height) * 0.5 {
                return lhs.bounds.midY > rhs.bounds.midY
            }
            return lhs.bounds.minX < rhs.bounds.minX
        }
    }

    /// Runs targeted high-DPI Vision OCR inside a user-dragged region so any
    /// unboxed date, heading, stamp, or graphic text becomes immediately editable.
    public func recognizeText(in cropRect: CGRect, on page: PDFPage, pageIndex: Int) async -> EditableTextBlock {
        let clamped = cropRect.standardized.intersection(page.bounds(for: .cropBox))
        let targetRect = (clamped.isNull || clamped.width < 4 || clamped.height < 4) ? cropRect.standardized : clamped
        let sampler = PageColorSampler(page: page, scale: 2.0)
        let bgColor = sampler?.sampleBackgroundColor(around: targetRect) ?? .white
        let fgColor = sampler?.sampleForegroundColor(in: targetRect, background: bgColor) ?? .black
        let isBold = sampler?.estimateIsBold(in: targetRect, background: bgColor) ?? false

        var recognized = ""
        if let cgImage = renderRegionImage(page: page, region: targetRect, scale: 3.0),
           let observations = try? await performOCR(on: cgImage) {
            let lines = observations
                .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            recognized = lines.joined(separator: "\n")
        }

        let estFontSize = Double(max(8, min(targetRect.height * (recognized.contains("\n") ? 0.36 : 0.72), 72)))
        let family = TextStyle.containsHangul(recognized) ? "AppleSDGothicNeo" : "HelveticaNeue"

        return EditableTextBlock(
            pageIndex: pageIndex,
            originalBounds: targetRect,
            bounds: targetRect,
            originalText: recognized,
            text: recognized,
            style: TextStyle(
                fontFamily: family,
                fontSize: estFontSize,
                isBold: isBold,
                isItalic: false,
                textColor: fgColor
            ),
            backgroundFill: .autoSampled(bgColor),
            source: .visionOCR
        )
    }

    private func renderRegionImage(page: PDFPage, region: CGRect, scale: CGFloat) -> CGImage? {
        guard region.width > 1, region.height > 1 else { return nil }
        let width = max(1, Int(ceil(region.width * scale)))
        let height = max(1, Int(ceil(region.height * scale)))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -region.minX, y: -region.minY)
        if let cgPage = page.pageRef {
            // Draw in raw unrotated PDF space matching CoordinateMapper.visionBoxToPDFRect and PDFKit bounds.
            ctx.drawPDFPage(cgPage)
        } else {
            page.draw(with: .cropBox, to: ctx)
        }
        return ctx.makeImage()
    }

    private func renderPageImage(page: PDFPage, cropBox: CGRect, scale: CGFloat) -> CGImage? {
        let width = max(1, Int(ceil(cropBox.width * scale)))
        let height = max(1, Int(ceil(cropBox.height * scale)))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -cropBox.minX, y: -cropBox.minY)
        if let cgPage = page.pageRef {
            // Draw in raw unrotated PDF space matching CoordinateMapper.visionBoxToPDFRect and PDFKit bounds.
            ctx.drawPDFPage(cgPage)
        } else {
            page.draw(with: .cropBox, to: ctx)
        }
        return ctx.makeImage()
    }

    private func performOCR(on image: CGImage) async throws -> [VNRecognizedTextObservation] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.minimumTextHeight = 0.008
                request.recognitionLanguages = ["ko-KR", "en-US"]
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    continuation.resume(returning: request.results ?? [])
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
