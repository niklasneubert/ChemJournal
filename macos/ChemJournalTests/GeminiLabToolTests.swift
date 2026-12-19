import AppKit
import PDFKit
import Testing
@testable import ChemJournal

@MainActor
struct GeminiLabToolTests {
    @Test func literatureReturnsSourcePageAndHonorsShare() throws {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let folder = root.appending(path:"Literatur/SI")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let pdf = root.appending(path:"Literatur/SI/Quelle.pdf")
        let page = NSTextView(frame:NSRect(x:0,y:0,width:400,height:500))
        page.string = "Review compound AZURE. Purification by chromatography."
        try page.dataWithPDF(inside:page.bounds).write(to:pdf)
        try Data("Outside folder".utf8).write(to:root.appending(path:"private.txt"))
        let result = try ChatLiterature.search(roots:[root],files:[],folder:"Literatur",terms:["AZURE","purification"])
        #expect(result.contains("Quelle.pdf · Seite 1"))
        #expect(result.contains("AZURE") && !result.contains("Outside folder"))
    }

    @Test func localCalculationAndExports() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let experiment = Experiment(title:"Beispiel",summary:"")
        let projects = [Project(title:"Test",experiments:[experiment])]
        func run(_ call: LabToolCall) async throws -> String {
            try await GeminiLabTools.execute(call, projects:projects,sources:.init(),exportDirectory:folder)
        }
        let calc = LabToolCall(chemjournal:"t",tool:"calculator",text:"(2 + 3) * 4")
        #expect(try await run(calc) == "20.0")
        #expect(LabToolCall.parse(#"{"chemjournal":"alt","tool":"calculator"}"#,token:"neu") == nil)
        let file = try await run(.init(chemjournal:"t",tool:"export_experiment",ids:[experiment.id]))
        #expect(try JSONDecoder().decode(Experiment.self,from:Data(contentsOf:URL(fileURLWithPath:file))).id == experiment.id)
        let pdf = try await run(.init(chemjournal:"t",tool:"export_pdf",ids:[experiment.id]))
        #expect((PDFDocument(url:URL(fileURLWithPath:pdf))?.pageCount ?? 0) > 0)
    }
}
