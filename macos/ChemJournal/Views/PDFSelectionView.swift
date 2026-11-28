import SwiftUI

struct PDFExportItem: Identifiable {
    let project: String
    let experiment: Experiment
    var id: UUID { experiment.id }
}

struct PDFSelectionView: View {
    let projects: [Project]
    let export: ([PDFExportItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var order: [UUID] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Gemeinsame PDF").font(.title2.bold())
            Text("Klicke die Ansätze in der gewünschten Reihenfolge an. Die Zahl zeigt ihre Position in der PDF.")
                .foregroundStyle(.secondary)
            List {
                ForEach(projects) { project in
                    Section(project.title) {
                        ForEach(project.experiments) { experiment in
                            Toggle(isOn: Binding(get: { order.contains(experiment.id) }, set: { selected in
                                order.removeAll { $0 == experiment.id }
                                if selected { order.append(experiment.id) }
                            })) {
                                HStack {
                                    Text(experiment.title.isEmpty ? String(localized: "Unbenannter Ansatz") : plainLaTeX(experiment.title))
                                    if experiment.isMarked { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                                    Spacer()
                                    if let i = order.firstIndex(of: experiment.id) { Text("\(i + 1)").monospacedDigit() }
                                }
                            }.toggleStyle(.checkbox)
                        }
                    }
                }
            }
            HStack {
                Button("Markierte Ansätze übernehmen") {
                    order = projects.flatMap(\.experiments).filter(\.isMarked).map(\.id)
                }.disabled(!projects.contains { $0.experiments.contains(where: \.isMarked) })
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                Button("Exportieren …") {
                    let items = projects.flatMap { project in project.experiments.map { PDFExportItem(project: project.title, experiment: $0) } }
                    let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    export(order.compactMap { byID[$0] })
                }.keyboardShortcut(.defaultAction).disabled(order.isEmpty)
            }
        }
        .padding(20).frame(minWidth: 520, minHeight: 400)
    }
}
