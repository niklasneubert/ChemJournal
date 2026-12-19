import Foundation

// Aufreinigung & Analytik einer Stufe: beliebig viele Einträge, jeder mit einer Methode (NMR, IR, Säule, …), eigenen
// Feldern und verknüpften Dateien. Die Felder stehen als Text in `values` (Schlüssel siehe `AnalysisMethod.fields`),
// so bleibt das Dateiformat stabil, wenn Felder dazukommen.

nonisolated enum AnalysisGroup: String, CaseIterable, Sendable {
    // Reihenfolge wie im Labor: erst aufreinigen, dann analysieren
    case purification, spectroscopy, other

    var title: String {
        switch self {
        case .spectroscopy: String(localized: "Analytik")
        case .purification: String(localized: "Chromatographie & Aufreinigung")
        case .other: String(localized: "Weitere")
        }
    }

    var methods: [AnalysisMethod] { AnalysisMethod.allCases.filter { $0.group == self } }
}

/// Ein Eingabefeld eines Analyse-Formulars.
nonisolated struct AnalysisField: Identifiable, Sendable {
    enum Kind: Sendable {
        case text
        /// Zahl (als Text gespeichert) mit Einheit hinter dem Feld.
        case number(unit: String)
        /// Freitext mit Vorschlägen (z. B. Lösungsmittel); eigene Eingaben sind erlaubt.
        case choice([String])
        /// Wie `choice`, aber mehrere Vorschläge gleichzeitig ("¹H, ¹³C{¹H}"), durch Komma getrennt gespeichert.
        case multiChoice([String])
        /// Mehrzeiliger Text (Signale, Bemerkungen).
        case multiline
    }

    let key: String
    let label: String
    let kind: Kind
    var id: String { key }

    var unit: String? { if case .number(let u) = kind, !u.isEmpty { return u } else { return nil } }
    var isMultiline: Bool { if case .multiline = kind { return true } else { return false } }
}

nonisolated enum AnalysisMethod: String, CaseIterable, Sendable {
    case nmr, ir, uvVis, fluorescence, sternVolmer, ms, gcms, lcms, epr, xrd, column, tlc, gc, recrystallization, distillation, meltingPoint, opticalRotation, other, extraction, hplc, cv

    var group: AnalysisGroup {
        switch self {
        case .nmr, .ir, .uvVis, .fluorescence, .sternVolmer, .ms, .gcms, .lcms, .epr, .xrd: .spectroscopy
        case .column, .recrystallization, .distillation, .extraction: .purification
        case .tlc, .gc, .hplc, .cv: .spectroscopy
        case .meltingPoint, .opticalRotation, .other: .other
        }
    }

    var title: String {
        switch self {
        case .extraction: String(localized: "Flüssig-Flüssig-Extraktion")
        case .cv: String(localized: "Cyclovoltammetrie (CV)")
        case .hplc: "HPLC / UHPLC"
        case .nmr: String(localized: "NMR-Spektroskopie")
        case .ir: String(localized: "IR-Spektroskopie")
        case .fluorescence: String(localized: "Fluoreszenzspektrum")
        case .uvVis: String(localized: "UV/Vis-Spektroskopie")
        case .sternVolmer: String(localized: "Stern-Volmer-Analyse")
        case .ms: String(localized: "Massenspektrometrie")
        case .gcms: "GC-MS"
        case .lcms: "LC-MS"
        case .epr: String(localized: "EPR-Spektroskopie")
        case .xrd: String(localized: "Röntgenbeugung (XRD)")
        case .column: String(localized: "Säulenchromatographie (LC)")
        case .tlc: String(localized: "Dünnschichtchromatographie (DC)")
        case .gc: String(localized: "Gaschromatographie (GC)")
        case .recrystallization: String(localized: "Umkristallisation")
        case .distillation: String(localized: "Destillation")
        case .meltingPoint: String(localized: "Schmelzpunkt")
        case .opticalRotation: String(localized: "Drehwert")
        case .other: String(localized: "Sonstiges")
        }
    }

    /// Kurzer Name für Überschriften und PDF ("Säule" statt "Säulenchromatographie").
    var shortTitle: String {
        switch self {
        case .nmr: "NMR"
        case .ir: "IR"
        case .uvVis: "UV/Vis"
        case .sternVolmer: "Stern-Volmer"
        case .ms: "MS"
        case .gcms: "GC-MS"
        case .lcms: "LC-MS"
        case .epr: "EPR"
        case .xrd: "XRD"
        case .column: String(localized: "Säulenchromatographie (LC)")
        case .tlc: String(localized: "DC")
        case .gc: "GC"
        default: title
        }
    }

    /// Symbol der Methode. Namen mit „method.“ sind eigene Zeichnungen in Assets.xcassets (Säule mit Banden,
    /// DC-Platte, Chromatogramm, Kristalle, Destille, NMR-Multipletts, IR-Banden, UV/Vis-Absorptionsbanden,
    /// Fluoreszenzspektrum mit Stokes-Shift, Stern-Volmer-Gerade, MS-Strichspektrum, EPR-Ableitungssignal,
    /// Bragg-Reflexion, [α] im Drehpfeil); die übrigen sind SF Symbols.
    var symbol: String {
        switch self {
        case .extraction: "drop"
        case .hplc: "method.hplc"
        case .cv: "method.cv"
        case .nmr: "method.nmr"
        case .ir: "method.ir"
        case .fluorescence: "method.fluorescence"
        case .uvVis: "method.uvVis"
        case .sternVolmer: "method.sternVolmer"
        case .ms: "method.ms"
        case .gcms: "method.gcms"
        case .lcms: "method.lcms"
        case .epr: "method.epr"
        case .xrd: "method.xrd"
        case .column: "method.column"
        case .tlc: "method.tlc"
        case .gc: "method.gc"
        case .recrystallization: "method.recrystallization"
        case .distillation: "method.distillation"
        case .meltingPoint: "thermometer.medium"
        case .opticalRotation: "method.opticalRotation"
        case .other: "doc.text"
        }
    }

    /// `true`, wenn `symbol` eine eigene Zeichnung aus den Assets ist (sonst ein SF Symbol).
    var hasCustomSymbol: Bool { symbol.hasPrefix("method.") }

    // MARK: Felder

    static let nmrSolvents = ["CDCl₃", "DMSO-d₆", "CD₃OD", "C₆D₆", "CD₂Cl₂", "Aceton-d₆", "CD₃CN", "D₂O", "THF-d₈", "Toluol-d₈"]
    static let nmrExperiments = ["¹H", "¹³C{¹H}", "¹⁹F", "³¹P{¹H}", "¹¹B", "²⁹Si", "DEPT-135", "COSY", "HSQC", "HMBC", "NOESY"]
    static let namedExperiments: Set<String> = ["DEPT-135", "COSY", "HSQC", "HMBC", "NOESY"]
    static let solvents = ["MeCN", "MeOH", "EtOH", "CH₂Cl₂", "CHCl₃", "THF", "Toluol", "DMSO", "H₂O", "Cyclohexan", "n-Hexan"]

    var fields: [AnalysisField] {
        let existing = originalFields.map { field in
            let label: String
            switch (self, field.key) {
            case (.gc, "purity"), (.gcms, "purity"): label = String(localized: "Reinheit / Umsatz (Altbestand)")
            case (.lcms, "purity"): label = String(localized: "Reinheit (Altbestand)")
            case (.meltingPoint, "found"): label = String(localized: "Schmelzbereich (von–bis)")
            case (.distillation, "boilingPoint"): label = String(localized: "Kopftemperatur / Siedebereich")
            case (.nmr, "frequency"): label = String(localized: "Messfrequenz des beobachteten Kerns")
            case (.column, "rf"): label = String(localized: "Begleit-DC · Rf des Produkts")
            case (.ms, "formula"): label = String(localized: "Formel für berechnetes m/z")
            default: return field
            }
            return AnalysisField(key: field.key, label: label, kind: field.kind)
        }
        return existing + extraFields
    }

    private var originalFields: [AnalysisField] {
        let notes = AnalysisField(key: "notes", label: String(localized: "Bemerkungen"), kind: .multiline)
        switch self {
        case .extraction, .hplc, .cv, .fluorescence: return []
        case .nmr:
            return [
                // Mehrere Kerne, wenn eine verknüpfte Datei mehrere Spektren enthält
                AnalysisField(key: "nucleus", label: String(localized: "Kerne / Experimente"),
                              kind: .multiChoice(Self.nmrExperiments)),
                AnalysisField(key: "frequency", label: String(localized: "Frequenz"), kind: .number(unit: "MHz")),
                AnalysisField(key: "solvent", label: String(localized: "Lösungsmittel"), kind: .choice(Self.nmrSolvents)),
                AnalysisField(key: "sampleMass", label: String(localized: "Probenmasse"), kind: .number(unit: "mg")),
                AnalysisField(key: "temperature", label: String(localized: "Temperatur"), kind: .number(unit: "°C")),
                AnalysisField(key: "data", label: String(localized: "Signale (δ in ppm)"), kind: .multiline),
                AnalysisField(key: "notes", label: String(localized: "Anmerkungen"), kind: .multiline),
            ]
        case .ir:
            return [
                AnalysisField(key: "technique", label: String(localized: "Messmethode"),
                              kind: .choice(["ATR", String(localized: "KBr-Pressling"), "Film", String(localized: "Lösung"), "Nujol"])),
                AnalysisField(key: "data", label: String(localized: "Banden ṽ (cm⁻¹)"), kind: .multiline),
            ]
        case .uvVis:
            return [
                AnalysisField(key: "solvent", label: String(localized: "Lösungsmittel"), kind: .choice(Self.solvents)),
                AnalysisField(key: "concentration", label: String(localized: "Konzentration c"), kind: .number(unit: "mol/L")),
                AnalysisField(key: "pathLength", label: String(localized: "Schichtdicke d"), kind: .number(unit: "cm")),
                AnalysisField(key: "lambdaMax", label: "λmax", kind: .number(unit: "nm")),
                AnalysisField(key: "absorbance", label: String(localized: "Absorbanz A bei λmax"), kind: .number(unit: "")),
                AnalysisField(key: "data", label: String(localized: "Weitere Banden"), kind: .multiline),
            ]
        case .sternVolmer:
            // Löschung der Emission (oder Lebensdauer) eines Fluorophors/Photokatalysators durch steigende
            // Quencherkonzentration; Auswertung I₀/I = 1 + K_SV·[Q] (Gerade durch (0 | 1))
            return [
                AnalysisField(key: "fluorophore", label: String(localized: "Fluorophor / Photokatalysator"), kind: .text),
                AnalysisField(key: "fluorophoreConc", label: String(localized: "c(Fluorophor)"), kind: .number(unit: "µM")),
                AnalysisField(key: "quencher", label: String(localized: "Quencher"), kind: .text),
                AnalysisField(key: "quencherUnit", label: String(localized: "Einheit [Q] in den Messpunkten"),
                              kind: .choice(["mM", "µM", "M"])),
                AnalysisField(key: "solvent", label: String(localized: "Lösungsmittel"), kind: .choice(Self.solvents)),
                AnalysisField(key: "excitation", label: String(localized: "Anregung λex"), kind: .number(unit: "nm")),
                AnalysisField(key: "emission", label: String(localized: "Emission (λem / Bereich)"), kind: .text),
                AnalysisField(key: "observable", label: String(localized: "Messgröße"),
                              kind: .choice([String(localized: "Intensität (integriert)"), String(localized: "Intensität bei λmax"),
                                             String(localized: "Lebensdauer τ")])),
                AnalysisField(key: "degassing", label: String(localized: "Entgasung"),
                              kind: .choice(["Freeze-Pump-Thaw", String(localized: "Ar gespült"), "Glovebox",
                                             String(localized: "nicht entgast")])),
                AnalysisField(key: "temperature", label: String(localized: "Temperatur"), kind: .number(unit: "°C")),
                AnalysisField(key: "tau0", label: String(localized: "Lebensdauer τ₀ (für k_q)"), kind: .number(unit: "ns")),
                AnalysisField(key: "data", label: String(localized: "Messpunkte: [Q] und I (bzw. τ), eine Zeile je Messung, [Q] = 0 → I₀"),
                              kind: .multiline),
                notes,
            ]
        case .ms:
            return [
                AnalysisField(key: "kind", label: String(localized: "Art"), kind: .choice(["HRMS", "LRMS"])),
                AnalysisField(key: "ionization", label: String(localized: "Ionisierung"),
                              kind: .choice(["ESI", "APCI", "EI", "CI", "MALDI", "APPI", "FD"])),
                AnalysisField(key: "polarity", label: String(localized: "Modus"),
                              kind: .choice([String(localized: "positiv"), String(localized: "negativ")])),
                AnalysisField(key: "formula", label: String(localized: "Summenformel"), kind: .text),
                AnalysisField(key: "ion", label: "Ion",
                              kind: .choice(["[M+H]⁺", "[M+Na]⁺", "[M+K]⁺", "[M+NH₄]⁺", "[M]⁺", "[M]⁺•", "[M−H]⁻", "[M+Cl]⁻", "[M+HCOO]⁻"])),
                AnalysisField(key: "mzCalc", label: String(localized: "m/z berechnet"), kind: .number(unit: "")),
                AnalysisField(key: "mzFound", label: String(localized: "m/z gefunden"), kind: .number(unit: "")),
                AnalysisField(key: "data", label: String(localized: "Weitere Signale"), kind: .multiline),
            ]
        case .gcms:
            // Gekoppelt: Trennung wie bei der GC, Detektion im Massenspektrometer
            return [
                AnalysisField(key: "column", label: String(localized: "Säule"), kind: .text),
                AnalysisField(key: "program", label: String(localized: "Temperaturprogramm"), kind: .text),
                AnalysisField(key: "carrier", label: String(localized: "Trägergas / Fluss"), kind: .text),
                AnalysisField(key: "ionization", label: String(localized: "Ionisierung"), kind: .choice(["EI (70 eV)", "CI", "FI"])),
                AnalysisField(key: "massRange", label: String(localized: "Massenbereich m/z"), kind: .text),
                AnalysisField(key: "retention", label: String(localized: "Retentionszeit(en)"), kind: .text),
                AnalysisField(key: "purity", label: String(localized: "Reinheit / Umsatz"), kind: .number(unit: "%")),
                AnalysisField(key: "data", label: String(localized: "m/z (rel. Intensität)"), kind: .multiline),
                notes,
            ]
        case .lcms:
            // Gekoppelt: HPLC/UPLC-Trennung, Detektion im Massenspektrometer (meist ESI)
            return [
                AnalysisField(key: "column", label: String(localized: "Säule"), kind: .text),
                AnalysisField(key: "eluent", label: String(localized: "Eluent / Gradient"), kind: .text),
                AnalysisField(key: "flow", label: String(localized: "Fluss"), kind: .number(unit: "mL/min")),
                AnalysisField(key: "ionization", label: String(localized: "Ionisierung"), kind: .choice(["ESI", "APCI", "APPI"])),
                AnalysisField(key: "polarity", label: String(localized: "Modus"),
                              kind: .choice([String(localized: "positiv"), String(localized: "negativ")])),
                AnalysisField(key: "retention", label: String(localized: "Retentionszeit(en)"), kind: .text),
                AnalysisField(key: "ion", label: "Ion",
                              kind: .choice(["[M+H]⁺", "[M+Na]⁺", "[M+K]⁺", "[M+NH₄]⁺", "[M]⁺", "[M−H]⁻", "[M+Cl]⁻", "[M+HCOO]⁻"])),
                AnalysisField(key: "mzFound", label: String(localized: "m/z gefunden"), kind: .number(unit: "")),
                AnalysisField(key: "purity", label: String(localized: "Reinheit"), kind: .number(unit: "%")),
                AnalysisField(key: "data", label: String(localized: "Weitere Signale"), kind: .multiline),
                notes,
            ]
        case .epr:
            // Angaben wie in Experimentalteilen üblich (CW-EPR: Frequenz, Leistung, Modulation, Temperatur, Probe;
            // Ergebnisse: g-Faktoren und Hyperfeinkopplungen A in MHz mit Kern, IUPAC)
            return [
                AnalysisField(key: "technique", label: String(localized: "Methode"),
                              kind: .choice(["CW-EPR", String(localized: "Puls-EPR (ESE)"), "ENDOR", "HYSCORE", "ESEEM", "DEER/PELDOR",
                                             String(localized: "Spin-Trapping")])),
                AnalysisField(key: "band", label: String(localized: "Frequenzband"),
                              kind: .choice(["X-Band (~9.5 GHz)", "Q-Band (~34 GHz)", "W-Band (~94 GHz)", "S-Band (~3 GHz)", "L-Band (~1 GHz)"])),
                AnalysisField(key: "frequency", label: String(localized: "Mikrowellenfrequenz"), kind: .number(unit: "GHz")),
                AnalysisField(key: "power", label: String(localized: "Mikrowellenleistung"), kind: .number(unit: "mW")),
                AnalysisField(key: "modAmp", label: String(localized: "Modulationsamplitude"), kind: .number(unit: "mT")),
                AnalysisField(key: "modFreq", label: String(localized: "Modulationsfrequenz"), kind: .number(unit: "kHz")),
                AnalysisField(key: "temperature", label: String(localized: "Temperatur"), kind: .number(unit: "K")),
                AnalysisField(key: "sampleState", label: String(localized: "Probenzustand"),
                              kind: .choice([String(localized: "Lösung"), String(localized: "gefrorene Lösung"),
                                             String(localized: "Feststoff/Pulver"), String(localized: "Einkristall")])),
                AnalysisField(key: "solvent", label: String(localized: "Lösungsmittel / Matrix"), kind: .choice(Self.solvents)),
                AnalysisField(key: "concentration", label: String(localized: "Konzentration"), kind: .number(unit: "mM")),
                AnalysisField(key: "field", label: String(localized: "Feldbereich (Mitte / Sweep)"), kind: .text),
                AnalysisField(key: "scans", label: String(localized: "Scans"), kind: .number(unit: "")),
                AnalysisField(key: "gValues", label: String(localized: "g-Faktoren"), kind: .text),
                AnalysisField(key: "hyperfine", label: String(localized: "Hyperfeinkopplung A (MHz, mit Kern)"), kind: .text),
                AnalysisField(key: "zfs", label: String(localized: "Nullfeldaufspaltung D, E"), kind: .text),
                AnalysisField(key: "simulation", label: String(localized: "Simulation"),
                              kind: .choice(["EasySpin", "SimFonia", "Bruker Xenon"])),
                AnalysisField(key: "data", label: String(localized: "Weitere Ergebnisse"), kind: .multiline),
                AnalysisField(key: "notes", label: String(localized: "Anmerkungen"), kind: .multiline),
            ]
        case .xrd:
            return [
                AnalysisField(key: "kind", label: String(localized: "Art"),
                              kind: .choice([String(localized: "Einkristall (SC-XRD)"), String(localized: "Pulver (PXRD)")])),
                AnalysisField(key: "radiation", label: String(localized: "Strahlung"),
                              kind: .choice(["Mo Kα (0.71073 Å)", "Cu Kα (1.54184 Å)", "Ga Kα (1.34139 Å)", "Ag Kα (0.56087 Å)", "Synchrotron"])),
                AnalysisField(key: "temperature", label: String(localized: "Temperatur"), kind: .number(unit: "K")),
                AnalysisField(key: "crystalSystem", label: String(localized: "Kristallsystem"),
                              kind: .choice([String(localized: "triklin"), String(localized: "monoklin"), String(localized: "orthorhombisch"),
                                             String(localized: "tetragonal"), String(localized: "trigonal"), String(localized: "hexagonal"),
                                             String(localized: "kubisch")])),
                AnalysisField(key: "spaceGroup", label: String(localized: "Raumgruppe"), kind: .text),
                AnalysisField(key: "cell", label: String(localized: "Zellparameter"), kind: .text),
                AnalysisField(key: "rFactors", label: "R1 / wR2", kind: .text),
                AnalysisField(key: "ccdc", label: String(localized: "CCDC-Nummer"), kind: .text),
                AnalysisField(key: "twoTheta", label: String(localized: "2θ-Bereich"), kind: .text),
                AnalysisField(key: "crystal", label: String(localized: "Kristall"), kind: .text),
                notes,
            ]
        case .column:
            return [
                AnalysisField(key: "stationaryPhase", label: String(localized: "Stationäre Phase"),
                              kind: .choice([String(localized: "Kieselgel 60 (0,025–0,040 mm)"), String(localized: "Kieselgel 60 (0,040–0,060 mm)"),
                                             String(localized: "Al₂O₃ neutral"), String(localized: "Al₂O₃ basisch"), String(localized: "Al₂O₃ sauer"),
                                             "C18 (Reversed Phase)", "Florisil"])),
                AnalysisField(key: "eluent", label: String(localized: "Eluent"), kind: .text),
                AnalysisField(key: "diameter", label: String(localized: "Säulendurchmesser"), kind: .number(unit: "cm")),
                AnalysisField(key: "columnWeight", label: String(localized: "Säulengewicht"), kind: .number(unit: "g")),
                AnalysisField(key: "height", label: String(localized: "Füllhöhe"), kind: .number(unit: "cm")),
                AnalysisField(key: "crudeMass", label: String(localized: "Rohprodukt"), kind: .number(unit: "mg")),
                AnalysisField(key: "isolatedMass", label: String(localized: "Isoliert"), kind: .number(unit: "mg")),
                AnalysisField(key: "rf", label: String(localized: "Rf (Produkt)"), kind: .text),
                AnalysisField(key: "fractions", label: String(localized: "Produktfraktionen"), kind: .text),
                notes,
            ]
        case .tlc:
            return [
                AnalysisField(key: "eluent", label: String(localized: "Eluent"), kind: .text),
                AnalysisField(key: "detection", label: String(localized: "Detektion"),
                              kind: .multiChoice(["UV 254 nm", "UV 365 nm", "KMnO₄", "Vanillin", String(localized: "Anisaldehyd"), "CAM",
                                             "Ninhydrin", String(localized: "Iod"), String(localized: "Bromkresolgrün")])),
                AnalysisField(key: "rf", label: String(localized: "Rf-Werte"), kind: .text),
                notes,
            ]
        case .gc:
            return [
                AnalysisField(key: "column", label: String(localized: "Säule"), kind: .text),
                AnalysisField(key: "program", label: String(localized: "Temperaturprogramm"), kind: .text),
                AnalysisField(key: "carrier", label: String(localized: "Trägergas / Fluss"), kind: .text),
                AnalysisField(key: "detector", label: String(localized: "Detektor"), kind: .choice(["FID", "MS", String(localized: "WLD (TCD)"), "ECD"])),
                AnalysisField(key: "retention", label: String(localized: "Retentionszeit(en)"), kind: .text),
                AnalysisField(key: "purity", label: String(localized: "Reinheit / Umsatz"), kind: .number(unit: "%")),
                notes,
            ]
        case .recrystallization:
            return [
                AnalysisField(key: "solvent", label: String(localized: "Lösungsmittel"), kind: .choice(Self.solvents)),
                AnalysisField(key: "volume", label: String(localized: "Volumen"), kind: .number(unit: "mL")),
                AnalysisField(key: "crudeMass", label: String(localized: "Rohprodukt"), kind: .number(unit: "mg")),
                AnalysisField(key: "crystalMass", label: String(localized: "Kristalle"), kind: .number(unit: "mg")),
                AnalysisField(key: "conditions", label: String(localized: "Bedingungen"), kind: .text),
                AnalysisField(key: "appearance", label: String(localized: "Aussehen"), kind: .text),
                AnalysisField(key: "meltingPoint", label: String(localized: "Smp."), kind: .number(unit: "°C")),
                notes,
            ]
        case .distillation:
            return [
                AnalysisField(key: "technique", label: String(localized: "Art"),
                              kind: .multiChoice([String(localized: "einfach"), String(localized: "fraktioniert"), String(localized: "Vakuum"),
                                             String(localized: "Kugelrohr"), String(localized: "Wasserdampf")])),
                AnalysisField(key: "pressure", label: String(localized: "Druck"), kind: .number(unit: "mbar")),
                AnalysisField(key: "boilingPoint", label: String(localized: "Siedepunkt (Kopf)"), kind: .number(unit: "°C")),
                AnalysisField(key: "bathTemp", label: String(localized: "Badtemperatur"), kind: .number(unit: "°C")),
                AnalysisField(key: "crudeMass", label: String(localized: "Einsatz"), kind: .number(unit: "mg")),
                AnalysisField(key: "distillateMass", label: String(localized: "Destillat"), kind: .number(unit: "mg")),
                notes,
            ]
        case .meltingPoint:
            return [
                AnalysisField(key: "found", label: String(localized: "Smp. gefunden"), kind: .number(unit: "°C")),
                AnalysisField(key: "literature", label: String(localized: "Smp. Literatur"), kind: .number(unit: "°C")),
                AnalysisField(key: "method", label: String(localized: "Methode"),
                              kind: .choice([String(localized: "Kapillare"), String(localized: "Kofler-Heizbank"), "DSC"])),
                notes,
            ]
        case .opticalRotation:
            // Angabe wie in der Literatur: [α]D²⁰ = +25.3 (c 1.00, CHCl₃); c in g/100 mL, l in dm
            return [
                AnalysisField(key: "measured", label: String(localized: "Gemessener Drehwinkel α"), kind: .number(unit: "°")),
                AnalysisField(key: "specific", label: String(localized: "Spezifischer Drehwert [α] (falls abgelesen)"), kind: .text),
                AnalysisField(key: "wavelength", label: String(localized: "Wellenlänge"),
                              kind: .choice(["589 nm (Na-D)", "578 nm (Hg)", "546 nm (Hg)", "436 nm (Hg)", "405 nm (Hg)", "365 nm (Hg)"])),
                AnalysisField(key: "temperature", label: String(localized: "Temperatur"), kind: .number(unit: "°C")),
                AnalysisField(key: "solvent", label: String(localized: "Lösungsmittel"), kind: .choice(Self.solvents)),
                AnalysisField(key: "concentration", label: String(localized: "Konzentration c"), kind: .number(unit: "g/100 mL")),
                AnalysisField(key: "pathLength", label: String(localized: "Küvettenlänge l"), kind: .number(unit: "dm")),
                AnalysisField(key: "literature", label: String(localized: "Literaturwert [α]"), kind: .text),
                notes,
            ]
        case .other:
            return [
                AnalysisField(key: "title", label: String(localized: "Bezeichnung"), kind: .text),
                AnalysisField(key: "notes", label: String(localized: "Ergebnis / Beschreibung"), kind: .multiline),
            ]
        }
    }

    /// Felder, die ein neuer Eintrag derselben Methode in der Stufe übernimmt (gleiches Lösungsmittel, gleicher Eluent …).
    var inheritedKeys: [String] {
        switch self {
        case .nmr: ["solvent", "sampleMass", "temperature"]
        case .ir: ["technique"]
        case .fluorescence: ["solvent", "excitation", "scanRange", "blank"]
        case .uvVis: ["solvent", "concentration", "pathLength"]
        case .sternVolmer: ["fluorophore", "fluorophoreConc", "quencherUnit", "solvent", "excitation", "emission", "observable",
                            "degassing", "temperature", "tau0"]
        case .ms: ["kind", "ionization", "polarity", "formula"]
        case .gcms: ["column", "program", "carrier", "ionization", "massRange"]
        case .lcms: ["column", "eluent", "flow", "ionization", "polarity"]
        case .epr: ["technique", "band", "frequency", "power", "modAmp", "modFreq", "temperature", "sampleState", "solvent"]
        case .xrd: ["kind", "radiation", "temperature"]
        case .column: ["stationaryPhase", "eluent"]
        case .tlc: ["eluent", "detection"]
        case .gc: ["column", "program", "carrier", "detector"]
        case .recrystallization: ["solvent"]
        case .distillation: ["technique"]
        case .meltingPoint: ["method"]
        case .opticalRotation: ["wavelength", "temperature", "solvent", "pathLength"]
        case .other, .hplc, .extraction: []
        case .cv: ["solvent", "electrolyte", "electrolyteConc", "working", "counter", "reference", "scanRate"]
        }
    }
}

nonisolated extension AnalysisMethod: Codable {
    /// Unbekannte Methoden (aus einer neueren Version) werden zu „Sonstiges“, statt die Datei unlesbar zu machen.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AnalysisMethod(rawValue: raw) ?? .other
    }
}

/// Ein berechneter Wert im Formular ("Δ = −0.9 ppm", "Wiederfindung 72 %").
nonisolated struct AnalysisResult: Hashable, Sendable {
    let label: String
    let value: String
}

/// Ein Eintrag unter „Aufreinigung & Analytik“: eine Messung oder ein Aufreinigungsschritt.
nonisolated struct AnalysisEntry: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var method: AnalysisMethod
    private var unrecognizedMethod: String?
    /// Welche Probe ("Produkt 3", "Rohprodukt").
    var sample: String = ""
    var values: [String: String] = [:]
    var files: [AnalysisFile] = []
    var isExpanded = true
    var createdAt = Date()
    /// Übergeordneter Eintrag derselben Stufe (eingerückt darunter, klappt mit ihm ein). Steht in der Liste direkt
    /// hinter seinem übergeordneten Eintrag bzw. dessen anderen untergeordneten Einträgen.
    var parentID: UUID?

    init(method: AnalysisMethod, sample: String = "", values: [String: String] = [:], files: [AnalysisFile] = []) {
        self.method = method; self.sample = sample; self.values = values; self.files = files
    }

    private enum CodingKeys: String, CodingKey { case id, method, sample, values, files, isExpanded, createdAt, parentID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let name = try c.decodeIfPresent(String.self, forKey: .method) ?? AnalysisMethod.other.rawValue
        let recognized = AnalysisMethod(rawValue: name)
        method = recognized ?? .other
        unrecognizedMethod = recognized == nil ? name : nil
        sample = try c.decodeIfPresent(String.self, forKey: .sample) ?? ""
        values = try c.decodeIfPresent([String: String].self, forKey: .values) ?? [:]
        files = try c.decodeIfPresent([AnalysisFile].self, forKey: .files) ?? []
        isExpanded = try c.decodeIfPresent(Bool.self, forKey: .isExpanded) ?? true
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(method == .other ? unrecognizedMethod ?? method.rawValue : method.rawValue, forKey: .method)
        try c.encode(sample, forKey: .sample)
        try c.encode(values, forKey: .values)
        try c.encode(files, forKey: .files)
        try c.encode(isExpanded, forKey: .isExpanded)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(parentID, forKey: .parentID)
    }

    var additionalStoredFields: [AnalysisField] {
        let known = Set(method.fields.map(\.key))
        return values.keys.filter { !known.contains($0) }.sorted().map {
            AnalysisField(key: $0, label: $0, kind: .multiline)
        }
    }

    /// In display order, a parent must be one of the open ancestors.
    static func normalizedHierarchy(_ list: [AnalysisEntry]) -> [AnalysisEntry] {
        let tree = AnalysisTree(list)
        var result = list
        for i in result.indices { result[i].parentID = tree.parents[result[i].id] }
        return result
    }

    func value(_ key: String) -> String { (values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Mehrfachauswahl aus einem Feld: "¹H, ¹³C{¹H}" → ["¹H", "¹³C{¹H}"].
    static func list(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Überschrift: "¹H-NMR", "HRMS", "Säulenchromatographie", bei „Sonstiges“ die eigene Bezeichnung.
    var heading: String {
        switch method {
        case .nmr:
            // "¹H, ¹³C{¹H}, COSY" → "¹H/¹³C{¹H}-NMR, COSY"
            let nuclei = Self.list(value("nucleus"))
            guard !nuclei.isEmpty else { return "NMR" }
            let oneD = nuclei.filter { !AnalysisMethod.namedExperiments.contains($0) }
            let twoD = nuclei.filter { AnalysisMethod.namedExperiments.contains($0) }
            return ((oneD.isEmpty ? [] : [oneD.joined(separator: "/") + "-NMR"]) + twoD).joined(separator: ", ")
        case .epr:
            // "CW-EPR", "Puls-EPR", "ENDOR" … oder schlicht "EPR"
            let technique = value("technique")
            if technique.isEmpty { return "EPR" }
            return technique.hasPrefix(String(localized: "Puls-EPR")) ? String(localized: "Puls-EPR") : technique
        case .xrd:
            let kind = value("kind").lowercased()
            return kind.contains("pxrd") || kind.contains("pulver") || kind.contains("powder") ? "PXRD"
                : (kind.contains("sc-xrd") || kind.contains("einkristall") || kind.contains("single") ? "SC-XRD" : "XRD")
        case .ms:
            let kind = value("kind")
            return kind.isEmpty ? "MS" : kind
        case .ir, .uvVis, .sternVolmer:
            return method.shortTitle
        case .other:
            let title = value("title")
            return title.isEmpty ? unrecognizedMethod ?? method.title : title
        default:
            return method.title
        }
    }

    // MARK: Berechnungen

    /// Berechnete Werte, sobald die nötigen Felder ausgefüllt sind.
    var results: [AnalysisResult] {
        switch method {
        case .cv: return cvPeakResults
        case .ms:
            guard value("kind").uppercased() == "HRMS", let calc = number("mzCalc"), let found = number("mzFound"), calc > 0, found > 0 else { return [] }
            let ppm = (found - calc) / calc * 1e6
            return [AnalysisResult(label: String(localized: "Massenabweichung"), value: "Δ = \(Self.signed(ppm, digits: 1)) ppm")]
        case .uvVis:
            guard let a = number("absorbance"), let c = number("concentration"), c > 0 else { return [] }
            guard let d = number("pathLength"), d > 0 else { return [] }
            return [AnalysisResult(label: String(localized: "Extinktionskoeffizient"),
                                   value: "ε = \(Self.grouped(a / (c * d))) L·mol⁻¹·cm⁻¹")]
        case .sternVolmer:
            guard let fit = sternVolmerFit else { return [] }
            var r = [AnalysisResult(label: "K_SV", value: Self.sternVolmerConstant(fit.ksvPerMolar)),
                     AnalysisResult(label: "R²", value: fit.r2.map { String(format: "%.4f", $0) } ?? "–")]
            if value("dynamic") == "Bestätigt", let tau0 = number("tau0"), tau0 > 0 {
                r.append(AnalysisResult(label: "k_q", value: Self.scientific(fit.ksvPerMolar / (tau0 * 1e-9)) + " M⁻¹·s⁻¹"))
            }
            return r
        case .column:
            return recovery(from: "crudeMass", to: "isolatedMass")
        case .recrystallization:
            return recovery(from: "crudeMass", to: "crystalMass")
        case .distillation:
            return recovery(from: "crudeMass", to: "distillateMass")
        case .opticalRotation:
            var r: [AnalysisResult] = []
            if value("specific").isEmpty, let computed = computedSpecificRotation {
                r.append(AnalysisResult(label: String(localized: "Spezifischer Drehwert"), value: "[α] = \(Self.rotation(computed))"))
            }
            if value("comparison") == "Bestätigt", let specific = specificRotation, let lit = Self.signedNumber(value("literature")), lit != 0 {
                r.append(AnalysisResult(label: String(localized: "Drehwert relativ zur Referenz"), value: String(format: "%.0f %%", specific / lit * 100)))
            }
            return r
        default:
            return []
        }
    }

    // MARK: Stern-Volmer

    /// Ein Messpunkt: Quencherkonzentration (in der Einheit des Eintrags) und Intensität bzw. Lebensdauer.
    struct SternVolmerPoint: Hashable, Sendable {
        let concentration: Double
        let signal: Double
    }

    /// Ergebnis der Ausgleichsgeraden y = 1 + K·[Q] mit y = I₀/I (bzw. τ₀/τ).
    struct SternVolmerFit: Hashable, Sendable {
        /// Punkte als ([Q] in Eintragseinheit, I₀/I).
        let ratios: [(x: Double, y: Double)]
        /// K_SV in der Eintragseinheit⁻¹ (z. B. mM⁻¹).
        let ksv: Double
        let ksvPerMolar: Double
        let r2: Double?
        let i0: Double
        static func == (a: Self, b: Self) -> Bool { a.ksv == b.ksv && a.r2 == b.r2 && a.i0 == b.i0 && a.ratios.count == b.ratios.count }
        func hash(into h: inout Hasher) { h.combine(ksv); h.combine(r2); h.combine(i0) }
    }

    /// Einheit von [Q] in den Messpunkten (Standard mM) und ihr Faktor zu mol/L.
    var quencherUnit: (name: String, toMolar: Double) {
        switch value("quencherUnit") {
        case "µM", "μM", "uM": ("µM", 1e-6)
        case "M": ("M", 1)
        default: ("mM", 1e-3)
        }
    }

    /// Messpunkte aus dem Feld „data“: je Zeile zwei Zahlen, getrennt durch Tab, Leerzeichen oder Semikolon
    /// (dann ist Komma Dezimalzeichen); ohne diese Trenner wird am Komma getrennt ("1.5,2300"). Zeilen ohne zwei
    /// Zahlen (Überschriften, Kommentare) werden übersprungen.
    var sternVolmerPoints: [SternVolmerPoint] {
        value("data").components(separatedBy: .newlines).compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return nil }
            let usesSeparators = t.contains(where: { $0 == "\t" || $0 == " " || $0 == ";" })
            let parts = (usesSeparators
                ? t.split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == ";" }).map { $0.replacingOccurrences(of: ",", with: ".") }
                : t.split(separator: ",").map(String.init))
            let nums = parts.compactMap { Double($0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")) }
            guard parts.count == 2, nums.count == 2, nums.allSatisfy(\.isFinite), nums[0] >= 0, nums[1] > 0 else { return nil }
            return SternVolmerPoint(concentration: nums[0], signal: nums[1])
        }
    }

    /// Ausgleichsgerade durch (0 | 1). I₀ ist der Mittelwert aller Punkte mit [Q] = 0; braucht I₀ und mindestens
    /// einen Punkt mit [Q] > 0.
    var sternVolmerFit: SternVolmerFit? {
        guard ["", "mM", "M", "µM", "μM", "uM"].contains(value("quencherUnit")) else { return nil }
        let pts = sternVolmerPoints
        let blanks = pts.filter { $0.concentration == 0 }.map(\.signal)
        guard !blanks.isEmpty else { return nil }
        let i0 = blanks.reduce(0, +) / Double(blanks.count)
        let ratios = pts.map { (x: $0.concentration, y: i0 / $0.signal) }
        let quenched = ratios.filter { $0.x > 0 }
        guard !quenched.isEmpty else { return nil }
        let ksv = quenched.reduce(0) { $0 + $1.x * ($1.y - 1) } / quenched.reduce(0) { $0 + $1.x * $1.x }
        guard ratios.allSatisfy({ $0.y.isFinite }), ksv.isFinite, (ksv / quencherUnit.toMolar).isFinite else { return nil }
        let mean = ratios.reduce(0) { $0 + $1.y } / Double(ratios.count)
        let ssRes = ratios.reduce(0) { $0 + pow($1.y - (1 + ksv * $1.x), 2) }
        let ssTot = ratios.reduce(0) { $0 + pow($1.y - mean, 2) }
        let r2 = ssTot > 0 ? 1 - ssRes / ssTot : nil
        return SternVolmerFit(ratios: ratios, ksv: ksv, ksvPerMolar: ksv / quencherUnit.toMolar, r2: r2, i0: i0)
    }

    /// "134 M⁻¹ (0.134 mM⁻¹)"
    static func sternVolmerConstant(_ perMolar: Double) -> String {
        func sig(_ v: Double) -> String {
            let f = NumberFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.usesSignificantDigits = true; f.maximumSignificantDigits = 3
            f.usesGroupingSeparator = false
            return f.string(from: NSNumber(value: v)) ?? String(v)
        }
        let molar = abs(perMolar) >= 1e5 || (abs(perMolar) < 0.01 && perMolar != 0) ? scientific(perMolar) : sig(perMolar)
        return "\(molar) M⁻¹ (\(sig(perMolar / 1000)) mM⁻¹)"
    }

    /// "1.23 × 10⁹"
    static func scientific(_ v: Double) -> String {
        guard v != 0, v.isFinite else { return "0" }
        let exp = Int(floor(log10(abs(v))))
        let mantissa = v / pow(10, Double(exp))
        let sup: [Character: Character] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "-": "⁻"]
        return String(format: "%.2f", mantissa).replacingOccurrences(of: "-", with: "−") + " × 10" + String(String(exp).compactMap { sup[$0] })
    }

    // MARK: Drehwert

    /// [α] = 100 · α / (l · c) mit c in g/100 mL und l in dm (ohne Angabe 1 dm).
    private var computedSpecificRotation: Double? {
        guard let alpha = Self.signedNumber(value("measured")), let c = number("concentration"), c > 0 else { return nil }
        guard let l = number("pathLength"), l > 0 else { return nil }
        return 100 * alpha / (l * c)
    }

    /// Abgelesener Wert, sonst der berechnete.
    private var specificRotation: Double? { Self.signedNumber(value("specific")) ?? computedSpecificRotation }

    /// Zahl mit Vorzeichen, auch "+25.3", "−12,4°".
    static func signedNumber(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "+", with: "")
            .replacingOccurrences(of: "°", with: "").replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let number = Double(t), number.isFinite else { return nil }
        return number
    }

    /// "+25.3", "−4.12": immer mit Vorzeichen, bei kleinen Werten zwei Nachkommastellen.
    static func rotation(_ v: Double) -> String { signed(v, digits: abs(v) < 10 ? 2 : 1) }

    /// "[α]D²⁰" – D für die Natrium-D-Linie, sonst die Wellenlänge tiefgestellt; die Temperatur hochgestellt.
    var rotationSymbol: String {
        let sub: [Character: Character] = ["0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉"]
        let sup: [Character: Character] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "-": "⁻", ".": "·"]
        let wl = value("wavelength")
        let nm = String(wl.prefix { $0.isNumber })
        let lambda = nm == "589" || wl.contains("D") ? "D" : String(nm.compactMap { sub[$0] })
        let temp = String(value("temperature").compactMap { sup[$0] })
        return "[α]" + lambda + temp
    }

    private func recovery(from crudeKey: String, to productKey: String) -> [AnalysisResult] {
        guard let crude = number(crudeKey), let product = number(productKey), crude > 0 else { return [] }
        return [AnalysisResult(label: String(localized: "Wiederfindung"), value: String(format: "%.0f %%", product / crude * 100))]
    }

    private func number(_ key: String) -> Double? {
        let v = value(key).replacingOccurrences(of: ",", with: ".")
        guard !v.isEmpty else { return nil }
        if let d = parseDecimal(v), d.isFinite { return d }
        guard let number = Double(v), number.isFinite else { return nil }
        return number
    }

    private static func signed(_ v: Double, digits: Int) -> String {
        let s = String(format: "%.\(digits)f", abs(v))
        return v < 0 ? "−" + s : (v > 0 ? "+" + s : s)
    }

    private static func grouped(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.numberStyle = .decimal
        f.maximumSignificantDigits = 3
        f.usesSignificantDigits = true
        return f.string(from: NSNumber(value: v))?.replacingOccurrences(of: ".", with: " ") ?? String(v)
    }

    // MARK: Zusammenfassung (eingeklappte Karte, PDF)

    /// Eine Zeile wie in einer Experimentalbeschreibung: "¹H-NMR (400 MHz, CDCl₃, 12 mg): δ = 7.26 (d, 2H)".
    var summary: String { summary(uvVisConcentrationUnit: QuantityKind.concentration.baseUnit) }

    /// Wie `summary`, stellt aber die UV/Vis-Konzentration (gespeichert in mol/L) in der gewählten Anzeigeeinheit dar.
    func summary(uvVisConcentrationUnit: DisplayUnit) -> String {
        func join(_ parts: [String]) -> String { parts.filter { !$0.isEmpty }.joined(separator: ", ") }
        func paren(_ parts: [String]) -> String { let j = join(parts); return j.isEmpty ? "" : " (\(j))" }
        func with(_ key: String, _ unit: String) -> String { let v = value(key); return v.isEmpty ? "" : "\(v) \(unit)" }
        let data = value("data")
        let notes = value("notes")
        var line: String
        switch method {
        case .nmr:
            let temp = value("temperature")
            line = heading + paren([with("frequency", "MHz"), value("solvent"), with("sampleMass", "mg"), temp.isEmpty ? "" : "\(temp) °C"])
            if !data.isEmpty { line += ": " + (data.hasPrefix("δ") ? data : "δ = " + data) }
        case .ir:
            line = "IR" + paren([value("technique")])
            if !data.isEmpty { line += ": " + (data.hasPrefix("ṽ") ? data : "ṽ = " + data) + (data.contains("cm") ? "" : " cm⁻¹") }
        case .uvVis:
            let c = value("concentration")
            let cDisplay = c.isEmpty ? "" : QuantityConversion.display(c, in: uvVisConcentrationUnit, kind: .concentration)
            let cText = cDisplay.isEmpty ? "" : "c = \(cDisplay) \(uvVisConcentrationUnit.symbol)"
            line = "UV/Vis" + paren([value("solvent"), cText, with("pathLength", "cm")])
            var parts: [String] = []
            if !value("lambdaMax").isEmpty {
                let eps = results.first.map { " (\($0.value))" } ?? ""
                parts.append("λmax = \(value("lambdaMax")) nm\(eps)")
            }
            if !data.isEmpty { parts.append(data) }
            if !parts.isEmpty { line += ": " + parts.joined(separator: "; ") }
        case .ms:
            line = heading + paren([value("ionization"), value("polarity")])
            var parts: [String] = []
            let ion = value("ion"), formula = value("formula")
            if !value("mzCalc").isEmpty || !value("mzFound").isEmpty {
                var s = "m/z"
                if !ion.isEmpty { s += " \(ion)" }
                if !value("mzCalc").isEmpty {
                    s += String(localized: " ber.") + (formula.isEmpty ? "" : String(localized: " für \(formula)")) + ": \(value("mzCalc"))"
                }
                if !value("mzFound").isEmpty { s += (value("mzCalc").isEmpty ? ": " : ", ") + String(localized: "gef.: ") + value("mzFound") }
                if let r = results.first { s += " (\(r.value))" }
                parts.append(s)
            } else if !formula.isEmpty {
                parts.append(formula)
            }
            if !data.isEmpty { parts.append(data) }
            if !parts.isEmpty { line += ": " + parts.joined(separator: "; ") }
        case .sternVolmer:
            // "Stern-Volmer (5CzBN, 15 µM, MeCN, λex = 427 nm, Freeze-Pump-Thaw, 20 °C): Quencher Salz 1;
            //  I₀/I, 8 Punkte bis 10 mM; K_SV = 134 M⁻¹ (0.134 mM⁻¹), R² = 0.9981"
            let ex = value("excitation"), temp = value("temperature")
            line = heading + paren([value("fluorophore"), with("fluorophoreConc", "µM"), value("solvent"),
                                    ex.isEmpty ? "" : "λex = \(ex) nm", value("emission").isEmpty ? "" : "λem \(value("emission"))",
                                    value("degassing"), temp.isEmpty ? "" : "\(temp) °C"])
            var parts: [String] = []
            if !value("quencher").isEmpty { parts.append(String(localized: "Quencher \(value("quencher"))")) }
            let pts = sternVolmerPoints
            if !pts.isEmpty, ["", "mM", "M", "µM", "μM", "uM"].contains(value("quencherUnit")) {
                let isLifetime = value("observable").contains("τ")
                let maxC = pts.map(\.concentration).max() ?? 0
                let maxText = String(format: "%g", maxC)
                parts.append((isLifetime ? "τ₀/τ" : "I₀/I") + String(localized: ", \(pts.count) Punkte bis \(maxText) \(quencherUnit.name)"))
            }
            let r = results
            if !r.isEmpty { parts.append(r.map { "\($0.label) = \($0.value)" }.joined(separator: ", ")) }
            if !parts.isEmpty { line += ": " + parts.joined(separator: "; ") }
        case .opticalRotation:
            // "Drehwert: [α]D²⁰ = +25.3 (c 1.00, CHCl₃); Literatur: +26.0; optische Reinheit 97 %"
            line = heading
            var parts: [String] = []
            if let specific = specificRotation {
                let given = value("specific")
                let shown = given.isEmpty ? Self.rotation(specific) : given
                let cond = [value("concentration").isEmpty ? "" : "c \(value("concentration"))", value("solvent")].filter { !$0.isEmpty }
                parts.append("\(rotationSymbol) = \(shown)" + (cond.isEmpty ? "" : " (\(cond.joined(separator: ", ")))"))
            } else if !value("measured").isEmpty {
                parts.append("α = \(value("measured"))°")
            }
            if !value("literature").isEmpty { parts.append(String(localized: "Literatur: \(value("literature"))")) }
            if let purity = results.first(where: { $0.label == String(localized: "Drehwert relativ zur Referenz") }) {
                parts.append(String(localized: "Drehwertverhältnis \(purity.value)"))
            }
            if !parts.isEmpty { line += ": " + parts.joined(separator: "; ") }
        case .epr:
            // "CW-EPR (X-Band, 9.48 GHz, 2 mW, Mod. 0.2 mT/100 kHz, 77 K, gefrorene Lösung, Toluol, 1 mM): g = 2.0034; A(¹⁴N) = 42 MHz"
            let band = value("band").components(separatedBy: " (").first ?? ""
            var modulation = value("modAmp").isEmpty ? "" : String(localized: "Mod. \(value("modAmp")) mT")
            if !value("modFreq").isEmpty { modulation += (modulation.isEmpty ? String(localized: "Mod. ") : "/") + "\(value("modFreq")) kHz" }
            let scans = value("scans")
            line = heading + paren([band, with("frequency", "GHz"), with("power", "mW"), modulation, with("temperature", "K"),
                                    value("sampleState"), value("solvent"), with("concentration", "mM"),
                                    scans.isEmpty ? "" : String(localized: "\(scans) Scans")])
            var parts: [String] = []
            let g = value("gValues"), a = value("hyperfine"), zfs = value("zfs")
            if !g.isEmpty { parts.append(g.lowercased().hasPrefix("g") ? g : "g = " + g) }
            if !a.isEmpty { parts.append(a.hasPrefix("A") ? a : "A = " + a) }
            if !zfs.isEmpty { parts.append(zfs.hasPrefix("D") ? zfs : "D, E = " + zfs) }
            if !value("field").isEmpty { parts.append(String(localized: "Feld \(value("field"))")) }
            if !data.isEmpty { parts.append(data) }
            if !value("simulation").isEmpty { parts.append(String(localized: "Simulation: \(value("simulation"))")) }
            if !parts.isEmpty { line += ": " + parts.joined(separator: "; ") }
        default:
            // Übrige Methoden: alle ausgefüllten Felder als "Bezeichnung Wert Einheit", Bemerkungen am Ende
            let skip: Set<String> = method == .other ? ["title", "notes"] : (method == .cv ? ["trace", "notes"] : ["notes"])
            let parts = method.fields.filter { !skip.contains($0.key) && !value($0.key).isEmpty }.map { f -> String in
                let v = value(f.key)
                return "\(f.label) \(v)\(f.unit.map { " \($0)" } ?? "")"
            } + results.map { "\($0.label) \($0.value)" }
            line = heading + (parts.isEmpty ? "" : ": " + parts.joined(separator: ", "))
        }
        if [.nmr, .ms, .ir, .uvVis, .sternVolmer, .opticalRotation, .epr].contains(method) {
            let extra = method.extraFields.filter { !value($0.key).isEmpty }.map { field in
                field.label + " " + value(field.key) + (field.unit.map { " " + $0 } ?? "")
            }
            if !extra.isEmpty { line += ". " + extra.joined(separator: ", ") }
        }
        for field in additionalStoredFields where !value(field.key).isEmpty {
            line += ". " + field.label + " " + value(field.key)
        }
        if !notes.isEmpty, method != .other { line += ". " + notes }
        if method == .other, !notes.isEmpty { line += ": " + notes }
        return line
    }

    /// Volltext für die Suche.
    var searchText: String {
        ([method.title, heading, sample] + values.values + files.flatMap { [$0.description, ($0.filePath as NSString).lastPathComponent] })
            .joined(separator: " ")
    }

    // MARK: Übernahme alter Dateien

    /// Ordnet eine früher verknüpfte Datei anhand von Beschreibung und Dateiname einer Methode zu.
    static func migrated(from file: AnalysisFile) -> AnalysisEntry {
        let text = (file.description + " " + (file.filePath as NSString).lastPathComponent).lowercased()
        func has(_ words: [String]) -> Bool {
            words.contains { w in text.range(of: "(^|[^a-z0-9])" + NSRegularExpression.escapedPattern(for: w) + "([^a-z]|$)", options: .regularExpression) != nil }
        }
        var entry: AnalysisEntry
        if has(["nmr", "1h", "13c", "19f", "31p", "11b", "cosy", "hsqc", "hmbc", "noesy", "fid"]) {
            entry = AnalysisEntry(method: .nmr)
            if has(["13c"]) { entry.values["nucleus"] = "¹³C{¹H}" }
            else if has(["19f"]) { entry.values["nucleus"] = "¹⁹F" }
            else if has(["31p"]) { entry.values["nucleus"] = "³¹P{¹H}" }
            else if has(["11b"]) { entry.values["nucleus"] = "¹¹B" }
            else if has(["cosy"]) { entry.values["nucleus"] = "COSY" }
            else if has(["hsqc"]) { entry.values["nucleus"] = "HSQC" }
            else if has(["hmbc"]) { entry.values["nucleus"] = "HMBC" }
            else if has(["noesy"]) { entry.values["nucleus"] = "NOESY" }
            else if has(["1h"]) { entry.values["nucleus"] = "¹H" }
        } else if has(["stern-volmer", "sternvolmer", "stern_volmer"]) {
            entry = AnalysisEntry(method: .sternVolmer)
        } else if has(["gcms", "gc-ms"]) {
            entry = AnalysisEntry(method: .gcms)
        } else if has(["lcms", "lc-ms", "hplc-ms", "uplc-ms"]) {
            entry = AnalysisEntry(method: .lcms)
        } else if has(["hplc", "uhplc", "uplc"]) {
            entry = AnalysisEntry(method: .hplc)
        } else if has(["cyclovoltammetrie", "zyklovoltammetrie", "cyclic voltammetry", "cv"]) {
            entry = AnalysisEntry(method: .cv)
        } else if has(["hrms", "ms", "esi", "maldi", "apci", "masse", "mass"]) {
            entry = AnalysisEntry(method: .ms)
            if has(["hrms"]) { entry.values["kind"] = "HRMS" }
        } else if has(["ir", "ftir", "atr"]) {
            entry = AnalysisEntry(method: .ir)
        } else if has(["uv", "uvvis", "uv-vis", "absorption"]) {
            entry = AnalysisEntry(method: .uvVis)
        } else if has(["gc"]) {
            entry = AnalysisEntry(method: .gc)
        } else if has(["dc", "tlc"]) {
            entry = AnalysisEntry(method: .tlc)
        } else {
            entry = AnalysisEntry(method: .other)
        }
        entry.files = [file]
        return entry
    }
}
