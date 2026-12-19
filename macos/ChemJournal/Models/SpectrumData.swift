import CoreGraphics
import Foundation

nonisolated enum SpectrumKind: String, Sendable, Equatable {
    case uvVis
    case fluorescence
    case cv
    case dpv
    case generic

    var displayLabel: String {
        switch self {
        case .uvVis: String(localized: "UV/Vis-Spektrum")
        case .fluorescence: String(localized: "Fluoreszenzspektrum")
        case .cv: String(localized: "Cyclovoltammogramm")
        case .dpv: String(localized: "DPV-Voltammogramm")
        case .generic: String(localized: "Messkurve")
        }
    }
}

nonisolated struct SpectrumSeries: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let filePath: String
    let kind: SpectrumKind
    let xLabel: String
    let yLabel: String
    let xUnit: String
    let yUnit: String
    /// Points strictly in file acquisition order (required to preserve CV hysteresis loops).
    let points: [CGPoint]
    let skipped: Int
    let metadata: [String]
    let bounds: CGRect

    var peakPoint: CGPoint? {
        points.max(by: { $0.y < $1.y })
    }

    var minPoint: CGPoint? {
        points.min(by: { $0.y < $1.y })
    }

    var isElectrochemical: Bool {
        kind == .cv || kind == .dpv
    }

    var summaryLine: String {
        switch kind {
        case .cv:
            var parts: [String] = []
            if let hi = peakPoint {
                parts.append(String(format: "Imax %@ %@ (%.2f %@)", Self.formatCompact(hi.y), yUnit, hi.x, xUnit))
            }
            if let lo = minPoint {
                parts.append(String(format: "Imin %@ %@ (%.2f %@)", Self.formatCompact(lo.y), yUnit, lo.x, xUnit))
            }
            return parts.joined(separator: " · ")
        case .dpv:
            if let hi = peakPoint {
                return String(format: "Peak %.3f %@ (%@ %@)", hi.x, xUnit, Self.formatCompact(hi.y), yUnit)
            }
            return ""
        case .uvVis:
            if let hi = peakPoint {
                return String(format: "max %.1f %@ (A = %.3f)", hi.x, xUnit, hi.y)
            }
            return ""
        case .fluorescence:
            if let hi = peakPoint {
                return String(format: "λem,max %.1f %@ (%@ %@)", hi.x, xUnit, Self.formatCompact(hi.y), yUnit)
            }
            return ""
        case .generic:
            return ""
        }
    }

    static func formatCompact(_ value: Double) -> String {
        let absV = abs(value)
        if absV >= 1000 { return String(format: "%.0f", value) }
        if absV >= 100 { return String(format: "%.1f", value) }
        if absV >= 10 { return String(format: "%.2f", value) }
        if absV >= 1 { return String(format: "%.3f", value) }
        if absV == 0 { return "0" }
        return String(format: "%.3g", value)
    }

    static func combinedBounds(of series: [SpectrumSeries]) -> CGRect {
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for s in series where !s.bounds.isNull {
            minX = min(minX, s.bounds.minX)
            maxX = max(maxX, s.bounds.maxX)
            minY = min(minY, s.bounds.minY)
            maxY = max(maxY, s.bounds.maxY)
        }
        guard minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else { return .null }
        let dx = maxX - minX
        let dy = maxY - minY
        let padY = dy == 0 ? 1.0 : dy * 0.06
        return CGRect(x: minX, y: minY - padY, width: dx == 0 ? 1.0 : dx, height: (dy == 0 ? 0.0 : dy) + 2 * padY)
    }

    static func position(_ p: CGPoint, in bounds: CGRect, size: CGSize) -> CGPoint {
        let x = bounds.width == 0 ? 0.5 : (p.x - bounds.minX) / bounds.width
        let y = bounds.height == 0 ? 0.5 : (bounds.maxY - p.y) / bounds.height
        return CGPoint(x: x * size.width, y: y * size.height)
    }

    /// Generates nice evenly spaced tick positions inside [min, max].
    static func niceTicks(min lo: Double, max hi: Double, targetCount: Int = 5) -> [Double] {
        guard lo.isFinite, hi.isFinite, hi > lo, targetCount >= 2 else { return [] }
        let rawStep = (hi - lo) / Double(targetCount - 1)
        let mag = pow(10, floor(log10(rawStep)))
        let norm = rawStep / mag
        let niceNorm: Double
        if norm <= 1.2 { niceNorm = 1 }
        else if norm <= 2.5 { niceNorm = 2 }
        else if norm <= 3.5 { niceNorm = 2.5 }
        else if norm <= 7.5 { niceNorm = 5 }
        else { niceNorm = 10 }
        let step = niceNorm * mag
        let start = ceil((lo - step * 1e-6) / step) * step
        var ticks: [Double] = []
        var v = start
        var safety = 0
        while v <= hi + step * 1e-6 && safety < 20 {
            ticks.append(abs(v) < step * 1e-9 ? 0 : v)
            v += step
            safety += 1
        }
        return ticks
    }

    static let pdfPalette = ["#215587", "#C86428", "#1F8A70", "#7B4F9D", "#B83B5E", "#3B7A57"]

    /// Renders one or more series as a crisp self-contained SVG for PDF export.
    static func combinedPDFSVG(series: [SpectrumSeries]) -> String {
        let valid = series.filter { $0.points.count >= 2 && !$0.bounds.isNull }
        guard let first = valid.first else { return "" }
        let bounds = combinedBounds(of: valid)
        guard !bounds.isNull else { return "" }

        let totalW = 460.0
        let plotX = 48.0, plotY = 10.0
        let plotW = 398.0, plotH = 128.0
        let totalH = valid.count > 1 ? 172.0 + Double(((valid.count + 1) / 2) * 14) : 168.0
        let size = CGSize(width: plotW, height: plotH)

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        var parts: [String] = []
        parts.append(String(format: "<div style=\"break-inside:avoid;margin:6px 0 8px\"><svg width=\"%.0f\" height=\"%.0f\" viewBox=\"0 0 %.0f %.0f\" style=\"font-family:-apple-system,Helvetica,sans-serif;font-size:8.5px;max-width:100%%\">", totalW, totalH, totalW, totalH))

        // Grid + ticks
        let xTicks = niceTicks(min: bounds.minX, max: bounds.maxX, targetCount: 6)
        let yTicks = niceTicks(min: bounds.minY, max: bounds.maxY, targetCount: 5)
        for t in xTicks {
            let px = plotX + position(CGPoint(x: t, y: bounds.minY), in: bounds, size: size).x
            parts.append(String(format: "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#ececec\" stroke-width=\"0.7\"/>", px, plotY, px, plotY + plotH))
            parts.append(String(format: "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#888\" stroke-width=\"0.8\"/>", px, plotY + plotH, px, plotY + plotH + 3))
            parts.append(String(format: "<text x=\"%.1f\" y=\"%.1f\" text-anchor=\"middle\" fill=\"#555\">%@</text>", px, plotY + plotH + 12, esc(formatCompact(t))))
        }
        for t in yTicks {
            let py = plotY + position(CGPoint(x: bounds.minX, y: t), in: bounds, size: size).y
            parts.append(String(format: "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#ececec\" stroke-width=\"0.7\"/>", plotX, py, plotX + plotW, py))
            parts.append(String(format: "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#888\" stroke-width=\"0.8\"/>", plotX - 3, py, plotX, py))
            parts.append(String(format: "<text x=\"%.1f\" y=\"%.1f\" text-anchor=\"end\" fill=\"#555\">%@</text>", plotX - 6, py + 3, esc(formatCompact(t))))
        }

        // Zero crosshair for electrochemical / bipolar curves
        if bounds.minY < 0 && bounds.maxY > 0 {
            let y0 = plotY + position(CGPoint(x: bounds.minX, y: 0), in: bounds, size: size).y
            parts.append(String(format: "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#bbb\" stroke-width=\"0.8\" stroke-dasharray=\"3,3\"/>", plotX, y0, plotX + plotW, y0))
        }
        if first.isElectrochemical && bounds.minX < 0 && bounds.maxX > 0 {
            let x0 = plotX + position(CGPoint(x: 0, y: bounds.minY), in: bounds, size: size).x
            parts.append(String(format: "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#bbb\" stroke-width=\"0.8\" stroke-dasharray=\"3,3\"/>", x0, plotY, x0, plotY + plotH))
        }

        // Curves (clipped to plot area)
        parts.append(String(format: "<clipPath id=\"cp_spec\"><rect x=\"%.1f\" y=\"%.1f\" width=\"%.1f\" height=\"%.1f\"/></clipPath>", plotX, plotY, plotW, plotH))
        parts.append("<g clip-path=\"url(#cp_spec)\">")
        for (idx, s) in valid.enumerated() {
            let color = pdfPalette[idx % pdfPalette.count]
            var d = ""
            d.reserveCapacity(s.points.count * 14)
            for (i, p) in s.points.enumerated() {
                let pt = position(p, in: bounds, size: size)
                d += String(format: "%@%.1f %.1f", i == 0 ? "M" : " L", plotX + pt.x, plotY + pt.y)
            }
            parts.append("<path d=\"\(d)\" fill=\"none\" stroke=\"\(color)\" stroke-width=\"1.25\" stroke-linejoin=\"round\"/>")
        }
        parts.append("</g>")

        // Frame axes
        parts.append(String(format: "<rect x=\"%.1f\" y=\"%.1f\" width=\"%.1f\" height=\"%.1f\" fill=\"none\" stroke=\"#777\" stroke-width=\"0.9\"/>", plotX, plotY, plotW, plotH))

        // Axis labels
        let xAxisTitle = first.xUnit.isEmpty ? first.xLabel : "\(first.xLabel) (\(first.xUnit))"
        let yAxisTitle = first.yUnit.isEmpty ? first.yLabel : "\(first.yLabel) (\(first.yUnit))"
        parts.append(String(format: "<text x=\"%.1f\" y=\"%.1f\" text-anchor=\"middle\" fill=\"#333\" font-weight=\"600\">%@</text>", plotX + plotW / 2, plotY + plotH + 25, esc(xAxisTitle)))
        parts.append(String(format: "<text x=\"12\" y=\"%.1f\" text-anchor=\"middle\" fill=\"#333\" font-weight=\"600\" transform=\"rotate(-90 12 %.1f)\">%@</text>", plotY + plotH / 2, plotY + plotH / 2, esc(yAxisTitle)))

        // Compact legend when multiple series are overlaid
        if valid.count > 1 {
            for (idx, s) in valid.enumerated() {
                let col = idx % 2
                let row = idx / 2
                let lx = plotX + Double(col) * 200.0
                let ly = plotY + plotH + 40.0 + Double(row) * 14.0
                let color = pdfPalette[idx % pdfPalette.count]
                let label = s.title.count > 34 ? String(s.title.prefix(33)) + "…" : s.title
                parts.append(String(format: "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"%@\" stroke-width=\"1.8\"/>", lx, ly - 3, lx + 12, ly - 3, color))
                parts.append(String(format: "<text x=\"%.1f\" y=\"%.1f\" fill=\"#444\">%@</text>", lx + 16, ly, esc(label)))
            }
        }
        parts.append("</svg>")

        // Concise text caption
        let caption: String
        if valid.count == 1 {
            let s = valid[0]
            var bits: [String] = [s.title]
            if !s.summaryLine.isEmpty { bits.append(s.summaryLine) }
            bits.append("\(s.points.count) " + String(localized: "Messpunkte"))
            caption = bits.joined(separator: " · ")
        } else {
            caption = "\(valid.count) " + String(localized: "Messkurven überlagert")
        }
        parts.append("<div style=\"font-size:8.5px;color:#666;margin-top:1px\">\(esc(caption))</div></div>")
        return parts.joined()
    }
}

nonisolated enum SpectrumFileParser {
    static let supportedExtensions: Set<String> = ["txt", "csv", "tsv", "dat"]

    static func isSupportedFile(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return supportedExtensions.contains(ext)
    }

    static func preferredKind(for method: AnalysisMethod) -> SpectrumKind? {
        switch method {
        case .uvVis: .uvVis
        case .fluorescence, .sternVolmer: .fluorescence
        case .cv: .cv
        default: nil
        }
    }

    /// Decodes UTF-16 LE/BE (e.g. PalmSens PSTrace), UTF-8 (with/without BOM) and Windows-1252/Latin-1.
    static func decodeText(from data: Data) -> String {
        let raw: String
        if data.starts(with: [0xFF, 0xFE]) {
            raw = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
        } else if data.starts(with: [0xFE, 0xFF]) {
            raw = String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? ""
        } else if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            raw = String(data: data.dropFirst(3), encoding: .utf8) ?? ""
        } else if let utf8 = String(data: data, encoding: .utf8) {
            raw = utf8
        } else if let cp1252 = String(data: data, encoding: .windowsCP1252) {
            raw = cp1252
        } else {
            raw = String(data: data, encoding: .isoLatin1) ?? ""
        }
        return raw.replacingOccurrences(of: "\u{FEFF}", with: "")
    }

    static func load(filePath: String, preferredKind: SpectrumKind? = nil) -> SpectrumSeries? {
        guard isSupportedFile(filePath) else { return nil }
        let url = URL(fileURLWithPath: filePath)
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        let text = decodeText(from: data)
        return parse(text: text, fileName: url.lastPathComponent, filePath: filePath, preferredKind: preferredKind)
    }

    static func load(url: URL, preferredKind: SpectrumKind? = nil) -> SpectrumSeries? {
        load(filePath: url.path, preferredKind: preferredKind)
    }

    static func parse(text: String, fileName: String, filePath: String = "", preferredKind: SpectrumKind? = nil) -> SpectrumSeries? {
        let cleaned = text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = cleaned.components(separatedBy: "\n")
        guard !lines.isEmpty else { return nil }

        let stem = ((fileName as NSString).deletingPathExtension).trimmingCharacters(in: .whitespaces)
        let head = lines.prefix(35).joined(separator: "\n")

        // 1. PalmSens PSTrace (Cyclic Voltammetry / Differential Pulse Voltammetry)
        if head.contains("Cyclic Voltammetry") || head.contains("Differential Pulse Voltammetry") {
            return parsePalmSens(lines: lines, stem: stem, filePath: filePath, head: head)
        }
        // 2. Shimadzu LabSolutions RF-6000 (Fluorescence / Emission / Excitation)
        if head.contains("LabSolutions RF") {
            return parseLabSolutionsRF(lines: lines, stem: stem, filePath: filePath)
        }
        // 3. Shimadzu UVProbe (.spc - RawData, tab-separated Wavelength nm. / Abs.)
        if head.contains("Wavelength nm.") || head.contains("- RawData") {
            return parseUVProbe(lines: lines, stem: stem, filePath: filePath, preferredKind: preferredKind)
        }
        // 4. Generic two-column numeric table (CSV / TSV / semicolon / whitespace)
        return parseGeneric(lines: lines, stem: stem, filePath: filePath, preferredKind: preferredKind)
    }

    // MARK: - Format Parsers

    private static func parsePalmSens(lines: [String], stem: String, filePath: String, head: String) -> SpectrumSeries? {
        let isDPV = head.contains("Differential Pulse Voltammetry")
        let kind: SpectrumKind = isDPV ? .dpv : .cv

        var xUnit = "V"
        var yUnit = "µA"
        var metadata: [String] = []
        var dataStart = 0

        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Date and time measurement:,") {
                let ts = trimmed.replacingOccurrences(of: "Date and time measurement:,", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                if !ts.isEmpty { metadata.append(ts) }
            }
            if let cols = splitCSVHeader(trimmed), cols.count == 2,
               isPotentialUnit(cols[0]), isCurrentUnit(cols[1]) {
                xUnit = normalizeUnit(cols[0])
                yUnit = normalizeUnit(cols[1])
                dataStart = idx + 1
                break
            }
        }
        if dataStart == 0 {
            // Fallback: find first numeric pair line
            dataStart = lines.firstIndex { parsePair($0) != nil } ?? 0
        }

        let (points, skipped) = collectPoints(lines[dataStart...], preferredSeparator: ",")
        return buildSeries(
            title: stem,
            filePath: filePath,
            kind: kind,
            xLabel: "E",
            yLabel: "I",
            xUnit: xUnit,
            yUnit: yUnit,
            points: points,
            skipped: skipped,
            metadata: metadata
        )
    }

    private static func parseLabSolutionsRF(lines: [String], stem: String, filePath: String) -> SpectrumSeries? {
        var instrument = ""
        var spectrumType = ""
        var exWave = ""
        var dataStart = 0

        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\"Instrument Name:\""), let val = secondQuotedField(trimmed) {
                instrument = val
            } else if trimmed.hasPrefix("\"Spectrum Type:\""), let val = secondQuotedField(trimmed) {
                spectrumType = val
            } else if trimmed.hasPrefix("\"EX Wavelength:\""), let val = secondQuotedField(trimmed) {
                exWave = val
            } else if trimmed.contains("\"Wavelength") && trimmed.contains("\"Intensity") {
                dataStart = idx + 1
                break
            }
        }
        if dataStart == 0 {
            dataStart = lines.firstIndex { parsePair($0, preferredSeparator: ",") != nil } ?? 0
        }

        var meta: [String] = []
        if !instrument.isEmpty { meta.append(instrument) }
        if !spectrumType.isEmpty { meta.append(spectrumType) }
        if !exWave.isEmpty { meta.append("λex = \(exWave)") }

        let (points, skipped) = collectPoints(lines[dataStart...], preferredSeparator: ",")
        return buildSeries(
            title: stem,
            filePath: filePath,
            kind: .fluorescence,
            xLabel: "λ",
            yLabel: "Intensität",
            xUnit: "nm",
            yUnit: "a.u.",
            points: points,
            skipped: skipped,
            metadata: meta
        )
    }

    private static func parseUVProbe(lines: [String], stem: String, filePath: String, preferredKind: SpectrumKind?) -> SpectrumSeries? {
        var title = stem
        var dataStart = 0
        var yLabel = "A"
        var yUnit = ""

        for (idx, line) in lines.prefix(10).enumerated() {
            let unquoted = line.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if unquoted.contains("- RawData") {
                let rawTitle = unquoted
                    .replacingOccurrences(of: ".spc - RawData", with: "")
                    .replacingOccurrences(of: " - RawData", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if !rawTitle.isEmpty { title = rawTitle }
            }
            if unquoted.contains("Wavelength nm.") || (unquoted.lowercased().contains("wavelength") && unquoted.contains("\t")) {
                let lower = unquoted.lowercased()
                if lower.contains("%t") || lower.contains("transmittance") {
                    yLabel = "T"
                    yUnit = "%"
                } else {
                    yLabel = "A"
                    yUnit = ""
                }
                dataStart = idx + 1
                break
            }
        }
        if dataStart == 0 {
            dataStart = lines.firstIndex { parsePair($0, preferredSeparator: "\t") != nil } ?? 0
        }

        let (points, skipped) = collectPoints(lines[dataStart...], preferredSeparator: "\t")
        let kind: SpectrumKind = preferredKind == .fluorescence ? .fluorescence : .uvVis
        return buildSeries(
            title: title.isEmpty ? stem : title,
            filePath: filePath,
            kind: kind,
            xLabel: "λ",
            yLabel: yLabel,
            xUnit: "nm",
            yUnit: yUnit,
            points: points,
            skipped: skipped,
            metadata: ["Shimadzu UVProbe"]
        )
    }

    private static func parseGeneric(lines: [String], stem: String, filePath: String, preferredKind: SpectrumKind?) -> SpectrumSeries? {
        let kind = preferredKind ?? .generic
        let firstData = lines.firstIndex { parsePair($0) != nil }
        guard let start = firstData else { return nil }

        let (points, skipped) = collectPoints(lines[start...], preferredSeparator: nil)
        let xLabel: String, yLabel: String, xUnit: String, yUnit: String
        switch kind {
        case .uvVis:
            xLabel = "λ"; yLabel = "A"; xUnit = "nm"; yUnit = ""
        case .fluorescence:
            xLabel = "λ"; yLabel = "Intensität"; xUnit = "nm"; yUnit = "a.u."
        case .cv, .dpv:
            xLabel = "E"; yLabel = "I"; xUnit = "V"; yUnit = "µA"
        case .generic:
            xLabel = "x"; yLabel = "y"; xUnit = ""; yUnit = ""
        }
        return buildSeries(
            title: stem,
            filePath: filePath,
            kind: kind,
            xLabel: xLabel,
            yLabel: yLabel,
            xUnit: xUnit,
            yUnit: yUnit,
            points: points,
            skipped: skipped,
            metadata: []
        )
    }

    // MARK: - Helpers

    private static func collectPoints(_ slice: ArraySlice<String>, preferredSeparator: Character?) -> ([CGPoint], Int) {
        var points: [CGPoint] = []
        points.reserveCapacity(slice.count)
        var skipped = 0
        for line in slice {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let pt = parsePair(trimmed, preferredSeparator: preferredSeparator) {
                points.append(pt)
            } else {
                skipped += 1
            }
        }
        return (points, skipped)
    }

    private static func parsePair(_ rawLine: String, preferredSeparator: Character? = nil) -> CGPoint? {
        let row = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !row.isEmpty else { return nil }

        let parts: [Substring]
        if let sep = preferredSeparator, row.contains(sep) {
            parts = row.split(separator: sep, omittingEmptySubsequences: false)
        } else if row.contains(";") || row.contains("\t") {
            parts = row.split(omittingEmptySubsequences: false) { $0 == ";" || $0 == "\t" }
        } else if row.filter({ $0 == "," }).count == 1, row.split(whereSeparator: \.isWhitespace).count == 1 || row.contains(", ") {
            parts = row.split(separator: ",", omittingEmptySubsequences: false)
        } else {
            parts = row.split(whereSeparator: \.isWhitespace)
        }

        guard parts.count == 2 else { return nil }
        let xStr = parts[0].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"")))
        let yStr = parts[1].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"")))
        guard !xStr.isEmpty, !yStr.isEmpty,
              let x = parseNumber(xStr), let y = parseNumber(yStr) else {
            return nil
        }
        return CGPoint(x: x, y: y)
    }

    static func parseNumber(_ text: String) -> Double? {
        let token = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: ".")
        guard !token.isEmpty, let value = Double(token), value.isFinite else { return nil }
        return value
    }

    private static func buildSeries(
        title: String,
        filePath: String,
        kind: SpectrumKind,
        xLabel: String,
        yLabel: String,
        xUnit: String,
        yUnit: String,
        points: [CGPoint],
        skipped: Int,
        metadata: [String]
    ) -> SpectrumSeries? {
        guard points.count >= 2 else { return nil }
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        guard minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else { return nil }
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        return SpectrumSeries(
            id: filePath.isEmpty ? UUID().uuidString : filePath,
            title: title,
            filePath: filePath,
            kind: kind,
            xLabel: xLabel,
            yLabel: yLabel,
            xUnit: xUnit,
            yUnit: yUnit,
            points: points,
            skipped: skipped,
            metadata: metadata,
            bounds: bounds
        )
    }

    private static func secondQuotedField(_ line: String) -> String? {
        let cols = line.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
        guard cols.count >= 2 else { return nil }
        let val = cols[1].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"")))
        return val.isEmpty ? nil : val
    }

    private static func splitCSVHeader(_ line: String) -> [String]? {
        let sep: Character = line.contains("\t") ? "\t" : (line.contains(";") ? ";" : ",")
        guard line.contains(sep) else { return nil }
        return line.split(separator: sep, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\""))) }
    }

    private static func isPotentialUnit(_ s: String) -> Bool {
        ["v", "mv", "e", "e/v"].contains(s.lowercased())
    }

    private static func isCurrentUnit(_ s: String) -> Bool {
        ["µa", "μa", "ua", "ma", "na", "a", "pa"].contains(s.lowercased())
    }

    private static func normalizeUnit(_ s: String) -> String {
        switch s.lowercased() {
        case "ua", "μa", "µa": "µA"
        case "ma": "mA"
        case "na": "nA"
        case "pa": "pA"
        case "a": "A"
        case "mv": "mV"
        case "v": "V"
        default: s
        }
    }
}
