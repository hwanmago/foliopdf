import Foundation

public enum StampShape: String, CaseIterable, Identifiable, Codable, Sendable {
    case circle
    case square
    case roundedSquare

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .circle: return "Circle"
        case .square: return "Square"
        case .roundedSquare: return "Rounded"
        }
    }
}

public struct SavedStamp: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public let fileURL: URL
    public let pngData: Data
    public let createdAt: Date

    public init(id: String, name: String, fileURL: URL, pngData: Data, createdAt: Date) {
        self.id = id
        self.name = name
        self.fileURL = fileURL
        self.pngData = pngData
        self.createdAt = createdAt
    }
}
