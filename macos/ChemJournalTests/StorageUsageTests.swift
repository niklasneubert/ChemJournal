import Foundation
import Testing
@testable import ChemJournal

struct StorageUsageTests {
    @Test func scansCategoriesAndExcludesUnrelatedDocuments() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CJStorageTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let appDir = root.appendingPathComponent("ChemJournal.app", isDirectory: true)
        let dataDir = root.appendingPathComponent("Documents", isDirectory: true)
        let supportDir = root.appendingPathComponent("Support", isDirectory: true)
        let cachesDir = root.appendingPathComponent("Caches", isDirectory: true)
        let tempDir = root.appendingPathComponent("Temp", isDirectory: true)
        for d in [appDir, dataDir, supportDir, cachesDir, tempDir] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        let paths = AppPaths(dataDirectory: dataDir, supportDirectory: supportDir)
        paths.createDirectories()

        try Data(repeating: 1, count: 1000).write(to: appDir.appendingPathComponent("bin"))
        try Data(repeating: 2, count: 2000).write(to: dataDir.appendingPathComponent("ChemJournalData.json"))
        // Unrelated file in Documents must NOT be counted
        try Data(repeating: 3, count: 9999).write(to: dataDir.appendingPathComponent("OtherNote.pdf"))
        try Data(repeating: 4, count: 3000).write(to: paths.backupsDirectory.appendingPathComponent("b1.json"))
        try Data(repeating: 5, count: 4000).write(to: paths.versionsDirectory.appendingPathComponent("v1.json"))
        try Data(repeating: 6, count: 500).write(to: paths.casDatabaseFile)
        try Data(repeating: 7, count: 1500).write(to: tempDir.appendingPathComponent("ChemJournal-preview.pdf"))
        let appCache = cachesDir.appendingPathComponent("test.cj.bundle", isDirectory: true)
        try fm.createDirectory(at: appCache, withIntermediateDirectories: true)
        try Data(repeating: 8, count: 2500).write(to: appCache.appendingPathComponent("cache.bin"))

        let report = StorageScanner.scan(
            appBundleURL: appDir,
            paths: paths,
            bundleID: "test.cj.bundle",
            cachesRoot: cachesDir,
            tempRoot: tempDir
        )

        #expect(report.totalBytes > 0)
        #expect(report.cleanableBytes > 0)
        let byID = Dictionary(uniqueKeysWithValues: report.categories.map { ($0.id, $0) })
        #expect((byID[.app]?.bytes ?? 0) >= 1000)
        #expect((byID[.journal]?.bytes ?? 0) >= 2000)
        #expect((byID[.journal]?.itemCount ?? 0) == 1)
        #expect((byID[.backups]?.bytes ?? 0) >= 3000)
        #expect((byID[.versions]?.bytes ?? 0) >= 4000)
        #expect((byID[.databases]?.bytes ?? 0) >= 500)
        #expect((byID[.tempAndCache]?.bytes ?? 0) >= 4000)

        let freed = StorageScanner.clearTemporaryFiles(urls: report.cleanableURLs)
        #expect(freed > 0)
        #expect(fm.fileExists(atPath: dataDir.appendingPathComponent("ChemJournalData.json").path))
        #expect(fm.fileExists(atPath: paths.backupsDirectory.appendingPathComponent("b1.json").path))
        #expect(!fm.fileExists(atPath: tempDir.appendingPathComponent("ChemJournal-preview.pdf").path))
    }
}
