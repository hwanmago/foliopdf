import AppKit
import CoreGraphics
import CoreText
import Foundation

/// Pure image processing utilities for stamp/seal cleanup (luminance + chroma
/// background removal and transparent margin trimming) and Korean seal generation.
public enum StampImageProcessor {
    /// Removes white and slightly shadowed/gray paper backgrounds while preserving
    /// colored stamp ink (red, vermilion, blue, etc.) and crisp anti-aliased edges.
    /// `sensitivity` ranges from `0.0` (removes only near-pure white) to `1.0` (more aggressive).
    public static func removeLightBackground(from imageData: Data, sensitivity: Double = 0.55) -> Data? {
        guard let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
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
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        let clampedSensitivity = min(max(sensitivity, 0.0), 1.0)
        let cutoff = 0.94 - clampedSensitivity * 0.28 // default ~0.786
        let feather = 0.14

        var minX = width, maxX = -1, minY = height, maxY = -1

        for y in 0..<height {
            let rowStart = y * bytesPerRow
            for x in 0..<width {
                let offset = rowStart + x * 4
                let aByte = pixels[offset + 3]
                if aByte == 0 { continue }

                let a = Double(aByte) / 255.0
                // Un-premultiply so RGB checks reflect true pixel color.
                let r = min(1.0, (Double(pixels[offset]) / 255.0) / a)
                let g = min(1.0, (Double(pixels[offset + 1]) / 255.0) / a)
                let b = min(1.0, (Double(pixels[offset + 2]) / 255.0) / a)

                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let chroma = maxC - minC
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b

                let newAlphaFactor: Double
                if chroma > 0.16 {
                    // Protect saturated stamp ink (red/blue/green) even on off-white paper.
                    newAlphaFactor = 1.0
                } else if lum >= cutoff {
                    newAlphaFactor = 0.0
                } else if lum > (cutoff - feather) {
                    newAlphaFactor = (cutoff - lum) / feather
                } else {
                    newAlphaFactor = 1.0
                }

                let finalA = a * newAlphaFactor
                if finalA < 0.015 {
                    pixels[offset] = 0
                    pixels[offset + 1] = 0
                    pixels[offset + 2] = 0
                    pixels[offset + 3] = 0
                } else {
                    // Re-premultiply cleanly for CoreGraphics bitmap output.
                    pixels[offset] = UInt8(min(255, max(0, round(r * finalA * 255.0))))
                    pixels[offset + 1] = UInt8(min(255, max(0, round(g * finalA * 255.0))))
                    pixels[offset + 2] = UInt8(min(255, max(0, round(b * finalA * 255.0))))
                    pixels[offset + 3] = UInt8(min(255, max(0, round(finalA * 255.0))))
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard let fullImage = pixels.withUnsafeMutableBytes({ raw -> CGImage? in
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
                return nil
            }
            return ctx.makeImage()
        }) else {
            return nil
        }

        let outputImage: CGImage
        if maxX >= minX && maxY >= minY {
            let pad = 4
            let cropX = max(0, minX - pad)
            let cropY = max(0, minY - pad)
            let cropW = min(width - cropX, (maxX - minX + 1) + pad * 2)
            let cropH = min(height - cropY, (maxY - minY + 1) + pad * 2)
            let cropRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
            outputImage = fullImage.cropping(to: cropRect) ?? fullImage
        } else {
            outputImage = fullImage
        }

        let rep = NSBitmapImageRep(cgImage: outputImage)
        return rep.representation(using: .png, properties: [:])
    }

    /// Generates a crisp transparent Korean seal/stamp PNG with outer border and
    /// balanced glyph layout for 1–6+ character names.
    public static func renderKoreanStampPNG(
        name: String,
        shape: StampShape,
        color: RGBAColor = RGBAColor(red: 0.82, green: 0.12, blue: 0.12),
        pixelSize: Int = 256
    ) -> Data? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, pixelSize >= 32 else { return nil }

        let size = CGFloat(pixelSize)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let cg = nsCtx.cgContext
        cg.clear(CGRect(x: 0, y: 0, width: size, height: size))

        let borderWidth = max(4, size * 0.048)
        let inset = borderWidth * 0.9
        let borderRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)

        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(borderWidth)
        switch shape {
        case .circle:
            cg.strokeEllipse(in: borderRect)
        case .square:
            cg.stroke(borderRect)
        case .roundedSquare:
            let path = CGPath(
                roundedRect: borderRect,
                cornerWidth: size * 0.14,
                cornerHeight: size * 0.14,
                transform: nil
            )
            cg.addPath(path)
            cg.strokePath()
        }

        let lines = layoutStampLines(for: trimmed)
        let maxLineLen = lines.map(\.count).max() ?? 1
        let lineCount = max(1, lines.count)
        let innerSize = size - inset * 3.8
        let fontSize = max(12, min(innerSize / CGFloat(max(maxLineLen, lineCount)) * 0.88, size * 0.42))

        let fontName = NSFont(name: "AppleMyungjo", size: fontSize) != nil ? "AppleMyungjo" : "AppleSDGothicNeo-Bold"
        let baseFont = NSFont(name: fontName, size: fontSize) ?? NSFont.boldSystemFont(ofSize: fontSize)
        let boldFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)

        let rowHeight = innerSize / CGFloat(lineCount)
        let startTopY = (size + innerSize) / 2.0

        for (rowIdx, line) in lines.enumerated() {
            let chars = Array(line)
            let colCount = max(1, chars.count)
            let cellWidth = innerSize / CGFloat(colCount)
            let startLeftX = (size - innerSize) / 2.0
            let rowCenterY = startTopY - rowHeight * (CGFloat(rowIdx) + 0.5)

            for (colIdx, ch) in chars.enumerated() {
                let s = String(ch) as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: boldFont,
                    .foregroundColor: color.nsColor
                ]
                let glyphSize = s.size(withAttributes: attrs)
                let colCenterX = startLeftX + cellWidth * (CGFloat(colIdx) + 0.5)
                let drawPoint = NSPoint(
                    x: colCenterX - glyphSize.width / 2.0,
                    y: rowCenterY - glyphSize.height / 2.0
                )
                s.draw(at: drawPoint, withAttributes: attrs)
            }
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    private static func layoutStampLines(for text: String) -> [String] {
        let chars = Array(text.filter { !$0.isWhitespace })
        guard !chars.isEmpty else { return [text] }
        switch chars.count {
        case 1, 2:
            return [String(chars)]
        case 3:
            return [String(chars[0]), String(chars[1]), String(chars[2])]
        case 4:
            return [String(chars[0...1]), String(chars[2...3])]
        default:
            let perRow = Int(ceil(sqrt(Double(chars.count))))
            var rows: [String] = []
            var idx = 0
            while idx < chars.count {
                let end = min(idx + perRow, chars.count)
                rows.append(String(chars[idx..<end]))
                idx = end
            }
            return rows
        }
    }
}
