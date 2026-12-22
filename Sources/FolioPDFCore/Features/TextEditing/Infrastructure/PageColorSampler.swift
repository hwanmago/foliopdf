import CoreGraphics
import Foundation
import PDFKit

/// Renders a PDF page once into an offscreen sRGB bitmap so background and
/// foreground ink colors can be sampled around detected text blocks.
public final class PageColorSampler {
    private let pageBounds: CGRect
    private let scale: CGFloat
    private let width: Int
    private let height: Int
    private let bytesPerRow: Int
    private let pixels: [UInt8]

    public init?(page: PDFPage, scale: CGFloat = 2.0) {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 1, bounds.height > 1 else { return nil }

        let maxDimension: CGFloat = 2400
        let effectiveScale = min(scale, maxDimension / max(bounds.width, bounds.height))
        let width = max(1, Int(ceil(bounds.width * effectiveScale)))
        let height = max(1, Int(ceil(bounds.height * effectiveScale)))
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 255, count: height * bytesPerRow)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let created = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.scaleBy(x: effectiveScale, y: effectiveScale)
            ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
            page.draw(with: .cropBox, to: ctx)
            return true
        }
        guard created else { return nil }

        self.pageBounds = bounds
        self.scale = effectiveScale
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = buffer
    }

    /// Samples the median color along a thin perimeter ring just outside `rect`.
    /// Ignores extreme outliers when fewer than half the pixels are glyph ink.
    public func sampleBackgroundColor(around rect: CGRect) -> RGBAColor {
        let imgRect = CoordinateMapper.pdfRectToBitmapRect(
            rect,
            pageBounds: pageBounds,
            bitmapSize: CGSize(width: width, height: height)
        )
        let pad = max(2, Int(round(2.5 * scale)))
        let minX = max(0, Int(floor(imgRect.minX)) - pad)
        let maxX = min(width - 1, Int(ceil(imgRect.maxX)) + pad)
        let minY = max(0, Int(floor(imgRect.minY)) - pad)
        let maxY = min(height - 1, Int(ceil(imgRect.maxY)) + pad)

        guard maxX > minX, maxY > minY else { return .white }

        var samples: [(r: UInt8, g: UInt8, b: UInt8)] = []
        let stepX = max(1, (maxX - minX) / 24)
        for x in stride(from: minX, through: maxX, by: stepX) {
            samples.append(pixel(x: x, y: minY))
            samples.append(pixel(x: x, y: maxY))
        }
        let stepY = max(1, (maxY - minY) / 16)
        for y in stride(from: minY, through: maxY, by: stepY) {
            samples.append(pixel(x: minX, y: y))
            samples.append(pixel(x: maxX, y: y))
        }
        return medianColor(from: samples) ?? .white
    }

    /// Estimates the foreground text ink color inside `rect` by selecting pixels
    /// whose color contrasts most strongly against `background`.
    public func sampleForegroundColor(in rect: CGRect, background: RGBAColor) -> RGBAColor {
        let imgRect = CoordinateMapper.pdfRectToBitmapRect(
            rect,
            pageBounds: pageBounds,
            bitmapSize: CGSize(width: width, height: height)
        )
        let minX = max(0, Int(floor(imgRect.minX)))
        let maxX = min(width - 1, Int(ceil(imgRect.maxX)))
        let minY = max(0, Int(floor(imgRect.minY)))
        let maxY = min(height - 1, Int(ceil(imgRect.maxY)))
        guard maxX > minX, maxY > minY else {
            return background.luminance > 0.5 ? .black : .white
        }

        let stepX = max(1, (maxX - minX) / 36)
        let stepY = max(1, (maxY - minY) / 16)
        var scored: [(distance: Double, color: (r: UInt8, g: UInt8, b: UInt8))] = []
        for y in stride(from: minY, through: maxY, by: stepY) {
            for x in stride(from: minX, through: maxX, by: stepX) {
                let p = pixel(x: x, y: y)
                let dr = Double(p.r) / 255.0 - background.red
                let dg = Double(p.g) / 255.0 - background.green
                let db = Double(p.b) / 255.0 - background.blue
                let dist = sqrt(dr * dr + dg * dg + db * db)
                if dist > 0.18 {
                    scored.append((dist, p))
                }
            }
        }
        guard !scored.isEmpty else {
            return background.luminance > 0.5 ? .black : .white
        }
        scored.sort { $0.distance > $1.distance }
        let topCount = max(1, min(scored.count, max(4, scored.count / 3)))
        let topColors = scored.prefix(topCount).map(\.color)
        return medianColor(from: topColors) ?? .black
    }

    /// Estimates whether text inside `rect` is bold by measuring the fraction
    /// of pixels that contrast strongly against `background`.
    public func estimateIsBold(in rect: CGRect, background: RGBAColor) -> Bool {
        let imgRect = CoordinateMapper.pdfRectToBitmapRect(
            rect,
            pageBounds: pageBounds,
            bitmapSize: CGSize(width: width, height: height)
        )
        let minX = max(0, Int(floor(imgRect.minX)))
        let maxX = min(width - 1, Int(ceil(imgRect.maxX)))
        let minY = max(0, Int(floor(imgRect.minY)))
        let maxY = min(height - 1, Int(ceil(imgRect.maxY)))
        guard maxX > minX, maxY > minY else { return false }

        let stepX = max(1, (maxX - minX) / 48)
        let stepY = max(1, (maxY - minY) / 24)
        var total = 0
        var ink = 0
        for y in stride(from: minY, through: maxY, by: stepY) {
            for x in stride(from: minX, through: maxX, by: stepX) {
                let p = pixel(x: x, y: y)
                let dr = Double(p.r) / 255.0 - background.red
                let dg = Double(p.g) / 255.0 - background.green
                let db = Double(p.b) / 255.0 - background.blue
                total += 1
                if sqrt(dr * dr + dg * dg + db * db) > 0.25 {
                    ink += 1
                }
            }
        }
        guard total > 0 else { return false }
        return (Double(ink) / Double(total)) > 0.26
    }

    private func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let offset = y * bytesPerRow + x * 4
        return (pixels[offset], pixels[offset + 1], pixels[offset + 2])
    }

    private func medianColor(from samples: [(r: UInt8, g: UInt8, b: UInt8)]) -> RGBAColor? {
        guard !samples.isEmpty else { return nil }
        let reds = samples.map(\.r).sorted()
        let greens = samples.map(\.g).sorted()
        let blues = samples.map(\.b).sorted()
        let mid = samples.count / 2
        return RGBAColor(
            red: Double(reds[mid]) / 255.0,
            green: Double(greens[mid]) / 255.0,
            blue: Double(blues[mid]) / 255.0,
            alpha: 1.0
        )
    }
}
