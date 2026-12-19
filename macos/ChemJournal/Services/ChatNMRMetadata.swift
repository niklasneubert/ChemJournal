import Foundation

nonisolated enum ChatNMRMetadata {
    // Match complete paths under a configured root, including Finder paths with spaces.
    static func report(question: String, directories: [URL], files: [URL]) -> String? {
        guard question.localizedCaseInsensitiveContains(".zip") else { return nil }
        var archives = files.filter { $0.pathExtension.lowercased() == "zip" && question.contains($0.path) }
        let text = question.replacingOccurrences(of: "\\ ", with: " ")
        for root in directories {
            let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
            let pattern = NSRegularExpression.escapedPattern(for: prefix) + #"[^\r\n]*?\.(?i:zip)(?=$|[\s'’"’,;:)\]])"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text) else { continue }
                let candidate = URL(fileURLWithPath: String(text[range])).standardizedFileURL.resolvingSymlinksInPath()
                guard candidate.path.hasPrefix(prefix), candidate.pathExtension.lowercased() == "zip" else { continue }
                archives.append(candidate)
            }
        }
        var seen = Set<URL>(), rows: [String] = []
        for url in archives where seen.insert(url).inserted {
            do {
                let listing = try readZIP(["-Z1", url.path])
                let members = listing.components(separatedBy: .newlines).filter { $0 == "acqus" || $0.hasSuffix("/acqus") }
                for name in members.prefix(32) {
                    guard !name.hasPrefix("-"), name.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]\\")) == nil else { continue }
                    let data = try readZIP(["-p", url.path, name])
                    let fields = data.components(separatedBy: .newlines).compactMap { line -> String? in
                        guard line.hasPrefix("##$"), let equals = line.firstIndex(of: "=") else { return nil }
                        let key = String(line.dropFirst(3).prefix { $0 != "=" })
                        guard ["PULPROG", "NUC1", "NUC2", "SFO1", "SOLVENT", "NS"].contains(key) else { return nil }
                        return key + "=" + line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " <>\t\r")).prefix(120)
                    }
                    if !fields.isEmpty { rows.append(url.lastPathComponent + " (" + name + ") · " + fields.joined(separator: ", ")) }
                }
            } catch { rows.append(url.lastPathComponent + " · ZIP-Metadaten konnten nicht gelesen werden.") }
        }
        return rows.isEmpty ? nil : rows.joined(separator: "\n")
    }

    private static func readZIP(_ arguments: [String]) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { try? pipe.fileHandleForReading.close(); process.waitUntilExit() }
        var bytes = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            guard bytes.count + chunk.count <= 2_000_000 else { process.terminate(); throw CocoaError(.fileReadTooLarge) }
            bytes.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
