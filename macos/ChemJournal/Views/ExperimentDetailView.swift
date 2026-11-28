import SwiftUI

/// Detailansicht eines Ansatzes mit allen Stufen.
struct DetailView: View {
    @Binding var experiment: Experiment
    @State private var showHistory = false
    @FocusState private var focusedHeader: Int?

    private var hasYields: Bool { experiment.stages.contains { !$0.yieldProducts.isEmpty } }
    @AppStorage("reagents.storageWidth") private var storageWidth = 100.0
    private var contentNeededWidth: CGFloat { max(hasYields ? 960 : 0, experiment.stages.contains(where: \.showsStorageColumn) ? 1040 + storageWidth - 80 : 925) }

    var body: some View {
        GeometryReader { scrollGeo in
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 20) {
                    TextField("Titel des Ansatzes", text: $experiment.title).font(.system(size: 32, weight: .bold)).textFieldStyle(.plain)
                        .focused($focusedHeader, equals: 0)
                        .latexPreview(experiment.title, isEditing: focusedHeader == 0, style: .line(32, bold: true, padding: "0"), boxed: false) { focusedHeader = 0 }
                        .onChange(of: experiment.title) { _, _ in experiment.updatedAt = Date() }
                    TextField("Kurze Zusammenfassung", text: $experiment.summary).font(.title3).foregroundColor(.secondary).textFieldStyle(.plain)
                        .focused($focusedHeader, equals: 1)
                        .latexPreview(experiment.summary, isEditing: focusedHeader == 1, style: .line(15, secondary: true, padding: "0"), boxed: false) { focusedHeader = 1 }
                        .onChange(of: experiment.summary) { _, _ in experiment.updatedAt = Date() }
                    HStack(spacing: 16) {
                        Label(experiment.createdAt.appFormatted(date: .long, time: .omitted), systemImage: "calendar")
                        Button { showHistory = true } label: { Label("Verlauf", systemImage: "clock.arrow.circlepath") }
                            .buttonStyle(.link)
                            .help("Frühere Versionen dieses Ansatzes ansehen und wiederherstellen")
                        MarkButton(isMarked: $experiment.isMarked)
                    }
                    .font(.caption).foregroundColor(.secondary)
                    ExperimentTagBar(experiment: $experiment)
                    Divider().padding(.vertical, 6)
                    ForEach(experiment.stages) { stage in
                        StageView(stage: $experiment.stages.element(stage),
                            onDelete: { experiment.stages.removeAll { $0.id == stage.id } },
                            duplicateAction: {
                                var copy = stage; copy.id = UUID(); copy.title = stage.title + String(localized: " (Kopie)"); copy.createdAt = Date()
                                if let idx = experiment.stages.firstIndex(where: { $0.id == stage.id }) {
                                    experiment.stages.insert(copy, at: experiment.stages.index(after: idx))
                                }
                            })
                    }
                    .onMove { from, to in experiment.stages.move(fromOffsets: from, toOffset: to) }
                    Button(action: { experiment.stages.append(Stage(title: String(localized: "Stufe \(experiment.stages.count + 1)"))) }) {
                        HStack { Image(systemName: "plus.circle.fill"); Text("Neue Stufe hinzufügen") }.font(.headline).foregroundColor(.blue).padding().frame(maxWidth: .infinity).background(Color.blue.opacity(0.1)).cornerRadius(10)
                    }.buttonStyle(.plain).padding(.top, 10)
                }
                .padding(30)
                // Feste Breite statt nur Mindestbreite: Der waagrechte ScrollView schlägt sonst keine Breite vor,
                // breite Bilder (z. B. aus ChemDraw) machen die Seite breiter als das Fenster und der Titel rutscht
                // unter die Symbolleiste.
                .frame(width: max(scrollGeo.size.width, contentNeededWidth), alignment: .leading)
            }
            .modifier(SoftTopScrollEdge())
            // Bis unter die Symbolleiste reichen, damit der Inhalt beim Scrollen weich unter die Leiste gleitet statt an
            // ihrer Unterkante hart abgeschnitten zu werden. Der Inhalt beginnt trotzdem unterhalb der Leiste: oberer
            // Rand = Abstand des sichtbaren Bereichs vom Fensteroberrand (Höhe der Symbolleiste).
            .contentMargins(.top, scrollGeo.frame(in: .global).minY, for: .scrollContent)
            .contentMargins(.top, scrollGeo.frame(in: .global).minY, for: .scrollIndicators)
            .ignoresSafeArea(.container, edges: .top)
            .background(.regularMaterial)
            .sheet(isPresented: $showHistory) { VersionHistoryView(experimentID: experiment.id, currentTitle: experiment.title) }
            .onAppear { updateSnapWidths() }
            .onChange(of: hasYields) { _, _ in updateSnapWidths() }
        }
    }

    private func updateSnapWidths() {
        WindowSnapManager.shared.perfectWidth = 1024
        WindowSnapManager.shared.snapWidths = hasYields ? [1024, 1260] : [1024]
    }
}

/// Inhalt verschwindet beim Scrollen weich unter der Symbolleiste statt an einer harten Kante abgeschnitten zu werden
/// (sonst sieht ein leicht gescrollter Titel aus wie halb abgeschnitten). Ab macOS 26; davor bleibt es wie bisher.
struct SoftTopScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}
