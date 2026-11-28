import CoreGraphics
import Foundation

nonisolated extension AnalysisMethod {
    static var cvFields: [AnalysisField] {
        [
            .init(key: "solvent", label: String(localized: "Lösungsmittel"), kind: .choice(solvents)),
            .init(key: "concentration", label: String(localized: "Analytkonzentration"), kind: .number(unit: "mM")),
            .init(key: "electrolyte", label: String(localized: "Leitelektrolyt"), kind: .choice(["NBu₄PF₆", "NBu₄BF₄", "KCl", "Na₂SO₄"])),
            .init(key: "electrolyteConc", label: String(localized: "Leitelektrolytkonzentration"), kind: .number(unit: "mol/L")),
            .init(key: "working", label: String(localized: "Arbeitselektrode"), kind: .choice(["Glaskohlenstoff", "Pt", "Au", "ITO"])),
            .init(key: "counter", label: String(localized: "Gegenelektrode"), kind: .choice(["Pt", "Graphit", "Glaskohlenstoff"])),
            .init(key: "reference", label: String(localized: "Referenzelektrode / Fülllösung"), kind: .choice(["Ag/AgCl", "Ag/Ag⁺", "SCE", "Ag-Draht"])),
            .init(key: "scale", label: String(localized: "Bezug der angegebenen Potentiale"), kind: .choice(["Fc⁺/Fc", "Ag/AgCl", "Ag/Ag⁺", "SCE", "SHE", "RHE"])),
            .init(key: "internalStandard", label: String(localized: "Interner Standard / Kalibrierung"), kind: .text),
            .init(key: "scanRate", label: String(localized: "Scanrate"), kind: .number(unit: "mV/s")),
            .init(key: "start", label: String(localized: "Startpotential"), kind: .number(unit: "V")),
            .init(key: "vertex1", label: String(localized: "Erstes Umkehrpotential"), kind: .number(unit: "V")),
            .init(key: "vertex2", label: String(localized: "Zweites Umkehrpotential"), kind: .number(unit: "V")),
            .init(key: "end", label: String(localized: "Endpotential"), kind: .number(unit: "V")),
            .init(key: "cycles", label: String(localized: "Anzahl Zyklen"), kind: .number(unit: "")),
            .init(key: "couple", label: String(localized: "Redoxpaar / Zuordnung"), kind: .text),
            .init(key: "cycle", label: String(localized: "Ausgewerteter Zyklus"), kind: .number(unit: "")),
            .init(key: "epa", label: String(localized: "Anodisches Peakpotential Epa"), kind: .number(unit: "V")),
            .init(key: "epc", label: String(localized: "Kathodisches Peakpotential Epc"), kind: .number(unit: "V")),
            .init(key: "ipa", label: String(localized: "Peakstrom ipa (basislinienkorrigiert)"), kind: .number(unit: "µA")),
            .init(key: "ipc", label: String(localized: "Peakstrom ipc (basislinienkorrigiert)"), kind: .number(unit: "µA")),
            .init(key: "temperature", label: String(localized: "Temperatur"), kind: .number(unit: "°C")),
            .init(key: "electrodeArea", label: String(localized: "Fläche der Arbeitselektrode"), kind: .number(unit: "cm²")),
            .init(key: "atmosphere", label: String(localized: "Atmosphäre"), kind: .choice(["Ar", "N₂", "Luft", "O₂"])),
            .init(key: "compensation", label: String(localized: "iR-Kompensation / Widerstand"), kind: .text),
            .init(key: "instrument", label: String(localized: "Potentiostat / Messprogramm"), kind: .text),
            .init(key: "trace", label: String(localized: "Voltammogramm · E (V) und I (µA), eine Zeile je Messpunkt"), kind: .multiline),
            .init(key: "notes", label: String(localized: "Bemerkungen"), kind: .multiline)
        ]
    }
}

nonisolated extension AnalysisEntry {
    var cvPeakResults: [AnalysisResult] {
        var results: [AnalysisResult] = []
        if let anodic = CVTrace.number(value("epa")), let cathodic = CVTrace.number(value("epc")) {
            let separation = (anodic - cathodic) * 1000
            let midpoint = anodic / 2 + cathodic / 2
            if separation.isFinite {
                results.append(.init(label: "ΔEp (Epa − Epc)", value: format3(separation) + " mV"))
            }
            results.append(.init(label: String(localized: "Peakmittelpotential"), value: format4(midpoint) + " V"))
        }
        if let anodic = CVTrace.number(value("ipa")), let cathodic = CVTrace.number(value("ipc")),
           cathodic != 0, (anodic / cathodic).isFinite {
            results.append(.init(label: "|ipa/ipc|", value: format4(abs(anodic / cathodic))))
        }
        return results
    }
}

/// E/I pairs in acquisition order, including the return sweep. A blank or invalid line starts a new segment.
nonisolated struct CVTrace {
    var segments: [[CGPoint]] = []
    var skipped = 0
    var count = 0
    private(set) var bounds: CGRect = .null

    static func number(_ text: String) -> Double? {
        let token = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(token), value.isFinite else { return nil }
        return value
    }

    init(_ text: String) {
        var segment: [CGPoint] = []
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        func finishSegment() {
            if !segment.isEmpty { segments.append(segment); segment = [] }
        }
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines) {
            let row = line.trimmingCharacters(in: .whitespaces)
            guard !row.isEmpty else { finishSegment(); continue }
            let parts: [Substring]
            if row.contains(";") || row.contains("\t") {
                parts = row.split(omittingEmptySubsequences: false) { $0 == ";" || $0 == "\t" }
            } else if row.filter({ $0 == "," }).count == 1, row.contains(","), row.split(whereSeparator: \.isWhitespace).count == 1 || row.contains(", ") {
                parts = row.split(separator: ",", omittingEmptySubsequences: false)
            } else {
                parts = row.split(whereSeparator: \.isWhitespace)
            }
            guard parts.count == 2, let e = Self.number(String(parts[0])), let i = Self.number(String(parts[1])) else {
                skipped += 1
                finishSegment()
                continue
            }
            segment.append(.init(x: e, y: i))
            minX = min(minX, e); maxX = max(maxX, e)
            minY = min(minY, i); maxY = max(maxY, i)
            count += 1
        }
        finishSegment()
        if count > 0, (maxX-minX).isFinite, (maxY-minY).isFinite {
            bounds = CGRect(x: minX, y: minY, width: maxX-minX, height: maxY-minY)
        }
    }

    /// Same coordinates for the native chart and the vector graphic in the PDF.
    func position(_ p: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: (bounds.width == 0 ? 0.5 : (p.x-bounds.minX)/bounds.width) * size.width,
                y: (bounds.height == 0 ? 0.5 : (bounds.maxY-p.y)/bounds.height) * size.height)
    }

    var axisCaption: String {
        "E (V)  \(format4(bounds.minX)) … \(format4(bounds.maxX))     ·     I (µA)  \(format4(bounds.minY)) … \(format4(bounds.maxY))"
    }

    var pdfGraphic: String {
        guard count >= 2, !bounds.isNull else { return "" }
        let size = CGSize(width: 330, height: 100)
        let paths = segments.map { segment in
            segment.enumerated().map { index, p in
                let point = position(p, in: size)
                return String(format: "%@%.2f %.2f", index == 0 ? "M" : "L", point.x, point.y)
            }.joined(separator: " ")
        }.joined(separator: " ")
        return """
        <div style="break-inside:avoid"><svg width="344" height="112" viewBox="-5 -5 344 112"><path d="M0 0V100H330" fill="none" stroke="#999"/><path d="\(paths)" fill="none" stroke="#215587" stroke-width="1.4"/></svg><br>\(axisCaption)</div>
        """
    }
}
