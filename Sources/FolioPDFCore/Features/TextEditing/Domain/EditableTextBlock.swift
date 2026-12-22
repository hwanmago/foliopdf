import CoreGraphics
import Foundation

public enum TextBlockSource: String, Codable, Sendable {
    case pdfNative
    case pdfAnnotation
    case visionOCR
    case userAdded
}

public struct EditableTextBlock: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var pageIndex: Int
    public var originalBounds: CGRect
    public var bounds: CGRect
    public var originalText: String
    public var text: String
    public var originalStyle: TextStyle
    public var style: TextStyle
    public var originalBackgroundFill: BackgroundFillMode
    public var backgroundFill: BackgroundFillMode
    public var source: TextBlockSource
    public var isDeleted: Bool

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        originalBounds: CGRect,
        bounds: CGRect? = nil,
        originalText: String,
        text: String? = nil,
        originalStyle: TextStyle? = nil,
        style: TextStyle,
        originalBackgroundFill: BackgroundFillMode? = nil,
        backgroundFill: BackgroundFillMode = .transparent,
        source: TextBlockSource,
        isDeleted: Bool = false
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.originalBounds = originalBounds
        self.bounds = bounds ?? originalBounds
        self.originalText = originalText
        self.text = text ?? originalText
        self.originalStyle = originalStyle ?? style
        self.style = style
        self.originalBackgroundFill = originalBackgroundFill ?? backgroundFill
        self.backgroundFill = backgroundFill
        self.source = source
        self.isDeleted = isDeleted
    }

    public var isModified: Bool {
        if isDeleted { return true }
        if source == .userAdded { return !text.isEmpty }
        return text != originalText
            || bounds != originalBounds
            || style != originalStyle
            || backgroundFill != originalBackgroundFill
    }

    public var requiresContentStreamStrip: Bool {
        guard source == .pdfNative || source == .visionOCR else { return false }
        return isDeleted
            || text != originalText
            || bounds != originalBounds
            || style != originalStyle
            || backgroundFill != originalBackgroundFill
    }

    public var needsBackgroundPatch: Bool {
        if source == .visionOCR {
            return isDeleted
                || text != originalText
                || bounds != originalBounds
                || style != originalStyle
                || backgroundFill != originalBackgroundFill
        }
        if source == .pdfAnnotation {
            return isModified
        }
        switch backgroundFill {
        case .solid:
            return true
        case .autoSampled:
            return isDeleted && source != .userAdded
        case .transparent:
            return false
        }
    }

    public mutating func resetToOriginal() {
        text = originalText
        bounds = originalBounds
        style = originalStyle
        backgroundFill = originalBackgroundFill
        isDeleted = false
    }
}
