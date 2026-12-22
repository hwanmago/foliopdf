import Foundation

public enum PageOperation: Equatable, Sendable {
    case rotateClockwise(pageIndex: Int)
    case rotateCounterClockwise(pageIndex: Int)
    case insertBlank(afterIndex: Int)
    case duplicate(pageIndex: Int)
    case delete(pageIndex: Int)
    case move(fromIndex: Int, toIndex: Int)
    case merge(url: URL, afterIndex: Int)
    case extract(indices: [Int], to: URL)
}
