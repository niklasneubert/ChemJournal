import Foundation
import PDFKit

nonisolated enum ChatLiterature {
    struct Hit {
        let score: Int
        let text: String
    }

    static func search(roots: [URL], files: [URL], folder: String, terms: [String]) throws -> String {
        let fm = FileManager.default
        var documents = Set<URL>()
        let formats: Set<String> = ["pdf","txt","md"]
        func eligible(_ url: URL) -> Bool {
            formats.contains(url.pathExtension.lowercased()) &&
            (folder.isEmpty || url.deletingLastPathComponent().pathComponents.contains { $0.localizedCaseInsensitiveContains(folder) })
        }
        for file in files where eligible(file) { documents.insert(file) }
        for root in roots {
            let base = root.standardizedFileURL.resolvingSymlinksInPath()
            let walk = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey,.isSymbolicLinkKey], options: [.skipsHiddenFiles,.skipsPackageDescendants])
            while let url = walk?.nextObject() as? URL {
                try Task.checkCancellation()
                guard eligible(url), url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(base.path + "/"),
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                documents.insert(url)
            }
        }
        let keywords = Set(terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        guard !keywords.isEmpty else { return "Suchbegriffe fehlen." }
        var hits: [Hit] = [], unreadable: [String] = []
        var pages = 0
        for url in documents.sorted(by: { $0.path < $1.path }) {
            var readable = false
            func score(_ raw: String, page: Int) {
                let text = raw.replacingOccurrences(of: "-\n", with: "").replacingOccurrences(of: "\n", with: " ") as NSString
                guard text.length > 0 else { return }
                readable = true
                pages += 1
                // Rank passages, not entire documents: product and workup terms should occur close together.
                for start in stride(from: 0, to: text.length, by: 850) {
                    let part = text.substring(with: NSRange(location: start, length: min(1200,text.length-start)))
                    let lower = part.lowercased()
                    let count = keywords.filter { lower.contains($0) }.count
                    if count > 0 {
                        hits.append(Hit(score: count, text: "\(url.path) · Seite \(page)\n\(part)"))
                        hits.sort { $0.score > $1.score }
                        if hits.count > 12 { hits.removeLast() }
                    }
                }
            }
            if url.pathExtension.lowercased() == "pdf", let pdf = PDFDocument(url: url) {
                for page in 0..<pdf.pageCount {
                    try Task.checkCancellation()
                    if let s = pdf.page(at: page)?.string { score(s,page: page+1) }
                }
            } else if url.pathExtension.lowercased() != "pdf", let s = try? String(contentsOf: url, encoding: .utf8) { score(s,page: 1) }
            if !readable { unreadable.append(url.lastPathComponent) }
        }
        return (["Durchsucht: \(documents.count) Dokumente, \(pages) lesbare Seiten."] +
                (unreadable.isEmpty ? [] : ["Ohne lesbaren Text: " + unreadable.joined(separator: ", ")]) +
                (hits.isEmpty ? ["Keine Texttreffer."] : hits.map(\.text))).joined(separator: "\n\n")
    }
}
