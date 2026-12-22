import CoreGraphics
import Foundation

public enum ShapeKind: String, CaseIterable, Codable, Sendable {
    case rectangle
    case ellipse
    case arrow
}

public struct InkStrokeOverlay: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var pageIndex: Int
    public var points: [CGPoint]
    public var color: RGBAColor
    public var lineWidth: Double
    public var opacity: Double

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        points: [CGPoint],
        color: RGBAColor = RGBAColor(red: 0.11, green: 0.35, blue: 0.90),
        lineWidth: Double = 2.5,
        opacity: Double = 1.0
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.points = points
        self.color = color
        self.lineWidth = max(0.5, min(lineWidth, 30))
        self.opacity = max(0.1, min(opacity, 1.0))
    }

    public var bounds: CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let pad = CGFloat(lineWidth)
        return CGRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }
}

public struct ShapeOverlay: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var pageIndex: Int
    public var kind: ShapeKind
    public var startPoint: CGPoint
    public var endPoint: CGPoint
    public var strokeColor: RGBAColor
    public var fillColor: RGBAColor?
    public var lineWidth: Double

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        kind: ShapeKind,
        startPoint: CGPoint,
        endPoint: CGPoint,
        strokeColor: RGBAColor = RGBAColor(red: 0.85, green: 0.22, blue: 0.18),
        fillColor: RGBAColor? = nil,
        lineWidth: Double = 2.0
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.kind = kind
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.strokeColor = strokeColor
        self.fillColor = fillColor
        self.lineWidth = max(0.5, min(lineWidth, 24))
    }

    public var bounds: CGRect {
        let minX = min(startPoint.x, endPoint.x)
        let minY = min(startPoint.y, endPoint.y)
        return CGRect(
            x: minX,
            y: minY,
            width: abs(endPoint.x - startPoint.x),
            height: abs(endPoint.y - startPoint.y)
        )
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        startPoint = CGPoint(x: startPoint.x + dx, y: startPoint.y + dy)
        endPoint = CGPoint(x: endPoint.x + dx, y: endPoint.y + dy)
    }
}

public struct StickyNoteOverlay: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var pageIndex: Int
    public var origin: CGPoint
    public var text: String
    public var color: RGBAColor

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        origin: CGPoint,
        text: String,
        color: RGBAColor = RGBAColor(red: 0.99, green: 0.85, blue: 0.30)
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.origin = origin
        self.text = text
        self.color = color
    }

    public var iconBounds: CGRect {
        CGRect(x: origin.x, y: origin.y - 24, width: 24, height: 24)
    }
}

public struct RedactionBox: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var pageIndex: Int
    public var rect: CGRect

    public init(id: UUID = UUID(), pageIndex: Int, rect: CGRect) {
        self.id = id
        self.pageIndex = pageIndex
        self.rect = rect.standardized
    }
}

public struct ImageOverlay: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var pageIndex: Int
    public var bounds: CGRect
    public var pngData: Data
    public var isSignature: Bool

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        bounds: CGRect,
        pngData: Data,
        isSignature: Bool
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.bounds = bounds.standardized
        self.pngData = pngData
        self.isSignature = isSignature
    }
}

public enum AnnotationItem: Identifiable, Equatable, Sendable {
    case ink(InkStrokeOverlay)
    case shape(ShapeOverlay)
    case stickyNote(StickyNoteOverlay)
    case redaction(RedactionBox)
    case image(ImageOverlay)

    public var id: UUID {
        switch self {
        case .ink(let item): return item.id
        case .shape(let item): return item.id
        case .stickyNote(let item): return item.id
        case .redaction(let item): return item.id
        case .image(let item): return item.id
        }
    }

    public var pageIndex: Int {
        get {
            switch self {
            case .ink(let item): return item.pageIndex
            case .shape(let item): return item.pageIndex
            case .stickyNote(let item): return item.pageIndex
            case .redaction(let item): return item.pageIndex
            case .image(let item): return item.pageIndex
            }
        }
        set {
            switch self {
            case .ink(var item): item.pageIndex = newValue; self = .ink(item)
            case .shape(var item): item.pageIndex = newValue; self = .shape(item)
            case .stickyNote(var item): item.pageIndex = newValue; self = .stickyNote(item)
            case .redaction(var item): item.pageIndex = newValue; self = .redaction(item)
            case .image(var item): item.pageIndex = newValue; self = .image(item)
            }
        }
    }

    public var bounds: CGRect {
        switch self {
        case .ink(let item): return item.bounds
        case .shape(let item): return item.bounds
        case .stickyNote(let item): return item.iconBounds
        case .redaction(let item): return item.rect
        case .image(let item): return item.bounds
        }
    }
}
