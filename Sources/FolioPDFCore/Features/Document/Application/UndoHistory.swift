import Foundation

/// Snapshot-based bounded undo/redo stack for editing state (text blocks,
/// overlay annotations, and metadata).
public struct UndoHistory<State: Equatable>: Sendable where State: Sendable {
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    private let maxDepth: Int

    public init(maxDepth: Int = 50) {
        self.maxDepth = max(5, maxDepth)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public mutating func record(_ state: State) {
        if undoStack.last == state { return }
        undoStack.append(state)
        if undoStack.count > maxDepth {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    public mutating func undo(current: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    public mutating func redo(current: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
