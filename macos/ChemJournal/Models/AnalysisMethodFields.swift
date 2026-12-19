import Foundation

nonisolated extension AnalysisMethod {
    var extraFields: [AnalysisField] {
        func field(_ key: String, _ label: String.LocalizationValue, _ kind: AnalysisField.Kind = .text) -> AnalysisField {
            AnalysisField(key: key, label: String(localized: label), kind: kind)
        }
        let quantitation = [
            field("areaPercent", "Peakflächenanteil", .number(unit: "%")),
            field("assay", "Kalibrierter Gehalt (Basis angeben)", .number(unit: "%")),
            field("conversion", "Bestimmter Umsatz", .number(unit: "%")),
            field("quantBasis", "Auswertung / Standard / Bezugspeak")
        ]
        switch self {
        case .gc, .gcms, .lcms: return quantitation
        case .nmr: return [field("reference", "Referenz für δ", .choice(["Restlösungsmittel", "TMS", "DSS"])),
                           field("frequencyMap", "Weitere Kernfrequenzen (Kern und MHz)")]
        case .ir: return [field("resolution", "Auflösung", .number(unit: "cm⁻¹"))]
        case .fluorescence:
            return [
                field("solvent", "Lösungsmittel", .choice(Self.solvents)),
                field("concentration", "Konzentration c", .number(unit: "µM")),
                field("excitation", "Anregung λex", .number(unit: "nm")),
                field("emissionMax", "Emissionsmaximum λem,max", .number(unit: "nm")),
                field("scanRange", "Emissionsbereich (nm)"),
                field("intensity", "Fluoreszenzintensität (a.u.)"),
                field("blank", "Blindprobe / Referenz"),
                field("notes", "Bemerkungen", .multiline)
            ]
        case .uvVis: return [field("blank", "Blindprobe / Referenz")]
        case .sternVolmer: return [field("dynamic", "Dynamische Löschung vorausgesetzt", .choice(["Bestätigt", "Ungeklärt"]))]
        case .ms: return []
        case .epr: return [field("pulse", "Pulssequenz / Pulsabstände"), field("trap", "Spin-Fänger")]
        case .xrd: return [field("phase", "Phasenzuordnung / Referenzmuster"), field("step", "Schrittweite in 2θ", .number(unit: "°")),
                           field("wavelength", "Verwendete Wellenlänge", .number(unit: "Å"))]
        case .column: return [field("loading", "Probenauftrag", .choice(["Trockenauftrag", "Lösungsauftrag"]))]
        case .tlc: return [field("layer", "Schicht / Trägermaterial", .choice(["Kieselgel F₂₅₄", "Aluminiumoxid", "RP-18"])),
                           field("lanes", "Spurenbelegung / Vergleichsprobe")]
        case .recrystallization: return [field("motherLiquor", "Verbleib der Mutterlauge")]
        case .distillation: return [field("cut", "Fraktion / Vorlage")]
        case .meltingPoint: return [field("decomposition", "Beobachtung beim Erwärmen", .choice(["Zersetzung", "Sublimation", "Farbänderung"])),
                                    field("citation", "Literaturquelle")]
        case .opticalRotation: return [field("comparison", "Referenzbedingungen vergleichbar", .choice(["Bestätigt", "Ungeklärt"])),
                                       field("citation", "Quelle / Referenzbedingungen")]
        case .cv: return Self.cvFields
        case .other: return []
        case .extraction:
            return [field("phases", "Phasensystem / Lösungsmittel"), field("cycles", "Anzahl und Volumen je Extraktion"),
                    field("retained", "Weiterverwendete Phase", .choice(["Organische Phase", "Wässrige Phase", "Beide getrennt"])),
                    field("washes", "Waschschritte", .multiline), field("drying", "Trocknung / Filtration"), field("notes", "Beobachtungen", .multiline)]
        case .hplc:
            return [field("column", "Säule / Abmessungen"), field("eluent", "Mobile Phasen / Gradient"),
                    field("detector", "Detektor", .choice(["UV", "DAD", "FLD", "RI", "ELSD", "CAD"])),
                    field("wavelength", "Detektionswellenlänge", .number(unit: "nm")), field("retention", "Peak und Retentionszeit (min)"),
                    field("flow", "Fluss", .number(unit: "mL/min")), field("temperature", "Säulentemperatur", .number(unit: "°C"))] + quantitation
        }
    }

    /// Optional conditions and interpretation fields, still available for each entry.
    var detailKeys: Set<String> {
        switch self {
        case .nmr: ["sampleMass", "temperature", "notes", "reference", "frequencyMap"]
        case .ir: ["resolution"]
        case .fluorescence: ["scanRange", "intensity", "blank", "notes"]
        case .uvVis: ["blank", "data"]
        case .sternVolmer: ["degassing", "temperature", "tau0", "dynamic", "fluorophoreConc", "notes"]
        case .ms: ["data"]
        case .gc, .gcms, .lcms, .hplc: ["program", "carrier", "massRange", "temperature", "flow", "notes", "purity", "conversion", "assay", "quantBasis"]
        case .epr: ["band", "power", "modAmp", "modFreq", "scans", "zfs", "simulation", "field", "concentration", "notes", "data"]
        case .xrd: ["cell", "rFactors", "ccdc", "crystalSystem", "temperature", "step", "notes"]
        case .column: ["diameter", "columnWeight", "height", "rf", "loading", "notes"]
        case .tlc: ["layer", "notes"]
        case .recrystallization: ["meltingPoint", "motherLiquor", "notes"]
        case .distillation: ["bathTemp", "notes"]
        case .meltingPoint: ["citation", "literature", "notes"]
        case .opticalRotation: ["comparison", "citation", "literature", "notes"]
        case .cv: ["temperature", "electrodeArea", "atmosphere", "compensation", "instrument", "internalStandard", "cycle", "notes"]
        case .other: []
        case .extraction: ["drying", "notes"]
        }
    }
}

nonisolated extension AnalysisEntry {
    func isDetail(_ key: String) -> Bool { method.detailKeys.contains(key) }

    func includesField(_ field: AnalysisField) -> Bool {
        let key = field.key
        // Previously recorded values remain accessible even after a method option changes.
        if !value(key).isEmpty { return true }
        if method == .column, key == "height" { return false }
        if ["gc", "gcms", "lcms"].contains(method.rawValue), key == "purity" { return false }
        if method == .ms, value("kind") == "LRMS", key == "mzCalc" { return false }
        if method == .nmr, key == "frequencyMap" { return Self.list(value("nucleus")).count > 1 }
        if method == .xrd {
            if key == "wavelength" { return value("radiation") == "Synchrotron" }
            if heading == "PXRD", ["crystal", "rFactors", "ccdc"].contains(key) { return false }
            if heading == "SC-XRD", ["phase", "step", "twoTheta"].contains(key) { return false }
        }
        if method == .epr {
            let technique = value("technique")
            if key == "pulse" { return !["", "CW-EPR", "Spin-Trapping"].contains(technique) }
            if key == "trap" { return technique == "Spin-Trapping" }
            if ["modAmp", "modFreq"].contains(key) { return ["", "CW-EPR", "Spin-Trapping"].contains(technique) }
        }
        if method == .hplc, key == "wavelength" { return ["UV", "DAD", "FLD"].contains(value("detector")) }
        return true
    }

    var inputHint: String? {
        switch method {
        case .gc, .gcms, .lcms, .hplc:
            return "Peakflächenanteil und Umsatz getrennt erfassen. Für einen bestimmten Umsatz die Auswertungsmethode unter „Weitere Angaben“ dokumentieren."
        case .uvVis where results.isEmpty && !value("absorbance").isEmpty:
            return "Für ε werden die Absorbanz sowie eine positive Konzentration und Schichtdicke benötigt."
        case .sternVolmer:
            let lines = value("data").split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let skipped = lines.count - sternVolmerPoints.count
            let status = skipped > 0 ? " · \(skipped) Zeile(n) nicht als Messpunkt gelesen" : ""
            let unit = value("quencherUnit")
            if !["", "mM", "µM", "μM", "uM", "M"].contains(unit) { return "Einheit für den Fit auswählen: µM, mM oder M." }
            return "\(sternVolmerPoints.count) Messpunkte\(status). Fit durch (0 | 1), mit Nullprobe und mindestens einer positiven Konzentration. Einheit: \(quencherUnit.name)."
        case .opticalRotation: return "Für die Berechnung [α] werden α, c und l benötigt. Ein direkt abgelesener spezifischer Drehwert hat Vorrang."
        default: return nil
        }
    }
}
