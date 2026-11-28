import Foundation
import CoreGraphics

/// Geometry and hierarchy stay fixed from mouse-down through mouse-up. A preview only
/// describes the gap in the list that would remain after lifting the entire branch.
nonisolated struct AnalysisCardDrag {
    struct Drop: Equatable {
        let before: UUID?
        let parent: UUID?
        let depth: Int
        let marker: UUID
        let markerAtTop: Bool
    }

    static let indent: CGFloat = 28
    private static let firstStep: CGFloat = 18
    private static let nextStep: CGFloat = 42
    private static let hysteresis: CGFloat = 4

    let id: UUID
    private let original: AnalysisTree
    private let rest: AnalysisTree
    private let level: Int
    private let originalGap: Int
    private let rows: [(index: Int, middle: CGFloat)]

    init?(id: UUID, tree: AnalysisTree, frames: [UUID: CGRect]) {
        guard let i = tree.index[id], let depth = tree.depth[id], frames[id] != nil else { return nil }
        self.id = id
        original = tree
        level = depth
        originalGap = i
        var entries = tree.entries
        entries.removeSubrange(tree.range(at: i))
        let remaining = AnalysisTree(entries)
        rest = remaining
        var rows: [(Int, CGFloat)] = []
        for (j, entry) in entries.enumerated() where remaining.visible.contains(entry.id) {
            guard let frame = frames[entry.id] else { return nil }
            rows.append((j, frame.midY))
        }
        guard !rows.isEmpty else { return nil }
        self.rows = rows
    }

    /// Each additional level needs another deliberate sideways movement. A small
    /// dead band around the return threshold keeps a trembling pointer on its level.
    static func steps(for x: CGFloat, previous: Int) -> Int {
        let distance = abs(x)
        let sign = x < 0 ? -1 : 1
        let count = distance < firstStep ? 0 : 1 + Int((distance - firstStep) / nextStep)
        if previous * sign > 0, count < abs(previous) {
            let lastThreshold = firstStep + CGFloat(abs(previous) - 1) * nextStep
            if distance >= lastThreshold - hysteresis { return previous }
        }
        return sign * count
    }

    func destination(y: CGFloat, dy: CGFloat, steps: Int) -> Drop {
        let previousRow = abs(dy) < 8
            ? rows.last { $0.index < originalGap }
            : rows.last { $0.middle < y }
        let requested = max(0, level + steps)
        var insertion = 0
        var parent: UUID?
        var depth = 0
        if let previousRow {
            var anchor = previousRow.index
            let previousDepth = rest.depth[rest.entries[anchor].id] ?? 0
            depth = min(requested, previousDepth + 1)
            if depth > previousDepth {
                parent = rest.entries[anchor].id
                insertion = anchor + 1
            } else {
                for _ in depth..<previousDepth {
                    if let ancestor = rest.parents[rest.entries[anchor].id], let i = rest.index[ancestor] { anchor = i }
                }
                parent = rest.parents[rest.entries[anchor].id]
                insertion = rest.range(at: anchor).upperBound
            }
        }
        let prior = rows.last { $0.index < insertion }
        let marker = rest.entries[prior?.index ?? rows[0].index].id
        return Drop(before: insertion < rest.entries.count ? rest.entries[insertion].id : nil,
                    parent: parent, depth: depth, marker: marker, markerAtTop: prior == nil)
    }

    func applying(_ drop: Drop, to current: [AnalysisEntry]) -> [AnalysisEntry] {
        // Another window may have edited the entries during the drag. Keep field edits,
        // and cancel the drop if the ordering, ancestry or visibility changed.
        guard current.count == original.entries.count,
              zip(current, original.entries).allSatisfy({ lhs, rhs in
                  lhs.id == rhs.id && lhs.parentID == rhs.parentID && lhs.isExpanded == rhs.isExpanded
              }), let from = original.index[id] else { return current }
        let block = original.range(at: from)
        var branch = Array(current[block])
        var result = current
        result.removeSubrange(block)
        let insertion: Int
        if let before = drop.before {
            guard let index = rest.index[before] else { return current }
            insertion = index
        } else { insertion = result.count }
        if let parent = drop.parent {
            guard let index = rest.index[parent] else { return current }
            result[index].isExpanded = true
        }
        branch[0].parentID = drop.parent
        result.insert(contentsOf: branch, at: insertion)
        return result
    }
}
