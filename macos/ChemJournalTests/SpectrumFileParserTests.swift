import Foundation
import Testing
@testable import ChemJournal

struct SpectrumFileParserTests {
    @Test func parsesUVProbeRawDataWithEmptyCells() {
        let text = """
        "Sample_UVVIS.spc - RawData"
        "Wavelength nm."\t"Abs."
        200.00\t 
        201.00\t 
        350.00\t0.230
        351.00\t0.215
        400.00\t0.042
        """
        let series = SpectrumFileParser.parse(text: text, fileName: "Sample_UVVIS.txt", preferredKind: .uvVis)
        #expect(series != nil)
        #expect(series?.kind == .uvVis)
        #expect(series?.title == "Sample_UVVIS")
        #expect(series?.xUnit == "nm")
        #expect(series?.yLabel == "A")
        #expect(series?.points.count == 3)
        #expect(series?.skipped == 2)
        #expect(series?.peakPoint?.x == 350.0)
        #expect(series?.peakPoint?.y == 0.230)
    }

    @Test func parsesLabSolutionsRFFluorescence() {
        let text = """
        "Summary"
        "[Software Information]"
        "Software Name:","LabSolutions RF"
        "[Instrument Information]"
        "Instrument Name:","RF-6000"
        "[Measurement]"
        "Spectrum Type:","Emission"
        "EX Wavelength:","405.0 nm"

        "C:\\Data\\test.fs2f"
        "Wavelength nm.","Intensity"
        500.0,1200.5
        523.0,53922.617
        550.0,2100.0
        """
        let series = SpectrumFileParser.parse(text: text, fileName: "em.txt", preferredKind: .uvVis)
        #expect(series != nil)
        #expect(series?.kind == .fluorescence)
        #expect(series?.points.count == 3)
        #expect(series?.skipped == 0)
        #expect(series?.peakPoint?.x == 523.0)
        #expect(series?.metadata.contains("RF-6000") == true)
        #expect(series?.metadata.contains("λex = 405.0 nm") == true)
    }

    @Test func decodesUTF16LEPalmSensCVWithTrailingBOM() throws {
        let content = "\u{FEFF}Date and time:,2026-12-14 18:54:46\r\n" +
            "Notes:\r\n\r\n" +
            "Cyclic Voltammetry [1]: CV i vs E [1]\r\n" +
            "Date and time measurement:,2026-12-14 18:23:16,\r\n" +
            "V,µA\r\n" +
            "4.99412999488413E-05,-0.481569766998291\r\n" +
            "0.500,-12.34\r\n" +
            "1.000,15.67\r\n" +
            "0.500,8.20\r\n" +
            "\u{FEFF}"
        var raw = Data([0xFF, 0xFE])
        raw.append(try #require(content.data(using: .utf16LittleEndian)))
        let decoded = SpectrumFileParser.decodeText(from: raw)
        let series = SpectrumFileParser.parse(text: decoded, fileName: "CV_Test.csv", preferredKind: .cv)
        #expect(series != nil)
        #expect(series?.kind == .cv)
        #expect(series?.xUnit == "V")
        #expect(series?.yUnit == "µA")
        #expect(series?.points.count == 4)
        #expect(series?.skipped == 0)
        // Hysteresis loop order must be preserved (index 3 goes back to E = 0.5 V)
        #expect(series?.points[1].x == 0.5)
        #expect(series?.points[3].x == 0.5)
        #expect(series?.points[3].y == 8.20)
        #expect(series?.metadata.contains("2026-12-14 18:23:16") == true)
    }

    @Test func detectsPalmSensDPV() {
        let text = """
        Date and time:,2026-12-14 18:55:49
        Notes:

        Differential Pulse Voltammetry [2]: DPV i vs E [2]
        Date and time measurement:,2026-12-14 18:41:49,
        V,µA
        -2.0,3.1
        -1.0,12.4
        0.0,1.2
        """
        let series = SpectrumFileParser.parse(text: text, fileName: "DPV_Test.csv", preferredKind: .cv)
        #expect(series?.kind == .dpv)
        #expect(series?.points.count == 3)
        #expect(series?.peakPoint?.x == -1.0)
    }

    @Test func parsesGenericGermanSemicolonFile() {
        let text = """
        Wellenlaenge;Absorbanz
        300,0;0,125
        350,0;0,890
        400,0;0,050
        """
        let series = SpectrumFileParser.parse(text: text, fileName: "generic.txt", preferredKind: .uvVis)
        #expect(series?.kind == .uvVis)
        #expect(series?.points.count == 3)
        #expect(series?.peakPoint?.x == 350.0)
        #expect(series?.peakPoint?.y == 0.890)
    }

    @Test func rejectsNonNumericFile() {
        let series = SpectrumFileParser.parse(text: "Dies ist nur Text.\nKeine Messwerte.", fileName: "notes.txt", preferredKind: .uvVis)
        #expect(series == nil)
    }

    @Test func generatesOverlayPDFSVG() {
        let s1 = SpectrumFileParser.parse(text: "200\t0.1\n300\t0.8\n400\t0.2", fileName: "A.txt", filePath: "/tmp/A.txt", preferredKind: .uvVis)!
        let s2 = SpectrumFileParser.parse(text: "200\t0.2\n300\t0.5\n400\t0.1", fileName: "B.txt", filePath: "/tmp/B.txt", preferredKind: .uvVis)!
        let svg = SpectrumSeries.combinedPDFSVG(series: [s1, s2])
        #expect(svg.contains("<svg"))
        #expect(svg.contains("path d=\"M"))
        #expect(svg.contains("A"))
        #expect(svg.contains("B"))
    }
}
