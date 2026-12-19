import Foundation
import SQLite3

/// Schreibgeschützter, 100 % lokaler Zugriff auf eine Zotero-Bibliothek (`zotero.sqlite` + `storage/`).
///
/// Zum Schutz einer laufenden Zotero-Instanz wird niemals direkt in `zotero.sqlite` geschrieben oder gesperrt:
/// Jeder Lesevorgang kopiert Datenbank, `-wal` und `-shm` kurzzeitig in ein privates Temp-Verzeichnis,
/// öffnet die Kopie mit `SQLITE_OPEN_READONLY` und räumt sie danach sofort wieder auf.
enum ZoteroLibrary {
    struct Collection: Identifiable, Codable, Equatable {
        let key: String
        let name: String
        let parentKey: String?
        let libraryID: Int
        let itemCount: Int
        let displayPath: String
        var id: String { key }
    }

    struct Publication: Codable, Equatable {
        let key: String
        let title: String
        let authors: [String]
        let year: String?
        let journal: String?
        let volume: String?
        let pages: String?
        let doi: String?
        let abstractNote: String?
        let tags: [String]
        let collections: [String]
        let pdfPaths: [String]
    }

    struct Stats: Equatable {
        let publications: Int
        let pdfs: Int
        let collections: Int
    }

    enum ZoteroError: LocalizedError {
        case databaseMissing(String)
        case openFailed(String)
        case queryFailed(String)

        var errorDescription: String? {
            switch self {
            case .databaseMissing(let path):
                return "Keine Zotero-Datenbank (zotero.sqlite) gefunden unter: \(path)"
            case .openFailed(let message):
                return "Zotero-Datenbank konnte nicht geöffnet werden: \(message)"
            case .queryFailed(let message):
                return "Zotero-Abfrage fehlgeschlagen: \(message)"
            }
        }
    }

    /// Standard-Datenordner von Zotero auf macOS (`~/Zotero`).
    static var defaultDirectory: URL {
        AIAgentPaths.realHome.appending(path: "Zotero", directoryHint: .isDirectory)
    }

    static func databaseURL(in directory: URL) -> URL {
        directory.appending(path: "zotero.sqlite")
    }

    static func storageURL(in directory: URL) -> URL {
        directory.appending(path: "storage", directoryHint: .isDirectory)
    }

    static func isValidLibrary(_ directory: URL) -> Bool {
        FileManager.default.isReadableFile(atPath: databaseURL(in: directory).path)
    }

    // MARK: - Öffentliche API

    static func stats(in directory: URL) throws -> Stats {
        try withReadOnlyDB(at: directory) { db in
            let publications = try scalarInt(
                db,
                """
                SELECT COUNT(*) FROM items i
                JOIN itemTypes it ON it.itemTypeID = i.itemTypeID
                WHERE i.itemID NOT IN (SELECT itemID FROM deletedItems)
                  AND it.typeName NOT IN ('attachment', 'note', 'annotation')
                """
            )
            let pdfs = try scalarInt(
                db,
                """
                SELECT COUNT(*) FROM itemAttachments ia
                JOIN items i ON i.itemID = ia.itemID
                WHERE ia.contentType = 'application/pdf'
                  AND i.itemID NOT IN (SELECT itemID FROM deletedItems)
                """
            )
            let collections = try scalarInt(db, "SELECT COUNT(*) FROM collections")
            return Stats(publications: publications, pdfs: pdfs, collections: collections)
        }
    }

    static func listCollections(in directory: URL) throws -> [Collection] {
        try withReadOnlyDB(at: directory) { db in
            struct RawCol {
                let id: Int
                let key: String
                let name: String
                let parentID: Int?
                let libraryID: Int
                let itemCount: Int
            }
            var raw: [RawCol] = []
            try query(
                db,
                """
                SELECT c.collectionID, c.key, c.collectionName, c.parentCollectionID, c.libraryID,
                       (SELECT COUNT(*) FROM collectionItems ci
                        JOIN items i ON i.itemID = ci.itemID
                        WHERE ci.collectionID = c.collectionID
                          AND i.itemID NOT IN (SELECT itemID FROM deletedItems)) AS cnt
                FROM collections c
                ORDER BY c.collectionName COLLATE NOCASE
                """
            ) { stmt in
                let id = Int(sqlite3_column_int64(stmt, 0))
                let key = columnText(stmt, 1)
                let name = columnText(stmt, 2)
                let parentID = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 3))
                let libraryID = Int(sqlite3_column_int64(stmt, 4))
                let count = Int(sqlite3_column_int64(stmt, 5))
                raw.append(RawCol(id: id, key: key, name: name, parentID: parentID, libraryID: libraryID, itemCount: count))
            }

            let byID = Dictionary(uniqueKeysWithValues: raw.map { ($0.id, $0) })
            func fullPath(for col: RawCol) -> String {
                var parts = [col.name]
                var visited = Set<Int>([col.id])
                var currentParent = col.parentID
                while let pid = currentParent, let parent = byID[pid], visited.insert(pid).inserted {
                    parts.append(parent.name)
                    currentParent = parent.parentID
                }
                return parts.reversed().joined(separator: " / ")
            }

            return raw.map { col in
                Collection(
                    key: col.key,
                    name: col.name,
                    parentKey: col.parentID.flatMap { byID[$0]?.key },
                    libraryID: col.libraryID,
                    itemCount: col.itemCount,
                    displayPath: fullPath(for: col)
                )
            }
            .sorted { $0.displayPath.localizedCaseInsensitiveCompare($1.displayPath) == .orderedAscending }
        }
    }

    static func searchPublications(
        in directory: URL,
        terms: [String],
        collectionKey: String? = nil,
        limit: Int = 25
    ) throws -> [Publication] {
        let cleanTerms = terms
            .flatMap { $0.components(separatedBy: .whitespacesAndNewlines) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { $0.count >= 2 }

        return try withReadOnlyDB(at: directory) { db in
            let allowedItemIDs: Set<Int>?
            if let key = collectionKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                allowedItemIDs = try itemIDsInCollectionTree(db, rootKey: key)
            } else {
                allowedItemIDs = nil
            }

            // 1. Alle relevanten Publikationen (ohne Anhänge/Notizen/Gelöschte) laden
            var itemKeys: [Int: String] = [:]
            try query(
                db,
                """
                SELECT i.itemID, i.key FROM items i
                JOIN itemTypes it ON it.itemTypeID = i.itemTypeID
                WHERE i.itemID NOT IN (SELECT itemID FROM deletedItems)
                  AND it.typeName NOT IN ('attachment', 'note', 'annotation')
                """
            ) { stmt in
                let id = Int(sqlite3_column_int64(stmt, 0))
                if let allowedItemIDs, !allowedItemIDs.contains(id) { return }
                itemKeys[id] = columnText(stmt, 1)
            }

            guard !itemKeys.isEmpty else { return [] }

            // 2. Metadaten (Felder) einsammeln
            var fieldsByItem: [Int: [String: String]] = [:]
            try query(
                db,
                """
                SELECT id.itemID, f.fieldName, idv.value
                FROM itemData id
                JOIN fields f ON f.fieldID = id.fieldID
                JOIN itemDataValues idv ON idv.valueID = id.valueID
                WHERE f.fieldName IN ('title', 'abstractNote', 'date', 'publicationTitle', 'journalAbbreviation', 'DOI', 'volume', 'pages', 'url')
                """
            ) { stmt in
                let id = Int(sqlite3_column_int64(stmt, 0))
                guard itemKeys[id] != nil else { return }
                fieldsByItem[id, default: [:]][columnText(stmt, 1)] = columnText(stmt, 2)
            }

            // 3. Autoren
            var authorsByItem: [Int: [String]] = [:]
            try query(
                db,
                """
                SELECT ic.itemID, c.firstName, c.lastName
                FROM itemCreators ic
                JOIN creators c ON c.creatorID = ic.creatorID
                ORDER BY ic.itemID, ic.orderIndex
                """
            ) { stmt in
                let id = Int(sqlite3_column_int64(stmt, 0))
                guard itemKeys[id] != nil else { return }
                let first = columnText(stmt, 1)
                let last = columnText(stmt, 2)
                let full = [first, last].filter { !$0.isEmpty }.joined(separator: " ")
                if !full.isEmpty { authorsByItem[id, default: []].append(full) }
            }

            // 4. Tags
            var tagsByItem: [Int: [String]] = [:]
            try query(
                db,
                """
                SELECT it.itemID, t.name
                FROM itemTags it
                JOIN tags t ON t.tagID = it.tagID
                """
            ) { stmt in
                let id = Int(sqlite3_column_int64(stmt, 0))
                guard itemKeys[id] != nil else { return }
                tagsByItem[id, default: []].append(columnText(stmt, 1))
            }

            // 5. Sammlungen
            var colsByItem: [Int: [String]] = [:]
            try query(
                db,
                """
                SELECT ci.itemID, c.collectionName
                FROM collectionItems ci
                JOIN collections c ON c.collectionID = ci.collectionID
                """
            ) { stmt in
                let id = Int(sqlite3_column_int64(stmt, 0))
                guard itemKeys[id] != nil else { return }
                colsByItem[id, default: []].append(columnText(stmt, 1))
            }

            // 6. PDF-Anhänge auflösen
            let storage = storageURL(in: directory)
            let fm = FileManager.default
            var pdfsByItem: [Int: [String]] = [:]
            try query(
                db,
                """
                SELECT ia.parentItemID, ai.key, ia.path
                FROM itemAttachments ia
                JOIN items ai ON ai.itemID = ia.itemID
                WHERE ia.contentType = 'application/pdf'
                  AND ia.parentItemID IS NOT NULL
                  AND ai.itemID NOT IN (SELECT itemID FROM deletedItems)
                """
            ) { stmt in
                let parentID = Int(sqlite3_column_int64(stmt, 0))
                guard itemKeys[parentID] != nil else { return }
                let attKey = columnText(stmt, 1)
                let rawPath = columnText(stmt, 2)
                if let resolved = resolveAttachmentPath(rawPath: rawPath, attachmentKey: attKey, storage: storage),
                   fm.fileExists(atPath: resolved) {
                    pdfsByItem[parentID, default: []].append(resolved)
                }
            }

            // 7. Bewertung & Ranking
            var scored: [(score: Int, pub: Publication)] = []
            for (id, key) in itemKeys {
                let f = fieldsByItem[id] ?? [:]
                let title = f["title"] ?? ""
                let authors = authorsByItem[id] ?? []
                let year = extractYear(f["date"])
                let journal = f["publicationTitle"] ?? f["journalAbbreviation"]
                let doi = f["DOI"]
                let abstractNote = f["abstractNote"]
                let tags = tagsByItem[id] ?? []
                let cols = colsByItem[id] ?? []
                let pdfs = pdfsByItem[id] ?? []

                let score: Int
                if cleanTerms.isEmpty {
                    score = pdfs.isEmpty ? 1 : 2
                } else {
                    let titleL = title.lowercased()
                    let authorsL = authors.joined(separator: " ").lowercased()
                    let doiL = (doi ?? "").lowercased()
                    let journalL = (journal ?? "").lowercased()
                    let tagsL = tags.joined(separator: " ").lowercased()
                    let colsL = cols.joined(separator: " ").lowercased()
                    let absL = (abstractNote ?? "").lowercased()
                    let pdfL = pdfs.joined(separator: " ").lowercased()
                    let yearL = (year ?? "").lowercased()

                    var s = 0
                    for term in cleanTerms {
                        if titleL.contains(term) { s += 8 }
                        if doiL.contains(term) { s += 10 }
                        if authorsL.contains(term) { s += 6 }
                        if tagsL.contains(term) { s += 5 }
                        if colsL.contains(term) { s += 4 }
                        if journalL.contains(term) { s += 3 }
                        if yearL == term { s += 3 }
                        if pdfL.contains(term) { s += 2 }
                        if absL.contains(term) { s += 2 }
                    }
                    guard s > 0 else { continue }
                    score = s + (pdfs.isEmpty ? 0 : 1)
                }

                let pub = Publication(
                    key: key,
                    title: title.isEmpty ? "(ohne Titel)" : title,
                    authors: Array(authors.prefix(12)),
                    year: year,
                    journal: journal,
                    volume: f["volume"],
                    pages: f["pages"],
                    doi: doi,
                    abstractNote: abstractNote.map { String($0.prefix(600)) },
                    tags: tags,
                    collections: cols,
                    pdfPaths: pdfs
                )
                scored.append((score, pub))
            }

            return scored
                .sorted {
                    if $0.score != $1.score { return $0.score > $1.score }
                    return ($0.pub.year ?? "") > ($1.pub.year ?? "")
                }
                .prefix(max(1, limit))
                .map(\.pub)
        }
    }

    /// Liefert alle existierenden PDF-Dateien der Zotero-Bibliothek (optional auf eine Sammlung inkl. Untersammlungen begrenzt).
    static func pdfURLs(in directory: URL, collectionKey: String? = nil) throws -> [URL] {
        try withReadOnlyDB(at: directory) { db in
            let allowedItemIDs: Set<Int>?
            if let key = collectionKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                allowedItemIDs = try itemIDsInCollectionTree(db, rootKey: key)
            } else {
                allowedItemIDs = nil
            }

            let storage = storageURL(in: directory)
            let fm = FileManager.default
            var urls: [URL] = []
            var seen = Set<String>()
            try query(
                db,
                """
                SELECT ia.parentItemID, ai.key, ia.path
                FROM itemAttachments ia
                JOIN items ai ON ai.itemID = ia.itemID
                WHERE ia.contentType = 'application/pdf'
                  AND ai.itemID NOT IN (SELECT itemID FROM deletedItems)
                """
            ) { stmt in
                if let allowedItemIDs {
                    let parentID = sqlite3_column_type(stmt, 0) == SQLITE_NULL ? -1 : Int(sqlite3_column_int64(stmt, 0))
                    guard allowedItemIDs.contains(parentID) else { return }
                }
                let attKey = columnText(stmt, 1)
                let rawPath = columnText(stmt, 2)
                if let resolved = resolveAttachmentPath(rawPath: rawPath, attachmentKey: attKey, storage: storage),
                   fm.fileExists(atPath: resolved),
                   seen.insert(resolved).inserted {
                    urls.append(URL(fileURLWithPath: resolved))
                }
            }
            return urls
        }
    }

    // MARK: - Interne Helfer

    private static func resolveAttachmentPath(rawPath: String, attachmentKey: String, storage: URL) -> String? {
        if rawPath.hasPrefix("storage:") {
            let filename = String(rawPath.dropFirst("storage:".count))
            guard !filename.isEmpty else { return nil }
            return storage.appending(path: attachmentKey).appending(path: filename).path
        }
        if rawPath.hasPrefix("/") {
            return rawPath
        }
        return nil
    }

    private static func extractYear(_ rawDate: String?) -> String? {
        guard let rawDate, !rawDate.isEmpty else { return nil }
        if let range = rawDate.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) {
            return String(rawDate[range])
        }
        return nil
    }

    private static func itemIDsInCollectionTree(_ db: OpaquePointer, rootKey: String) throws -> Set<Int> {
        var parentMap: [Int: [Int]] = [:]
        var rootID: Int?
        try query(db, "SELECT collectionID, key, parentCollectionID FROM collections") { stmt in
            let cid = Int(sqlite3_column_int64(stmt, 0))
            let key = columnText(stmt, 1)
            if key == rootKey { rootID = cid }
            if sqlite3_column_type(stmt, 2) != SQLITE_NULL {
                let pid = Int(sqlite3_column_int64(stmt, 2))
                parentMap[pid, default: []].append(cid)
            }
        }
        guard let rootID else { return [] }
        var colIDs = Set<Int>([rootID])
        var stack = [rootID]
        while let current = stack.popLast() {
            for child in parentMap[current] ?? [] where colIDs.insert(child).inserted {
                stack.append(child)
            }
        }
        var items = Set<Int>()
        let idList = colIDs.map(String.init).joined(separator: ",")
        try query(db, "SELECT itemID FROM collectionItems WHERE collectionID IN (\(idList))") { stmt in
            items.insert(Int(sqlite3_column_int64(stmt, 0)))
        }
        return items
    }

    private static func withReadOnlyDB<T>(at directory: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        let dbFile = databaseURL(in: directory)
        guard fm.isReadableFile(atPath: dbFile.path) else {
            throw ZoteroError.databaseMissing(directory.path)
        }
        let tempDir = fm.temporaryDirectory.appending(path: "ChemJournal-Zotero-" + UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tempDir) }

        for suffix in ["", "-wal", "-shm"] {
            let src = directory.appending(path: "zotero.sqlite" + suffix)
            if fm.fileExists(atPath: src.path) {
                let dst = tempDir.appending(path: "zotero.sqlite" + suffix)
                try fm.copyItem(at: src, to: dst)
            }
        }

        let snapshotPath = tempDir.appending(path: "zotero.sqlite").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(snapshotPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unbekannter Fehler"
            if let db { sqlite3_close(db) }
            throw ZoteroError.openFailed(msg)
        }
        defer { sqlite3_close(db) }
        return try body(db)
    }

    private static func query(_ db: OpaquePointer, _ sql: String, row: (OpaquePointer) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw ZoteroError.queryFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                row(stmt)
            } else if step == SQLITE_DONE {
                break
            } else {
                throw ZoteroError.queryFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    private static func scalarInt(_ db: OpaquePointer, _ sql: String) throws -> Int {
        var value = 0
        try query(db, sql) { stmt in
            value = Int(sqlite3_column_int64(stmt, 0))
        }
        return value
    }

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: ptr)
    }
}
