import Foundation
import CoreGraphics
import Testing
@testable import ChemJournal

@Suite("Analytik-Karten ziehen")
struct AnalysisCardDragTests {
    private func frames(_ entries: [AnalysisEntry]) -> [UUID: CGRect] {
        Dictionary(uniqueKeysWithValues: entries.enumerated().map { i, entry in
            (entry.id, CGRect(x: 0, y: i * 100, width: 500, height: 90))
        })
    }

    @Test func horizontalDistanceSelectsOneLevelAtATime() throws {
        let root = AnalysisEntry(method: .nmr)
        var second = AnalysisEntry(method: .nmr)
        second.parentID = root.id
        var deep = AnalysisEntry(method: .ir)
        deep.parentID = second.id
        let moving = AnalysisEntry(method: .gcms)
        let entries = [root, second, deep, moving]
        let drag = try #require(AnalysisCardDrag(id: moving.id, tree: AnalysisTree(entries), frames: frames(entries)))
        for (x, expectedDepth, expectedParent) in [(4, 0, nil as UUID?), (22, 1, root.id), (55, 1, root.id),
                                                 (65, 2, second.id), (110, 3, deep.id), (280, 3, deep.id)] {
            let steps = AnalysisCardDrag.steps(for: CGFloat(x), previous: 0)
            let drop = drag.destination(y: 302, dy: 3, steps: steps)
            #expect(drop.depth == expectedDepth)
            #expect(drop.parent == expectedParent)
            let updated = drag.applying(drop, to: entries)
            #expect(updated.last?.parentID == expectedParent)
            #expect(updated.map(\.id) == entries.map(\.id))
            #expect(AnalysisEntry.normalizedHierarchy(updated) == updated)
        }
    }

    @Test func thresholdsResistPointerJitterAndAllowReversing() {
        #expect(AnalysisCardDrag.steps(for: 17, previous: 0) == 0)
        #expect(AnalysisCardDrag.steps(for: 18, previous: 0) == 1)
        #expect(AnalysisCardDrag.steps(for: 15, previous: 1) == 1)
        #expect(AnalysisCardDrag.steps(for: 13, previous: 1) == 0)
        #expect(AnalysisCardDrag.steps(for: 61, previous: 1) == 2)
        #expect(AnalysisCardDrag.steps(for: 58, previous: 2) == 2)
        #expect(AnalysisCardDrag.steps(for: 55, previous: 2) == 1)
        #expect(AnalysisCardDrag.steps(for: -22, previous: 2) == -1)
    }

    @Test func outdentMovesWholeBranchByRequestedDistance() throws {
        let a = AnalysisEntry(method: .nmr)
        var b = AnalysisEntry(method: .nmr); b.parentID = a.id
        var c = AnalysisEntry(method: .gcms); c.parentID = b.id
        var d = AnalysisEntry(method: .ir); d.parentID = c.id
        let entries = [a,b,c,d]
        let drag = try #require(AnalysisCardDrag(id:c.id, tree:AnalysisTree(entries), frames:frames(entries)))
        for (steps, target) in [(-1, a.id as UUID?), (-2, nil)] {
            let result = drag.applying(drag.destination(y:250, dy:0, steps:steps), to:entries)
            #expect(result.map(\.id) == entries.map(\.id))
            #expect(result.map(\.parentID) == [nil,a.id,target,c.id])
        }
    }

    @Test func verticalAndDiagonalDropOnCollapsedCard() throws {
        let a = AnalysisEntry(method:.nmr)
        var child = AnalysisEntry(method:.gcms); child.parentID = a.id
        var b = AnalysisEntry(method:.ir); b.isExpanded = false
        var hidden = AnalysisEntry(method:.ir); hidden.parentID = b.id
        let entries = [a,child,b,hidden]
        let drag = try #require(AnalysisCardDrag(id:a.id, tree:AnalysisTree(entries), frames:frames(entries)))
        let below = drag.destination(y:275, dy:245, steps:0)
        #expect(drag.applying(below, to:entries).map(\.id) == [b.id,hidden.id,a.id,child.id])
        let inside = drag.destination(y:275, dy:245, steps:1)
        #expect(inside.marker == b.id && inside.depth == 1)
        var edited = entries
        edited[1].sample = "Neu"
        let result = drag.applying(inside, to:edited)
        #expect(result.map(\.id) == [b.id,a.id,child.id,hidden.id])
        #expect(result.map(\.parentID) == [nil,b.id,a.id,b.id])
        #expect(result[0].isExpanded && result[2].sample == "Neu")
        edited.removeLast()
        #expect(drag.applying(inside, to:edited) == edited)
        let original = drag.destination(y:20, dy:0, steps:0)
        #expect(original.markerAtTop && drag.applying(original, to:entries) == entries)
    }
}
