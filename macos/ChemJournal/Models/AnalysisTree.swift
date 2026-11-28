import Foundation

/// A preorder view of the existing flat journal format. A whole branch always moves together.
nonisolated struct AnalysisTree {
    let entries: [AnalysisEntry]
    private(set) var index: [UUID: Int] = [:]
    private(set) var depth: [UUID: Int] = [:]
    private(set) var parents: [UUID: UUID] = [:]
    private(set) var visible: Set<UUID> = []

    init(_ entries: [AnalysisEntry]) {
        self.entries = entries
        var ancestors: [UUID] = []
        for (i, entry) in entries.enumerated() {
            if let parent = entry.parentID, let level = ancestors.lastIndex(of: parent) {
                ancestors.removeSubrange((level + 1)...)
                parents[entry.id] = parent
                if visible.contains(parent), let p = index[parent], entries[p].isExpanded { visible.insert(entry.id) }
            } else {
                ancestors.removeAll(keepingCapacity: true)
                visible.insert(entry.id)
            }
            index[entry.id] = i
            depth[entry.id] = ancestors.count
            ancestors.append(entry.id)
        }
    }

    func range(at i: Int) -> Range<Int> {
        let level = depth[entries[i].id] ?? 0
        var end = i + 1
        while end < entries.count, (depth[entries[end].id] ?? 0) > level { end += 1 }
        return i..<end
    }

    func sibling(of id: UUID, offset: Int) -> UUID? {
        let siblings = entries.filter { parents[$0.id] == parents[id] }
        guard let i = siblings.firstIndex(where: { $0.id == id }), siblings.indices.contains(i + offset) else { return nil }
        return siblings[i + offset].id
    }

    enum Position { case before, after, child }

    func placing(_ id: UUID, relativeTo target: UUID, position: Position) -> [AnalysisEntry] {
        guard let i = index[id], let j = index[target] else { return entries }
        let block = range(at: i)
        guard !block.contains(j) else { return entries }
        var rest = entries
        var branch = Array(entries[block])
        rest.removeSubrange(block)
        let remaining = AnalysisTree(rest)
        guard let t = remaining.index[target] else { return entries }
        branch[0].parentID = position == .child ? target : remaining.parents[target]
        if position == .child {
            var next: UUID? = target
            while let ancestor = next, let row = remaining.index[ancestor] {
                rest[row].isExpanded = true
                next = remaining.parents[ancestor]
            }
        }
        rest.insert(contentsOf: branch, at: position == .before ? t : remaining.range(at: t).upperBound)
        return rest
    }
}
