import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension EnvironmentValues {
    @Entry var inventoryLink: ProjectInventory? = nil
}

struct InventorySetupView: View {
    let existing: ProjectInventory?
    let save: (ProjectInventory?) -> Void
    @Environment(\.dismiss) private var dismiss
    private struct Request: Equatable {
        let file: URL
        var sheet: String?
        let id = UUID()
    }
    @State private var request: Request?
    @State private var table: InventoryTable?
    @State private var header = 1
    @State private var cas = -1
    @State private var location = -1
    @State private var error: String?
    @State private var isLoading = false

    private var headers: [Int: String] {
        table?.rows.first { $0.number == header }?.cells ?? [:]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Chemikaliendatenbank").font(.title2.bold())
            HStack {
                if let file = request?.file { Text(verbatim: file.lastPathComponent).lineLimit(1).help(file.path) }
                Spacer()
                Button("Datei auswählen …", action: choose)
            }
            if isLoading { ProgressView().controlSize(.small) }
            if let table {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    if table.sheets.count > 1 {
                        GridRow {
                            Text("Tabellenblatt")
                            Picker("Tabellenblatt", selection: Binding(get: { table.sheet }, set: {
                                if let file = request?.file { request = Request(file: file, sheet: $0) }
                            })) { ForEach(table.sheets, id: \.self) { Text(verbatim: $0).tag($0) } }.labelsHidden()
                        }
                    }
                    GridRow {
                        Text("Kopfzeile")
                        TextField("Zeilennummer", value: $header, format: .number.grouping(.never)).frame(width: 75)
                    }
                    GridRow { Text("CAS-Spalte"); columnPicker($cas) }
                    GridRow { Text("Lager-Spalte"); columnPicker($location) }
                }
                .onChange(of: header) { _, _ in suggestColumns() }
                Text("ChemJournal liest diese Datei bei Änderungen erneut. Bereits eingetragene Lagerorte bleiben im Ansatz gespeichert.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(verbatim: error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if existing != nil { Button("Verknüpfung lösen") { save(nil); dismiss() } }
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                Button("Verknüpfen", action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isLoading || headers[cas] == nil || headers[location] == nil || cas == location)
            }
        }
        .padding(20).frame(width: 500)
        .onAppear {
            if let existing { request = Request(file: existing.file, sheet: existing.sheet) }
            else { choose() }
        }
        .task(id: request) {
            guard let request else { return }
            table = nil; error = nil; isLoading = true
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try InventoryFile.read(request.file, sheet: request.sheet)
                }.value
                guard !Task.isCancelled else { return }
                guard let first = loaded.rows.first else { throw InventoryError.empty }
                table = loaded
                let suggested = loaded.rows.prefix(80).first { row in row.cells.values.contains { $0.lowercased().contains("cas") } }
                if let existing, existing.file == request.file, existing.sheet == loaded.sheet {
                    header = existing.headerRow
                } else { header = (suggested ?? first).number }
                suggestColumns()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func columnPicker(_ value: Binding<Int>) -> some View {
        Picker("", selection: value) {
            Text("Spalte auswählen").tag(-1)
            ForEach(headers.keys.sorted(), id: \.self) { i in
                Text(verbatim: "\(i + 1) · \(headers[i] ?? "")").tag(i)
            }
        }.labelsHidden()
    }

    private func suggestColumns() {
        let cells = headers
        let ordered = cells.keys.sorted()
        cas = ordered.first { cells[$0]?.lowercased().contains("cas") == true } ?? -1
        location = ordered.first { i in
            let title = cells[i]?.lowercased() ?? ""
            return ["lager", "standort", "storage", "location"].contains { title.contains($0) }
        } ?? -1
        if let existing, request?.file == existing.file, table?.sheet == existing.sheet, header == existing.headerRow {
            cas = existing.cas.resolve(in: cells) ?? cas
            location = existing.location.resolve(in: cells) ?? location
        }
        error = nil
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["xlsx", "csv", "tsv"].compactMap { UTType(filenameExtension: $0) }
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let file = panel.url { request = Request(file: file, sheet: nil) }
    }

    private func confirm() {
        guard let table, let file = request?.file, let casName = headers[cas], let locationName = headers[location] else { return }
        let link = ProjectInventory(file: file, sheet: table.sheet, headerRow: header,
                                    cas: .init(index: cas, name: casName), location: .init(index: location, name: locationName))
        do {
            guard try !table.index(for: link).isEmpty else { throw InventoryError.empty }
            save(link); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct InventoryStorageField: View {
    @Binding var chemical: ChemicalData
    @Environment(\.inventoryLink) private var link
    @State private var locations: [String] = []
    @State private var checking = false
    @State private var error: String?
    @State private var open = false
    @State private var refresh = 0
    @State private var previous: Query?
    private struct Query: Equatable {
        let link: ProjectInventory?
        let cas: String?
        let refresh: Int
    }
    private var query: Query { Query(link: link, cas: CASNumber.normalized(chemical.cas), refresh: refresh) }

    var body: some View {
        HStack(spacing: 2) {
            TextField("Lager", text: Binding(get: { chemical.storageLocation }, set: {
                chemical.storageLocation = $0
                chemical.storageCAS = nil
            })).textFieldStyle(.roundedBorder)
            if link != nil, query.cas != nil {
                Button {
                    refresh += 1
                    open = true
                } label: {
                    Image(systemName: error == nil ? "chevron.down.circle" : "exclamationmark.circle")
                }.buttonStyle(.borderless).help("Lagerorte aus der Chemikaliendatenbank")
                .popover(isPresented: $open) {
                    VStack(alignment: .leading, spacing: 8) {
                        if checking { ProgressView().controlSize(.small) }
                        else if let error { Text(verbatim: error).foregroundStyle(.secondary) }
                        else if locations.isEmpty { Text("Kein Lagerort für diese CAS-Nummer gefunden.") }
                        else {
                            Text("Lagerort auswählen").font(.headline)
                            ScrollView {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(locations, id: \.self) { place in
                                        Button { select(place); open = false } label: {
                                            HStack {
                                                Text(verbatim: place)
                                                Spacer()
                                                if chemical.storageLocation == place { Image(systemName: "checkmark") }
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain).padding(.vertical, 4)
                                    }
                                }
                            }.frame(height: min(220, CGFloat(locations.count) * 34))
                        }
                    }.padding(12).frame(minWidth: 200, maxWidth: 360)
                }
            }
        }
        .frame(minWidth: 80)
        .task(id: query) {
            let current = query
            let changedCAS = previous != nil && previous?.cas != current.cas
            previous = current
            locations = []; error = nil; checking = false
            guard let link = current.link, let cas = current.cas else { open = false; return }
            checking = true
            do {
                let matches = try await InventoryLookup.shared.locations(for: cas, in: link)
                guard !Task.isCancelled, current == query else { return }
                locations = matches
                switch InventoryStorageAction.resolve(matches, current: chemical.storageLocation, changedCAS: changedCAS) {
                case .fill(let place): select(place)
                case .choose: open = true
                case .keep: break
                }
            } catch {
                guard !Task.isCancelled, current == query else { return }
                self.error = error.localizedDescription
            }
            checking = false
        }
    }

    private func select(_ place: String) {
        chemical.storageLocation = place
        chemical.storageCAS = CASNumber.normalized(chemical.cas)
    }
}
