import Foundation

nonisolated enum ChatSharedFileIndex {
    static func context(for question: String, roots: [URL]) -> String {
        var related: [String] = [], preview: [String] = []
        var visited = 0, truncated = false
        let query = question.lowercased()
        for root in roots {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let file as URL in walk {
                if visited >= 25000 { truncated = true; break }
                visited += 1
                guard let flags = try? file.resourceValues(forKeys: Set(keys)), flags.isSymbolicLink != true else {
                    walk.skipDescendants()
                    continue
                }
                guard flags.isRegularFile == true else { continue }
                let relative = file.path.dropFirst(root.path.count).split(separator: "/")
                if relative.contains(where: { part in
                    let name = String(part).lowercased()
                    return name.count >= 2 && query.range(of: name) != nil
                }) {
                    if related.count < 150 { related.append(file.path) } else { truncated = true }
                } else if preview.count < 60 { preview.append(file.path) }
                else { truncated = true }
            }
        }
        let paths = (related.isEmpty ? preview : related).joined(separator: "\n")
        return "Dateipfade aus den aktuellen Freigaben (Auswahl):\n" + paths
            + (truncated ? "\nWeitere Einträge können vorhanden sein." : "")
    }
}
