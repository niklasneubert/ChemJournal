import Foundation
import CryptoKit

/// Only this folder is shared with the agent. The local transcript lives alongside it.
struct AIJournalWorkspace {
    let base: URL
    let providerProjects: URL
    static let projectID = "cf515cfa-2f55-4f7c-b958-bcccac42f27e"
    static let title = "ChemJournal-Laborjournal"

    init(agent: AIAgent) {
        base = AIAgentPaths.workDirectory.appending(path: agent.rawValue, directoryHint: .isDirectory)
        providerProjects = AIAgentPaths.realHome.appending(path: ".gemini/config/projects", directoryHint: .isDirectory)
    }

    init(base: URL, providerProjects: URL) {
        self.base = base
        self.providerProjects = providerProjects
    }

    var directory: URL { base.appending(path: Self.title, directoryHint: .isDirectory) }
    var contextFile: URL { directory.appending(path: "Laborjournal.json") }
    var transcript: URL { base.appending(path: "Gespräch.json") }

    func prepare(for agent: AIAgent) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard agent == .antigravity else { return }
        // The desktop app and CLI share this project registry. Register one dedicated local folder.
        // Preserve any provider-side settings, names or permission edits on subsequent opens.
        try fm.createDirectory(at: providerProjects, withIntermediateDirectories: true)
        let configuration = providerProjects.appending(path: Self.projectID + ".json")
        if fm.fileExists(atPath: configuration.path) {
            let existing = try JSONSerialization.jsonObject(with: Data(contentsOf: configuration)) as? [String: Any]
            guard existing?["id"] as? String == Self.projectID else { throw CocoaError(.fileReadCorruptFile) }
            return
        }
        let resource = ["folderUri": directory.absoluteString]
        let record: [String: Any] = ["id": Self.projectID, "name": Self.title,
            "projectResources": ["resources": [resource]], "settings": [:], "isWorkspaceOnly": false]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: configuration, options: .withoutOverwriting)
    }

    static func journalData(_ projects: [Project]) throws -> Data {
        var copy = projects
        for p in copy.indices {
            copy[p].inventory = nil
            for e in copy[p].experiments.indices {
                for s in copy[p].experiments[e].stages.indices {
                    var stage = copy[p].experiments[e].stages[s]
                    stage.reactionImageData = nil
                    for a in stage.analyses.indices {
                        for f in stage.analyses[a].files.indices {
                            let path = stage.analyses[a].files[f].filePath
                            stage.analyses[a].files[f].filePath = (path as NSString).lastPathComponent
                        }
                    }
                    copy[p].experiments[e].stages[s] = stage
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(copy)
    }

    func refresh(_ projects: [Project]) throws -> Data {
        let data = try Self.journalData(projects)
        if (try? Data(contentsOf: contextFile)) != data {
            try data.write(to: contextFile, options: .atomic)
        }
        return data
    }

    static func fingerprint(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).base64EncodedString()
    }
}
