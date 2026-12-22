import AppKit
import CoreGraphics
import Foundation

public struct RGBAColor: Equatable, Hashable, Codable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    public static let black = RGBAColor(red: 0, green: 0, blue: 0, alpha: 1)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1, alpha: 1)
    public static let clear = RGBAColor(red: 1, green: 1, blue: 1, alpha: 0)

    public init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? .black
        self.init(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent)
        )
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}

public enum TextBlockAlignment: String, CaseIterable, Codable, Sendable {
    case left
    case center
    case right

    public var nsTextAlignment: NSTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }
}

public enum BackgroundFillMode: Equatable, Hashable, Codable, Sendable {
    case transparent
    case autoSampled(RGBAColor)
    case solid(RGBAColor)

    public var resolvedColor: RGBAColor? {
        switch self {
        case .transparent:
            return nil
        case .autoSampled(let color), .solid(let color):
            return color
        }
    }
}

public struct TextStyle: Equatable, Hashable, Codable, Sendable {
    public var fontFamily: String
    public var fontSize: Double
    public var isBold: Bool
    public var isItalic: Bool
    public var textColor: RGBAColor
    public var alignment: TextBlockAlignment
    public var lineSpacing: Double

    public init(
        fontFamily: String = "AppleSDGothicNeo",
        fontSize: Double = 13,
        isBold: Bool = false,
        isItalic: Bool = false,
        textColor: RGBAColor = .black,
        alignment: TextBlockAlignment = .left,
        lineSpacing: Double = 1.2
    ) {
        self.fontFamily = fontFamily
        self.fontSize = max(6, min(fontSize, 200))
        self.isBold = isBold
        self.isItalic = isItalic
        self.textColor = textColor
        self.alignment = alignment
        self.lineSpacing = max(0.9, min(lineSpacing, 3.0))
    }

    /// Supported Korean-safe and standard PDF families shown in the Inspector.
    public static let availableFamilies: [String] = [
        "AppleSDGothicNeo",
        "HelveticaNeue",
        "TimesNewRomanPS",
        "Georgia",
        "CourierNewPS",
        "Menlo",
        "NanumGothic",
        "AppleMyungjo"
    ]

    public static func containsHangul(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7AF).contains(v)
                || (0x1100...0x11FF).contains(v)
                || (0x3130...0x318F).contains(v) {
                return true
            }
        }
        return false
    }

    /// Strips 6-letter PDF subset prefixes (`ABCDEF+`) and maps leading-dot
    /// macOS internal font names (`.AppleSDGothicNeoI-Bold`, `.SFNS-...`)
    /// so CoreText never falls back silently to `TimesNewRomanPSMT`.
    public static func sanitizeFontName(_ rawName: String?) -> (family: String, isBold: Bool, isItalic: Bool) {
        guard var name = rawName, !name.isEmpty else {
            return ("AppleSDGothicNeo", false, false)
        }

        // Strip subset prefix like "ABCDEF+NanumGothic-Bold"
        if let plusIndex = name.firstIndex(of: "+") {
            let prefix = name[..<plusIndex]
            if prefix.count == 6 && prefix.allSatisfy({ $0.isASCII && $0.isUppercase }) {
                name = String(name[name.index(after: plusIndex)...])
            }
        }

        let lower = name.lowercased()
        let isBold = lower.contains("bold") || lower.contains("semibold") || lower.contains("heavy") || lower.contains("black") || lower.contains("demi") || lower.contains("medium") && lower.contains("sfns")
        let isItalic = lower.contains("italic") || lower.contains("oblique")

        if name.hasPrefix(".") {
            if lower.contains("gothic") || lower.contains("sdgothic") || lower.contains("hangul") {
                return ("AppleSDGothicNeo", isBold, isItalic)
            }
            if lower.contains("myungjo") || lower.contains("serif") {
                return ("AppleMyungjo", isBold, isItalic)
            }
            if lower.contains("mono") || lower.contains("menlo") {
                return ("Menlo", isBold, isItalic)
            }
            return ("HelveticaNeue", isBold, isItalic)
        }

        if lower.contains("applesdgothic") || lower.contains("sdgothic") {
            return ("AppleSDGothicNeo", isBold, isItalic)
        }
        if lower.contains("applemyungjo") {
            return ("AppleMyungjo", isBold, isItalic)
        }
        if lower.contains("nanumgothic") {
            return ("NanumGothic", isBold, isItalic)
        }
        if lower.contains("helvetica") || lower.contains("arial") {
            return ("HelveticaNeue", isBold, isItalic)
        }
        if lower.contains("times") {
            return ("TimesNewRomanPS", isBold, isItalic)
        }
        if lower.contains("georgia") {
            return ("Georgia", isBold, isItalic)
        }
        if lower.contains("courier") {
            return ("CourierNewPS", isBold, isItalic)
        }
        if lower.contains("menlo") || lower.contains("monaco") {
            return ("Menlo", isBold, isItalic)
        }

        if NSFont(name: name, size: 12) != nil {
            let base = name.components(separatedBy: "-").first ?? name
            return (base, isBold, isItalic)
        }
        return ("AppleSDGothicNeo", isBold, isItalic)
    }

    public func resolveNSFont(forText sampleText: String = "", scale: CGFloat = 1.0) -> NSFont {
        let targetSize = CGFloat(fontSize) * scale
        let hasKorean = Self.containsHangul(sampleText)
        let candidates = candidateFontNames(preferKorean: hasKorean)

        for name in candidates {
            if let font = NSFont(name: name, size: targetSize) {
                return applySyntheticTraitsIfNeeded(font, targetName: name)
            }
        }

        if hasKorean {
            let koreanName = isBold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular"
            if let font = NSFont(name: koreanName, size: targetSize) {
                return applySyntheticTraitsIfNeeded(font, targetName: koreanName)
            }
        }

        let weight: NSFont.Weight = isBold ? .bold : .regular
        let base = NSFont.systemFont(ofSize: targetSize, weight: weight)
        if isItalic {
            return NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
        }
        return base
    }

    private func candidateFontNames(preferKorean: Bool) -> [String] {
        var names: [String] = []
        switch fontFamily {
        case "AppleSDGothicNeo":
            names.append(isBold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular")
        case "HelveticaNeue":
            if isBold && isItalic { names.append("HelveticaNeue-BoldItalic") }
            else if isBold { names.append("HelveticaNeue-Bold") }
            else if isItalic { names.append("HelveticaNeue-Italic") }
            names.append("HelveticaNeue")
        case "TimesNewRomanPS":
            if isBold && isItalic { names.append("TimesNewRomanPS-BoldItalicMT") }
            else if isBold { names.append("TimesNewRomanPS-BoldMT") }
            else if isItalic { names.append("TimesNewRomanPS-ItalicMT") }
            names.append("TimesNewRomanPSMT")
        case "Georgia":
            if isBold && isItalic { names.append("Georgia-BoldItalic") }
            else if isBold { names.append("Georgia-Bold") }
            else if isItalic { names.append("Georgia-Italic") }
            names.append("Georgia")
        case "CourierNewPS":
            if isBold && isItalic { names.append("CourierNewPS-BoldItalicMT") }
            else if isBold { names.append("CourierNewPS-BoldMT") }
            else if isItalic { names.append("CourierNewPS-ItalicMT") }
            names.append("CourierNewPSMT")
        case "Menlo":
            if isBold && isItalic { names.append("Menlo-BoldItalic") }
            else if isBold { names.append("Menlo-Bold") }
            else if isItalic { names.append("Menlo-Italic") }
            names.append("Menlo-Regular")
        case "NanumGothic":
            names.append(isBold ? "NanumGothicBold" : "NanumGothic")
            names.append(isBold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular")
        case "AppleMyungjo":
            names.append("AppleMyungjo")
        default:
            if isBold { names.append("\(fontFamily)-Bold") }
            if isItalic { names.append("\(fontFamily)-Italic") }
            names.append(fontFamily)
        }
        if preferKorean && !fontFamily.contains("Gothic") && !fontFamily.contains("Myungjo") {
            // CoreText uses cascade fallback automatically for Korean glyphs when base font lacks Hangul,
            // and AppleSDGothicNeo-Regular/Bold guarantees clean rendering if the requested font is missing.
            names.append(isBold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular")
        }
        return names
    }

    private func applySyntheticTraitsIfNeeded(_ font: NSFont, targetName: String) -> NSFont {
        var result = font
        let lower = targetName.lowercased()
        if isBold && !lower.contains("bold") && !lower.contains("heavy") && !lower.contains("black") {
            result = NSFontManager.shared.convert(result, toHaveTrait: .boldFontMask)
        }
        if isItalic && !lower.contains("italic") && !lower.contains("oblique") {
            result = NSFontManager.shared.convert(result, toHaveTrait: .italicFontMask)
        }
        return result
    }

    public func makeAttributedString(text: String, scale: CGFloat = 1.0) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment.nsTextAlignment
        paragraph.lineHeightMultiple = CGFloat(lineSpacing)
        paragraph.lineBreakMode = .byWordWrapping

        let font = resolveNSFont(forText: text, scale: scale)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor.nsColor,
            .paragraphStyle: paragraph
        ]
        return NSAttributedString(string: text, attributes: attrs)
    }
}
