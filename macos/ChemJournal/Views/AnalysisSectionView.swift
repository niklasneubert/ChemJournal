import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// „Aufreinigung & Analytik“ einer Stufe: beliebig viele Einträge (NMR, IR, MS, Säule, Umkristallisation …), jeder mit
/// eigenem Formular und verknüpften Dateien.
struct AnalysisSectionView: View {
    @Binding var entries: [AnalysisEntry]
    @State private var cardFrames: [UUID: CGRect] = [:]
    @State private var drag: AnalysisCardDrag?
    @State private var drop: AnalysisCardDrag.Drop?
    @State private var horizontalSteps = 0
    @State private var pointer = AnalysisDragPointer()

    var body: some View {
        let tree = AnalysisTree(entries)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Aufreinigung & Analytik").font(.headline)
                Spacer()
                if !entries.isEmpty { addMenu }
            }
            if entries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Messung oder Aufreinigungsschritt hinzufügen:").font(.callout).foregroundStyle(.secondary)
                    ForEach(AnalysisGroup.allCases, id: \.self) { group in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(group.title).font(.caption).foregroundStyle(.secondary).frame(width: 190, alignment: .leading)
                            FlowLayout(spacing: 6) {
                                ForEach(group.methods, id: \.self) { method in
                                    Button { add(method) } label: { MethodBadge(method: method) }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            ForEach(entries) { entry in
                if tree.visible.contains(entry.id) {
                AnalysisEntryCard(entry: $entries.element(entry),
                                  onDuplicate: { duplicate(entry.id) },
                                  onMove: { move(entry.id, by: $0) },
                                  onDelete: { delete(entry.id) },
                                  canMoveUp: tree.sibling(of: entry.id, offset: -1) != nil,
                                  canMoveDown: tree.sibling(of: entry.id, offset: 1) != nil,
                                  isDragging: drag?.id == entry.id,
                                  childCount: entries.filter { $0.parentID == entry.id }.count,
                                  nestTargets: nestTargets(for: entry, tree: tree),
                                  onNest: { nest(entry.id, under: $0) },
                                  onUnnest: { unnest(entry.id) },
                                  onReorderDrag: { updateDrag(entry.id, value: $0, tree: tree) },
                                  onReorderEnd: { finishDrag(entry.id, value: $0) },
                                  onReorderCancel: { if drag?.id == entry.id { clearDrag() } })
                    .overlay {
                        if drop?.parent == entry.id {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.leading, CGFloat(min(tree.depth[entry.id] ?? 0, 12)) * AnalysisCardDrag.indent)
                    .overlay(alignment: drop?.markerAtTop == true ? .topLeading : .bottomLeading) {
                        if let drop, drop.marker == entry.id {
                            Capsule().fill(Color.accentColor).frame(height: 3)
                                .padding(.leading, CGFloat(min(drop.depth, 12)) * AnalysisCardDrag.indent)
                                .offset(y: drop.markerAtTop ? -6 : 6)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: AnalysisCardFrameKey.self,
                                               value: [entry.id: geo.frame(in: .named(Self.space))])
                    })
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let drag, let index = tree.index[drag.id] {
                AnalysisDragLabel(pointer: pointer, entry: entries[index])
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(AnalysisCardFrameKey.self) { cardFrames = $0 }
        .padding(12).background(Color(NSColor.textBackgroundColor).opacity(0.5)).cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.2), lineWidth: 1))
    }

    private var addMenu: some View {
        Menu {
            ForEach(AnalysisGroup.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(group.methods, id: \.self) { method in
                        Button { add(method) } label: { Label { Text(method.title) } icon: { method.image } }
                    }
                }
            }
        } label: {
            Label("Hinzufügen", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Weitere Messung oder Aufreinigung zu dieser Stufe hinzufügen")
    }

    /// Neuer, leerer Eintrag am Ende.
    private func add(_ method: AnalysisMethod) {
        withAnimation(.easeOut(duration: 0.15)) { entries.append(AnalysisEntry(method: method)) }
    }

    private func duplicate(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        var copy = entries[i]
        copy.id = UUID(); copy.createdAt = Date(); copy.files = copy.files.map { var f = $0; f.id = UUID(); return f }
        // Kopie eines übergeordneten Eintrags hinter seine untergeordneten Einträge (ohne diese mitzukopieren)
        entries.insert(copy, at: AnalysisTree(entries).range(at: i).upperBound)
        entries = AnalysisEntry.normalizedHierarchy(entries)
    }

    /// Löschen; untergeordnete Einträge bleiben als Einträge oberster Ebene erhalten.
    private func delete(_ id: UUID) {
        withAnimation(.easeOut(duration: 0.15)) {
            let parent = entries.first { $0.id == id }?.parentID
            for k in entries.indices where entries[k].parentID == id { entries[k].parentID = parent }
            entries.removeAll { $0.id == id }
        }
    }

    // MARK: Unterordnen

    private func nestTargets(for entry: AnalysisEntry, tree: AnalysisTree) -> [(id: UUID, title: String)] {
        guard let index = tree.index[entry.id] else { return [] }
        let subtree = tree.range(at: index)
        return entries.enumerated().compactMap { i, target in
            guard !subtree.contains(i), target.id != entry.parentID else { return nil }
            let sample = target.sample.trimmingCharacters(in: .whitespaces)
            return (target.id, sample.isEmpty ? target.heading : "\(target.heading) – \(sample)")
        }
    }

    private func nest(_ id: UUID, under parent: UUID) {
        withAnimation { entries = AnalysisTree(entries).placing(id, relativeTo: parent, position: .child) }
    }

    private func unnest(_ id: UUID) {
        let tree = AnalysisTree(entries)
        guard let parent = tree.parents[id] else { return }
        withAnimation { entries = tree.placing(id, relativeTo: parent, position: .after) }
    }

    static let space = "analysisSection"

    private func updateDrag(_ id: UUID, value: DragGesture.Value, tree: AnalysisTree) {
        if drag?.id != id {
            drag = AnalysisCardDrag(id: id, tree: tree, frames: cardFrames)
            horizontalSteps = 0
        }
        guard let drag else { return }
        pointer.location = value.location
        let steps = AnalysisCardDrag.steps(for: value.translation.width, previous: horizontalSteps)
        let target = drag.destination(y: value.location.y, dy: value.translation.height, steps: steps)
        if steps != horizontalSteps { horizontalSteps = steps }
        if target != drop { drop = target }
    }

    private func finishDrag(_ id: UUID, value: DragGesture.Value) {
        defer { clearDrag() }
        guard let drag, drag.id == id else { return }
        let steps = AnalysisCardDrag.steps(for: value.translation.width, previous: horizontalSteps)
        let target = drag.destination(y: value.location.y, dy: value.translation.height, steps: steps)
        let result = drag.applying(target, to: entries)
        if result != entries { withAnimation(.easeOut(duration: 0.16)) { entries = result } }
    }

    private func clearDrag() {
        drag = nil
        drop = nil
        horizontalSteps = 0
    }

    private func move(_ id: UUID, by offset: Int) {
        let tree = AnalysisTree(entries)
        guard let sibling = tree.sibling(of: id, offset: offset) else { return }
        withAnimation { entries = tree.placing(id, relativeTo: sibling, position: offset > 0 ? .after : .before) }
    }
}

/// Only the floating label redraws between changes of the drop target.
@Observable private final class AnalysisDragPointer {
    var location = CGPoint.zero
}

private struct AnalysisDragLabel: View {
    let pointer: AnalysisDragPointer
    let entry: AnalysisEntry

    var body: some View {
        HStack(spacing: 5) {
            MethodIcon(method: entry.method)
            Text(verbatim: entry.sample.isEmpty ? entry.heading : "\(entry.heading) · \(entry.sample)")
                .lineLimit(1)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
        .fixedSize().offset(x: pointer.location.x + 12, y: pointer.location.y + 8)
    }
}

private struct AnalysisCardFrameKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// Symbol einer Methode in fester Größe – eigene Zeichnungen und SF Symbols gleich groß.
struct MethodIcon: View {
    let method: AnalysisMethod
    var size: CGFloat = 15
    var body: some View {
        method.image.resizable().scaledToFit().frame(width: size, height: size)
    }
}

extension AnalysisMethod {
    /// Bild des Symbols in natürlicher Größe (z. B. für Menüs).
    var image: Image { hasCustomSymbol ? Image(symbol) : Image(systemName: symbol) }
}

/// Farbiges Symbol mit Methodenname (für die Schnellauswahl).
private struct MethodBadge: View {
    let method: AnalysisMethod
    var body: some View {
        Label { Text(method.title) } icon: { MethodIcon(method: method, size: 13) }
            .font(.caption).fontWeight(.medium)
            .foregroundStyle(method.tint)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(method.tint.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
    }
}

extension AnalysisMethod {
    var tint: Color {
        switch group {
        case .spectroscopy: .blue
        case .purification: .green
        case .other: .gray
        }
    }
}

/// Karte eines Eintrags: Kopf (Methode, Probe, Aktionen), Formular der Methode, berechnete Werte, Dateien.
struct AnalysisEntryCard: View {
    @Binding var entry: AnalysisEntry
    /// Gerade bearbeitetes Feld ("sample" oder Feldschlüssel) – dort zeigt die Formel-Vorschau den Quelltext.
    @FocusState private var focusedKey: String?
    var onDuplicate: () -> Void
    var onMove: (Int) -> Void
    var onDelete: () -> Void
    var canMoveUp: Bool
    var canMoveDown: Bool
    var isDragging = false
    var childCount = 0
    var nestTargets: [(id: UUID, title: String)] = []
    var onNest: (UUID) -> Void = { _ in }
    var onUnnest: () -> Void = {}
    var onReorderDrag: (DragGesture.Value) -> Void = { _ in }
    var onReorderEnd: (DragGesture.Value) -> Void = { _ in }
    var onReorderCancel: () -> Void = {}
    @GestureState private var handleActive = false
    @State private var isDropTarget = false
    @State private var isHoveringHandle = false
    // Anzeigeeinheit für UV/Vis-Konzentration (gespeichert wird immer in mol/L)
    @AppStorage("unit.uvVis.concentration") private var uvVisConcentrationUnit = "mol/L"
    @State private var concentrationEditBuffer = UnitEditBuffer<String>()
    @State private var loadedSpectra: [SpectrumSeries] = []
    @State private var loadedSpectraSignature = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if entry.isExpanded {
                form
                if !entry.results.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(entry.results, id: \.self) { r in
                            Label("\(r.label): \(r.value)", systemImage: "function")
                                .font(.caption).foregroundStyle(entry.method.tint)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(entry.method.tint.opacity(0.1), in: Capsule())
                        }
                    }
                }
                if entry.method == .sternVolmer, let fit = entry.sternVolmerFit {
                    SternVolmerChartView(fit: fit, unit: entry.quencherUnit.name,
                                         isLifetime: entry.value("observable").contains("τ"), tint: entry.method.tint)
                }
                if !loadedSpectra.isEmpty {
                    SpectrumChartView(series: loadedSpectra, tint: entry.method.tint)
                }
                if entry.method == .cv { CyclicVoltammogramView(raw: entry.value("trace")) }
                files
            } else {
                let summaryText = entry.summary(uvVisConcentrationUnit: currentConcentrationUnit)
                LaTeXText(text: summaryText) {
                    Text(verbatim: summaryText).font(.callout).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                }
            }
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) { reorderHandle }
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(isDropTarget ? Color.accentColor : Color.gray.opacity(0.2), style: StrokeStyle(lineWidth: isDropTarget ? 2 : 1, dash: isDropTarget ? [6] : [])))
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTarget) { providers in linkDroppedFiles(providers) }
        .opacity(isDragging ? 0.72 : 1)
        .onChange(of: focusedKey) { _, _ in concentrationEditBuffer = UnitEditBuffer() }
        .onChange(of: uvVisConcentrationUnit) { _, _ in concentrationEditBuffer = UnitEditBuffer() }
        .task(id: spectraTaskKey) { reloadSpectraIfNeeded() }
    }

    /// Farbstreifen (blau = Spektroskopie, grün = Aufreinigung) – zugleich Griff zum Verschieben der Karte.
    private var reorderHandle: some View {
        let active = isHoveringHandle || isDragging
        return ZStack(alignment: .leading) {
            Color.clear.frame(width: 10)
            UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8)
                .fill(entry.method.tint.opacity(active ? 0.95 : 0.7))
                .frame(width: active ? 6 : 3)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { inside in
            isHoveringHandle = inside
            if !isDragging { (inside ? NSCursor.openHand : NSCursor.arrow).set() }
        }
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(AnalysisSectionView.space))
            .updating($handleActive) { _, active, _ in active = true }
            .onChanged { value in
                NSCursor.closedHand.set()
                onReorderDrag(value)
            }
            .onEnded { value in
                onReorderEnd(value)
                (isHoveringHandle ? NSCursor.openHand : NSCursor.arrow).set()
            })
        .onChange(of: handleActive) { _, active in
            if !active { onReorderCancel() }
        }
        .onDisappear { onReorderCancel() }
        .animation(.easeOut(duration: 0.12), value: active)
        .help("Gedrückt halten und ziehen, um die Reihenfolge zu ändern – nach rechts ziehen ordnet unter, nach links löst heraus")
        .accessibilityLabel("Eintrag verschieben")
    }

    // MARK: Kopf

    private var header: some View {
        HStack(spacing: 8) {
            Button { withAnimation(.easeOut(duration: 0.15)) { entry.isExpanded.toggle() } } label: {
                Image(systemName: "chevron.right").rotationEffect(.degrees(entry.isExpanded ? 90 : 0))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 14)
            }
            .buttonStyle(.plain)
            .help(entry.isExpanded ? "Einklappen" : "Aufklappen")
            MethodIcon(method: entry.method, size: 15).foregroundStyle(entry.method.tint)
            Text(verbatim: entry.heading).font(.subheadline.weight(.semibold))
            TextField("Probe", text: $entry.sample)
                .textFieldStyle(.plain).font(.subheadline).foregroundStyle(.secondary)
                .focused($focusedKey, equals: "sample")
                .latexPreview(entry.sample, isEditing: focusedKey == "sample", style: .line(12, secondary: true, padding: "0"), boxed: false) { focusedKey = "sample" }
                .frame(minWidth: 120, maxWidth: 260)
            Spacer()
            if !entry.isExpanded, childCount > 0 {
                Label("\(childCount)", systemImage: "list.bullet.indent").font(.caption).foregroundStyle(.secondary)
                    .help("Untergeordnete Einträge (eingeklappt)")
            }
            if !entry.isExpanded, !entry.files.isEmpty {
                Label("\(entry.files.count)", systemImage: "paperclip").font(.caption).foregroundStyle(.secondary)
                    .help("Verknüpfte Dateien")
            }
            Menu {
                Button("Duplizieren", action: onDuplicate)
                Button("Nach oben") { onMove(-1) }.disabled(!canMoveUp)
                Button("Nach unten") { onMove(1) }.disabled(!canMoveDown)
                if entry.parentID != nil {
                    Button("Herauslösen", action: onUnnest)
                }
                if !nestTargets.isEmpty {
                    Menu("Unterordnen unter") {
                        ForEach(nestTargets, id: \.id) { t in Button(t.title) { onNest(t.id) } }
                    }
                }
                Divider()
                Button("Zusammenfassung kopieren") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.summary(uvVisConcentrationUnit: currentConcentrationUnit), forType: .string)
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Weitere Aktionen")
            Button(action: onDelete) { Image(systemName: "trash").foregroundStyle(.red) }
                .buttonStyle(.plain)
                .help("Eintrag entfernen (⌘Z macht es rückgängig)")
        }
    }

    // MARK: Formular

    @State private var showsDetails = false
    private var form: some View {
        let fields = entry.method.fields.filter { entry.includesField($0) }
        let details = fields.filter { entry.isDetail($0.key) } + entry.additionalStoredFields
        return VStack(alignment: .leading, spacing: 12) {
            fieldGroup(fields.filter { !entry.isDetail($0.key) })
            if let hint = entry.inputHint {
                Label { Text(verbatim: hint) } icon: { Image(systemName: "info.circle") }
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !details.isEmpty {
                let filled = details.filter { !entry.value($0.key).isEmpty }.count
                DisclosureGroup(isExpanded: $showsDetails) {
                    fieldGroup(details).padding(.top, 6)
                } label: {
                    Text(filled == 0 ? "Weitere Angaben" : "Weitere Angaben (\(filled) ausgefüllt)")
                        .font(.subheadline)
                }.disclosureGroupStyle(FullRowDisclosure())
            }
        }
    }

    private func fieldGroup(_ fields: [AnalysisField]) -> some View {
        return VStack(alignment: .leading, spacing: 10) {
            let short = fields.filter { !$0.isMultiline }
            if !short.isEmpty {
                // Feste Zellbreite, umbrechend: gleichmäßige Spalten ohne Lazy-Grid (das baut Zellen erst beim Sichtbarwerden)
                FlowLayout(spacing: 12) {
                    ForEach(short) { field in fieldCell(field).frame(width: 230, alignment: .leading) }
                }
            }
            ForEach(fields.filter(\.isMultiline)) { field in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: field.label).font(.caption).foregroundStyle(.secondary)
                    // Mit Formel-Vorschau wie bei Vorgehen/Beobachtung (LaTeX: $…$, \ce{…})
                    if entry.method == .cv, field.key == "trace" {
                        TextEditor(text: value(field.key)).font(.system(.body, design: .monospaced))
                            .frame(height: 84).accessibilityLabel(field.label)
                    } else {
                        LaTeXEditorView(title: nil, text: value(field.key), minHeight: 44)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func fieldCell(_ field: AnalysisField) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: field.label).font(.caption).foregroundStyle(.secondary)
            if ["quencherUnit", "comparison", "dynamic"].contains(field.key), case .choice(let options) = field.kind {
                let raw = value(field.key).wrappedValue
                Picker(field.label, selection: value(field.key)) {
                    Text(field.key == "quencherUnit" ? "mM (Standard)" : "Offen").tag("")
                    if !raw.isEmpty && !options.contains(raw) { Text(verbatim: raw).tag(raw) }
                    ForEach(options, id: \.self) { Text(LocalizedStringKey($0)).tag($0) }
                }.labelsHidden()
            } else {
                HStack(spacing: 4) {
                    let binding = fieldTextBinding(for: field)
                    // Leerer Platzhalter: ohne ihn zeigt macOS die Feldbezeichnung grau im Feld
                    TextField(text: binding, prompt: Text(verbatim: "")) { Text(verbatim: field.label) }
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedKey, equals: field.key)
                        .latexPreview(binding.wrappedValue, isEditing: focusedKey == field.key) { focusedKey = field.key }
                    // Vorschläge oder Einheit in gleich breitem Platz, damit die Eingabefelder bündig sind
                    let accessoryWidth: CGFloat = isUVVisConcentration(field) || (field.unit?.count ?? 0) > 4 ? 72 : 44
                    fieldAccessory(field).frame(width: accessoryWidth, alignment: .leading)
                }
            }
        }
    }

    private var currentConcentrationUnit: DisplayUnit {
        QuantityKind.concentration.unit(uvVisConcentrationUnit)
    }

    private func isUVVisConcentration(_ field: AnalysisField) -> Bool {
        entry.method == .uvVis && field.key == "concentration"
    }

    private func fieldTextBinding(for field: AnalysisField) -> Binding<String> {
        guard isUVVisConcentration(field) else { return value(field.key) }
        return unitBinding(value(field.key), field: field.key, unit: currentConcentrationUnit,
                           kind: .concentration, buffer: $concentrationEditBuffer)
    }

    @ViewBuilder
    private func fieldAccessory(_ field: AnalysisField) -> some View {
        if isUVVisConcentration(field) {
            let current = currentConcentrationUnit
            Menu {
                ForEach(QuantityKind.concentration.units, id: \.symbol) { unit in
                    Button { uvVisConcentrationUnit = unit.symbol } label: {
                        if unit == current { Label(unit.symbol, systemImage: "checkmark") } else { Text(verbatim: unit.symbol) }
                    }
                }
            } label: {
                Text(verbatim: current.symbol).font(.callout).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .help("Klicken, um die Einheit der Konzentration zu wechseln")
        } else if case .multiChoice(let options) = field.kind {
            MultiChoiceButton(options: options, text: value(field.key))
        } else if case .choice(let options) = field.kind {
            Menu {
                ForEach(options, id: \.self) { option in
                    Button { value(field.key).wrappedValue = option } label: {
                        if value(field.key).wrappedValue == option { Label(option, systemImage: "checkmark") } else { Text(verbatim: option) }
                    }
                }
            } label: { Image(systemName: "chevron.down") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Vorschläge – eigene Eingabe ist auch möglich")
        } else if let unit = field.unit {
            Text(verbatim: unit).font(.callout).foregroundStyle(.secondary).fixedSize()
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private func value(_ key: String) -> Binding<String> {
        Binding(get: { entry.values[key] ?? "" },
                set: { entry.values[key] = $0.isEmpty ? nil : $0 })
    }

    // MARK: Dateien

    private var files: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entry.files) { file in
                AnalysisFileRow(
                    file: $entry.files.element(file),
                    isSpectrumPlotted: loadedSpectra.contains(where: { $0.filePath == file.filePath })
                ) { entry.files.removeAll { $0.id == file.id } }
            }
            Button(action: chooseFiles) {
                Label(attachButtonTitle, systemImage: "paperclip")
                    .font(.subheadline)
            }
            .buttonStyle(.borderless)
            .help(attachButtonHelp)
        }
    }

    private var supportsFilePlotting: Bool {
        SpectrumFileParser.preferredKind(for: entry.method) != nil
    }

    private var spectraTaskKey: String {
        guard entry.isExpanded, supportsFilePlotting else { return "" }
        let paths = entry.files.map(\.filePath).joined(separator: "\n")
        return "\(entry.method.rawValue)|\(paths)"
    }

    private func reloadSpectraIfNeeded() {
        guard supportsFilePlotting else {
            loadedSpectra = []
            loadedSpectraSignature = ""
            return
        }
        let fm = FileManager.default
        let candidates = entry.files.map(\.filePath).filter { SpectrumFileParser.isSupportedFile($0) }
        let sig = candidates.map { path in
            let mtime = (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(path):\(mtime)"
        }.joined(separator: "|")
        guard sig != loadedSpectraSignature else { return }
        loadedSpectraSignature = sig
        let preferred = SpectrumFileParser.preferredKind(for: entry.method)
        loadedSpectra = candidates.compactMap { SpectrumFileParser.load(filePath: $0, preferredKind: preferred) }
    }

    private var attachButtonTitle: String {
        switch entry.method {
        case .nmr: String(localized: "NMR-Daten verknüpfen")
        case .uvVis, .fluorescence: String(localized: "Messdatei (.txt / .csv) verknüpfen")
        case .cv: String(localized: "CV- / DPV-Datei (.txt / .csv) verknüpfen")
        default: String(localized: "Datei verknüpfen")
        }
    }

    private var attachButtonHelp: String {
        switch entry.method {
        case .uvVis, .fluorescence, .cv:
            String(localized: "Messdatei (.txt / .csv) verknüpfen oder auf die Karte ziehen – wird automatisch geplottet")
        default:
            String(localized: "Spektrum, Rohdaten oder Ordner verknüpfen – oder Dateien auf die Karte ziehen")
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        // NMR-Rohdaten (Bruker, Varian) sind Ordner
        panel.canChooseDirectories = true
        panel.message = String(localized: "Dateien oder Ordner zu „\(entry.heading)“ verknüpfen")
        if panel.runModal() == .OK { link(panel.urls) }
    }

    private func link(_ urls: [URL]) {
        for url in urls where !entry.files.contains(where: { $0.filePath == url.path }) {
            entry.files.append(AnalysisFile(filePath: url.path))
        }
    }

    private func linkDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        let binding = $entry
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if !binding.wrappedValue.files.contains(where: { $0.filePath == url.path }) {
                        binding.wrappedValue.files.append(AnalysisFile(filePath: url.path))
                    }
                }
            }
        }
        return accepted
    }
}

/// Mehrfachauswahl (z. B. NMR-Kerne): Häkchen in einem kleinen Fenster, das Feld bleibt frei editierbar.
private struct MultiChoiceButton: View {
    let options: [String]
    @Binding var text: String
    @State private var show = false

    private var selected: [String] { AnalysisEntry.list(text) }

    var body: some View {
        Button { show = true } label: { Image(systemName: "chevron.down") }
            .buttonStyle(.borderless)
            .help("Mehrere Angaben kombinieren")
            .popover(isPresented: $show, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mehrfachauswahl möglich").font(.caption).foregroundStyle(.secondary)
                    ForEach(options, id: \.self) { option in
                        Toggle(isOn: Binding(get: { selected.contains(option) }, set: { set(option, $0) })) {
                            Text(verbatim: option)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .padding(12)
            }
    }

    /// Hält die Reihenfolge der Vorschläge ein; eigene Einträge bleiben hinten erhalten.
    private func set(_ option: String, _ on: Bool) {
        var current = selected
        if on { if !current.contains(option) { current.append(option) } } else { current.removeAll { $0 == option } }
        let known = options.filter { current.contains($0) }
        let custom = current.filter { !options.contains($0) }
        text = (known + custom).joined(separator: ", ")
    }
}

/// Eine verknüpfte Datei: Name, Beschreibung, Öffnen, im Finder zeigen, entfernen.
private struct AnalysisFileRow: View {
    @Binding var file: AnalysisFile
    var isSpectrumPlotted = false
    var onRemove: () -> Void

    private var exists: Bool { FileManager.default.fileExists(atPath: file.filePath) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: !exists ? "exclamationmark.triangle.fill" : (isSpectrumPlotted ? "waveform.path.ecg" : "doc.text.fill"))
                .foregroundStyle(!exists ? Color.orange : (isSpectrumPlotted ? Color.accentColor : Color.secondary))
                .help(exists ? file.filePath : String(localized: "Datei nicht gefunden: \(file.filePath)"))
            Text(verbatim: (file.filePath as NSString).lastPathComponent)
                .lineLimit(1).truncationMode(.middle).frame(width: 170, alignment: .leading)
                .help(file.filePath)
            TextField("Beschreibung …", text: $file.description).textFieldStyle(.roundedBorder)
                .onChange(of: file.description) { _, newV in let f = applySmartFormatting(to: newV); if f != newV { file.description = f } }
            Button("Öffnen") { NSWorkspace.shared.open(URL(fileURLWithPath: file.filePath)) }
                .buttonStyle(.bordered).disabled(!exists)
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.filePath)]) } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless).disabled(!exists).help("Im Finder zeigen")
            Button(action: onRemove) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("Verknüpfung entfernen (die Datei bleibt erhalten)")
        }
        .padding(6)
        .background(Color(NSColor.textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
    }
}
