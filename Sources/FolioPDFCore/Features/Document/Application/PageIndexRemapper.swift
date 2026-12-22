import Foundation

/// Pure page-index remapping helpers used after insert, duplicate, delete, move, or merge operations.
enum PageIndexRemapper {
    static func shift(
        blocks: [Int: [EditableTextBlock]],
        annotations: [AnnotationItem],
        atOrAbove threshold: Int,
        by delta: Int
    ) -> ([Int: [EditableTextBlock]], [AnnotationItem]) {
        var newBlocks: [Int: [EditableTextBlock]] = [:]
        for (pageIdx, list) in blocks {
            let target = pageIdx >= threshold ? pageIdx + delta : pageIdx
            newBlocks[target] = list.map { var copy = $0; copy.pageIndex = target; return copy }
        }
        let newAnnotations = annotations.map { item in
            if item.pageIndex >= threshold {
                var copy = item
                copy.pageIndex = item.pageIndex + delta
                return copy
            }
            return item
        }
        return (newBlocks, newAnnotations)
    }

    static func move(
        blocks: [Int: [EditableTextBlock]],
        annotations: [AnnotationItem],
        from: Int,
        to: Int
    ) -> ([Int: [EditableTextBlock]], [AnnotationItem]) {
        guard from != to else { return (blocks, annotations) }
        func map(_ idx: Int) -> Int {
            if idx == from { return to }
            if from < to && idx > from && idx <= to { return idx - 1 }
            if from > to && idx >= to && idx < from { return idx + 1 }
            return idx
        }
        var newBlocks: [Int: [EditableTextBlock]] = [:]
        for (pageIdx, list) in blocks {
            let target = map(pageIdx)
            newBlocks[target] = list.map { var copy = $0; copy.pageIndex = target; return copy }
        }
        let newAnnotations = annotations.map { item in
            var copy = item
            copy.pageIndex = map(item.pageIndex)
            return copy
        }
        return (newBlocks, newAnnotations)
    }
}
