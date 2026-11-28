import Foundation

/// The source stays in its original location. The journal stores the selected sheet and columns.
nonisolated struct ProjectInventory: Hashable, Codable, Sendable {
    struct Column: Hashable, Codable, Sendable {
        let index: Int
        let name: String

        func resolve(in header: [Int: String]) -> Int? {
            if header[index] == name { return index }
            let matches = header.filter { $0.value == name }
            return matches.count == 1 ? matches.first?.key : nil
        }
    }

    let file: URL
    let sheet: String
    let headerRow: Int
    let cas: Column
    let location: Column
}

nonisolated struct InventoryTable: Sendable {
    struct Row: Sendable {
        let number: Int
        let cells: [Int: String]
    }

    let sheets: [String]
    let sheet: String
    let rows: [Row]

    func index(for link: ProjectInventory) throws -> [String: [String]] {
        guard let header = rows.first(where: { $0.number == link.headerRow }),
              let casColumn = link.cas.resolve(in: header.cells),
              let locationColumn = link.location.resolve(in: header.cells), locationColumn != casColumn else {
            throw InventoryError.columns
        }
        var result = [String: [String]]()
        for row in rows where row.number > header.number {
            guard let raw = row.cells[casColumn], let cas = CASNumber.normalized(raw),
                  let location = row.cells[locationColumn], !location.isEmpty else { continue }
            if result[cas]?.contains(location) != true { result[cas, default: []].append(location) }
        }
        return result
    }
}

nonisolated enum InventoryError: LocalizedError {
    case format, sheet, columns, empty
    var errorDescription: String? {
        switch self {
        case .format: String(localized: "Die Tabelle konnte nicht gelesen werden. Wähle eine Excel-Datei (.xlsx), CSV oder TSV.")
        case .sheet: String(localized: "Das Tabellenblatt wurde nicht gefunden. Wähle das Blatt in den Projekteinstellungen erneut aus.")
        case .columns: String(localized: "CAS- oder Lager-Spalte nicht gefunden. Prüfe die Spaltenzuordnung des Projekts.")
        case .empty: String(localized: "In diesen Spalten wurden keine gültigen CAS-Nummern mit Lagerort gefunden.")
        }
    }
}

nonisolated enum InventoryStorageAction: Equatable {
    case keep, fill(String), choose

    static func resolve(_ locations: [String], current: String, changedCAS: Bool) -> Self {
        if locations.count == 1, changedCAS || current.isEmpty { return .fill(locations[0]) }
        if locations.count > 1, changedCAS { return .choose }
        return .keep
    }
}

actor InventoryLookup {
    static let shared = InventoryLookup()
    private struct Cached {
        let date: Date?
        let size: Int?
        let fileID: UInt64?
        let index: [String: [String]]
    }
    private var cache = [ProjectInventory: Cached]()

    func locations(for raw: String, in link: ProjectInventory) throws -> [String] {
        guard let cas = CASNumber.normalized(raw) else { return [] }
        let attributes = try FileManager.default.attributesOfItem(atPath: link.file.path)
        let date = attributes[.modificationDate] as? Date
        let size = attributes[.size] as? Int
        let fileID = attributes[.systemFileNumber] as? UInt64
        if let cached = cache[link], date != nil, cached.date == date, cached.size == size, cached.fileID == fileID {
            return cached.index[cas] ?? []
        }
        let table = try InventoryFile.read(link.file, sheet: link.sheet)
        let index = try table.index(for: link)
        cache[link] = Cached(date: date, size: size, fileID: fileID, index: index)
        return index[cas] ?? []
    }
}
