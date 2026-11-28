import Foundation
import PDFKit
import Testing
@testable import ChemJournal

@MainActor
@Suite("ChemJournal 1.4")
struct JournalWorkflowTests {
    private func experiment() -> Experiment {
        let reagent = ChemicalData(name: "Teststoff", mass: "1")
        let stage = Stage(title:"Erste Stufe", sourceURL:"Quelle", summary:"Stufentext", procedure:"Vorgehen",
                          observation:"Beobachtung", chemicals:[reagent],
                          yieldProducts:[YieldData(name:"Produkt", referenceChemicalID:reagent.id)],
                          reactionImageData:Data([1, 2, 3]), analyses:[AnalysisEntry(method:.nmr)])
        return Experiment(title:"Ansatz", summary:"Inhalt", stages:[stage], isMarked:true, tags:["Blau"], tagColors:["blau":123])
    }

    @Test func duplicateFields() throws {
        let original = experiment()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let fields = DuplicationField.selected(in: defaults)
        #expect(fields == Set(DuplicationField.allCases).subtracting([.observation, .yield, .analyses]))
        let standard = original.duplicate(fields: fields)
        #expect(standard.stages[0].yieldProducts.isEmpty && standard.stages[0].analyses.isEmpty && standard.stages[0].observation.isEmpty)
        #expect(standard.stages[0].chemicals == original.stages[0].chemicals)
        #expect(standard.stages[0].reactionImageData == original.stages[0].reactionImageData)
        #expect(standard.id != original.id && standard.stages[0].id != original.stages[0].id)
        for field in DuplicationField.allCases {
            let copy = original.duplicate(fields: [field])
            let s = copy.stages[0]
            #expect(copy.title.contains(" (Kopie)") == (field == .title))
            #expect(!copy.summary.isEmpty == (field == .summary))
            #expect(copy.isMarked == (field == .marked))
            #expect(!copy.tags.isEmpty == (field == .tags))
            #expect((s.title == "Erste Stufe") == (field == .stageTitle))
            #expect(!s.sourceURL.isEmpty == (field == .source))
            #expect(!s.summary.isEmpty == (field == .stageSummary))
            #expect((s.reactionImageData != nil) == (field == .drawing))
            #expect(!s.chemicals.isEmpty == (field == .reagents))
            #expect(!s.procedure.isEmpty == (field == .procedure))
            #expect(!s.observation.isEmpty == (field == .observation))
            #expect(!s.yieldProducts.isEmpty == (field == .yield))
            #expect(!s.analyses.isEmpty == (field == .analyses))
            defaults.set(!field.defaultValue, forKey: field.key)
            #expect(DuplicationField.selected(in: defaults).contains(field) != field.defaultValue)
        }
        let full = original.duplicate(fields: Set(DuplicationField.allCases))
        #expect(full.stages[0].analyses == original.stages[0].analyses)
        #expect(full.stages[0].yieldProducts == original.stages[0].yieldProducts)
    }

    @Test func nestedBranches() throws {
        var root = AnalysisEntry(method: .nmr)
        var second = AnalysisEntry(method: .nmr)
        var gc = AnalysisEntry(method: .gcms)
        let other = AnalysisEntry(method: .ir)
        second.parentID = root.id
        gc.parentID = root.id
        let nested = AnalysisTree([root, second, gc, other]).placing(gc.id, relativeTo: second.id, position: .child)
        #expect(nested.map(\.parentID) == [nil, root.id, second.id, nil])
        let decoded = try JSONDecoder().decode([AnalysisEntry].self, from: JSONEncoder().encode(nested))
        #expect(AnalysisEntry.normalizedHierarchy(decoded) == nested)
        let tree = AnalysisTree(nested)
        #expect(tree.placing(root.id, relativeTo: gc.id, position: .child) == nested)
        #expect(tree.placing(root.id, relativeTo: other.id, position: .after).map(\.id) == [other.id, root.id, second.id, gc.id])
        #expect(tree.placing(gc.id, relativeTo: second.id, position: .after).map(\.parentID) == [nil, root.id, root.id, nil])
        root.isExpanded = false
        gc.parentID = second.id
        #expect(AnalysisTree([root, second, gc]).visible == [root.id])
    }

    @Test func tagColorsSurviveSaveRenameAndMerge() throws {
        var projects = [Project(title:"P", experiments:[experiment(), experiment()])]
        JournalTag.setColor(0x357AC6, for:"blau", in:&projects)
        JournalTag.rename("Blau", to:"Himmel", in:&projects)
        projects = try JSONDecoder().decode([Project].self, from: JSONEncoder().encode(projects))
        #expect(projects[0].experiments.allSatisfy { $0.tagColors["himmel"] == 0x357AC6 && $0.tagColors["blau"] == nil })
        JournalTag.delete("Himmel", in:&projects)
        #expect(projects[0].experiments.allSatisfy { $0.tags.isEmpty && $0.tagColors.isEmpty })
    }

    @Test func workspaceSessionAndLiveContext() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let space = AIJournalWorkspace(base: dir.appending(path:"agent"), providerProjects: dir.appending(path:"registry"))
        try space.prepare(for: .antigravity)
        let config = space.providerProjects.appending(path: AIJournalWorkspace.projectID + ".json")
        let original = try Data(contentsOf: config)
        try space.prepare(for: .antigravity)
        #expect(try Data(contentsOf: config) == original)
        let fake = dir.appending(path:"fake-agent")
        let script = """
        #!/bin/sh
        cat > received.json
        echo "$@" > args.txt
        echo '{"event":"init","conversation_id":"test-thread"}'
        echo '{"event":"result","result":{"status":"SUCCESS","response":"Antwort","conversation_id":"test-thread"}}'
        """
        try script.write(to: fake, atomically:true, encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700], ofItemAtPath:fake.path)
        var projects = [Project(title:"Testprojekt", experiments:[experiment()])]
        func openChat() -> AIChatModel {
            AIChatModel(agent:.antigravity, assistant:.gemini, workspace:space, executable:fake) { projects }
        }
        func send(_ chat: AIChatModel, _ text: String) async throws {
            chat.draft = text
            chat.send()
            for _ in 0..<300 where chat.isRunning { try await Task.sleep(for:.milliseconds(10)) }
            #expect(chat.messages.last?.text == "Antwort")
        }
        let first = openChat()
        try await send(first, "Eins")
        first.close()
        let second = openChat()
        #expect(second.messages.map(\.text) == ["Eins","Antwort"])
        projects[0].title = "Aktualisierter Projektname"
        try await send(second, "Zwei")
        let args = try String(contentsOf:space.directory.appending(path:"args.txt"), encoding:.utf8)
        #expect(args.contains("--conversation test-thread") && args.contains(AIJournalWorkspace.projectID))
        let prompt = try String(contentsOf:space.directory.appending(path:"received.json"), encoding:.utf8)
        #expect(prompt.contains("Aktualisierter Projektname") && !prompt.contains("reactionImageData"))
        #expect(!FileManager.default.fileExists(atPath:space.directory.appending(path:"Gespräch.json").path))
        second.newConversation()
        #expect(openChat().messages.isEmpty)
    }

    @Test func selectedPDFsMaintainPageOrder() async throws {
        var first = Experiment(title:"FIRSTBLOCK",summary:"")
        first.stages = (0..<6).map { i in Stage(title:"Stufe \(i)", procedure:String(repeating:"Testabsatz. ", count:160)) }
        let second = Experiment(title:"SECONDBLOCK",summary:"")
        let a = PDFExportItem(project:"First Project",experiment:first)
        let b = PDFExportItem(project:"Second Project",experiment:second)
        let one = try #require(PDFDocument(data:try await PDFManager.shared.combinedPDF([a])))
        let two = try #require(PDFDocument(data:try await PDFManager.shared.combinedPDF([b])))
        let all = try #require(PDFDocument(data:try await PDFManager.shared.combinedPDF([a,b])))
        #expect(one.pageCount > 1)
        #expect(all.pageCount == one.pageCount + two.pageCount)
        for i in 0..<all.pageCount {
            let expected = i < one.pageCount ? one.page(at:i) : two.page(at:i-one.pageCount)
            #expect(all.page(at:i)?.string == expected?.string)
        }
    }
}
