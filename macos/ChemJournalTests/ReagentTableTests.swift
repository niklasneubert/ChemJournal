import SwiftUI
import Testing
@testable import ChemJournal

@Suite("Ansatzgrößen")
@MainActor
struct ReagentTableTests {
    @Test func oldJournalAndStorageColumnRoundTrip() throws {
        var original = Stage(title: "Beispiel", chemicals: [ChemicalData(name: "Wasser")])
        let data = try JSONEncoder().encode(original)
        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "showsStorageColumn")
        var rows = try #require(legacy["chemicals"] as? [[String: Any]])
        rows[0].removeValue(forKey: "storageLocation")
        rows[0].removeValue(forKey: "isAdded")
        legacy["chemicals"] = rows
        let restored = try JSONDecoder().decode(Stage.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(restored == original)

        original.showsStorageColumn = true
        original.chemicals[0].storageLocation = "Schrank B, Fach 2"
        original.chemicals[0].isAdded = true
        for visible in [true, false] {
            original.showsStorageColumn = visible
            let saved = try JSONDecoder().decode(Stage.self, from: JSONEncoder().encode(original))
            #expect(saved == original)
        }
    }

    @Test func movingCompleteRowsPreservesCalculationsAndProductReferences() throws {
        let a = ChemicalData(name: "A", equivalents: "1", amount: "0.007", mass: "1.234")
        let b = ChemicalData(name: "B", mass: "0.123", storageLocation: "Schrank 2", isAdded: true)
        let c = ChemicalData(name: "C", equivalents: "3", volume: "0.0071")
        let product = YieldData(name: "Produkt", referenceChemicalID: a.id)
        var stage = Stage(title: "Test", chemicals: [a, b, c], yieldProducts: [product])
        stage.moveReagent(a.id, to: c.id)
        #expect(stage.chemicals == [b, c, a])
        #expect(stage.referenceReagent == a)
        #expect(stage.yieldProducts == [product])
        let saved = try JSONDecoder().decode(Stage.self, from: JSONEncoder().encode(stage))
        #expect(saved == stage)
        stage.moveReagent(a.id, to: b.id)
        stage.moveReagent(c.id, to: c.id)
        stage.moveReagent(UUID(), to: b.id)
        #expect(stage.chemicals == [a, b, c])
        stage.chemicals.removeFirst()
        #expect(stage.referenceReagent == b)
    }

    @Test func focusedFieldSurvivesReorderingAndRemovalOfRowOrParent() {
        let a = AnalysisEntry(method: .nmr)
        let b = AnalysisEntry(method: .ir)
        let stage = Stage(title: "A", analyses: [a, b])
        var stages = [stage]
        let parent = Binding(get: { stages }, set: { stages = $0 }).element(stage)
        let field = parent.analyses.element(b).sample
        stages[0].analyses.swapAt(0, 1)
        field.wrappedValue = "Probe"
        #expect(stages[0].analyses[0].sample == "Probe")
        stages[0].analyses.removeFirst()
        _ = field.wrappedValue
        field.wrappedValue = "Verspätete Eingabe"
        #expect(stages[0].analyses == [a])
        stages.removeAll()
        _ = field.wrappedValue
        field.wrappedValue = "Nach Entfernen der Stufe"
        #expect(stages.isEmpty)
    }
}
