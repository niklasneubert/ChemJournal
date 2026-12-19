import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFExportItem: Identifiable {
    let project: String
    let experiment: Experiment
    var id: UUID { experiment.id }
}

/// Hilfsfunktion zum Verschieben eines Elements innerhalb einer geordneten Liste (Drag & Slide).
enum PDFReorderHelper {
    static func move(_ items: inout [UUID], dragging: UUID, onto target: UUID) -> Bool {
        guard dragging != target,
              let fromIndex = items.firstIndex(of: dragging),
              let toIndex = items.firstIndex(of: target) else { return false }
        items.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex)
        return true
    }
}

/// Zeigt ausgewählte Ansätze als echte Mini-PDF-Vorschaukarten, die sich per Drag & Slide umsortieren lassen.
struct PDFReorderPreviewView: View {
    let onExport: ([PDFExportItem], [UUID: Data]) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var orderedItems: [PDFExportItem]
    @State private var renderedPDFs: [UUID: Data] = [:]
    @State private var thumbnails: [UUID: (image: NSImage, pageCount: Int)] = [:]
    @State private var failedIDs: Set<UUID> = []
    @State private var draggingID: UUID?

    init(items: [PDFExportItem], onExport: @escaping ([PDFExportItem], [UUID: Data]) -> Void) {
        self._orderedItems = State(initialValue: items)
        self.onExport = onExport
    }

    private var totalPages: Int {
        orderedItems.reduce(0) { $0 + (thumbnails[$1.id]?.pageCount ?? 0) }
    }

    private var pendingCount: Int {
        orderedItems.filter { renderedPDFs[$0.id] == nil && !failedIDs.contains($0.id) }.count
    }

    private let columns = [GridItem(.adaptive(minimum: 155, maximum: 195), spacing: 16)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("PDF-Vorschau & Reihenfolge").font(.title2.bold())
                    Text("Ziehe die Mini-Vorschauen per Drag & Drop, um die Reihenfolge im gemeinsamen PDF anzupassen.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if pendingCount > 0 {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Vorschau (\(orderedItems.count - pendingCount)/\(orderedItems.count)) …")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            Divider()

            if orderedItems.isEmpty {
                ContentUnavailableView("Keine Ansätze ausgewählt", systemImage: "doc.richtext", description: Text("Schließe dieses Fenster und wähle mindestens einen Ansatz aus."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(orderedItems.enumerated()), id: \.element.id) { index, item in
                            PDFPreviewCard(
                                item: item,
                                position: index + 1,
                                totalCount: orderedItems.count,
                                thumbnail: thumbnails[item.id],
                                failed: failedIDs.contains(item.id),
                                isDragging: draggingID == item.id,
                                onMoveLeft: index > 0 ? {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                        orderedItems.swapAt(index, index - 1)
                                    }
                                } : nil,
                                onMoveRight: index < orderedItems.count - 1 ? {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                        orderedItems.swapAt(index, index + 1)
                                    }
                                } : nil,
                                onRemove: {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        orderedItems.removeAll { $0.id == item.id }
                                    }
                                }
                            )
                            .onDrag {
                                draggingID = item.id
                                return NSItemProvider(object: item.id.uuidString as NSString)
                            }
                            .onDrop(of: [.text], delegate: PDFPreviewCardDropDelegate(
                                targetID: item.id,
                                orderedItems: $orderedItems,
                                draggingID: $draggingID
                            ))
                        }
                    }
                    .padding(14)
                }
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1))
                .onDrop(of: [.text], isTargeted: nil) { _ in
                    draggingID = nil
                    return false
                }
            }

            Divider()

            HStack {
                let summary = totalPages > 0
                    ? "\(orderedItems.count) Ansätze · \(totalPages) \(totalPages == 1 ? "Seite" : "Seiten")"
                    : "\(orderedItems.count) Ansätze"
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                Button {
                    let items = orderedItems
                    let cache = renderedPDFs
                    dismiss()
                    onExport(items, cache)
                } label: {
                    Label("Als PDF exportieren …", systemImage: "square.and.arrow.up.on.square")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(orderedItems.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 740, minHeight: 440, idealHeight: 520)
        .task {
            await renderPreviewsSequentially()
        }
    }

    private func renderPreviewsSequentially() async {
        let initialItems = orderedItems
        for item in initialItems {
            if Task.isCancelled { return }
            do {
                let data = try await PDFManager.shared.renderItemPDF(item)
                guard !Task.isCancelled else { return }
                renderedPDFs[item.id] = data
                if let thumb = PDFManager.previewThumbnail(for: data) {
                    thumbnails[item.id] = thumb
                }
            } catch {
                failedIDs.insert(item.id)
            }
        }
    }
}

private struct PDFPreviewCard: View {
    let item: PDFExportItem
    let position: Int
    let totalCount: Int
    let thumbnail: (image: NSImage, pageCount: Int)?
    let failed: Bool
    let isDragging: Bool
    let onMoveLeft: (() -> Void)?
    let onMoveRight: (() -> Void)?
    let onRemove: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white)
                    .shadow(color: .black.opacity(isDragging ? 0.32 : 0.14), radius: isDragging ? 8 : 3, y: isDragging ? 4 : 2)

                if let thumbnail {
                    Image(nsImage: thumbnail.image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else if failed {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title3)
                            .foregroundStyle(.orange)
                        Text("Fehler")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Lädt …")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                // Positions-Badge oben links
                VStack {
                    HStack {
                        Text("\(position)")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(Color.accentColor, in: Circle())
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        Spacer()
                        if isHovering {
                            Button(action: onRemove) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.callout)
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, Color.black.opacity(0.65))
                            }
                            .buttonStyle(.plain)
                            .help("Aus Export entfernen")
                        }
                    }
                    Spacer()
                    if let thumbnail {
                        HStack {
                            Spacer()
                            Text("\(thumbnail.pageCount) S.")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.65), in: Capsule())
                        }
                    }
                }
                .padding(6)
            }
            .aspectRatio(210.0 / 297.0, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isDragging ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isDragging ? 2 : 1)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.experiment.title.isEmpty ? String(localized: "Unbenannter Ansatz") : plainLaTeX(item.experiment.title))
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text(item.project.isEmpty ? " " : item.project)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if totalCount > 1 {
                        Button(action: { onMoveLeft?() }) {
                            Image(systemName: "chevron.left").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(onMoveLeft == nil ? Color.secondary.opacity(0.35) : Color.secondary)
                        .disabled(onMoveLeft == nil)
                        .help("Nach vorne verschieben")
                        Button(action: { onMoveRight?() }) {
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(onMoveRight == nil ? Color.secondary.opacity(0.35) : Color.secondary)
                        .disabled(onMoveRight == nil)
                        .help("Nach hinten verschieben")
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isHovering ? Color.accentColor.opacity(0.08) : Color.clear)
        )
        .opacity(isDragging ? 0.55 : 1.0)
        .scaleEffect(isDragging ? 0.97 : 1.0)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

private struct PDFPreviewCardDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var orderedItems: [PDFExportItem]
    @Binding var draggingID: UUID?

    func dropEntered(info: DropInfo) {
        guard let dragging = draggingID else { return }
        var ids = orderedItems.map(\.id)
        guard PDFReorderHelper.move(&ids, dragging: dragging, onto: targetID),
              let fromIndex = orderedItems.firstIndex(where: { $0.id == dragging }),
              let toIndex = orderedItems.firstIndex(where: { $0.id == targetID }) else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
            orderedItems.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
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
