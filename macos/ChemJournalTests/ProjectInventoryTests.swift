import Foundation
import Testing
@testable import ChemJournal

private final class InventoryFixture: NSObject {}

@Suite("Projektlager aus Tabellen")
struct ProjectInventoryTests {
    func source() throws -> URL {
        try #require(Bundle(for: InventoryFixture.self).url(forResource: "Projektlager", withExtension: "xlsx"))
    }

    func mapping(file: URL, sheet: String = "", header: Int = 1, cas: Int = 0, place: Int = 1) -> ProjectInventory {
        ProjectInventory(file: file, sheet: sheet, headerRow: header, cas: .init(index: cas, name: "CAS-Nummer"),
                         location: .init(index: place, name: "Lagerfach"))
    }

    @Test func xlsxSheetsRichStringsFormulaAndDuplicateLocations() async throws {
        let file = try source()
        let info = try InventoryFile.read(file)
        #expect(info.sheets == ["Hinweise", "Bestand"] && info.sheet == "Hinweise")
        let table = try InventoryFile.read(file, sheet: "Bestand")
        let link = mapping(file: file, sheet: "Bestand", header: 3, cas: 2, place: 26)
        let index = try table.index(for: link)
        #expect(index == ["64-17-5": ["Schrank A", "Fach B"], "67-64-1": ["Fach C"]])
        #expect(try await InventoryLookup.shared.locations(for: " 64–17–5 ", in: link) == ["Schrank A", "Fach B"])
        #expect(try await InventoryLookup.shared.locations(for: "50-00-0", in: link).isEmpty)
        #expect(throws: InventoryError.self) { try InventoryFile.read(file, sheet: "Entfernt") }
    }

    @Test func separateProjectsAndUpdatedReorderedSourceColumns() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = mapping(file: dir.appending(path: "A.csv"))
        let b = mapping(file: dir.appending(path: "B.tsv"))
        try "CAS-Nummer;Lagerfach\r\n64-17-5;\"Labor; Fach A\"\r\n".write(to: a.file, atomically:true, encoding:.utf8)
        try "CAS-Nummer\tLagerfach\n64-17-5\tSchublade B".write(to:b.file, atomically:true, encoding:.utf8)
        let lookup = InventoryLookup()
        #expect(try await lookup.locations(for:"64-17-5", in:a) == ["Labor; Fach A"])
        #expect(try await lookup.locations(for:"64-17-5", in:b) == ["Schublade B"])
        try "Lagerfach;CAS-Nummer\nAnderer Schrank;64-17-5".write(to:a.file, atomically:true, encoding:.utf8)
        #expect(try await lookup.locations(for:"64-17-5", in:a) == ["Anderer Schrank"])
        try "Sonstiges;CAS-Nummer\nKeine Lagerangabe;64-17-5".write(to:a.file, atomically:true, encoding:.utf8)
        await #expect(throws: InventoryError.self) { try await lookup.locations(for:"64-17-5", in:a) }
    }

    @Test func chooseOnlyAfterEnteringAmbiguousCAS() {
        #expect(InventoryStorageAction.resolve(["A"], current:"", changedCAS:false) == .fill("A"))
        #expect(InventoryStorageAction.resolve(["A"], current:"Manuell", changedCAS:false) == .keep)
        #expect(InventoryStorageAction.resolve(["A"], current:"Alter Lagerort", changedCAS:true) == .fill("A"))
        #expect(InventoryStorageAction.resolve(["A","B"], current:"", changedCAS:true) == .choose)
        #expect(InventoryStorageAction.resolve(["A","B"], current:"B", changedCAS:false) == .keep)
        #expect(InventoryStorageAction.resolve([], current:"Manuell", changedCAS:true) == .keep)
    }

    @MainActor @Test func projectRoundTripAndOldJournals() throws {
        let link = mapping(file: try source(), sheet:"Bestand", header:3, cas:2, place:26)
        let project = Project(title:"P", inventory:link)
        let data = try JSONEncoder().encode(project)
        #expect(try JSONDecoder().decode(Project.self, from:data) == project)
        var legacy = try #require(JSONSerialization.jsonObject(with:data) as? [String:Any])
        legacy.removeValue(forKey:"inventory")
        #expect(try JSONDecoder().decode(Project.self, from:JSONSerialization.data(withJSONObject:legacy)).inventory == nil)
        let context = String(decoding:try AIJournalWorkspace.journalData([project]), as:UTF8.self)
        #expect(!context.contains("Projektlager.xlsx"))
    }
}
