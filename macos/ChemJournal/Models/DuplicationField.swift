import Foundation

nonisolated enum DuplicationField: String, CaseIterable {
    case title, summary, marked, tags, stageTitle, source, stageSummary, drawing, reagents, procedure, observation, yield, analyses

    var label: String {
        switch self {
        case .title: String(localized: "Ansatztitel")
        case .summary: String(localized: "Kurze Zusammenfassung")
        case .marked: String(localized: "Sternmarkierung")
        case .tags: String(localized: "Tags")
        case .stageTitle: String(localized: "Stufentitel")
        case .source: String(localized: "Quelle")
        case .stageSummary: String(localized: "Zusammenfassung der Stufe")
        case .drawing: String(localized: "Reaktionsgleichung")
        case .reagents: String(localized: "Ansatzgrößen")
        case .procedure: String(localized: "Vorgehen")
        case .observation: String(localized: "Beobachtung")
        case .yield: String(localized: "Ausbeute")
        case .analyses: String(localized: "Aufreinigung & Analytik")
        }
    }

    var key: String { "duplicateExperiment." + rawValue }
    var defaultValue: Bool { self != .observation && self != .yield && self != .analyses }
    static func selected(in defaults: UserDefaults = .standard) -> Set<Self> {
        Set(allCases.filter { defaults.object(forKey: $0.key) as? Bool ?? $0.defaultValue })
    }
}
