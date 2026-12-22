import Foundation

public struct DocumentMetadata: Equatable, Codable, Sendable {
    public var title: String
    public var author: String
    public var subject: String
    public var keywords: String

    public init(title: String = "", author: String = "", subject: String = "", keywords: String = "") {
        self.title = title
        self.author = author
        self.subject = subject
        self.keywords = keywords
    }
}

public enum PDFDocumentError: LocalizedError, Sendable {
    case unreadableFile(URL)
    case emptyDocument
    case writeFailed(URL)
    case invalidPageRange
    case cannotDeleteLastPage
    case redactionStripFailed(pageNumber: Int)

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let url):
            return "Could not open PDF file: \(url.lastPathComponent)"
        case .emptyDocument:
            return "The PDF document contains no pages."
        case .writeFailed(let url):
            return "Could not save PDF to \(url.lastPathComponent)."
        case .invalidPageRange:
            return "The selected page range is invalid."
        case .cannotDeleteLastPage:
            return "A PDF must contain at least one page."
        case .redactionStripFailed(let pageNumber):
            return "Permanent redaction could not safely remove underlying text on page \(pageNumber). Save aborted."
        }
    }
}

public struct SearchMatchItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public let preview: String

    public init(id: UUID = UUID(), pageIndex: Int, preview: String) {
        self.id = id
        self.pageIndex = pageIndex
        self.preview = preview
    }
}
