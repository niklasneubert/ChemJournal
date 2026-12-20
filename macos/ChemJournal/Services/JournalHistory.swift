import CryptoKit
import Foundation

/// Gespeicherter Stand eines Ansatzes.
nonisolated struct VersionSnapshot: Codable, Sendable {
    var date: Date
    var reason: String
    var projectID: UUID?
    var projectTitle: String?
    var experiment: Experiment
}

/// Eintrag in der Versionsliste (ohne den eigentlichen Inhalt, damit die Liste schnell lädt).
nonisolated struct VersionInfo: Codable, Sendable, Hashable, Identifiable {
    var file: String
    var experimentID: UUID
    var date: Date
    var reason: String
    var title: String
    var projectTitle: String?
    var stageCount: Int
    var chemicalCount: Int
    var hash: String
    /// Wird beim Ausdünnen nie entfernt (vor dem Löschen / vor dem Wiederherstellen).
    var pinned: Bool

    var id: String { "\(experimentID.uuidString)/\(file)" }
}

nonisolated struct BackupInfo: Sendable, Hashable, Identifiable {
    var url: URL
    var date: Date
    var size: Int64
    var id: URL { url }

    var isCompressed: Bool { url.pathExtension == "gz" }
}

nonisolated struct CompactionResult: Sendable, Equatable {
    var migratedBackups: Int
    var migratedVersions: Int
    var prunedBackups: Int
    var freedBytes: Int64
}

/// Versionsverlauf pro Ansatz und gestaffelte Backups (GFS) des ganzen Journals.
///
/// Ordnerstruktur (unter `AppPaths.supportDirectory`):
/// ```
/// Versionen/<Ansatz-UUID>/index.json
/// Versionen/<Ansatz-UUID>/2026-10-23T14-05-00.000Z.json.gz
/// Backups/ChemJournal-2026-10-23.json.gz
/// BackupBlobs/<sha256-24>.bin
/// ```
/// Reaktionsbilder werden inhaltsadressiert nur einmal in `BackupBlobs/` gespeichert; alte `.json`-Dateien bleiben
/// jederzeit lesbar und werden verlustfrei (mit Roundtrip-Prüfung) auf `.json.gz` migriert.
/// Nicht thread-sicher für sich: wird ausschließlich auf der seriellen Queue von `JournalPersistence` benutzt.
nonisolated final class JournalHistory: @unchecked Sendable {
    let versionsDirectory: URL
    let backupsDirectory: URL
    let blobsDirectory: URL
    let blobStore: BackupBlobStore
    /// Mindestabstand zwischen zwei automatischen Versionen desselben Ansatzes.
    let minimumInterval: TimeInterval

    /// Zuletzt gespeicherter Stand je Ansatz (Stand der Datei auf der Platte).
    private var lastSeen: [UUID: Experiment] = [:]
    private var indexCache: [UUID: [VersionInfo]] = [:]

    init(versionsDirectory: URL, backupsDirectory: URL, blobsDirectory: URL? = nil, minimumInterval: TimeInterval = 600) {
        self.versionsDirectory = versionsDirectory
        self.backupsDirectory = backupsDirectory
        let resolvedBlobs = blobsDirectory ?? backupsDirectory.deletingLastPathComponent().appendingPathComponent("BackupBlobs", isDirectory: true)
        self.blobsDirectory = resolvedBlobs
        self.blobStore = BackupBlobStore(directory: resolvedBlobs)
        self.minimumInterval = minimumInterval
    }

    // MARK: Versionen anlegen

    /// Stand nach dem Laden der Datei merken – Grundlage für die erste Version nach dem Start.
    func seed(_ projects: [Project]) {
        lastSeen = Dictionary(projects.flatMap(\.experiments).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Nach jedem Speichern aufgerufen.
    func recordChanges(_ projects: [Project], now: Date = Date(), force: Bool = false) {
        for project in projects {
            for experiment in project.experiments {
                let previous = lastSeen[experiment.id]
                if let previous, previous == experiment, !force { continue }
                lastSeen[experiment.id] = experiment
                let index = loadIndex(experiment.id)

                if index.isEmpty || force {
                    guard let data = encode(experiment) else { continue }
                    let hash = Self.hash(data)
                    if index.first?.hash == hash { continue }
                    write(experiment, hash: hash, project: project, reason: index.isEmpty ? "Erste Sicherung" : "Beim Beenden", pinned: false, now: now)
                    continue
                }
                guard let newest = index.first, now.timeIntervalSince(newest.date) >= minimumInterval,
                      let previous, let data = encode(previous) else { continue }
                let hash = Self.hash(data)
                if hash != newest.hash {
                    write(previous, hash: hash, project: project, reason: "Automatisch", pinned: false, now: now)
                }
            }
        }
    }

    /// Sofort sichern, z. B. vor dem Löschen oder vor dem Wiederherstellen einer älteren Version.
    func snapshot(_ experiment: Experiment, project: Project?, reason: String, pinned: Bool, now: Date = Date()) {
        guard let data = encode(experiment) else { return }
        let hash = Self.hash(data)
        var index = loadIndex(experiment.id)
        if let first = index.first, first.hash == hash {
            if pinned && !first.pinned {
                index[0].pinned = true
                index[0].reason = reason
                saveIndex(index, for: experiment.id)
            }
            return
        }
        write(experiment, hash: hash, project: project, reason: reason, pinned: pinned, now: now)
    }

    private func write(_ experiment: Experiment, hash: String, project: Project?, reason: String, pinned: Bool, now: Date) {
        let dir = directory(for: experiment.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let baseFile = Self.fileName(for: now)
        let snapshot = VersionSnapshot(date: now, reason: reason, projectID: project?.id, projectTitle: project?.title, experiment: experiment)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let full = try? encoder.encode(snapshot) else { return }

        let file: String
        let payload: Data
        if let packed = blobStore.pack(jsonData: full) {
            file = baseFile + ".gz"
            payload = packed
        } else {
            file = baseFile
            payload = full
        }

        do { try payload.write(to: dir.appendingPathComponent(file), options: .atomic) }
        catch { print("Versionsverlauf: Schreiben fehlgeschlagen: \(error)"); return }

        let info = VersionInfo(file: file, experimentID: experiment.id, date: now, reason: reason,
                               title: experiment.title, projectTitle: project?.title,
                               stageCount: experiment.stages.count, chemicalCount: experiment.stages.reduce(0) { $0 + $1.chemicals.count },
                               hash: hash, pinned: pinned)
        var index = loadIndex(experiment.id).filter { $0.file != file && $0.file != baseFile }
        index.insert(info, at: 0)
        index = prune(index, now: now, in: dir)
        saveIndex(index, for: experiment.id)
    }

    // MARK: Versionen ausdünnen

    /// < 24 h: alle; 1–14 Tage: neueste pro Tag; 15–90 Tage: neueste pro Woche; > 90 Tage: neueste pro Monat;
    /// markierte immer; höchstens 200 unmarkierte je Ansatz.
    private func prune(_ index: [VersionInfo], now: Date, in dir: URL) -> [VersionInfo] {
        var keep: [VersionInfo] = []
        var seenBuckets = Set<String>()
        let calendar = Calendar(identifier: .iso8601)
        for info in index.sorted(by: { $0.date > $1.date }) {
            let age = now.timeIntervalSince(info.date)
            var bucket: String?
            if age >= 90 * 86_400 {
                let c = calendar.dateComponents([.year, .month], from: info.date)
                bucket = "m\(c.year ?? 0)-\(c.month ?? 0)"
            } else if age >= 14 * 86_400 {
                let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: info.date)
                bucket = "w\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"
            } else if age >= 86_400 {
                let c = calendar.dateComponents([.year, .month, .day], from: info.date)
                bucket = "d\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
            }
            if info.pinned || bucket == nil || seenBuckets.insert(bucket!).inserted {
                keep.append(info)
            }
        }
        let maxUnpinned = 200
        let unpinned = keep.filter { !$0.pinned }
        if unpinned.count > maxUnpinned {
            let dropCount = unpinned.count - maxUnpinned
            let drop = Set(unpinned.suffix(dropCount).map(\.file))
            keep.removeAll { drop.contains($0.file) }
        }
        let kept = Set(keep.map(\.file))
        for info in index where !kept.contains(info.file) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(info.file))
        }
        return keep
    }

    // MARK: Lesen

    func versions(for experimentID: UUID) -> [VersionInfo] { loadIndex(experimentID) }

    func loadSnapshot(_ info: VersionInfo) -> VersionSnapshot? {
        let url = directory(for: info.experimentID).appendingPathComponent(info.file)
        guard let data = blobStore.readSnapshot(at: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(VersionSnapshot.self, from: data)
    }

    /// Neueste Version jedes Ansatzes, den es im Journal nicht mehr gibt (gelöschte Ansätze).
    func deletedExperiments(existing: Set<UUID>) -> [VersionInfo] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: versionsDirectory, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir -> VersionInfo? in
            guard let id = UUID(uuidString: dir.lastPathComponent), !existing.contains(id) else { return nil }
            return loadIndex(id).first
        }.sorted { $0.date > $1.date }
    }

    /// Gelöschten Ansatz endgültig aus dem Verlauf entfernen.
    func removeHistory(for experimentID: UUID) {
        try? FileManager.default.removeItem(at: directory(for: experimentID))
        indexCache[experimentID] = nil
        garbageCollectBlobs()
    }

    // MARK: Gestaffelte Backups (GFS + Komprimierung + Bild-Deduplizierung)

    /// Legt einmal pro Tag ein komprimiertes, dedupliziertes Backup an (überspringt unveränderte Inhalte).
    @discardableResult
    func dailyBackup(of journalFile: URL, now: Date = Date()) -> URL? {
        let day = Self.dayString(now)
        let gzTarget = backupsDirectory.appendingPathComponent("ChemJournal-\(day).json.gz")
        let legacyTarget = backupsDirectory.appendingPathComponent("ChemJournal-\(day).json")
        let fm = FileManager.default
        guard !fm.fileExists(atPath: gzTarget.path), !fm.fileExists(atPath: legacyTarget.path) else { return nil }
        return backup(journalFile, baseName: "ChemJournal-\(day).json", now: now, skipIfSameAsNewestDaily: true)
    }

    /// Rollierende Monatssicherung (wird nur nach erfolgreicher Prüfung der neuen Sicherung abgelöst).
    @discardableResult
    func monthlyBackup(of journalFile: URL, now: Date = Date(), reviewExisting: Bool = false) -> URL? {
        let month = String(Self.dayString(now).prefix(7))
        let gzTarget = backupsDirectory.appendingPathComponent("ChemJournal-Monat-\(month).json.gz")
        let legacyTarget = backupsDirectory.appendingPathComponent("ChemJournal-Monat-\(month).json")
        let fm = FileManager.default
        let existingURL: URL? = fm.fileExists(atPath: gzTarget.path) ? gzTarget : (fm.fileExists(atPath: legacyTarget.path) ? legacyTarget : nil)
        if existingURL != nil && !reviewExisting { return nil }

        let needsCopy = existingURL == nil || loadBackup(existingURL!) == nil
        var created: URL?
        if needsCopy {
            guard let data = try? Data(contentsOf: journalFile),
                  (try? JSONDecoder().decode([Project].self, from: data)) != nil else { return nil }
            try? fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
            let target: URL
            let payload: Data
            if let packed = blobStore.pack(jsonData: data) {
                target = gzTarget
                payload = packed
            } else {
                target = legacyTarget
                payload = data
            }
            do {
                try payload.write(to: target, options: .atomic)
                guard loadBackup(target) != nil else {
                    try? fm.removeItem(at: target)
                    return nil
                }
                created = target
                if let existingURL, existingURL != target {
                    try? fm.removeItem(at: existingURL)
                }
            } catch {
                return nil
            }
        }
        // Ältere Monatssicherungen erst nach verifiziertem Nachfolger entfernen
        let activeName = (created ?? existingURL)?.lastPathComponent ?? gzTarget.lastPathComponent
        for backup in backups() {
            let name = backup.url.lastPathComponent
            if name != activeName,
               let m = Self.matchMonthly(name),
               m < month {
                try? fm.removeItem(at: backup.url)
            }
        }
        return created
    }

    /// Sofort-Backup (Einstellungen › „Jetzt sichern“).
    @discardableResult
    func manualBackup(of journalFile: URL, now: Date = Date()) -> URL? {
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        return backup(journalFile, baseName: "ChemJournal-manuell-\(stamp).json", now: now)
    }

    /// Sicherung des aktuellen Stands, bevor ein Backup zurückgespielt wird.
    @discardableResult
    func safetyBackup(of journalFile: URL, now: Date = Date()) -> URL? {
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        return backup(journalFile, baseName: "ChemJournal-vor-Wiederherstellen-\(stamp).json", now: now)
    }

    /// Liest ein Backup (`.json.gz` oder altes `.json`). `nil`, wenn die Datei fehlt oder nicht lesbar ist.
    func loadBackup(_ url: URL) -> [Project]? {
        guard let data = blobStore.readSnapshot(at: url) else { return nil }
        return try? JSONDecoder().decode([Project].self, from: data)
    }

    private func backup(_ journalFile: URL, baseName: String, now: Date, skipIfSameAsNewestDaily: Bool = false) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: journalFile.path),
              let data = try? Data(contentsOf: journalFile) else { return nil }

        if skipIfSameAsNewestDaily,
           let newest = newestDailyBackup(),
           let existingData = blobStore.readSnapshot(at: newest.url),
           Self.canonicalHash(existingData) == Self.canonicalHash(data) {
            return nil
        }

        try? fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        let target: URL
        let payload: Data
        if let packed = blobStore.pack(jsonData: data) {
            target = backupsDirectory.appendingPathComponent(baseName + ".gz")
            payload = packed
        } else {
            target = backupsDirectory.appendingPathComponent(baseName)
            payload = data
        }
        do {
            try payload.write(to: target, options: .atomic)
            // Bei GFS-Prüfung sicherstellen, dass geschriebenes Backup sofort wieder lesbar ist
            guard blobStore.readSnapshot(at: target) != nil else {
                try? fm.removeItem(at: target)
                return nil
            }
        } catch {
            return nil
        }
        pruneBackups(now: now)
        return target
    }

    func backups() -> [BackupInfo] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: keys)) ?? []
        return urls.filter {
            let name = $0.lastPathComponent
            return name.hasSuffix(".json") || name.hasSuffix(".json.gz")
        }.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let modDate = values?.contentModificationDate ?? Self.dateFromFileName(url.lastPathComponent) ?? .distantPast
            return BackupInfo(url: url, date: modDate, size: Int64(values?.fileSize ?? 0))
        }.sorted { $0.date > $1.date }
    }

    /// Gestaffeltes GFS-Ausdünnen:
    /// - 0–7 Tage: alle Tagesbackups
    /// - 8–30 Tage: neuestes pro Kalenderwoche
    /// - 31–365 Tage: neuestes pro Monat
    /// - > 365 Tage: neuestes pro Jahr (max. 3 Jahre)
    /// - Das allerneueste Tagesbackup bleibt immer erhalten.
    /// - Manuelle Backups: max. 10 neueste; Sicherheits-Backups je Typ: max. 5 neueste.
    @discardableResult
    func pruneBackups(now: Date = Date()) -> Int {
        let fm = FileManager.default
        let all = backups()
        let today = Self.dayString(now)
        let calendar = Calendar(identifier: .iso8601)
        var removed = 0

        // 1. Tägliche Backups (GFS)
        let daily = all.compactMap { b -> (info: BackupInfo, day: String, date: Date)? in
            guard let day = Self.matchDaily(b.url.lastPathComponent),
                  let date = Self.parseDay(day) else { return nil }
            return (b, day, date)
        }.sorted { $0.day > $1.day }

        if let newest = daily.first {
            var seenWeeks = Set<String>()
            var seenMonths = Set<String>()
            var seenYears = Set<String>()
            var keptYears = 0
            let refDate = Self.parseDay(today) ?? now

            for item in daily {
                if item.day == newest.day { continue }
                let ageDays = max(0, refDate.timeIntervalSince(item.date) / 86_400)
                let keep: Bool
                if ageDays <= 7 {
                    keep = true
                } else if ageDays <= 30 {
                    let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: item.date)
                    let key = "\(c.yearForWeekOfYear ?? 0)-W\(c.weekOfYear ?? 0)"
                    keep = seenWeeks.insert(key).inserted
                } else if ageDays <= 365 {
                    let key = String(item.day.prefix(7))
                    keep = seenMonths.insert(key).inserted
                } else {
                    let key = String(item.day.prefix(4))
                    if seenYears.insert(key).inserted && keptYears < 3 {
                        keptYears += 1
                        keep = true
                    } else {
                        keep = false
                    }
                }
                if !keep {
                    if (try? fm.removeItem(at: item.info.url)) != nil { removed += 1 }
                }
            }
        }

        // 2. Manuelle Backups (max. 10 neueste)
        let manual = all.filter { $0.url.lastPathComponent.hasPrefix("ChemJournal-manuell-") }
            .sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
        for old in manual.dropFirst(10) {
            if (try? fm.removeItem(at: old.url)) != nil { removed += 1 }
        }

        // 3. Sicherheits-Backups je Typ (max. 5 neueste)
        for prefix in ["ChemJournal-vor-Wiederherstellen-", "ChemJournal-vor-Umzug-", "ChemJournal-ersetzt-"] {
            let group = all.filter { $0.url.lastPathComponent.hasPrefix(prefix) }
                .sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
            for old in group.dropFirst(5) {
                if (try? fm.removeItem(at: old.url)) != nil { removed += 1 }
            }
        }

        return removed
    }

    // MARK: Sichere Migration & Speicher-Optimierung

    /// Migriert vorhandene unkomprimierte `.json`-Backups und -Versionen verlustfrei (mit Roundtrip-Verifikation!)
    /// nach `.json.gz` + `BackupBlobs/`, wendet GFS-Retention an und räumt verwaiste Blobs sicher auf.
    @discardableResult
    func compactExistingStorage(now: Date = Date()) -> CompactionResult {
        let fm = FileManager.default
        var migratedBackups = 0
        var migratedVersions = 0
        var freedBytes: Int64 = 0

        // 1. Backups migrieren (erst nach identischem Roundtrip-Decode wird die alte .json entfernt!)
        for info in backups() where info.url.pathExtension == "json" {
            let oldURL = info.url
            let gzURL = backupsDirectory.appendingPathComponent(oldURL.lastPathComponent + ".gz")
            guard let raw = try? Data(contentsOf: oldURL),
                  let expectedProjects = try? JSONDecoder().decode([Project].self, from: raw) else { continue }
            guard let packed = blobStore.pack(jsonData: raw) else { continue }
            do {
                try packed.write(to: gzURL, options: .atomic)
                guard let roundtrip = blobStore.unpack(gzipData: packed),
                      let decoded = try? JSONDecoder().decode([Project].self, from: roundtrip),
                      decoded == expectedProjects else {
                    try? fm.removeItem(at: gzURL)
                    continue
                }
                let saved = max(0, info.size - Int64(packed.count))
                try fm.removeItem(at: oldURL)
                freedBytes += saved
                migratedBackups += 1
            } catch {
                try? fm.removeItem(at: gzURL)
            }
        }

        // 2. GFS-Ausdünnen nach Migration
        let prunedBackups = pruneBackups(now: now)

        // 3. Versionsverlauf migrieren
        let dirs = (try? fm.contentsOfDirectory(at: versionsDirectory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent) else { continue }
            var index = loadIndex(id)
            var changed = false
            for idx in index.indices {
                let entry = index[idx]
                guard entry.file.hasSuffix(".json") else { continue }
                let oldURL = dir.appendingPathComponent(entry.file)
                let newFile = entry.file + ".gz"
                let newURL = dir.appendingPathComponent(newFile)
                guard let raw = try? Data(contentsOf: oldURL),
                      let expected = try? decoder.decode(VersionSnapshot.self, from: raw),
                      let packed = blobStore.pack(jsonData: raw) else { continue }
                do {
                    try packed.write(to: newURL, options: .atomic)
                    guard let roundtrip = blobStore.unpack(gzipData: packed),
                          let decoded = try? decoder.decode(VersionSnapshot.self, from: roundtrip),
                          decoded.experiment == expected.experiment else {
                        try? fm.removeItem(at: newURL)
                        continue
                    }
                    let oldSize = Int64((try? oldURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    freedBytes += max(0, oldSize - Int64(packed.count))
                    try fm.removeItem(at: oldURL)
                    index[idx].file = newFile
                    changed = true
                    migratedVersions += 1
                } catch {
                    try? fm.removeItem(at: newURL)
                }
            }
            index = prune(index, now: now, in: dir)
            if changed || migratedVersions > 0 {
                saveIndex(index, for: id)
            }
        }

        // 4. Verwaiste Blobs sicher entfernen
        freedBytes += garbageCollectBlobs()
        return CompactionResult(
            migratedBackups: migratedBackups,
            migratedVersions: migratedVersions,
            prunedBackups: prunedBackups,
            freedBytes: freedBytes
        )
    }

    /// Sammelt alle referenzierten Blob-IDs aus sämtlichen Backups & Versionen. Bricht sicher ab, falls eine Datei nicht lesbar ist.
    @discardableResult
    func garbageCollectBlobs() -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: blobsDirectory.path) else { return 0 }
        var referenced = Set<String>()

        func scanFile(_ url: URL) -> Bool {
            guard let raw = try? Data(contentsOf: url) else { return false }
            let jsonData: Data?
            if url.pathExtension == "gz" {
                jsonData = GzipCodec.decompress(raw)
            } else {
                jsonData = raw
            }
            guard let jsonData, let ids = BackupBlobStore.referencedBlobIDs(in: jsonData) else { return false }
            referenced.formUnion(ids)
            return true
        }

        for b in backups() {
            if !scanFile(b.url) { return 0 }
        }
        let dirs = (try? fm.contentsOfDirectory(at: versionsDirectory, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs {
            guard UUID(uuidString: dir.lastPathComponent) != nil else { continue }
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for file in files {
                let name = file.lastPathComponent
                if name == "index.json" { continue }
                guard name.hasSuffix(".json") || name.hasSuffix(".json.gz") else { continue }
                if !scanFile(file) { return 0 }
            }
        }
        return blobStore.garbageCollect(keeping: referenced)
    }

    // MARK: intern

    private func newestDailyBackup() -> BackupInfo? {
        backups().compactMap { b -> (info: BackupInfo, day: String)? in
            guard let day = Self.matchDaily(b.url.lastPathComponent) else { return nil }
            return (b, day)
        }.max(by: { $0.day < $1.day })?.info
    }

    private func directory(for id: UUID) -> URL { versionsDirectory.appendingPathComponent(id.uuidString, isDirectory: true) }

    private func loadIndex(_ id: UUID) -> [VersionInfo] {
        if let cached = indexCache[id] { return cached }
        let url = directory(for: id).appendingPathComponent("index.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let list = (try? Data(contentsOf: url)).flatMap { try? decoder.decode([VersionInfo].self, from: $0) } ?? []
        let sorted = list.sorted { $0.date > $1.date }
        indexCache[id] = sorted
        return sorted
    }

    private func saveIndex(_ index: [VersionInfo], for id: UUID) {
        indexCache[id] = index
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(index) else { return }
        try? data.write(to: directory(for: id).appendingPathComponent("index.json"), options: .atomic)
    }

    /// Andere Macs (iCloud) können Versionen hinzufügen – Zwischenspeicher verwerfen.
    func invalidateCaches() {
        indexCache.removeAll()
    }

    private func encode(_ experiment: Experiment) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(experiment)
    }

    private static func canonicalHash(_ data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data),
           JSONSerialization.isValidJSONObject(obj),
           let sorted = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) {
            return hash(sorted)
        }
        return hash(data)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func fileName(for date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date).replacingOccurrences(of: ":", with: "-") + ".json"
    }

    static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func parseDay(_ day: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }

    static func matchDaily(_ name: String) -> String? {
        guard name.range(of: #"^ChemJournal-\d{4}-\d{2}-\d{2}\.json(\.gz)?$"#, options: .regularExpression) != nil else {
            return nil
        }
        return String(name.dropFirst("ChemJournal-".count).prefix(10))
    }

    static func matchMonthly(_ name: String) -> String? {
        guard name.range(of: #"^ChemJournal-Monat-\d{4}-\d{2}\.json(\.gz)?$"#, options: .regularExpression) != nil else {
            return nil
        }
        return String(name.dropFirst("ChemJournal-Monat-".count).prefix(7))
    }

    private static func dateFromFileName(_ name: String) -> Date? {
        if let day = matchDaily(name) { return parseDay(day) }
        return nil
    }
}
