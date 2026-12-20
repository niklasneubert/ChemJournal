import Foundation

nonisolated struct StorageCategory: Identifiable, Sendable, Equatable {
    enum Kind: String, Sendable, CaseIterable {
        case app
        case journal
        case backups
        case versions
        case drawings
        case aiChat
        case databases
        case tempAndCache
        case other
    }

    let id: Kind
    let title: String
    let detail: String
    let bytes: Int64
    let itemCount: Int
    let primaryURL: URL?
    let isCleanable: Bool

    func share(of total: Int64) -> Double {
        guard total > 0, bytes > 0 else { return 0 }
        return Double(bytes) / Double(total)
    }
}

nonisolated struct StorageReport: Sendable, Equatable {
    let categories: [StorageCategory]
    let totalBytes: Int64
    let cleanableBytes: Int64
    let cleanableURLs: [URL]
    let scannedAt: Date

    static func formattedBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: max(0, bytes))
    }
}

nonisolated enum StorageScanner {
    static func scan(
        appBundleURL: URL = Bundle.main.bundleURL,
        paths: AppPaths = .current,
        bundleID: String? = Bundle.main.bundleIdentifier,
        cachesRoot: URL? = nil,
        tempRoot: URL? = nil
    ) -> StorageReport {
        let fm = FileManager.default
        let support = paths.supportDirectory
        let dataDir = paths.dataDirectory

        // 1. Programm-Bundle (ChemJournal.app)
        let appStats = measure(url: appBundleURL, fm: fm)

        // 2. Journal-Daten (nur ChemJournalData*.json in dataDirectory)
        var journalBytes: Int64 = 0
        var journalCount = 0
        var journalFirstURL: URL?
        if let items = try? fm.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: [.fileSizeKey, .totalFileAllocatedSizeKey], options: [.skipsHiddenFiles]) {
            for item in items where item.lastPathComponent.hasPrefix("ChemJournalData") {
                let s = measure(url: item, fm: fm)
                journalBytes += s.bytes
                journalCount += max(1, s.count)
                if journalFirstURL == nil { journalFirstURL = item }
            }
        }

        // 3. Support-Unterordner
        let backupsURL = paths.backupsDirectory
        let backupsStats = measure(url: backupsURL, fm: fm)
        let blobsURL = paths.blobsDirectory
        let blobsStats = measure(url: blobsURL, fm: fm)

        let versionsURL = paths.versionsDirectory
        let versionsStats = measure(url: versionsURL, fm: fm)

        let drawingsURL = support.appendingPathComponent("ChemDraw-Zeichnungen", isDirectory: true)
        let drawingsStats = measure(url: drawingsURL, fm: fm)

        let aiChatURL = support.appendingPathComponent("KI-Chat", isDirectory: true)
        let aiChatStats = measure(url: aiChatURL, fm: fm)

        let casURL = paths.casDatabaseFile
        let casStats = measure(url: casURL, fm: fm)
        let nmrProjectsURL = support.appendingPathComponent("nmr_projects.json", isDirectory: false)
        let nmrStats = measure(url: nmrProjectsURL, fm: fm)

        // Sonstiges innerhalb von Application Support/ChemJournal
        let knownNames: Set<String> = [
            backupsURL.lastPathComponent,
            blobsURL.lastPathComponent,
            versionsURL.lastPathComponent,
            drawingsURL.lastPathComponent,
            aiChatURL.lastPathComponent,
            casURL.lastPathComponent,
            nmrProjectsURL.lastPathComponent,
        ]
        var otherBytes: Int64 = 0
        var otherCount = 0
        if support != dataDir,
           let items = try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for item in items where !knownNames.contains(item.lastPathComponent) {
                let s = measure(url: item, fm: fm)
                otherBytes += s.bytes
                otherCount += s.count
            }
        }

        // 4. Temporär & Cache
        var tempBytes: Int64 = 0
        var tempCount = 0
        var cleanableURLs: [URL] = []

        let resolvedTemp = tempRoot ?? fm.temporaryDirectory
        if let tempItems = try? fm.contentsOfDirectory(at: resolvedTemp, includingPropertiesForKeys: nil, options: []) {
            for item in tempItems {
                let name = item.lastPathComponent
                if name == "ChemJournal" || name.hasPrefix("ChemJournal-") || name.hasPrefix("ReShiki_Export_") {
                    let s = measure(url: item, fm: fm)
                    tempBytes += s.bytes
                    tempCount += max(1, s.count)
                    cleanableURLs.append(item)
                }
            }
        }

        let resolvedCaches = cachesRoot ?? fm.urls(for: .cachesDirectory, in: .userDomainMask).first
        var cacheDisplayURL: URL?
        if let bundleID, !bundleID.isEmpty, let root = resolvedCaches {
            let cacheURL = root.appendingPathComponent(bundleID, isDirectory: true)
            if fm.fileExists(atPath: cacheURL.path) {
                let s = measure(url: cacheURL, fm: fm)
                tempBytes += s.bytes
                tempCount += s.count
                cleanableURLs.append(cacheURL)
                cacheDisplayURL = cacheURL
            }
        }

        var list: [StorageCategory] = [
            StorageCategory(
                id: .app,
                title: String(localized: "Programm"),
                detail: String(localized: "ChemJournal.app inkl. MathJax & Ressourcen"),
                bytes: appStats.bytes,
                itemCount: appStats.count,
                primaryURL: fm.fileExists(atPath: appBundleURL.path) ? appBundleURL : nil,
                isCleanable: false
            ),
            StorageCategory(
                id: .journal,
                title: String(localized: "Journal-Daten"),
                detail: String(localized: "ChemJournalData.json & lokale Sicherungskopie"),
                bytes: journalBytes,
                itemCount: journalCount,
                primaryURL: journalFirstURL ?? (fm.fileExists(atPath: dataDir.path) ? dataDir : nil),
                isCleanable: false
            ),
            StorageCategory(
                id: .backups,
                title: String(localized: "Backups"),
                detail: blobsStats.count > 0
                    ? String(localized: "GFS-gestaffelt, komprimiert · \(blobsStats.count) deduplizierte Bilder")
                    : String(localized: "GFS-gestaffelt (7d täglich, 30d wöchentl., 12M monatl.)"),
                bytes: backupsStats.bytes + blobsStats.bytes,
                itemCount: backupsStats.count + blobsStats.count,
                primaryURL: fm.fileExists(atPath: backupsURL.path) ? backupsURL : nil,
                isCleanable: false
            ),
            StorageCategory(
                id: .versions,
                title: String(localized: "Versionsverlauf"),
                detail: String(localized: "Gespeicherte Stände & gelöschte Ansätze"),
                bytes: versionsStats.bytes,
                itemCount: versionsStats.count,
                primaryURL: fm.fileExists(atPath: versionsURL.path) ? versionsURL : nil,
                isCleanable: false
            ),
            StorageCategory(
                id: .drawings,
                title: String(localized: "Zeichnungen"),
                detail: String(localized: "Editierbare ChemDraw- & ReShiki-Dateien"),
                bytes: drawingsStats.bytes,
                itemCount: drawingsStats.count,
                primaryURL: fm.fileExists(atPath: drawingsURL.path) ? drawingsURL : nil,
                isCleanable: false
            ),
            StorageCategory(
                id: .aiChat,
                title: String(localized: "KI-Chat & Freigaben"),
                detail: String(localized: "Gespräche & lokale Freigaben-Listen"),
                bytes: aiChatStats.bytes,
                itemCount: aiChatStats.count,
                primaryURL: fm.fileExists(atPath: aiChatURL.path) ? aiChatURL : nil,
                isCleanable: false
            ),
            StorageCategory(
                id: .databases,
                title: String(localized: "CAS- & NMR-Daten"),
                detail: String(localized: "Lokaler CAS-Cache & gespeicherte NMR-Projekte"),
                bytes: casStats.bytes + nmrStats.bytes,
                itemCount: casStats.count + nmrStats.count,
                primaryURL: fm.fileExists(atPath: casURL.path) ? casURL : (fm.fileExists(atPath: nmrProjectsURL.path) ? nmrProjectsURL : nil),
                isCleanable: false
            ),
            StorageCategory(
                id: .tempAndCache,
                title: String(localized: "Temporär & Cache"),
                detail: String(localized: "Zwischendateien, PDF-Vorschauen & Web-Cache"),
                bytes: tempBytes,
                itemCount: tempCount,
                primaryURL: cacheDisplayURL ?? cleanableURLs.first,
                isCleanable: true
            ),
        ]

        if otherBytes > 0 {
            list.append(StorageCategory(
                id: .other,
                title: String(localized: "Sonstiges"),
                detail: String(localized: "Weitere Dateien im App-Datenordner"),
                bytes: otherBytes,
                itemCount: otherCount,
                primaryURL: fm.fileExists(atPath: support.path) ? support : nil,
                isCleanable: false
            ))
        }

        list.sort { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.title < rhs.title
        }

        let total = list.reduce(0) { $0 + $1.bytes }
        return StorageReport(
            categories: list,
            totalBytes: total,
            cleanableBytes: tempBytes,
            cleanableURLs: cleanableURLs,
            scannedAt: Date()
        )
    }

    @discardableResult
    static func clearTemporaryFiles(urls: [URL]) -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for url in urls {
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = measure(url: url, fm: fm).bytes
            if (try? fm.removeItem(at: url)) != nil {
                freed += size
            }
        }
        return freed
    }

    private static func measure(url: URL, fm: FileManager) -> (bytes: Int64, count: Int) {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return (0, 0) }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        if !isDir.boolValue {
            let vals = try? url.resourceValues(forKeys: keys)
            let b = Int64(vals?.totalFileAllocatedSize ?? vals?.fileAllocatedSize ?? vals?.fileSize ?? 0)
            return (b, 1)
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else {
            return (0, 0)
        }
        var total: Int64 = 0
        var count = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: keys), vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
            count += 1
        }
        return (total, count)
    }
}
