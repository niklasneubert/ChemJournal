import AppKit
import Foundation
import SQLite3
import Testing
@testable import ChemJournal

@MainActor
struct GeminiConversationTests {
    @Test func legacySessionAndDraftsRemainIndependent() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let space = AIJournalWorkspace(base: dir, providerProjects: dir.appending(path: "registry"))
        try space.prepare(for: .antigravity)
        let legacy = #"{"session":"old-session","digest":"old-hash","messages":[],"draft":"Vorhanden"}"#
        try Data(legacy.utf8).write(to: space.transcript)
        func open() -> GeminiConversations {
            GeminiConversations(first: AIChatModel(agent: .antigravity, assistant: .gemini, workspace: space) { [] })
        }
        let library = open()
        let old = library.selected
        let legacyIndex = #"{"ids":["ID"],"selected":"ID"}"#.replacingOccurrences(of: "ID", with: old.uuidString)
        try Data(legacyIndex.utf8).write(to: dir.appending(path: "Gesprächsliste.json"))
        let migrated = open()
        #expect(migrated.error == nil && migrated.name(for: old) == nil)
        library.rename(old, to: "  Erstes Thema  ")
        #expect(library.current.draft == "Vorhanden")
        library.add()
        let new = library.selected
        #expect(old != new && library.current.draft.isEmpty)
        library.current.draft = "Zweites Thema"
        library.rename(new, to: "Notizen")
        library.rename(new, to: " ")
        library.select(old)
        #expect(library.current.draft == "Vorhanden")
        library.select(new)
        library.close()
        let reopened = open()
        #expect(reopened.ids == [new, old] && reopened.selected == new)
        #expect(reopened.name(for: old) == "Erstes Thema" && reopened.name(for: new) == "Notizen")
        #expect(reopened.current.draft == "Zweites Thema")
        let data = try Data(contentsOf: space.transcript)
        #expect(String(decoding: data, as: UTF8.self).contains("old-session"))
    }

    @Test func nestedBrukerArchiveIsReadOnlyWithinTheShare() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let folder = root.appending(path: "NMR /Rohdaten")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("##$NUC1= <19F>\n##$NS= 64\n".utf8).write(to: folder.appending(path: "acqus"))
        let zip = Process()
        zip.currentDirectoryURL = folder
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "Probe.fel.zip", "acqus"]
        try zip.run()
        zip.waitUntilExit()
        #expect(zip.terminationStatus == 0)
        let question = "Lies '" + folder.appending(path: "Probe.fel.zip").path + "'"
        #expect(ChatNMRMetadata.report(question: question, directories: [root], files: [])?.contains("NUC1=19F") == true)
        #expect(ChatNMRMetadata.report(question: question, directories: [root.appending(path: "LC")], files: []) == nil)
    }

    @Test func pathsAreReloadedAndSingleFilesStayIsolated() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let space = AIJournalWorkspace(base: dir.appending(path: "agent"), providerProjects: dir.appending(path: "registry"))
        try space.prepare(for: .antigravity)
        try space.createSourcesFileIfNeeded()
        let file = dir.appending(path: "Meine Daten.txt")
        let folder = dir.appending(path: "Unterlagen")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("Probe".utf8).write(to: file)
        try ("# Kommentar\n" + folder.path + "\n" + file.path + "\n" + file.path).write(to: space.sourcesFile, atomically: true, encoding: .utf8)
        let sources = try space.sourcesForTurn()
        defer { sources.cleanUp() }
        #expect(sources.folders.count == 2)
        let copies = try #require(sources.copies)
        let listed = try #require(fm.enumerator(atPath: copies.path)?.allObjects as? [String])
        #expect(listed.filter { $0.hasSuffix(file.lastPathComponent) }.count == 1)
        let args = try AIAgent.antigravity.arguments(prompt: "Probe", session: "A", workDirectory: space.directory, folders: sources.folders).args
        #expect(args.contains(folder.resolvingSymlinksInPath().path) && !args.contains(dir.path))
        let settingIndex = try #require(args.firstIndex(of: "--settings"))
        let settings = try JSONDecoder().decode([String: [String: [String]]].self, from: Data(args[settingIndex + 1].utf8))
        #expect(settings["permissions"]?["allow"] == sources.folders.map { "read_file(" + $0.path + ")" })
        #expect(sources.readInstructions(for: "LC").contains("view_file") && sources.readInstructions(for: "LC").contains("find_by_name"))
        #expect(args.contains("--project") && args.contains("A"))
        try Data().write(to: space.sourcesFile)
        #expect(try space.sourcesForTurn().folders.isEmpty)
    }

    @Test func shellToggleDefaultsOffAndUpdatesPromptAndPermissions() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let suiteName = "ChemJournalShellToggleTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(AIJournalWorkspace.allowShellForSharedFiles(in: defaults) == false)
        AIJournalWorkspace.setAllowShellForSharedFiles(true, in: defaults)
        #expect(AIJournalWorkspace.allowShellForSharedFiles(in: defaults) == true)
        AIJournalWorkspace.setAllowShellForSharedFiles(false, in: defaults)
        #expect(AIJournalWorkspace.allowShellForSharedFiles(in: defaults) == false)

        let sources = AIJournalWorkspace.Sources(folders: [dir])

        // Toggle AUS (Default)
        let offDefault = sources.readInstructions(for: "NMR")
        let offExplicit = sources.readInstructions(for: "NMR", allowShellForSharedFiles: false)
        #expect(offDefault == offExplicit)
        #expect(offDefault.contains("Benutze dafür keine Shell, kein run_command und kein Python."))
        #expect(!offDefault.contains("ausschließlich nutzen, um:"))

        // Toggle AN
        let onPrompt = sources.readInstructions(for: "NMR", allowShellForSharedFiles: true)
        #expect(!onPrompt.contains("Benutze dafür keine Shell, kein run_command und kein Python."))
        #expect(onPrompt.contains("aufzulisten"))
        #expect(onPrompt.contains("temporäres/Scratch-Arbeitsverzeichnis"))
        #expect(onPrompt.contains("fid/1r"))
        #expect(onPrompt.contains("nicht verändert, überschrieben oder gelöscht"))
        #expect(onPrompt.contains("kein run_command, kein MCP und keine Shell"))
        #expect(onPrompt.contains("ChemJournal-JSON-Protokoll"))
        #expect(onPrompt.contains("Keine Umgehung von Sandbox- oder Zugriffsbeschränkungen."))
        for tool in ["literature", "search", "calculator", "smart_extract", "cas", "inventory",
                     "convert_unit", "reagent", "yield", "methods", "analysis",
                     "nmr_simulate", "nmr_jcamp", "nmr_parse", "nmr_solvents",
                     "structure_analyze", "structure_export", "export_pdf", "export_experiment", "open_tool"] {
            #expect(onPrompt.contains(tool))
        }

        // CLI-Argumente: Sandbox bleibt in beiden Modi aktiv; `agy` nutzt `command(...)` + `--mode auto` nur bei Opt-in + Freigabe
        let argsOff = try AIAgent.antigravity.arguments(prompt: "Test", session: nil, workDirectory: dir, folders: [dir], allowShellForSharedFiles: false).args
        #expect(argsOff.contains("--sandbox"))
        let modeOffIdx = try #require(argsOff.firstIndex(of: "--mode"))
        #expect(argsOff[modeOffIdx + 1] == "plan")
        let settingsOffIdx = try #require(argsOff.firstIndex(of: "--settings"))
        let settingsOff = try JSONDecoder().decode([String: [String: [String]]].self, from: Data(argsOff[settingsOffIdx + 1].utf8))
        #expect(settingsOff["permissions"]?["allow"] == ["read_file(" + dir.path + ")"])
        #expect(settingsOff["permissions"]?["deny"] == nil)

        let argsOn = try AIAgent.antigravity.arguments(prompt: "Test", session: nil, workDirectory: dir, folders: [dir], allowShellForSharedFiles: true).args
        #expect(argsOn.contains("--sandbox"))
        #expect(!argsOn.contains("--dangerously-skip-permissions"))
        let modeOnIdx = try #require(argsOn.firstIndex(of: "--mode"))
        #expect(argsOn[modeOnIdx + 1] == "auto")
        let settingsOnIdx = try #require(argsOn.firstIndex(of: "--settings"))
        let settingsOn = try JSONDecoder().decode([String: [String: [String]]].self, from: Data(argsOn[settingsOnIdx + 1].utf8))
        #expect(settingsOn["permissions"]?["allow"] == ["read_file(" + dir.path + ")", "command(*)"])
        #expect(settingsOn["permissions"]?["deny"]?.contains("command(rm)") == true)
        #expect(settingsOn["permissions"]?["deny"]?.contains("command(sudo)") == true)

        let argsOnNoFolders = try AIAgent.antigravity.arguments(prompt: "Test", session: nil, workDirectory: dir, folders: [], allowShellForSharedFiles: true).args
        #expect(argsOnNoFolders.contains("--sandbox"))
        let modeNoFoldersIdx = try #require(argsOnNoFolders.firstIndex(of: "--mode"))
        #expect(argsOnNoFolders[modeNoFoldersIdx + 1] == "plan")
        #expect(!argsOnNoFolders.contains("--settings"))

        // Chat-Layout: lange JSON-Zeilen / Dateipfade brechen sauber innerhalb der Blasen um
        #expect(ChatTranscriptView.page.contains("overflow-wrap: anywhere"))
        #expect(ChatTranscriptView.page.contains("box-sizing: border-box"))
        #expect(ChatTranscriptView.page.contains("overflow-x: hidden"))
    }

    @Test func chatModelUsesPersistedShellToggleForTurn() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let shared = dir.appending(path: "Daten")
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        let space = AIJournalWorkspace(base: dir.appending(path: "agent"), providerProjects: dir.appending(path: "registry"))
        try space.prepare(for: .antigravity)
        try (shared.path + "\n").write(to: space.sourcesFile, atomically: true, encoding: .utf8)

        let captureFile = dir.appending(path: "captured_prompt.txt")
        let fake = dir.appending(path: "fake-agent")
        let escapedCapture = captureFile.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let script = #"""
        #!/usr/bin/python3 -I
        import json, sys, pathlib
        message = json.loads(sys.stdin.readline())['message']['content']
        pathlib.Path('__CAPTURE__').write_text(message, encoding='utf-8')
        print(json.dumps({"event":"result","result":{"status":"SUCCESS","conversation_id":"c1","response":"OK"}}))
        """#.replacingOccurrences(of: "__CAPTURE__", with: escapedCapture)
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)

        let suiteName = "ChemJournalModelShellTest." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AIChatModel(agent: .antigravity, assistant: .gemini, workspace: space, executable: fake, defaults: defaults) { [] }

        // Default: AUS
        model.draft = "Zeige Dateien"
        model.send()
        for _ in 0..<250 where model.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        let promptOff = try String(contentsOf: captureFile, encoding: .utf8)
        #expect(promptOff.contains("Benutze dafür keine Shell, kein run_command und kein Python."))

        // Opt-in: AN
        AIJournalWorkspace.setAllowShellForSharedFiles(true, in: defaults)
        model.draft = "Entpacke und werte aus"
        model.send()
        for _ in 0..<250 where model.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        let promptOn = try String(contentsOf: captureFile, encoding: .utf8)
        #expect(!promptOn.contains("Benutze dafür keine Shell, kein run_command und kein Python."))
        #expect(promptOn.contains("fid/1r"))
    }

    @Test func toolFollowUpPreservesActiveShellToggle() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let shared = dir.appending(path: "Daten")
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        let space = AIJournalWorkspace(base: dir.appending(path: "agent"), providerProjects: dir.appending(path: "registry"))
        try space.prepare(for: .antigravity)
        try (shared.path + "\n").write(to: space.sourcesFile, atomically: true, encoding: .utf8)

        let capturePrompt = dir.appending(path: "followup_prompt.txt")
        let captureArgs = dir.appending(path: "followup_args.json")
        let fake = dir.appending(path: "fake-agent-followup")
        let escapedPrompt = capturePrompt.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let escapedArgs = captureArgs.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let script = #"""
        #!/usr/bin/python3 -I
        import json, sys, pathlib, re
        message = json.loads(sys.stdin.readline())['message']['content']
        marker = pathlib.Path('count_followup')
        count = int(marker.read_text()) if marker.exists() else 0
        marker.write_text(str(count + 1))
        if count == 0:
            token = re.search(r'"chemjournal":"([0-9A-Fa-f-]{36})"', message).group(1)
            answer = json.dumps(dict(chemjournal=token, tool="calculator", text="2+2"))
        else:
            pathlib.Path('__PROMPT__').write_text(message, encoding='utf-8')
            pathlib.Path('__ARGS__').write_text(json.dumps(sys.argv[1:]), encoding='utf-8')
            answer = "Fertig"
        print(json.dumps({"event":"result","result":{"status":"SUCCESS","conversation_id":"c2","response":answer}}))
        """#
            .replacingOccurrences(of: "__PROMPT__", with: escapedPrompt)
            .replacingOccurrences(of: "__ARGS__", with: escapedArgs)
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)

        let suiteName = "ChemJournalFollowUpShellTest." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        AIJournalWorkspace.setAllowShellForSharedFiles(true, in: defaults)

        let model = AIChatModel(agent: .antigravity, assistant: .gemini, workspace: space, executable: fake, defaults: defaults) { [] }
        model.draft = "Rechne 2+2 und werte dann die ZIP aus"
        model.send()
        for _ in 0..<500 where model.isRunning { try await Task.sleep(for: .milliseconds(20)) }

        #expect(model.messages.last?.text == "Fertig")
        let followUpPrompt = try String(contentsOf: capturePrompt, encoding: .utf8)
        #expect(!followUpPrompt.contains("Keine Shell verwenden."))
        #expect(followUpPrompt.contains("aktive Shell-/Python-Freigabe"))
        let followUpArgs = try JSONDecoder().decode([String].self, from: Data(contentsOf: captureArgs))
        let modeIdx = try #require(followUpArgs.firstIndex(of: "--mode"))
        #expect(followUpArgs[modeIdx + 1] == "auto")
        let settingsIdx = try #require(followUpArgs.firstIndex(of: "--settings"))
        let settings = try JSONDecoder().decode([String: [String: [String]]].self, from: Data(followUpArgs[settingsIdx + 1].utf8))
        #expect(settings["permissions"]?["allow"]?.contains("command(*)") == true)
    }

    @Test func composerKeyActionHandlesShiftEnterAndEdgeCases() {
        // Return (36) & Numpad-Enter (76) mit Shift -> Zeilenumbruch (inkl. numericPad/capsLock)
        #expect(ChatComposerKeyAction.resolve(keyCode: 36, modifiers: [.shift], hasMarkedText: false) == .insertNewline)
        #expect(ChatComposerKeyAction.resolve(keyCode: 76, modifiers: [.shift, .numericPad], hasMarkedText: false) == .insertNewline)
        #expect(ChatComposerKeyAction.resolve(keyCode: 36, modifiers: [.shift, .capsLock], hasMarkedText: false) == .insertNewline)

        // Option+Enter -> weiterhin Zeilenumbruch
        #expect(ChatComposerKeyAction.resolve(keyCode: 36, modifiers: [.option], hasMarkedText: false) == .insertNewline)
        #expect(ChatComposerKeyAction.resolve(keyCode: 76, modifiers: [.option, .numericPad], hasMarkedText: false) == .insertNewline)

        // Enter ohne Shift und Cmd+Enter -> Senden
        #expect(ChatComposerKeyAction.resolve(keyCode: 36, modifiers: [], hasMarkedText: false) == .send)
        #expect(ChatComposerKeyAction.resolve(keyCode: 76, modifiers: [.numericPad], hasMarkedText: false) == .send)
        #expect(ChatComposerKeyAction.resolve(keyCode: 36, modifiers: [.command], hasMarkedText: false) == .send)

        // Tab & Shift+Tab -> Fokus-Navigation
        #expect(ChatComposerKeyAction.resolve(keyCode: 48, modifiers: [], hasMarkedText: false) == .focusNext)
        #expect(ChatComposerKeyAction.resolve(keyCode: 48, modifiers: [.shift], hasMarkedText: false) == .focusPrevious)

        // Aktive IME-Komposition -> immer durchreichen
        #expect(ChatComposerKeyAction.resolve(keyCode: 36, modifiers: [], hasMarkedText: true) == .passThrough)
        #expect(ChatComposerKeyAction.resolve(keyCode: 36, modifiers: [.shift], hasMarkedText: true) == .passThrough)
        #expect(ChatComposerKeyAction.resolve(keyCode: 76, modifiers: [.shift, .numericPad], hasMarkedText: true) == .passThrough)
        #expect(ChatComposerKeyAction.resolve(keyCode: 48, modifiers: [], hasMarkedText: true) == .passThrough)
    }

    @Test func composerNewlineInsertionPlacesCursorCorrectly() {
        let view = ComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))

        // Am Anfang
        view.string = "Hallo"
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertText("\n", replacementRange: view.selectedRange())
        #expect(view.string == "\nHallo")
        #expect(view.selectedRange() == NSRange(location: 1, length: 0))

        // In der Mitte
        view.string = "HalloWelt"
        view.setSelectedRange(NSRange(location: 5, length: 0))
        view.insertText("\n", replacementRange: view.selectedRange())
        #expect(view.string == "Hallo\nWelt")
        #expect(view.selectedRange() == NSRange(location: 6, length: 0))

        // Am Ende
        view.string = "Ende"
        view.setSelectedRange(NSRange(location: 4, length: 0))
        view.insertText("\n", replacementRange: view.selectedRange())
        #expect(view.string == "Ende\n")
        #expect(view.selectedRange() == NSRange(location: 5, length: 0))

        // Aktive Textauswahl ersetzen
        view.string = "abcXYZdef"
        view.setSelectedRange(NSRange(location: 3, length: 3))
        view.insertText("\n", replacementRange: view.selectedRange())
        #expect(view.string == "abc\ndef")
        #expect(view.selectedRange() == NSRange(location: 4, length: 0))
    }

    @Test func composerHeightIsStableOnTrailingSpacesAndGrowsOnNewline() {
        let font = NSFont.preferredFont(forTextStyle: .body)
        let base = ChatComposerTextView.measureHeight(for: "Ethanol", font: font, width: 420, maxLines: 10, verticalInset: 8)
        let spaced = ChatComposerTextView.measureHeight(for: "Ethanol   ", font: font, width: 420, maxLines: 10, verticalInset: 8)
        let twoLines = ChatComposerTextView.measureHeight(for: "Ethanol\n", font: font, width: 420, maxLines: 10, verticalInset: 8)
        let manyLines = ChatComposerTextView.measureHeight(for: Array(repeating: "Zeile", count: 15).joined(separator: "\n"),
                                                          font: font, width: 420, maxLines: 10, verticalInset: 8)

        #expect(base.clampedHeight == spaced.clampedHeight)
        #expect(twoLines.clampedHeight > base.clampedHeight)
        #expect(manyLines.contentHeight > manyLines.maxHeight)
        #expect(manyLines.clampedHeight == manyLines.maxHeight)
    }

    @Test func chatMarkdownEmbedsAllowedLocalImagesAndRejectsUnsafePaths() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "ChatImgTest-" + UUID().uuidString)
        let outside = fm.temporaryDirectory.appending(path: "ChatImgOut-" + UUID().uuidString)
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: outside)
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)

        // Minimales gültiges 1×1-PNG
        let pngData = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII="))
        let img = root.appending(path: "tge_24_2_full_1H_NMR.png")
        try pngData.write(to: img)
        let txt = root.appending(path: "secret.txt")
        try Data("nicht einbetten".utf8).write(to: txt)
        let outImg = outside.appending(path: "outside.png")
        try pngData.write(to: outImg)

        let md = """
        ![TGE_24_2 Übersicht](\(img.path))
        Link: [tge_24_2_full_1H_NMR.png](\(img.absoluteString))
        ![Txt](\(txt.path))
        ![Outside](\(outImg.path))
        ```
        ![InCode](\(img.path))
        ```
        """
        let html = ChatMarkdown.html(md, allowedImageRoots: [root])
        #expect(html.contains("<img class=\"chat-image\" src=\"data:image/png;base64,"))
        #expect(html.contains("alt=\"TGE_24_2 Übersicht\""))
        #expect(html.contains("<a class=\"local-file\" href=\"#\" data-path=\""))
        #expect(!html.contains("tge<em>24</em>"))
        #expect(!html.contains("secret.txt\" data-path="))
        #expect(!html.contains("outside.png\""))
        #expect(html.contains("![InCode]("))
    }

    @Test func perAgentCapabilitiesAndCliArgumentsMatchAcrossAllAgents() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "AgentCapsTest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let suiteName = "ChemJournalPerAgentCaps." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Default-Werte für alle 3 Agenten: Freigaben/Laborwerkzeuge/Bilder AN, Shell AUS
        for agent in AIAgent.allCases {
            let caps = agent.capabilities(in: defaults)
            #expect(caps.sharedFiles == true)
            #expect(caps.labTools == true)
            #expect(caps.inlineImages == true)
            #expect(caps.allowShell == false)
        }

        // Unabhängiges Umschalten pro Agent
        AIAgent.claudeCode.setCapability("allowShell", true, in: defaults)
        AIAgent.codex.setCapability("inlineImages", false, in: defaults)
        AIAgent.codex.setCapability("labTools", false, in: defaults)
        #expect(AIAgent.claudeCode.capabilities(in: defaults).allowShell == true)
        #expect(AIAgent.codex.capabilities(in: defaults).allowShell == false)
        #expect(AIAgent.antigravity.capabilities(in: defaults).allowShell == false)
        #expect(AIAgent.codex.capabilities(in: defaults).inlineImages == false)
        #expect(AIAgent.codex.capabilities(in: defaults).labTools == false)
        #expect(AIAgent.claudeCode.capabilities(in: defaults).inlineImages == true)

        // Legacy-Fallback für Antigravity bleibt erhalten
        AIJournalWorkspace.setAllowShellForSharedFiles(true, in: defaults)
        #expect(AIAgent.antigravity.capabilities(in: defaults).allowShell == true)

        // Claude Code CLI-Argumente: ohne Freigaben / mit Freigaben ohne Shell / mit Shell
        let claudeNoDir = try AIAgent.claudeCode.arguments(prompt: "Hi", session: nil, workDirectory: dir, folders: [], allowShellForSharedFiles: true).args
        let claudeToolsNoDir = try #require(claudeNoDir.firstIndex(of: "--tools"))
        #expect(claudeNoDir[claudeToolsNoDir + 1] == "")
        #expect(!claudeNoDir.contains("--add-dir"))

        let claudeRead = try AIAgent.claudeCode.arguments(prompt: "Hi", session: nil, workDirectory: dir, folders: [dir], allowShellForSharedFiles: false).args
        let claudeToolsRead = try #require(claudeRead.firstIndex(of: "--tools"))
        #expect(claudeRead[claudeToolsRead + 1] == "Read,Glob,Grep")
        #expect(claudeRead.contains("--add-dir"))
        #expect(claudeRead.contains(dir.path))
        #expect(!claudeRead.contains("--disallowedTools"))

        let claudeShell = try AIAgent.claudeCode.arguments(prompt: "Hi", session: nil, workDirectory: dir, folders: [dir], allowShellForSharedFiles: true).args
        let claudeToolsShell = try #require(claudeShell.firstIndex(of: "--tools"))
        #expect(claudeShell[claudeToolsShell + 1] == "Read,Glob,Grep,Bash")
        let claudeDeny = try #require(claudeShell.firstIndex(of: "--disallowedTools"))
        #expect(claudeShell[claudeDeny + 1].contains("Bash(rm:*)"))
        #expect(claudeShell[claudeDeny + 1].contains("Bash(sudo:*)"))

        // Codex CLI-Argumente: ohne Shell (read-only + shell_tool deaktiviert) vs. mit Shell (workspace-write)
        let codexRead = try AIAgent.codex.arguments(prompt: "Hi", session: nil, workDirectory: dir, folders: [dir], allowShellForSharedFiles: false).args
        #expect(codexRead.contains("shell_tool"))
        let codexSandboxRead = try #require(codexRead.firstIndex(of: "--sandbox"))
        #expect(codexRead[codexSandboxRead + 1] == "read-only")
        #expect(codexRead.contains("--add-dir"))
        #expect(codexRead.contains(dir.path))

        let codexShell = try AIAgent.codex.arguments(prompt: "Hi", session: nil, workDirectory: dir, folders: [dir], allowShellForSharedFiles: true).args
        #expect(!codexShell.contains("shell_tool"))
        #expect(codexShell.contains("computer_use"))
        #expect(codexShell.contains("browser_use"))
        let codexSandboxShell = try #require(codexShell.firstIndex(of: "--sandbox"))
        #expect(codexShell[codexSandboxShell + 1] == "workspace-write")
        #expect(codexShell.contains("--add-dir"))
    }

    @Test func pdfReorderHelperAndThumbnailCombineWork() async throws {
        let a = UUID(), b = UUID(), c = UUID()
        var ids = [a, b, c]

        // Nach vorne ziehen (c auf a)
        #expect(PDFReorderHelper.move(&ids, dragging: c, onto: a) == true)
        #expect(ids == [c, a, b])

        // Nach hinten ziehen (c auf b)
        #expect(PDFReorderHelper.move(&ids, dragging: c, onto: b) == true)
        #expect(ids == [a, b, c])

        // Auf sich selbst ziehen -> keine Änderung
        #expect(PDFReorderHelper.move(&ids, dragging: b, onto: b) == false)
        #expect(ids == [a, b, c])

        // Vorschau-Thumbnail & verlustfreies Zusammenfügen
        let item1 = PDFExportItem(project: "Proj", experiment: Experiment(title: "Erster Ansatz", summary: "A"))
        let item2 = PDFExportItem(project: "Proj", experiment: Experiment(title: "Zweiter Ansatz", summary: "B"))
        let d1 = try await PDFManager.shared.renderItemPDF(item1)
        let d2 = try await PDFManager.shared.renderItemPDF(item2)
        let thumb1 = try #require(PDFManager.previewThumbnail(for: d1))
        #expect(thumb1.pageCount >= 1)
        #expect(thumb1.image.size.width > 0 && thumb1.image.size.height > 0)

        let combined = try PDFManager.shared.combineRenderedPDFs([d2, d1])
        let thumbCombined = try #require(PDFManager.previewThumbnail(for: combined))
        #expect(thumbCombined.pageCount == thumb1.pageCount + (PDFManager.previewThumbnail(for: d2)?.pageCount ?? 0))
    }

    @Test func sharedSourcesEntriesSupportEnableDisableRoundTrip() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: "SharedSourcesTest-" + UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let folderA = dir.appending(path: "OrdnerA")
        let folderB = dir.appending(path: "OrdnerB")
        try fm.createDirectory(at: folderA, withIntermediateDirectories: true)
        try fm.createDirectory(at: folderB, withIntermediateDirectories: true)

        let space = AIJournalWorkspace(base: dir.appending(path: "agent"), providerProjects: dir.appending(path: "registry"))
        try space.prepare(for: .claudeCode)

        let entries = [
            AIJournalWorkspace.SharedSourceEntry(path: folderA.path, isEnabled: true),
            AIJournalWorkspace.SharedSourceEntry(path: folderB.path, isEnabled: false),
        ]
        try space.saveSourceEntries(entries)

        let reloaded = space.loadSourceEntries()
        #expect(reloaded.count == 2)
        #expect(reloaded[0].path == folderA.path && reloaded[0].isEnabled == true)
        #expect(reloaded[1].path == folderB.path && reloaded[1].isEnabled == false)

        // Nur aktive Ordner werden für den Agenten freigegeben
        let sources = try space.sourcesForTurn()
        defer { sources.cleanUp() }
        #expect(sources.folders == [folderA.resolvingSymlinksInPath()])
    }

    @Test func zoteroLibraryReadOnlySearchCollectionsAndFreigabenRoundTrip() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "ZoteroTest-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let zDir = root.appending(path: "Zotero")
        let attDir = zDir.appending(path: "storage/ATT1")
        try fm.createDirectory(at: attDir, withIntermediateDirectories: true)
        let pdfURL = attDir.appending(path: "photocat_2025.pdf")
        try Data("%PDF-1.4 mock".utf8).write(to: pdfURL)

        // Synthetische Zotero-SQLite-Datenbank erstellen
        var db: OpaquePointer?
        let dbPath = zDir.appending(path: "zotero.sqlite").path
        #expect(sqlite3_open(dbPath, &db) == SQLITE_OK)
        let schema = """
        CREATE TABLE itemTypes (itemTypeID INT, typeName TEXT);
        INSERT INTO itemTypes VALUES (1, 'journalArticle'), (2, 'attachment'), (3, 'note');
        CREATE TABLE items (itemID INT, itemTypeID INT, key TEXT);
        INSERT INTO items VALUES (1, 1, 'PUB1'), (2, 1, 'PUB2'), (3, 1, 'DEL1'), (4, 2, 'ATT1');
        CREATE TABLE deletedItems (itemID INT);
        INSERT INTO deletedItems VALUES (3);
        CREATE TABLE fields (fieldID INT, fieldName TEXT);
        INSERT INTO fields VALUES (1, 'title'), (2, 'date'), (3, 'publicationTitle'), (4, 'DOI'), (5, 'abstractNote');
        CREATE TABLE itemDataValues (valueID INT, value TEXT);
        INSERT INTO itemDataValues VALUES
          (1, 'Photocatalytic Thianthrenation'), (2, '2025-04-12'), (3, 'J. Am. Chem. Soc.'), (4, '10.1021/test.001'), (5, 'Visible light aryl coupling'),
          (6, 'Olefin Metathesis Review'), (7, '2022'), (8, 'Chem. Rev.');
        CREATE TABLE itemData (itemID INT, fieldID INT, valueID INT);
        INSERT INTO itemData VALUES
          (1,1,1), (1,2,2), (1,3,3), (1,4,4), (1,5,5),
          (2,1,6), (2,2,7), (2,3,8), (3,1,6);
        CREATE TABLE creators (creatorID INT, firstName TEXT, lastName TEXT);
        INSERT INTO creators VALUES (1, 'Tobias', 'Ritter');
        CREATE TABLE itemCreators (itemID INT, creatorID INT, orderIndex INT);
        INSERT INTO itemCreators VALUES (1, 1, 0);
        CREATE TABLE tags (tagID INT, name TEXT);
        INSERT INTO tags VALUES (1, 'photoredox');
        CREATE TABLE itemTags (itemID INT, tagID INT);
        INSERT INTO itemTags VALUES (1, 1);
        CREATE TABLE collections (collectionID INT, collectionName TEXT, parentCollectionID INT, libraryID INT, key TEXT);
        INSERT INTO collections VALUES (10, 'Synthese', NULL, 1, 'COL_ROOT'), (11, 'Photokatalyse', 10, 1, 'COL_SUB');
        CREATE TABLE collectionItems (collectionID INT, itemID INT);
        INSERT INTO collectionItems VALUES (11, 1);
        CREATE TABLE itemAttachments (itemID INT, parentItemID INT, contentType TEXT, path TEXT);
        INSERT INTO itemAttachments VALUES (4, 1, 'application/pdf', 'storage:photocat_2025.pdf');
        """
        #expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)

        // Stats & Sammlungen
        let stats = try ZoteroLibrary.stats(in: zDir)
        #expect(stats.publications == 2)
        #expect(stats.pdfs == 1)
        #expect(stats.collections == 2)

        let cols = try ZoteroLibrary.listCollections(in: zDir)
        #expect(cols.contains { $0.key == "COL_SUB" && $0.displayPath == "Synthese / Photokatalyse" })

        // Suche über ganze Bibliothek vs. Eltern-Sammlung (rekursiv inkl. Untersammlung)
        let byAuthor = try ZoteroLibrary.searchPublications(in: zDir, terms: ["Ritter"])
        #expect(byAuthor.count == 1)
        #expect(byAuthor[0].doi == "10.1021/test.001")
        #expect(byAuthor[0].pdfPaths == [pdfURL.path])

        let inRootCol = try ZoteroLibrary.searchPublications(in: zDir, terms: [], collectionKey: "COL_ROOT")
        #expect(inRootCol.map(\.key) == ["PUB1"])

        // Persistenz in Freigaben.txt (aktiv mit Sammlung + deaktiviert)
        let space = AIJournalWorkspace(base: root.appending(path: "agent"), providerProjects: root.appending(path: "registry"))
        try space.prepare(for: .antigravity)
        try space.saveSourceEntries([
            AIJournalWorkspace.SharedSourceEntry(path: zDir.path, isEnabled: true, kind: .zotero, collectionKey: "COL_ROOT"),
        ])
        let loaded = space.loadSourceEntries()
        #expect(loaded.count == 1 && loaded[0].kind == .zotero && loaded[0].isEnabled && loaded[0].collectionKey == "COL_ROOT")

        // Sammlungs-Scoping: bei einzelner Sammlung wird nicht das komplette storage/-Verzeichnis freigegeben
        let scopedSources = try space.sourcesForTurn()
        defer { scopedSources.cleanUp() }
        #expect(scopedSources.folders.isEmpty)
        #expect(scopedSources.zoteroLibraries.count == 1)

        // Natives Tool `zotero`
        let colResult = try await GeminiLabTools.execute(
            LabToolCall(chemjournal: "t", tool: "zotero", action: "collections"),
            projects: [], sources: scopedSources
        )
        #expect(colResult.contains("COL_SUB"))
        let searchResult = try await GeminiLabTools.execute(
            LabToolCall(chemjournal: "t", tool: "zotero", terms: ["Thianthrenation"]),
            projects: [], sources: scopedSources
        )
        #expect(searchResult.contains("photocat_2025.pdf"))

        // Deaktivierung (# zotero-off:)
        try space.saveSourceEntries([
            AIJournalWorkspace.SharedSourceEntry(path: zDir.path, isEnabled: false, kind: .zotero, collectionKey: nil),
        ])
        let revoked = try space.sourcesForTurn()
        defer { revoked.cleanUp() }
        #expect(revoked.zoteroLibraries.isEmpty && revoked.folders.isEmpty)

        // Ganze Bibliothek aktiv -> storage/ wird mit freigegeben
        try space.saveSourceEntries([
            AIJournalWorkspace.SharedSourceEntry(path: zDir.path, isEnabled: true, kind: .zotero, collectionKey: nil),
        ])
        let fullSources = try space.sourcesForTurn()
        defer { fullSources.cleanUp() }
        #expect(fullSources.folders.contains(ZoteroLibrary.storageURL(in: zDir).resolvingSymlinksInPath()))
    }

    @Test func labToolCallDecodesNumericValuesAndExecutesYield() async throws {
        let token = UUID().uuidString
        let raw = "{\"chemjournal\":\"\(token)\",\"tool\":\"yield\",\"values\":{\"referenceAmount\":0.01,\"productAmount\":0.00879,\"molarMass\":184.24}}"
        let call = try #require(LabToolCall.parse(raw, token: token))
        #expect(call.tool == "yield")
        #expect(call.values?["referenceAmount"] == "0.01")
        #expect(call.values?["productAmount"] == "0.00879")
        #expect(call.values?["molarMass"] == "184.24")
        let result = try await GeminiLabTools.execute(call, projects: [], sources: AIJournalWorkspace.Sources())
        let parsed = try JSONDecoder().decode([String: Double].self, from: Data(result.utf8))
        #expect(abs((parsed["yield_percent"] ?? 0) - 87.9) < 1e-6)
        #expect(abs((parsed["theoretical_mass_g"] ?? 0) - 1.8424) < 1e-6)
    }
}
