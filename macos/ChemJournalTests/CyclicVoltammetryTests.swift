import AppKit
import Testing
@testable import ChemJournal

@Suite("Cyclovoltammetrie und Datenübernahme")
struct CyclicVoltammetryTests {
    @Test func peakPairAndSinglePeak() {
        let e = AnalysisEntry(method: .cv, values: ["epa":"−0,170", "epc":"-0.230", "ipa":"4e1", "ipc":"-20"])
        #expect(e.results.map(\.value) == ["60 mV", "-0.2 V", "2"])
        var single = e
        single.values["epc"] = ""
        single.values["ipc"] = "0"
        #expect(single.results.isEmpty)
        #expect(single.summary.contains("−0,170"))
    }

    @Test func traceRetainsSweepOrderHandlesDecimalCommaAndWindowsLineEndings() {
        let t = CVTrace("E;I\r\n0;0\r\n0,2;1,4\r\n0,0;-0,4\r\n\r\n0.3, 0.5")
        #expect(t.count == 4 && t.skipped == 1)
        #expect(t.segments.map(\.count) == [3, 1])
        #expect(t.segments[0].map(\.x) == [0, 0.2, 0])
        #expect(t.pdfGraphic.contains("<svg"))
        #expect(CVTrace("NaN;0\n0;inf\n4;3;2").count == 0)
    }

    @Test func cvJournalSearchExportAndIcons() throws {
        let e = AnalysisEntry(method: .cv, sample: "Probe A", values: ["scale":"Fc⁺/Fc","scanRate":"100","trace":"0;0\n0.2;2\n0;-1"])
        let exp = Experiment(title:"Test", summary:"", stages:[Stage(title:"Stufe", analyses:[e])])
        #expect(try JSONDecoder().decode(Experiment.self, from: JSONEncoder().encode(exp)) == exp)
        #expect(e.searchText.contains("Fc⁺/Fc"))
        let html = HTMLGenerator.generate(for:[exp], projectName:"P")
        #expect(html.contains("Cyclovoltammetrie") && html.contains("<svg") && html.contains("mV/s"))
        for method in [AnalysisMethod.hplc, .gcms, .lcms, .cv] {
            #expect(method.hasCustomSymbol && NSImage(named: method.symbol) != nil)
        }
    }

    @Test func mixedLegacyListsAndUnrecognizedFieldsSurviveRepeatedSave() throws {
        let a = AnalysisFile(filePath:"/a", description:"Original")
        let b = AnalysisFile(filePath:"/b", description:"anderes Dokument")
        let stage = Stage(title:"Stufe", analyses:[.init(method:.gcms, values:["purity":"92,3","alt":"Text"], files:[a])])
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        var raw = try #require(JSONSerialization.jsonObject(with: encoder.encode(stage)) as? [String: Any])
        raw["analysisFiles"] = try JSONSerialization.jsonObject(with: encoder.encode([a,b]))
        let restored = try decoder.decode(Stage.self, from: JSONSerialization.data(withJSONObject: raw))
        #expect(restored.analysisFiles == [a,b])
        #expect(restored.analyses[0].additionalStoredFields.map(\.key) == ["alt"])
        #expect(restored.analyses[0].summary.contains("alt Text"))
        #expect(try decoder.decode(Stage.self, from: encoder.encode(restored)) == restored)
        let foreign = try decoder.decode(AnalysisEntry.self, from: Data(#"{"method":"custom-old","values":{"a":"original"}}"#.utf8))
        let saved = try #require(JSONSerialization.jsonObject(with: encoder.encode(foreign)) as? [String:Any])
        #expect(saved["method"] as? String == "custom-old" && foreign.heading == "custom-old")
    }
}
