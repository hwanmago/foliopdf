import AppKit
import CoreGraphics
import Foundation
import PDFKit

/// Extracts native selectable text lines from a `PDFPage`, sanitizes macOS
/// internal/subset font names, groups cohesive paragraphs, and samples
/// surrounding background colors.
public final class PDFKitTextBlockExtractor: TextBlockExtracting {
    private struct ExtractedLine {
        let text: String
        let bounds: CGRect
        let style: TextStyle
    }

    public init() {}

    public func extractBlocks(from page: PDFPage, pageIndex: Int) -> [EditableTextBlock] {
        let cropBox = page.bounds(for: .cropBox)
        let sampler = PageColorSampler(page: page, scale: 1.8)
        var blocks: [EditableTextBlock] = []

        // Prefer full character-range selection over geometric cropBox selection,
        // because PDFKit's geometric drag selection can omit isolated dates or headings.
        let fullSelection: PDFSelection?
        if page.numberOfCharacters > 0 {
            fullSelection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
                ?? page.selection(for: cropBox)
        } else {
            fullSelection = page.selection(for: cropBox)
        }

        if let fullSelection {
            let rawLines = fullSelection.selectionsByLine()
            var extractedLines: [ExtractedLine] = []
            for line in rawLines {
                extractedLines.append(contentsOf: splitLineByHorizontalGap(line, on: page))
            }

            if !extractedLines.isEmpty {
                let sortedLines = extractedLines.sorted { lhs, rhs in
                    let yDiff = abs(lhs.bounds.midY - rhs.bounds.midY)
                    if yDiff > max(lhs.bounds.height, rhs.bounds.height) * 0.4 {
                        return lhs.bounds.midY > rhs.bounds.midY
                    }
                    return lhs.bounds.minX < rhs.bounds.minX
                }

                let groups = groupIntoParagraphs(sortedLines)
                blocks.append(contentsOf: groups.map { lines in
                    let unionBounds = lines.dropFirst().reduce(lines[0].bounds) { $0.union($1.bounds) }
                    let combinedText = lines.map(\.text).joined(separator: "\n")
                    var style = lines[0].style
                    if lines.count > 1 {
                        let firstHeight = max(lines[0].bounds.height, 1)
                        let avgCenterGap = zip(lines, lines.dropFirst()).map { prev, curr in
                            abs(prev.bounds.midY - curr.bounds.midY)
                        }.reduce(0, +) / Double(lines.count - 1)
                        let fontSize = max(style.fontSize, 1)
                        style.lineSpacing = min(max(avgCenterGap / fontSize, 1.0), 2.2)
                        if style.lineSpacing < 1.05 {
                            style.lineSpacing = max(1.1, firstHeight / fontSize)
                        }
                    }
                    let sampledBG = sampler?.sampleBackgroundColor(around: unionBounds) ?? .white
                    return EditableTextBlock(
                        pageIndex: pageIndex,
                        originalBounds: unionBounds,
                        bounds: unionBounds,
                        originalText: combinedText,
                        text: combinedText,
                        style: style,
                        backgroundFill: .autoSampled(sampledBG),
                        source: .pdfNative
                    )
                })
            }
        }

        // Also extract editable AcroForm text widgets and FreeText annotations (often used for dates).
        let annotationBlocks = extractAnnotationBlocks(from: page, pageIndex: pageIndex, sampler: sampler)
        blocks.append(contentsOf: annotationBlocks)
        return blocks
    }

    private func splitLineByHorizontalGap(_ line: PDFSelection, on page: PDFPage) -> [ExtractedLine] {
        guard let rawText = line.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawText.isEmpty else {
            return []
        }
        let lineBounds = line.bounds(for: page)
        guard lineBounds.width > 0.5, lineBounds.height > 0.5 else { return [] }
        let lineStyle = extractStyle(from: line.attributedString, sampleText: rawText, fallbackHeight: lineBounds.height)

        let charCount = page.numberOfCharacters
        let gapThreshold = max(CGFloat(lineStyle.fontSize) * 2.2, 22.0)
        guard charCount > 0,
              line.numberOfTextRanges(on: page) > 0 else {
            return [ExtractedLine(text: rawText, bounds: lineBounds, style: lineStyle)]
        }

        let rangeCount = line.numberOfTextRanges(on: page)
        var segments: [ExtractedLine] = []
        var currentText = ""
        var currentBounds: CGRect?
        var prevMaxX: CGFloat?

        func flushCurrent() {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let bounds = currentBounds, bounds.width > 0.5, bounds.height > 0.5 {
                var mergedStyle = lineStyle
                if TextStyle.containsHangul(trimmed) && mergedStyle.fontFamily == "HelveticaNeue" {
                    mergedStyle.fontFamily = "AppleSDGothicNeo"
                }
                segments.append(ExtractedLine(text: trimmed, bounds: bounds, style: mergedStyle))
            }
            currentText = ""
            currentBounds = nil
            prevMaxX = nil
        }

        for rIdx in 0..<rangeCount {
            let nsRange = line.range(at: rIdx, on: page)
            guard nsRange.location != NSNotFound, nsRange.length > 0 else { continue }
            let end = min(nsRange.location + nsRange.length, charCount)
            var idx = nsRange.location
            while idx < end {
                guard let chSel = page.selection(for: NSRange(location: idx, length: 1)),
                      let charStr = chSel.string,
                      !charStr.isEmpty else {
                    idx += 1
                    continue
                }
                // Guard against PDFKit snapping newline indices backward onto the previous glyph
                // and against UTF-16 surrogate pairs (emoji) being iterated twice.
                let actualRange = chSel.numberOfTextRanges(on: page) > 0
                    ? chSel.range(at: 0, on: page)
                    : NSRange(location: idx, length: 1)
                if actualRange.location != NSNotFound && actualRange.location < idx {
                    idx += 1
                    continue
                }
                let nextIdx = (actualRange.location != NSNotFound && actualRange.length > 0)
                    ? max(idx + 1, actualRange.location + actualRange.length)
                    : idx + 1

                let cBounds = chSel.bounds(for: page)
                let isWS = charStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                if !isWS && cBounds.width > 0.1 && cBounds.height > 0.1 {
                    if let lastMaxX = prevMaxX, (cBounds.minX - lastMaxX) > gapThreshold {
                        flushCurrent()
                    }
                    currentText.append(charStr)
                    currentBounds = currentBounds?.union(cBounds) ?? cBounds
                    prevMaxX = cBounds.maxX
                } else if isWS && !currentText.isEmpty && !currentText.hasSuffix(" ") {
                    currentText.append(" ")
                }
                idx = nextIdx
            }
        }
        flushCurrent()

        if segments.isEmpty {
            return [ExtractedLine(text: rawText, bounds: lineBounds, style: lineStyle)]
        }
        return segments
    }

    private func extractAnnotationBlocks(
        from page: PDFPage,
        pageIndex: Int,
        sampler: PageColorSampler?
    ) -> [EditableTextBlock] {
        var result: [EditableTextBlock] = []
        for annot in page.annotations {
            let annotType = annot.type ?? ""
            let isTextWidget = (annotType == "Widget" || annotType == "/Widget") && annot.widgetFieldType == .text
            let isFreeText = (annotType == "FreeText" || annotType == "/FreeText")
            guard isTextWidget || isFreeText else { continue }

            let bounds = annot.bounds.standardized
            guard bounds.width > 4, bounds.height > 4 else { continue }
            let rawValue = (annot.widgetStringValue ?? annot.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawValue.isEmpty else { continue }

            let sanitized = TextStyle.sanitizeFontName(annot.font?.fontName)
            let fontSize = Double(max(6, min(annot.font?.pointSize ?? (bounds.height * 0.72), 96)))
            let textColor = annot.fontColor.map { RGBAColor(nsColor: $0) } ?? .black
            let bgColor = sampler?.sampleBackgroundColor(around: bounds) ?? .white

            let style = TextStyle(
                fontFamily: TextStyle.containsHangul(rawValue) && sanitized.family == "HelveticaNeue" ? "AppleSDGothicNeo" : sanitized.family,
                fontSize: fontSize,
                isBold: sanitized.isBold,
                isItalic: sanitized.isItalic,
                textColor: textColor,
                alignment: annot.alignment == .center ? .center : (annot.alignment == .right ? .right : .left)
            )
            result.append(EditableTextBlock(
                pageIndex: pageIndex,
                originalBounds: bounds,
                bounds: bounds,
                originalText: rawValue,
                text: rawValue,
                style: style,
                backgroundFill: .autoSampled(bgColor),
                source: .pdfAnnotation
            ))
        }
        return result
    }

    private func extractStyle(
        from attributed: NSAttributedString?,
        sampleText: String,
        fallbackHeight: CGFloat
    ) -> TextStyle {
        var fontFamily = TextStyle.containsHangul(sampleText) ? "AppleSDGothicNeo" : "HelveticaNeue"
        var fontSize = Double(max(7, min(fallbackHeight * 0.85, 72)))
        var isBold = false
        var isItalic = false
        var textColor = RGBAColor.black

        if let attr = attributed, attr.length > 0 {
            let nsString = attr.string as NSString
            let nonWhitespaceRange = nsString.rangeOfCharacter(from: .whitespacesAndNewlines.inverted)
            let inspectIndex = nonWhitespaceRange.location != NSNotFound ? nonWhitespaceRange.location : 0
            let attrs = attr.attributes(at: inspectIndex, effectiveRange: nil)

            if let font = attrs[.font] as? NSFont {
                let sanitized = TextStyle.sanitizeFontName(font.fontName)
                fontFamily = sanitized.family
                isBold = sanitized.isBold
                isItalic = sanitized.isItalic
                let pt = Double(font.pointSize)
                if pt >= 4 && pt <= 200 {
                    fontSize = pt
                }
            }
            if let color = attrs[.foregroundColor] as? NSColor {
                textColor = RGBAColor(nsColor: color)
            }
        }

        return TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            isBold: isBold,
            isItalic: isItalic,
            textColor: textColor
        )
    }

    private func groupIntoParagraphs(_ lines: [ExtractedLine]) -> [[ExtractedLine]] {
        var groups: [[ExtractedLine]] = []
        for line in lines {
            if let lastGroupIndex = groups.indices.last,
               let prev = groups[lastGroupIndex].last,
               shouldMerge(previous: prev, next: line) {
                groups[lastGroupIndex].append(line)
            } else {
                groups.append([line])
            }
        }
        return groups
    }

    private func shouldMerge(previous: ExtractedLine, next: ExtractedLine) -> Bool {
        // Must share very similar font size, family, and weight.
        if previous.style.fontFamily != next.style.fontFamily { return false }
        if previous.style.isBold != next.style.isBold { return false }
        if previous.style.isItalic != next.style.isItalic { return false }
        let sizeDiff = abs(previous.style.fontSize - next.style.fontSize)
        if sizeDiff > max(0.8, previous.style.fontSize * 0.08) { return false }

        // Color difference should be minimal.
        let dr = abs(previous.style.textColor.red - next.style.textColor.red)
        let dg = abs(previous.style.textColor.green - next.style.textColor.green)
        let db = abs(previous.style.textColor.blue - next.style.textColor.blue)
        if (dr + dg + db) > 0.25 { return false }

        // Must be stacked vertically (not side-by-side table columns).
        let lineHeight = max(previous.bounds.height, next.bounds.height, 1)
        let verticalGap = previous.bounds.minY - next.bounds.maxY
        if verticalGap < -lineHeight * 0.35 || verticalGap > lineHeight * 1.45 {
            return false
        }

        // Left-edge alignment tolerance prevents merging distinct columns or indented items.
        let leftDiff = abs(previous.bounds.minX - next.bounds.minX)
        let centerDiff = abs(previous.bounds.midX - next.bounds.midX)
        if leftDiff > max(12, previous.style.fontSize * 1.2)
            && centerDiff > max(12, previous.style.fontSize * 1.2) {
            return false
        }

        // Keep short headings standalone if line width looks very different and gap is noticeable.
        if verticalGap > lineHeight * 0.7 && abs(previous.bounds.width - next.bounds.width) > previous.bounds.width * 0.65 {
            return false
        }

        return true
    }
}
