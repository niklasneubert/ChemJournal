import AppKit
import Combine
import SwiftUI
import WebKit

// Fenster des KI-Chats: ein Tab neben ChemJournal (wie die Web-Apps), herausziehbar als eigenes Fenster. Oben der
// Verlauf (Markdown, Formeln über MathJax wie im Journal), unten das Eingabefeld.

// MARK: - Fenster

final class AIChatWindow: NSWindow, NSWindowDelegate, NSToolbarDelegate {
    let model: AIChatModel
    let conversations: GeminiConversations?
    var onClose: () -> Void = {}

    init(model: AIChatModel) {
        self.model = model
        // Alle drei Agenten (Claude Code, Codex, Antigravity) erhalten benannte Mehr-Gespräche & Freigaben
        conversations = GeminiConversations(first: model)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        title = model.assistant.title
        subtitle = String(localized: "KI-Chat über \(model.agent.title)")
        delegate = self
        minSize = NSSize(width: 420, height: 360)
        if let conversations {
            minSize.width = 640
            contentView = NSHostingView(rootView: GeminiChatWindowContent(chats: conversations))
        } else {
            contentView = NSHostingView(rootView: AIChatView(model: model))
        }

        let toolbar = NSToolbar(identifier: "aiChat")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        self.toolbar = toolbar
        toolbarStyle = .unified
    }

    func windowWillClose(_ notification: Notification) {
        if let conversations { conversations.close() } else { model.close() }
        onClose()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "." { (conversations?.current ?? model).stop(); return true }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Symbolleiste: Neues Gespräch, Web-Apps, Webseite

    private static let newChat = NSToolbarItem.Identifier("newChat")
    private static let website = NSToolbarItem.Identifier("website")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.newChat, .flexibleSpace] + WebAppButtons.identifiers + [Self.website]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if let item = WebAppButtons.item(for: id) { return item }
        switch id {
        case Self.newChat:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: String(localized: "Neues Gespräch"))
            item.label = String(localized: "Neues Gespräch")
            item.toolTip = String(localized: "Neues Gespräch beginnen")
            item.target = self
            item.action = #selector(startNewChat)
            item.isBordered = true
            return item
        case Self.website:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "safari", accessibilityDescription: String(localized: "Webseite öffnen"))
            item.label = String(localized: "Webseite öffnen")
            item.toolTip = String(localized: "Webseite von \(model.assistant.title) in einem Tab öffnen (z. B. für Bilder oder ältere Gespräche)")
            item.target = self
            item.action = #selector(openWebsite)
            item.isBordered = true
            return item
        default:
            return nil
        }
    }

    @objc private func startNewChat() { if let conversations { conversations.add() } else { model.newConversation() } }
    @objc private func openWebsite() { WebAppController.shared.openWebsite(of: model.assistant, from: self) }
}

// MARK: - Inhalt

private struct GeminiChatWindowContent: View {
    @ObservedObject var chats: GeminiConversations
    @State private var allowShellForSharedFiles = false
    @State private var sourceError: String?
    @State private var renameTarget: UUID?
    @State private var enteredName = ""
    @State private var showingRename = false
    @State private var showingSources = false
    @State private var activeSourceCount = 0

    private var agent: AIAgent { chats.current.agent }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 8) {
                Label(AIJournalWorkspace.title, systemImage: "folder").font(.headline).padding(.horizontal)
                Button { chats.add() } label: { Label("Neues Gespräch", systemImage: "square.and.pencil") }
                    .padding(.horizontal)
                List(selection: Binding<UUID?>(get: { chats.selected }, set: { if let id = $0 { chats.select(id) } })) {
                    ForEach(chats.ids, id: \.self) { id in
                        GeminiChatRow(model: chats.model(for: id), customName: chats.name(for: id))
                            .tag(id)
                            .contextMenu {
                                Button("Umbenennen …") {
                                    renameTarget = id
                                    enteredName = chats.name(for: id) ?? chats.model(for: id).messages.first { $0.role == .user }?.text ?? ""
                                    showingRename = true
                                }
                            }
                    }
                }
                Divider()
                Button {
                    showingSources = true
                } label: {
                    Label(activeSourceCount > 0 ? "Freigaben (\(activeSourceCount)) …" : "Freigaben bearbeiten …",
                          systemImage: "folder.badge.gearshape")
                }
                .padding(.horizontal)
                Toggle("Shell / Python für Auswertung freigegebener Dateien erlauben", isOn: Binding(
                    get: { allowShellForSharedFiles },
                    set: { newValue in
                        allowShellForSharedFiles = newValue
                        agent.setCapability("allowShell", newValue)
                        NotificationCenter.default.post(name: NSNotification.Name("aiCapabilitiesChanged"), object: agent)
                    }
                ))
                    .font(.caption)
                    .padding(.horizontal)
                    .help("Erlaubt Shell/Python für \(agent.title) ausschließlich zum Auflisten freigegebener Ordner, Entpacken von Archiven in ein temporäres Verzeichnis sowie Auslesen, Auswerten und Plotten von Dateien (inkl. binärer Rohdaten wie Bruker fid/1r). Originaldateien dürfen nicht verändert werden.")
                if let message = sourceError ?? chats.error { Text(message).font(.caption).foregroundStyle(.red).padding(.horizontal) }
            }
            .onAppear {
                allowShellForSharedFiles = agent.capabilities().allowShell
                activeSourceCount = chats.current.workspace.loadSourceEntries().filter(\.isEnabled).count
            }
            .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("aiCapabilitiesChanged"))) { _ in
                allowShellForSharedFiles = agent.capabilities().allowShell
            }
            .sheet(isPresented: $showingSources) {
                SharedSourcesSheet(workspace: chats.current.workspace, agentTitle: agent.title) { count in
                    activeSourceCount = count
                }
            }
            .padding(.vertical).frame(minWidth: 170, idealWidth: 220, maxWidth: 320)
            AIChatView(model: chats.current).id(chats.selected).frame(minWidth: 360)
        }
        .alert("Umbenennen", isPresented: $showingRename) {
            TextField("Name", text: $enteredName)
            Button("Abbrechen", role: .cancel) {}
            Button("Umbenennen") {
                if let id = renameTarget { chats.rename(id, to: enteredName) }
            }
            .disabled(enteredName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in chats.close() }
    }
}

private struct GeminiChatRow: View {
    @ObservedObject var model: AIChatModel
    let customName: String?
    var body: some View {
        let title = customName ?? model.messages.first { $0.role == .user }?.text ?? String(localized: "Neues Gespräch")
        Label { Text(verbatim: title).lineLimit(1) } icon: {
            Image(systemName: model.isRunning ? "ellipsis.bubble" : "bubble.left")
        }.help(title)
    }
}

private struct SharedSourcesSheet: View {
    let workspace: AIJournalWorkspace
    let agentTitle: String
    let onChangeCount: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [AIJournalWorkspace.SharedSourceEntry] = []
    @State private var zoteroMeta: [UUID: (stats: ZoteroLibrary.Stats?, collections: [ZoteroLibrary.Collection])] = [:]
    @State private var errorMessage: String?

    private var activeCount: Int { entries.filter(\.isEnabled).count }
    private var defaultZoteroAvailable: Bool { ZoteroLibrary.isValidLibrary(ZoteroLibrary.defaultDirectory) }
    private var defaultZoteroAlreadyLinked: Bool {
        let p = ZoteroLibrary.defaultDirectory.standardizedFileURL.path
        return entries.contains { $0.kind == .zotero && $0.expandedPath == p }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Freigaben verwalten").font(.title3.bold())
                    Text("Ordner und Dateien, auf die \(agentTitle) zugreifen darf. Per Schalter zulassen oder entziehen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(activeCount) aktiv")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(activeCount > 0 ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.14), in: Capsule())
                    .foregroundStyle(activeCount > 0 ? Color.accentColor : Color.secondary)
            }

            Divider()

            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("Noch keine Ordner oder Dateien freigegeben.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("Wähle unten einen Ordner oder eine Datei aus – keine Pfadangabe nötig.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach($entries) { $entry in
                            HStack(spacing: 10) {
                                Toggle("", isOn: $entry.isEnabled)
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                    .labelsHidden()
                                    .help(entry.isEnabled ? "Zugriff erlaubt – klicken zum Entziehen" : "Zugriff entzogen – klicken zum Zulassen")
                                    .onChange(of: entry.isEnabled) { _, _ in save() }

                                Image(systemName: entry.kind == .zotero ? "books.vertical.fill" : (entry.isDirectory ? "folder.fill" : "doc.fill"))
                                    .foregroundStyle(!entry.exists ? Color.orange : (entry.isEnabled ? Color.accentColor : Color.secondary))
                                    .frame(width: 18)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(entry.displayName)
                                            .font(.callout.weight(.medium))
                                            .foregroundStyle(entry.isEnabled ? .primary : .secondary)
                                            .lineLimit(1)
                                        if !entry.exists {
                                            Text("fehlt")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.orange.opacity(0.15), in: Capsule())
                                        } else if !entry.isEnabled {
                                            Text("entzogen")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    if entry.kind == .zotero, let stats = zoteroMeta[entry.id]?.stats {
                                        Text("\(entry.shortPath) · \(stats.publications) Einträge · \(stats.pdfs) PDFs")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    } else {
                                        Text(entry.shortPath)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    if entry.kind == .zotero, let cols = zoteroMeta[entry.id]?.collections, !cols.isEmpty {
                                        Picker("Sammlung", selection: Binding<String>(
                                            get: { entry.collectionKey ?? "" },
                                            set: { newKey in
                                                entry.collectionKey = newKey.isEmpty ? nil : newKey
                                                save()
                                            }
                                        )) {
                                            Text("Alle Sammlungen").tag("")
                                            ForEach(cols) { col in
                                                Text("\(col.displayPath) (\(col.itemCount))").tag(col.key)
                                            }
                                        }
                                        .pickerStyle(.menu)
                                        .controlSize(.mini)
                                        .labelsHidden()
                                        .frame(maxWidth: 280, alignment: .leading)
                                        .padding(.top, 2)
                                    }
                                }

                                Spacer(minLength: 4)

                                Button {
                                    let url = URL(fileURLWithPath: entry.expandedPath)
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                } label: {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .disabled(!entry.exists)
                                .help("Im Finder zeigen")

                                Button {
                                    entries.removeAll { $0.id == entry.id }
                                    save()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("Aus Liste entfernen")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(entry.isEnabled ? Color(nsColor: .controlBackgroundColor) : Color.secondary.opacity(0.06))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 150, maxHeight: 280)
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }

            Divider()

            HStack(spacing: 8) {
                Button { pick(directories: true) } label: {
                    Label("Ordner …", systemImage: "folder.badge.plus")
                }
                Button { pick(directories: false) } label: {
                    Label("Datei …", systemImage: "doc.badge.plus")
                }
                Menu {
                    if defaultZoteroAvailable {
                        Button {
                            addZotero(directory: ZoteroLibrary.defaultDirectory)
                        } label: {
                            Label(defaultZoteroAlreadyLinked ? "Standard (~/Zotero) aktivieren" : "Standard-Bibliothek (~/Zotero)", systemImage: "books.vertical")
                        }
                        Divider()
                    }
                    Button { pickZoteroDirectory() } label: {
                        Label("Zotero-Ordner wählen …", systemImage: "folder")
                    }
                } label: {
                    Label("Zotero …", systemImage: "books.vertical")
                }
                Button {
                    do {
                        try workspace.createSourcesFileIfNeeded()
                        NSWorkspace.shared.open(workspace.sourcesFile)
                    } catch { errorMessage = error.localizedDescription }
                } label: {
                    Image(systemName: "doc.plaintext")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Freigaben.txt im Texteditor öffnen")

                Spacer()

                Button("Fertig") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 520)
        .onAppear {
            entries = workspace.loadSourceEntries()
            onChangeCount(activeCount)
            refreshZoteroMetadata()
        }
    }

    private func pickZoteroDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Verknüpfen")
        panel.message = String(localized: "Wähle deinen Zotero-Datenordner (enthält zotero.sqlite und storage/)")
        if defaultZoteroAvailable { panel.directoryURL = ZoteroLibrary.defaultDirectory }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addZotero(directory: url)
    }

    private func addZotero(directory: URL) {
        let stdURL = directory.standardizedFileURL
        guard ZoteroLibrary.isValidLibrary(stdURL) else {
            errorMessage = String(localized: "Im gewählten Ordner wurde keine zotero.sqlite gefunden.")
            return
        }
        let p = stdURL.path
        if let idx = entries.firstIndex(where: { $0.kind == .zotero && $0.expandedPath == p }) {
            entries[idx].isEnabled = true
        } else {
            entries.append(AIJournalWorkspace.SharedSourceEntry(path: p, isEnabled: true, kind: .zotero))
        }
        save()
        refreshZoteroMetadata()
    }

    private func refreshZoteroMetadata() {
        let zoteroEntries = entries.filter { $0.kind == .zotero && $0.exists }
        guard !zoteroEntries.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            var loaded: [UUID: (stats: ZoteroLibrary.Stats?, collections: [ZoteroLibrary.Collection])] = [:]
            for entry in zoteroEntries {
                let url = URL(fileURLWithPath: entry.expandedPath)
                let stats = try? ZoteroLibrary.stats(in: url)
                let cols = (try? ZoteroLibrary.listCollections(in: url)) ?? []
                loaded[entry.id] = (stats, cols)
            }
            await MainActor.run {
                for (k, v) in loaded { zoteroMeta[k] = v }
            }
        }
    }

    private func pick(directories: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directories
        panel.canChooseFiles = !directories
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Freigeben")
        panel.message = directories
            ? String(localized: "Wähle einen oder mehrere Ordner für den KI-Assistenten aus")
            : String(localized: "Wähle eine oder mehrere Dateien für den KI-Assistenten aus")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let p = url.standardizedFileURL.path
            if let idx = entries.firstIndex(where: { $0.expandedPath == p }) {
                entries[idx].isEnabled = true
            } else {
                entries.append(AIJournalWorkspace.SharedSourceEntry(path: p, isEnabled: true))
            }
        }
        save()
    }

    private func save() {
        do {
            try workspace.saveSourceEntries(entries)
            errorMessage = nil
            onChangeCount(activeCount)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct AIChatView: View {
    @ObservedObject var model: AIChatModel
    @State private var allowShellForSharedFiles = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ChatTranscriptView(messages: model.messages, allowedImageRoots: model.allowedImageRoots) { action in
                    switch action {
                    case .login: model.agent.startLogin()
                    case .website: if let window = NSApp.keyWindow { WebAppController.shared.openWebsite(of: model.assistant, from: window) }
                    }
                }
                if model.messages.isEmpty { emptyState }
            }
            if let error = model.storageError {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack(spacing: 8) {
                Text("Journaltexte werden für diesen Chat mit \(model.agent.title) geteilt.")
                    .font(.caption).foregroundStyle(.secondary)
                if allowShellForSharedFiles {
                    HStack(spacing: 4) {
                        Image(systemName: "terminal")
                        Text("Shell / Python aktiv")
                        Button {
                            allowShellForSharedFiles = false
                            model.agent.setCapability("allowShell", false)
                            NotificationCenter.default.post(name: NSNotification.Name("aiCapabilitiesChanged"), object: model.agent)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Shell-/Python-Freigabe deaktivieren")
                        .help("Shell-/Python-Freigabe deaktivieren")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(Color.orange.opacity(0.35)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            composer
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear { allowShellForSharedFiles = model.agent.capabilities().allowShell }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("aiCapabilitiesChanged"))) { _ in
            allowShellForSharedFiles = model.agent.capabilities().allowShell
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.close() }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tint)
            Text(verbatim: model.assistant.title)
                .font(.title2.weight(.semibold))
            if model.agent.isInstalled {
                Text("Dein Gespräch wird auf diesem Mac gespeichert. Beim nächsten Öffnen kannst du hier weiterfragen.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 440)
            } else {
                Text("\(model.agent.title) wurde auf diesem Mac nicht gefunden.")
                    .foregroundStyle(.secondary)
                Button("Webseite öffnen") {
                    if let window = NSApp.keyWindow { WebAppController.shared.openWebsite(of: model.assistant, from: window) }
                }
            }
        }
        .padding(30)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ChatComposerTextView(
                text: $model.draft,
                placeholder: String(localized: "Frage an \(model.assistant.title) …"),
                maxLines: 10,
                onSend: { model.send() }
            )
            if model.isRunning {
                Button { model.stop() } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 22))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Antwort abbrechen (⌘.)")
            } else {
                Button { model.send() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 22))
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.canSend ? Color.accentColor : Color.secondary.opacity(0.5))
                .disabled(!model.canSend)
                .help("Senden (↩) – neue Zeile mit ⇧↩ oder ⌥↩")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)))
        .padding(12)
    }
}

// MARK: - Eingabefeld (Shift+Enter für Zeilenumbruch, Enter zum Senden)

enum ChatComposerKeyAction: Equatable {
    case passThrough
    case insertNewline
    case send
    case focusNext
    case focusPrevious

    /// Bestimmt die Tastenaktion im Chat-Eingabefeld. Während aktiver IME-Komposition
    /// (`hasMarkedText == true`) werden alle Tasten unverändert an die Eingabemethode durchgereicht.
    static func resolve(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, hasMarkedText: Bool) -> Self {
        guard !hasMarkedText else { return .passThrough }
        let relevant = modifiers.intersection([.shift, .option, .command, .control])
        switch keyCode {
        case 36, 76: // Return und Numpad-Enter
            if relevant.contains(.shift) || relevant.contains(.option) { return .insertNewline }
            if relevant.isEmpty || relevant == .command { return .send }
            return .passThrough
        case 48: // Tab
            if relevant == .shift { return .focusPrevious }
            if relevant.isEmpty { return .focusNext }
            return .passThrough
        default:
            return .passThrough
        }
    }
}

struct ChatComposerTextView: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var maxLines: Int = 10
    var onSend: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> ComposerScrollView {
        let scrollView = ComposerScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.maxLines = maxLines

        let textView = ComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        textView.delegate = context.coordinator
        textView.font = NSFont.preferredFont(forTextStyle: .body)
        textView.textColor = .textColor
        textView.insertionPointColor = .textColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = NSSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.string = text
        textView.placeholder = placeholder
        textView.onSend = onSend
        textView.onHeightChange = { [weak scrollView] in
            guard let scrollView else { return }
            scrollView.syncVerticalScrolling()
            scrollView.invalidateIntrinsicContentSize()
        }

        scrollView.documentView = textView
        scrollView.composerTextView = textView
        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView

        DispatchQueue.main.async {
            if let window = scrollView.window, window.firstResponder !== textView {
                window.makeFirstResponder(textView)
            }
        }
        return scrollView
    }

    func updateNSView(_ scrollView: ComposerScrollView, context: Context) {
        context.coordinator.parent = self
        scrollView.maxLines = maxLines
        guard let textView = context.coordinator.textView else { return }
        textView.onSend = onSend
        textView.placeholder = placeholder
        if !textView.hasMarkedText(), textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            let length = (text as NSString).length
            let safeLocation = min(selected.location, length)
            let safeLength = min(selected.length, length - safeLocation)
            textView.setSelectedRange(NSRange(location: safeLocation, length: safeLength))
            textView.needsDisplay = true
            scrollView.syncVerticalScrolling()
            scrollView.invalidateIntrinsicContentSize()
        }
    }

    /// Seiteneffektfreie Höhenberechnung: verändert niemals den Frame, die Container-Größe
    /// oder den Scroll-Offset des aktiven `NSTextView`. Dadurch springt oder scrollt der
    /// Text beim Tippen (insbesondere bei Leerzeichen) nicht mehr.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scrollView: ComposerScrollView, context: Context) -> CGSize? {
        guard let textView = context.coordinator.textView else { return nil }
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            width = proposed
        } else if scrollView.bounds.width > 0 {
            width = scrollView.bounds.width
        } else {
            return nil
        }
        let font = textView.font ?? NSFont.preferredFont(forTextStyle: .body)
        let insetHeight = textView.textContainerInset.height * 2
        let targetHeight = Self.measureHeight(
            for: text,
            font: font,
            width: width,
            maxLines: maxLines,
            verticalInset: insetHeight
        ).clampedHeight
        return CGSize(width: width, height: targetHeight)
    }

    static func measureHeight(for text: String,
                              font: NSFont,
                              width: CGFloat,
                              maxLines: Int,
                              verticalInset: CGFloat) -> (contentHeight: CGFloat, clampedHeight: CGFloat, maxHeight: CGFloat) {
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let layoutManager = NSLayoutManager()
        let safeWidth = max(1, width)
        let container = NSTextContainer(size: NSSize(width: safeWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        let used = layoutManager.usedRect(for: container)
        let extra = layoutManager.extraLineFragmentRect
        let rawHeight = extra.height > 0 ? max(used.maxY, extra.maxY) : used.height
        let lineHeight = layoutManager.defaultLineHeight(for: font)
        let minHeight = ceil(lineHeight + verticalInset)
        let maxHeight = ceil(lineHeight * CGFloat(max(1, maxLines)) + verticalInset)
        let contentHeight = max(rawHeight, lineHeight) + verticalInset
        let clampedHeight = min(max(ceil(contentHeight), minHeight), maxHeight)
        return (contentHeight, clampedHeight, maxHeight)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatComposerTextView
        weak var textView: ComposerNSTextView?
        weak var scrollView: ComposerScrollView?

        init(parent: ChatComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            let updated = textView.string
            if parent.text != updated {
                parent.text = updated
            }
            textView.needsDisplay = true
            scrollView?.syncVerticalScrolling()
            scrollView?.invalidateIntrinsicContentSize()
        }
    }
}

final class ComposerScrollView: NSScrollView {
    weak var composerTextView: ComposerNSTextView?
    var maxLines: Int = 10

    override func layout() {
        super.layout()
        guard let textView = composerTextView else { return }
        let width = contentView.bounds.width
        if width > 0, abs(textView.frame.width - width) > 0.5 {
            textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
            textView.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        syncVerticalScrolling()
    }

    func syncVerticalScrolling() {
        guard let textView = composerTextView else { return }
        let width = contentView.bounds.width
        guard width > 0 else { return }
        let font = textView.font ?? NSFont.preferredFont(forTextStyle: .body)
        let insetHeight = textView.textContainerInset.height * 2
        let metrics = ChatComposerTextView.measureHeight(
            for: textView.string,
            font: font,
            width: width,
            maxLines: maxLines,
            verticalInset: insetHeight
        )
        let needsScroll = metrics.contentHeight > metrics.maxHeight + 0.5
        if hasVerticalScroller != needsScroll {
            hasVerticalScroller = needsScroll
        }
        if !needsScroll, contentView.bounds.origin.y != 0 {
            contentView.scroll(to: NSPoint(x: 0, y: 0))
            reflectScrolledClipView(contentView)
        }
    }
}

final class ComposerNSTextView: NSTextView {
    var placeholder: String = "" { didSet { needsDisplay = true } }
    var onSend: () -> Void = {}
    var onHeightChange: () -> Void = {}

    override func keyDown(with event: NSEvent) {
        switch ChatComposerKeyAction.resolve(keyCode: event.keyCode,
                                             modifiers: event.modifierFlags,
                                             hasMarkedText: hasMarkedText()) {
        case .insertNewline:
            insertText("\n", replacementRange: selectedRange())
            onHeightChange()
            if enclosingScrollView?.hasVerticalScroller == true {
                scrollRangeToVisible(selectedRange())
            }
        case .send:
            onSend()
        case .focusNext:
            window?.selectNextKeyView(self)
        case .focusPrevious:
            window?.selectPreviousKeyView(self)
        case .passThrough:
            super.keyDown(with: event)
        }
    }

    override func doCommand(by selector: Selector) {
        if !hasMarkedText() {
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                window?.selectNextKeyView(self)
                return
            case #selector(NSResponder.insertBacktab(_:)):
                window?.selectPreviousKeyView(self)
                return
            default:
                break
            }
        }
        super.doCommand(by: selector)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.preferredFont(forTextStyle: .body),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        let inset = textContainerInset
        let padding = textContainer?.lineFragmentPadding ?? 0
        let rect = NSRect(x: inset.width + padding,
                          y: inset.height,
                          width: max(0, bounds.width - 2 * (inset.width + padding)),
                          height: max(0, bounds.height - 2 * inset.height))
        (placeholder as NSString).draw(in: rect, withAttributes: attrs)
    }
}

// MARK: - Verlauf

enum ChatTranscriptAction { case login, website }

/// Verlauf in einer Webansicht: Markdown als HTML, Formeln über MathJax. Während eine Antwort einläuft, wird nur
/// ihr Text erneuert; Formeln werden gesetzt, sobald sie fertig ist.
struct ChatTranscriptView: NSViewRepresentable {
    var messages: [AIChatMessage]
    var allowedImageRoots: [URL] = []
    var onAction: (ChatTranscriptAction) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let controller = config.userContentController
        controller.add(WeakHandler(context.coordinator), name: "chat")
        let mathConfig = """
        window.MathJax = { tex: { inlineMath: [['$','$'],['\\\\(','\\\\)']], displayMath: [['$$','$$'],['\\\\[','\\\\]']], \
        packages: {'[+]': ['mhchem']} }, svg: { fontCache: 'global' }, startup: { typeset: false } };
        """
        controller.addUserScript(WKUserScript(source: mathConfig, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if let script = MathJaxResource.script {
            controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        webView.loadHTMLString(Self.page, baseURL: nil)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onAction = onAction
        context.coordinator.allowedImageRoots = allowedImageRoots
        context.coordinator.update(messages)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "chat")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var webView: WKWebView?
        var onAction: ((ChatTranscriptAction) -> Void)?
        var allowedImageRoots: [URL] = []
        private var isLoaded = false
        private var pending: [AIChatMessage]?
        private var flushScheduled = false
        /// Zuletzt gesendetes HTML je Nachricht – nur Geändertes geht an die Seite.
        private var sentHTML: [UUID: String] = [:]
        private var texts: [UUID: String] = [:]

        func update(_ messages: [AIChatMessage]) {
            pending = messages
            guard !flushScheduled else { return }
            flushScheduled = true
            // Höchstens ~12 Mal pro Sekunde neu zeichnen, während eine Antwort einläuft
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.flushScheduled = false
                self?.flush()
            }
        }

        private func flush() {
            guard isLoaded, let messages = pending, let webView else { return }
            pending = nil
            var payload: [[String: Any]] = []
            var live = Set<UUID>()
            for m in messages {
                live.insert(m.id)
                texts[m.id] = m.text
                let html: String
                switch m.role {
                case .user: html = ChatMarkdown.plainHTML(m.text)
                case .assistant, .notice: html = ChatMarkdown.html(m.text, allowedImageRoots: allowedImageRoots)
                }
                let key = html + (m.isStreaming ? "…" : "")
                var entry: [String: Any] = ["id": m.id.uuidString, "role": m.role.rawValue, "streaming": m.isStreaming]
                if sentHTML[m.id] != key {
                    sentHTML[m.id] = key
                    entry["html"] = html
                }
                if m.offersLogin { entry["login"] = String(localized: "Anmelden …") }
                if m.offersWebsite { entry["website"] = String(localized: "Webseite öffnen") }
                if m.role == .assistant, !m.isStreaming { entry["copy"] = String(localized: "Kopieren") }
                payload.append(entry)
            }
            sentHTML = sentHTML.filter { live.contains($0.key) }
            texts = texts.filter { live.contains($0.key) }
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            webView.evaluateJavaScript("render(\(json))")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoaded = true
            sentHTML = [:]
            flush()
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            // Links aus Antworten im Standardbrowser öffnen
            if action.navigationType == .linkActivated, let url = action.request.url {
                if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(action.navigationType == .other ? .allow : .cancel)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
            switch action {
            case "copy":
                if let id = (body["id"] as? String).flatMap(UUID.init(uuidString:)), let text = texts[id] {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            case "login": onAction?(.login)
            case "website": onAction?(.website)
            case "openFile":
                if let rawPath = body["path"] as? String,
                   let url = ChatMarkdownImages.validatedFileURL(for: rawPath, allowedRoots: allowedImageRoots) {
                    NSWorkspace.shared.open(url)
                }
            default: break
            }
        }
    }

    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            target?.userContentController(c, didReceive: m)
        }
    }

    // MARK: Seite

    static let page = """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <style>
    :root { color-scheme: light dark; --text: #1d1d1f; --muted: #6e6e73; --user: rgba(0,122,255,.12); --code: rgba(0,0,0,.05);
            --border: rgba(0,0,0,.12); --notice: rgba(255,149,0,.12); --noticeBorder: rgba(255,149,0,.45); --link: #0066cc; }
    @media (prefers-color-scheme: dark) {
      :root { --text: #f5f5f7; --muted: #a1a1a6; --user: rgba(10,132,255,.28); --code: rgba(255,255,255,.08);
              --border: rgba(255,255,255,.16); --notice: rgba(255,159,10,.14); --noticeBorder: rgba(255,159,10,.5); --link: #4da3ff; }
    }
    *, *::before, *::after { box-sizing: border-box; }
    html, body { margin: 0; background: transparent; overflow-x: hidden; }
    body { font: 13.5px/1.55 -apple-system, BlinkMacSystemFont, sans-serif; color: var(--text); -webkit-font-smoothing: antialiased; }
    #chat { width: 100%; max-width: 820px; margin: 0 auto; padding: 18px 22px 8px; }
    .msg { margin: 0 0 16px; display: flex; flex-direction: column; min-width: 0; max-width: 100%; }
    .msg.user { align-items: flex-end; }
    .bubble { min-width: 0; max-width: 100%; overflow-wrap: anywhere; word-break: break-word; }
    .msg.user .bubble { background: var(--user); padding: 8px 12px; border-radius: 14px; max-width: 78%; white-space: normal; }
    .msg.notice .bubble { background: var(--notice); border: 1px solid var(--noticeBorder); padding: 10px 12px; border-radius: 10px; overflow-x: auto; }
    .bubble > :first-child { margin-top: 0; } .bubble > :last-child { margin-bottom: 0; }
    p { margin: 0 0 .65em; overflow-wrap: anywhere; word-break: break-word; } ul, ol { margin: 0 0 .65em; padding-left: 1.5em; } li { margin: .15em 0; overflow-wrap: anywhere; word-break: break-word; }
    h1, h2, h3, h4, h5, h6 { margin: .9em 0 .4em; line-height: 1.3; overflow-wrap: anywhere; }
    h1 { font-size: 1.35em; } h2 { font-size: 1.22em; } h3 { font-size: 1.1em; } h4, h5, h6 { font-size: 1em; }
    code { font: 12px ui-monospace, SFMono-Regular, Menlo, monospace; background: var(--code); padding: 1px 4px; border-radius: 4px; overflow-wrap: anywhere; word-break: break-word; }
    pre { background: var(--code); padding: 10px 12px; border-radius: 8px; overflow-x: auto; max-width: 100%; margin: 0 0 .65em; }
    pre code { background: none; padding: 0; white-space: pre; overflow-wrap: normal; word-break: normal; }
    blockquote { margin: 0 0 .65em; padding-left: 10px; border-left: 3px solid var(--border); color: var(--muted); overflow-wrap: anywhere; word-break: break-word; }
    table { border-collapse: collapse; margin: 0 0 .75em; font-size: .95em; display: block; overflow-x: auto; max-width: 100%; }
    th, td { border: 1px solid var(--border); padding: 4px 9px; text-align: left; vertical-align: top; }
    th { background: var(--code); }
    hr { border: none; border-top: 1px solid var(--border); margin: 1em 0; }
    a { color: var(--link); overflow-wrap: anywhere; word-break: break-word; }
    .chat-figure { margin: .65em 0; max-width: 100%; }
    .chat-image { display: block; max-width: 100%; height: auto; border-radius: 8px; border: 1px solid var(--border); background: #fff; cursor: zoom-in; }
    .chat-figure figcaption { margin-top: 4px; font-size: 12px; color: var(--muted); overflow-wrap: anywhere; }
    a.local-file { cursor: pointer; }
    mjx-container[display="true"] { margin: .6em 0 !important; overflow-x: auto; overflow-y: hidden; max-width: 100%; }
    .actions { margin-top: 6px; display: flex; gap: 8px; }
    .actions button { font: 12px -apple-system, sans-serif; color: var(--muted); background: transparent; border: 1px solid var(--border);
                      border-radius: 6px; padding: 2px 9px; cursor: default; }
    .actions button:hover { color: var(--text); }
    .msg.notice .actions button { color: var(--text); }
    .msg.assistant .actions { opacity: 0; transition: opacity .15s; } .msg.assistant:hover .actions { opacity: 1; }
    .dots { display: inline-flex; gap: 4px; padding: 6px 0; } .dots i { width: 6px; height: 6px; border-radius: 3px; background: var(--muted);
            animation: blink 1.2s infinite ease-in-out; } .dots i:nth-child(2) { animation-delay: .2s; } .dots i:nth-child(3) { animation-delay: .4s; }
    @keyframes blink { 0%, 80%, 100% { opacity: .25; } 40% { opacity: 1; } }
    </style></head><body><div id="chat"></div>
    <script>
    const chat = document.getElementById('chat');
    function nearBottom() { return window.innerHeight + window.scrollY >= document.body.scrollHeight - 60; }
    function toBottom() { window.scrollTo(0, document.body.scrollHeight); }
    function post(action, id) { window.webkit.messageHandlers.chat.postMessage({ action: action, id: id || '' }); }
    function typeset(el, stick) {
      if (!(window.MathJax && MathJax.startup && MathJax.startup.promise)) return;
      MathJax.startup.promise.then(() => MathJax.typesetPromise([el])).then(() => { if (stick) toBottom(); }).catch(() => {});
    }
    function render(list) {
      const stick = nearBottom();
      const keep = new Set();
      let previous = null;
      for (const m of list) {
        const domId = 'm-' + m.id;
        keep.add(domId);
        let el = document.getElementById(domId);
        if (!el) {
          el = document.createElement('div'); el.id = domId;
          el.innerHTML = '<div class="bubble"></div><div class="actions"></div>';
        }
        if (previous ? previous.nextSibling !== el : chat.firstChild !== el) chat.insertBefore(el, previous ? previous.nextSibling : chat.firstChild);
        previous = el;
        el.className = 'msg ' + m.role;
        const bubble = el.firstChild, actions = el.lastChild;
        if (m.html !== undefined || el.dataset.streaming !== String(m.streaming)) {
          const html = m.html !== undefined ? m.html : (el.dataset.html || '');
          el.dataset.html = html;
          bubble.innerHTML = (html || (m.streaming ? '' : '')) + (m.streaming && !html ? '<span class="dots"><i></i><i></i><i></i></span>' : '');
          if (!m.streaming) typeset(bubble, stick);
        }
        el.dataset.streaming = String(m.streaming);
        let buttons = '';
        if (m.copy) buttons += '<button data-a="copy">' + m.copy + '</button>';
        if (m.login) buttons += '<button data-a="login">' + m.login + '</button>';
        if (m.website) buttons += '<button data-a="website">' + m.website + '</button>';
        if (actions.dataset.b !== buttons) {
          actions.dataset.b = buttons; actions.innerHTML = buttons; actions.style.display = buttons ? '' : 'none';
          actions.querySelectorAll('button').forEach(b => b.onclick = () => {
            post(b.dataset.a, m.id);
            if (b.dataset.a === 'copy') { const t = b.textContent; b.textContent = '✓'; setTimeout(() => b.textContent = t, 1200); }
          });
        }
        bubble.querySelectorAll('img.chat-image[data-path], a.local-file[data-path]').forEach(node => {
          node.onclick = (e) => {
            e.preventDefault();
            window.webkit.messageHandlers.chat.postMessage({ action: 'openFile', path: node.dataset.path });
          };
        });
      }
      [...chat.children].forEach(c => { if (!keep.has(c.id)) c.remove(); });
      if (stick) toBottom();
    }
    </script></body></html>
    """
}

// MARK: - Markdown

/// Kleiner Markdown-Umsetzer für Antworten: Absätze, Überschriften, Listen, Zitate, Tabellen, Code, fett/kursiv,
/// Links. Formeln ($…$, $$…$$, \(…\), \[…\], \ce{…}) bleiben unverändert für MathJax.
nonisolated enum ChatMarkdown {
    /// Frage des Nutzers: nur Zeilenumbrüche, kein Markdown (Formeln setzt MathJax trotzdem).
    static func plainHTML(_ text: String) -> String {
        escape(text).replacingOccurrences(of: "\n", with: "<br>")
    }

    static func html(_ source: String, allowedImageRoots: [URL] = []) -> String {
        let (text, math) = protectMath(source.replacingOccurrences(of: "\r\n", with: "\n"))
        let (withMedia, media) = protectLocalMedia(text, allowedRoots: allowedImageRoots)
        let html = blocks(withMedia.components(separatedBy: "\n"))
        return restore(restore(html, math), media, open: mediaOpen, close: mediaClose, escapeContent: false)
    }

    // MARK: Blöcke

    private static func blocks(_ lines: [String]) -> String {
        var out = ""
        var paragraph: [String] = []
        var i = 0
        func flush() {
            guard !paragraph.isEmpty else { return }
            out += "<p>" + paragraph.map(inline).joined(separator: "<br>") + "</p>"
            paragraph = []
        }
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Codeblock
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let fence = String(trimmed.prefix(3))
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { code.append(lines[i]); i += 1 }
                i += 1
                out += "<pre><code>" + escape(code.joined(separator: "\n")) + "</code></pre>"
                continue
            }
            if trimmed.isEmpty { flush(); i += 1; continue }

            // Überschrift
            if let level = headingLevel(trimmed) {
                flush()
                let content = trimmed.dropFirst(level).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
                out += "<h\(level)>" + inline(content) + "</h\(level)>"
                i += 1
                continue
            }
            // Trennlinie
            if matches(trimmed, #"^([-*_])(\s*\1){2,}$"#) { flush(); out += "<hr>"; i += 1; continue }

            // Zitat
            if trimmed.hasPrefix(">") {
                flush()
                var quoted: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var q = lines[i].trimmingCharacters(in: .whitespaces).dropFirst()
                    if q.hasPrefix(" ") { q = q.dropFirst() }
                    quoted.append(String(q))
                    i += 1
                }
                out += "<blockquote>" + blocks(quoted) + "</blockquote>"
                continue
            }

            // Tabelle: Kopfzeile + Trennzeile |---|---|
            if trimmed.contains("|"), i + 1 < lines.count,
               matches(lines[i + 1].trimmingCharacters(in: .whitespaces), #"^\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?$"#) {
                flush()
                let header = cells(trimmed)
                out += "<table><thead><tr>" + header.map { "<th>" + inline($0) + "</th>" }.joined() + "</tr></thead><tbody>"
                i += 2
                while i < lines.count {
                    let row = lines[i].trimmingCharacters(in: .whitespaces)
                    guard row.contains("|"), !row.isEmpty else { break }
                    out += "<tr>" + cells(row).map { "<td>" + inline($0) + "</td>" }.joined() + "</tr>"
                    i += 1
                }
                out += "</tbody></table>"
                continue
            }

            // Liste
            if listItem(line) != nil {
                flush()
                var items: [(indent: Int, ordered: Bool, number: Int, text: String)] = []
                while i < lines.count {
                    let l = lines[i]
                    if let item = listItem(l) {
                        items.append(item)
                    } else if !l.trimmingCharacters(in: .whitespaces).isEmpty, l.hasPrefix(" ") || l.hasPrefix("\t"), !items.isEmpty {
                        items[items.count - 1].text += "\n" + l.trimmingCharacters(in: .whitespaces)   // Fortsetzungszeile
                    } else if l.trimmingCharacters(in: .whitespaces).isEmpty, i + 1 < lines.count, listItem(lines[i + 1]) != nil {
                        // Leerzeile zwischen Listenpunkten
                    } else {
                        break
                    }
                    i += 1
                }
                out += list(items[...])
                continue
            }

            paragraph.append(trimmed)
            i += 1
        }
        flush()
        return out
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.count > hashes, line[line.index(line.startIndex, offsetBy: hashes)] == " " else { return nil }
        return hashes
    }

    private static func listItem(_ line: String) -> (indent: Int, ordered: Bool, number: Int, text: String)? {
        guard let m = firstMatch(line, #"^(\s*)([-*+•]|(\d{1,3})[.)])\s+(.*)$"#) else { return nil }
        let indent = m[1].replacingOccurrences(of: "\t", with: "    ").count
        let number = Int(m[3]) ?? 1
        return (indent, !m[3].isEmpty, number, m[4])
    }

    /// Verschachtelte Listen nach Einrückung.
    private static func list(_ items: ArraySlice<(indent: Int, ordered: Bool, number: Int, text: String)>) -> String {
        guard let first = items.first else { return "" }
        let base = first.indent
        let tag = first.ordered ? "ol" : "ul"
        var out = first.ordered && first.number != 1 ? "<ol start=\"\(first.number)\">" : "<\(tag)>"
        var index = items.startIndex
        while index < items.endIndex {
            let item = items[index]
            var end = index + 1
            while end < items.endIndex, items[end].indent > base { end += 1 }
            let text = item.text.split(separator: "\n", omittingEmptySubsequences: false).map { inline(String($0)) }.joined(separator: "<br>")
            out += "<li>" + text + (end > index + 1 ? list(items[(index + 1)..<end]) : "") + "</li>"
            index = end
        }
        return out + "</\(tag)>"
    }

    private static func cells(_ row: String) -> [String] {
        var r = row
        if r.hasPrefix("|") { r.removeFirst() }
        if r.hasSuffix("|") { r.removeLast() }
        return r.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // MARK: Inline

    private static func inline(_ text: String) -> String {
        // Inline-Code zuerst abtrennen: darin keine Formatierung
        let parts = text.components(separatedBy: "`")
        var out = ""
        for (n, part) in parts.enumerated() {
            if n % 2 == 1, n < parts.count - 1 {
                out += "<code>" + escape(part) + "</code>"
            } else {
                if n % 2 == 1 { out += "`" }   // ungepaartes Backtick
                out += formatted(escape(part))
            }
        }
        return out
    }

    private static func formatted(_ s: String) -> String {
        var s = s
        s = replace(s, #"\[([^\]]+)\]\(((?:https?|mailto):[^\s)]+)\)"#, "<a href=\"$2\">$1</a>")
        s = replace(s, #"\*\*(?=\S)(.+?)(?<=\S)\*\*"#, "<strong>$1</strong>")
        s = replace(s, #"(?<![\w])__(?=\S)(.+?)(?<=\S)__(?![\w])"#, "<strong>$1</strong>")
        s = replace(s, #"(?<![\*\w])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?![\*\w])"#, "<em>$1</em>")
        s = replace(s, #"(?<![\w])_(?=[^\s_])(.+?)(?<=[^\s_])_(?![\w])"#, "<em>$1</em>")
        s = replace(s, #"~~(?=\S)(.+?)(?<=\S)~~"#, "<del>$1</del>")
        return s
    }

    // MARK: Formeln schützen

    private static let open = "\u{E000}", close = "\u{E001}"
    private static let mediaOpen = "\u{E002}", mediaClose = "\u{E003}"

    /// Wandelt lokale Markdown-Bilder (`![alt](/pfad.png)` oder `![alt](file:///pfad.png)`)
    /// und lokale Dateilinks (`[label](file:///pfad.png)`) vor Emphasis/Escape-Regeln um,
    /// damit Unterstriche in Dateinamen (`tge_24_2_full_1H_NMR.png`) nie zu `<em>` werden.
    private static func protectLocalMedia(_ text: String, allowedRoots: [URL]) -> (String, [String]) {
        guard !allowedRoots.isEmpty else { return (text, []) }
        var replacements: [String] = []
        var result = text

        func stash(_ html: String) -> String {
            let token = mediaOpen + String(replacements.count) + mediaClose
            replacements.append(html)
            return token
        }

        // 1. Markdown-Bilder: ![alt](<pfad mit leerzeichen>) oder ![alt](pfad)
        // Codeblöcke (```…```) und Inline-Code (`…`) werden unverändert gelassen.
        let imgPattern = #"!\[([^\]]*)\]\((?:<([^>\n]+)>|([^)\n]+))\)"#
        let fileLinkPattern = #"\[([^\]]+)\]\((file://[^)\s]+)\)"#
        var lines = result.components(separatedBy: "\n")
        var inFence = false
        var fenceMarker = ""
        for idx in lines.indices {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = String(trimmed.prefix(3))
                if !inFence { inFence = true; fenceMarker = marker }
                else if marker == fenceMarker { inFence = false; fenceMarker = "" }
                continue
            }
            if inFence { continue }
            var segments = lines[idx].components(separatedBy: "`")
            for segIdx in segments.indices where segIdx % 2 == 0 {
                var seg = segments[segIdx]
                if let re = regex(imgPattern) {
                    let matches = re.matches(in: seg, range: NSRange(seg.startIndex..., in: seg))
                    for m in matches.reversed() {
                        guard let fullRange = Range(m.range, in: seg),
                              let altRange = Range(m.range(at: 1), in: seg) else { continue }
                        let rawTargetRange = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
                        guard let targetRange = Range(rawTargetRange, in: seg) else { continue }
                        let alt = String(seg[altRange])
                        let rawTarget = String(seg[targetRange]).trimmingCharacters(in: .whitespaces)
                        if let tag = ChatMarkdownImages.imageHTML(alt: alt, rawTarget: rawTarget, allowedRoots: allowedRoots) {
                            seg.replaceSubrange(fullRange, with: stash(tag))
                        }
                    }
                }
                if let re = regex(fileLinkPattern) {
                    let matches = re.matches(in: seg, range: NSRange(seg.startIndex..., in: seg))
                    for m in matches.reversed() {
                        guard let fullRange = Range(m.range, in: seg),
                              let labelRange = Range(m.range(at: 1), in: seg),
                              let urlRange = Range(m.range(at: 2), in: seg) else { continue }
                        let label = String(seg[labelRange])
                        let rawURL = String(seg[urlRange])
                        guard let url = ChatMarkdownImages.validatedFileURL(for: rawURL, allowedRoots: allowedRoots) else { continue }
                        let link = "<a class=\"local-file\" href=\"#\" data-path=\"\(escape(url.path))\">\(escape(label))</a>"
                        seg.replaceSubrange(fullRange, with: stash(link))
                    }
                }
                segments[segIdx] = seg
            }
            lines[idx] = segments.joined(separator: "`")
        }
        result = lines.joined(separator: "\n")

        return (result, replacements)
    }

    /// Ersetzt Formeln durch Platzhalter, damit Markdown sie nicht verändert (z. B. `_` in Indizes). Codeblöcke und
    /// Inline-Code bleiben unberührt. Nackte `\ce{…}` werden zu `$\ce{…}$`.
    private static func protectMath(_ text: String) -> (String, [String]) {
        var math: [String] = []
        var out = ""
        let chars = Array(text)
        var i = 0
        var atLineStart = true
        func placeholder(_ tex: String) { out += open + String(math.count) + close; math.append(tex) }
        func find(_ pattern: [Character], from start: Int, sameLine: Bool = false) -> Int? {
            var j = start
            while j + pattern.count <= chars.count {
                if sameLine, chars[j] == "\n" { return nil }
                if chars[j] == "\\", pattern.first != "\\", j + 1 < chars.count { j += 2; continue }
                if Array(chars[j..<(j + pattern.count)]) == pattern { return j }
                j += 1
            }
            return nil
        }
        while i < chars.count {
            let c = chars[i]
            // Codeblock unverändert übernehmen
            if atLineStart, String(chars[i..<min(i + 3, chars.count)]) == "```" {
                var j = i + 3
                var lineStart = false
                while j < chars.count {
                    if lineStart, String(chars[j..<min(j + 3, chars.count)]) == "```" {
                        while j < chars.count, chars[j] != "\n" { j += 1 }
                        break
                    }
                    lineStart = chars[j] == "\n" || (lineStart && (chars[j] == " " || chars[j] == "\t"))
                    j += 1
                }
                out += String(chars[i..<min(j, chars.count)])
                i = j
                atLineStart = false
                continue
            }
            atLineStart = c == "\n" || (atLineStart && (c == " " || c == "\t"))
            if c == "`", let end = find(["`"], from: i + 1, sameLine: true) {
                out += String(chars[i...end]); i = end + 1; continue
            }
            if c == "\\", i + 1 < chars.count {
                let n = chars[i + 1]
                if n == "$" { out += "\\$"; i += 2; continue }
                if n == "[", let end = find(["\\", "]"], from: i + 2) {
                    placeholder("$$" + String(chars[(i + 2)..<end]) + "$$"); i = end + 2; continue
                }
                if n == "(", let end = find(["\\", ")"], from: i + 2) {
                    placeholder("$" + String(chars[(i + 2)..<end]) + "$"); i = end + 2; continue
                }
                if String(chars[i..<min(i + 4, chars.count)]) == "\\ce{", let end = closingBrace(chars, from: i + 3) {
                    placeholder("$" + String(chars[i...end]) + "$"); i = end + 1; continue
                }
            }
            if c == "$" {
                if i + 1 < chars.count, chars[i + 1] == "$", let end = find(["$", "$"], from: i + 2) {
                    placeholder(String(chars[i..<(end + 2)])); i = end + 2; continue
                }
                // $…$: nach dem öffnenden $ kein Leerzeichen, vor dem schließenden auch nicht, danach keine Ziffer (Preise)
                if i + 1 < chars.count, !chars[i + 1].isWhitespace, let end = find(["$"], from: i + 1, sameLine: true),
                   end > i + 1, !chars[end - 1].isWhitespace, !(end + 1 < chars.count && chars[end + 1].isNumber) {
                    placeholder(String(chars[i...end])); i = end + 1; continue
                }
            }
            out.append(c)
            i += 1
        }
        return (out, math)
    }

    private static func closingBrace(_ chars: [Character], from start: Int) -> Int? {
        guard start < chars.count, chars[start] == "{" else { return nil }
        var depth = 0
        var j = start
        while j < chars.count {
            if chars[j] == "\\" { j += 2; continue }
            if chars[j] == "{" { depth += 1 }
            if chars[j] == "}" { depth -= 1; if depth == 0 { return j } }
            if chars[j] == "\n" { return nil }
            j += 1
        }
        return nil
    }

    private static func restore(_ html: String, _ items: [String], open: String = open, close: String = close, escapeContent: Bool = true) -> String {
        guard !items.isEmpty else { return html }
        var out = html
        for (n, item) in items.enumerated().reversed() {
            out = out.replacingOccurrences(of: open + String(n) + close, with: escapeContent ? escape(item) : item)
        }
        return out
    }

    // MARK: Hilfen

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        regex(pattern)?.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static func firstMatch(_ s: String, _ pattern: String) -> [String]? {
        guard let re = regex(pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { k in
            Range(m.range(at: k), in: s).map { String(s[$0]) } ?? ""
        }
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let re = regex(pattern) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}

// MARK: - Sichere lokale Chat-Bilder

nonisolated enum ChatMarkdownImages {
    private static let maxBytes = 15 * 1024 * 1024
    private static let cacheLock = NSLock()
    private static var dataURICache: [String: String] = [:]

    static func mimeType(for ext: String) -> String? {
        switch ext.lowercased() {
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "svg": "image/svg+xml"
        default: nil
        }
    }

    static func validatedFileURL(for rawTarget: String, allowedRoots: [URL]) -> URL? {
        guard !allowedRoots.isEmpty else { return nil }
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: URL
        if trimmed.lowercased().hasPrefix("file://") {
            if let parsed = URL(string: trimmed), parsed.isFileURL {
                candidate = parsed
            } else if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.union(.init(charactersIn: ":/"))),
                      let parsed = URL(string: encoded), parsed.isFileURL {
                candidate = parsed
            } else {
                return nil
            }
        } else if trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            candidate = URL(fileURLWithPath: expanded)
        } else {
            return nil
        }
        let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
        guard mimeType(for: resolved.pathExtension) != nil else { return nil }
        let resolvedPath = resolved.path
        let insideAllowedRoot = allowedRoots.contains { root in
            let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            return resolvedPath.hasPrefix(prefix)
        }
        guard insideAllowedRoot else { return nil }
        guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maxBytes else {
            return nil
        }
        return resolved
    }

    static func imageHTML(alt: String, rawTarget: String, allowedRoots: [URL]) -> String? {
        guard let url = validatedFileURL(for: rawTarget, allowedRoots: allowedRoots),
              let mime = mimeType(for: url.pathExtension) else { return nil }
        let attrs = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let cacheKey = "\(url.path)|\(attrs?.fileSize ?? 0)|\(attrs?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)"
        let dataURI: String
        cacheLock.lock()
        let cached = dataURICache[cacheKey]
        cacheLock.unlock()
        if let cached {
            dataURI = cached
        } else {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count <= maxBytes else { return nil }
            let encoded = "data:\(mime);base64,\(data.base64EncodedString())"
            cacheLock.lock()
            if dataURICache.count > 40 { dataURICache.removeAll(keepingCapacity: true) }
            dataURICache[cacheKey] = encoded
            cacheLock.unlock()
            dataURI = encoded
        }
        let escapedAlt = ChatMarkdown.escape(alt)
        let escapedPath = ChatMarkdown.escape(url.path)
        let caption = alt.isEmpty ? "" : "<figcaption>\(escapedAlt)</figcaption>"
        return "<figure class=\"chat-figure\"><img class=\"chat-image\" src=\"\(dataURI)\" alt=\"\(escapedAlt)\" data-path=\"\(escapedPath)\" title=\"Zum Öffnen klicken\">\(caption)</figure>"
    }
}
