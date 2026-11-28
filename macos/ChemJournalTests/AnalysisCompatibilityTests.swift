import Testing
import Foundation
@testable import ChemJournal

@Suite("Analytik und ältere Daten")
struct AnalysisCompatibilityTests {
    @Test func storedValuesSurviveVariantSwitchesAndExport() throws {
        var x = AnalysisEntry(method: .xrd, values: ["kind": "Pulver (PXRD)"])
        let r = try #require(x.method.fields.first { $0.key == "rFactors" })
        #expect(!x.includesField(r))
        x.values["rFactors"] = "0,032 / 0,081"
        #expect(x.includesField(r) && x.summary.contains("0,032 / 0,081"))
        let g = AnalysisEntry(method: .gcms, values: ["purity": "71", "areaPercent": "87", "conversion": "60"])
        #expect(g.summary.contains("Altbestand") && g.summary.contains("87 %") && g.summary.contains("60 %"))
        #expect(g.searchText.contains("87"))
        let html = HTMLGenerator.generate(for: [Experiment(title: "Test", summary: "", stages: [Stage(title: "Stufe", analyses: [g])])], projectName: "Test")
        #expect(html.contains("Peakflächenanteil") && html.contains("87"))
    }

    @Test func calculationsRequireRecordedConditions() {
        var uv = AnalysisEntry(method: .uvVis, values: ["absorbance": "0,4", "concentration": "2e-5"])
        for d in ["", "?", "0", "nan"] {
            uv.values["pathLength"] = d
            #expect(uv.results.isEmpty)
        }
        uv.values["pathLength"] = "1"
        #expect(uv.results.first?.value.contains("20 000") == true)
        var polar = AnalysisEntry(method: .opticalRotation, values: ["measured":"0,25", "concentration":"1", "literature":"26"])
        #expect(polar.results.isEmpty && polar.rotationSymbol == "[α]")
        polar.values["pathLength"] = "1"
        #expect(polar.results.count == 1)
        polar.values["comparison"] = "Bestätigt"
        #expect(polar.results.count == 2)
        #expect(AnalysisEntry(method: .ms, values: ["kind":"LRMS", "mzCalc":"100", "mzFound":"101"]).results.isEmpty)
    }

    @Test func sternVolmerReportsSkippedRowsAndRejectsUnknownUnits() {
        var e = AnalysisEntry(method: .sternVolmer, values: ["data":"0;100\n1;80\n2;bad;77", "tau0":"10"])
        #expect(e.sternVolmerPoints.count == 2 && e.inputHint?.contains("1 Zeile") == true)
        #expect(!e.results.contains { $0.label == "k_q" })
        e.values["quencherUnit"] = "nM"
        #expect(e.sternVolmerFit == nil && e.results.isEmpty)
        e.values["quencherUnit"] = "mM"
        e.values["data"] = "0;100\n1;100"
        #expect(e.results.first { $0.label == "R²" }?.value == "–")
    }
}
