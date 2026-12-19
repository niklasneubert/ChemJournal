import AppKit
import Combine
import Observation
import SwiftUI
import WebKit

// Web-Apps: Webseiten wie NMRdb oder SciFinder als eigene „App“ in einem Tab des ChemJournal-Fensters. Jeder Tab lässt
// sich wie in Safari herausziehen (eigenes Fenster) und wieder zusammenführen (Fenster › Alle Fenster zusammenführen).
// Anmeldungen bleiben gespeichert (gemeinsamer, dauerhafter Datenspeicher von WebKit), Hoch- und Herunterladen,
// Anmelde-Pop-ups, Vor/Zurück und Zoom funktionieren wie im Browser.

// MARK: - Auswahl

/// KI-Assistent, der in der Liste der Web-Apps erscheint (Einstellungen › Allgemein › Web-Apps).
enum AIAssistant: String, CaseIterable, Identifiable {
    case claude, gemini, chatgpt, perplexity
    static let defaultsKey = "webApps.aiAssistant"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .chatgpt: "ChatGPT"
        case .perplexity: "Perplexity"
        }
    }

    var url: URL {
        switch self {
        case .claude: URL(string: "https://claude.ai")!
        case .gemini: URL(string: "https://gemini.google.com")!
        case .chatgpt: URL(string: "https://chatgpt.com")!
        case .perplexity: URL(string: "https://www.perplexity.ai")!
        }
    }

    static var current: AIAssistant {
        AIAssistant(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .claude
    }

    // MARK: Chat in ChemJournal

    /// Lokaler Agent, über den der Assistent im ChemJournal-Chat antwortet (nil: nur als Webseite).
    var agent: AIAgent? {
        switch self {
        case .claude: .claudeCode
        case .chatgpt: .codex
        case .gemini: .antigravity
        case .perplexity: nil
        }
    }

    /// Ein: Der Globus öffnet den KI-Chat in ChemJournal (falls der Agent installiert ist), sonst die Webseite.
    static let opensChatKey = "webApps.aiOpensChat"
    static var opensChat: Bool { UserDefaults.standard.object(forKey: opensChatKey) as? Bool ?? true }

    /// Agent für den Chat, wenn der Chat eingeschaltet und der Agent installiert ist.
    var chatAgent: AIAgent? {
        guard Self.opensChat, let agent, agent.isInstalled else { return nil }
        return agent
    }
}

/// Eine Webseite, die als Web-App geöffnet werden kann.
struct WebApp: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let url: URL
    /// SF Symbol oder eigene Zeichnung aus den Assets ("method.…").
    let symbol: String

    var image: Image { symbol.hasPrefix("method.") ? Image(symbol) : Image(systemName: symbol) }

    static let nmrPredictor = WebApp(id: "nmrdb", title: String(localized: "NMR-Simulation"), subtitle: String(localized: "Lokal (Offline-QM)"),
                                     url: URL(string: "http://127.0.0.1")!, symbol: "method.nmr")
    static let sciFinder = WebApp(id: "scifinder", title: "SciFinder", subtitle: "scifinder-n.cas.org",
                                  url: URL(string: "https://scifinder-n.cas.org")!, symbol: "text.magnifyingglass")

    static func assistant(_ a: AIAssistant = .current) -> WebApp {
        WebApp(id: "ai", title: a.title, subtitle: a.url.host() ?? "", url: a.url, symbol: "sparkles")
    }

    /// Reihenfolge im Menü der Symbolleiste.
    static var all: [WebApp] { [nmrPredictor, sciFinder, assistant()] }
}

// MARK: - Verwaltung der Tabs

@MainActor
final class WebAppController {
    static let shared = WebAppController()

    private weak var journalStore: JournalStore?
    private var refreshTask: Task<Void, Never>?

    func connect(to store: JournalStore) {
        guard journalStore !== store, store.isLoaded else { return }
        journalStore = store
        observeJournal(store)
        // Respect the configured chat provider. A freshly installed app can connect on first opening its chat.
        if UserDefaults.standard.string(forKey: AIAssistant.defaultsKey) != nil,
           let agent = AIAssistant.current.chatAgent {
            do { try AIJournalWorkspace(agent: agent).prepare(for: agent) }
            catch { NSLog("ChemJournal KI-Projekt: %@", error.localizedDescription) }
        }
        refreshJournalIfConnected()
    }

    private func observeJournal(_ store: JournalStore) {
        withObservationTracking { _ = store.projects } onChange: { [weak self, weak store] in
            Task { @MainActor [weak self, weak store] in
                guard let self, let store, self.journalStore === store else { return }
                self.observeJournal(store)
                self.refreshTask?.cancel()
                self.refreshTask = Task {
                    try? await Task.sleep(for: .milliseconds(650))
                    if !Task.isCancelled { self.refreshJournalIfConnected() }
                }
            }
        }
    }

    func refreshJournalIfConnected() {
        guard let store = journalStore, store.isLoaded, let agent = AIAssistant.current.chatAgent else { return }
        let workspace = AIJournalWorkspace(agent: agent)
        guard FileManager.default.fileExists(atPath: workspace.directory.path) else { return }
        do { _ = try workspace.refresh(store.projects) }
        catch { NSLog("ChemJournal KI-Projekt: %@", error.localizedDescription) }
    }

    private var themeObserver: NSObjectProtocol?

    private init() {
        // Hell/Dunkel aus den ChemJournal-Einstellungen auch in den Tabs übernehmen, wenn es sich ändert
        themeObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let all: [NSWindow] = Array(WebAppController.shared.windows.values) + Array(WebAppController.shared.extraWindows)
                for window in all {
                    window.applyChemJournalAppearance()
                    if let item = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "web-ai" }) {
                        item.label = AIAssistant.current.title
                        item.toolTip = item.label
                    }
                }
            }
        }
    }

    /// Offene Web-App- und Chat-Fenster (Tabs), damit ein zweiter Klick den vorhandenen Tab zeigt statt einen neuen.
    private var windows: [String: NSWindow] = [:]
    /// Weitere Fenster (Links mit „in neuem Fenster öffnen“, Anmelde-Pop-ups) – werden beim Schließen entfernt.
    private var extraWindows: Set<WebAppWindow> = []

    /// Öffnet die Web-App als neuen Tab neben dem Fenster `anchor` (sonst dem vordersten Fenster) oder zeigt
    /// ihren vorhandenen Tab. Der KI-Assistent öffnet – wenn eingestellt und sein Agent installiert ist – den Chat
    /// in ChemJournal statt der Webseite.
    func open(_ app: WebApp, from anchor: NSWindow? = nil) {
        if app.id == "ai" {
            let assistant = AIAssistant.current
            if let agent = assistant.chatAgent {
                openChat(assistant: assistant, agent: agent, from: anchor)
                return
            }
        }
        if app.id == "nmrdb" {
            openLocalNMR(app, from: anchor)
            return
        }
        openTab(app, from: anchor)
    }

    private func openLocalNMR(_ app: WebApp, from anchor: NSWindow?) {
        if let existing = windows[app.id] as? WebAppWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            if existing.model.webView.url == nil {
                loadLocalNMR(into: existing.model)
            }
            return
        }
        let model = WebAppModel(app: app)
        let window = WebAppWindow(model: model)
        windows[app.id] = window
        window.onClose = { [weak self] in self?.windows[app.id] = nil }
        attachAsTab(window, to: anchor)
        loadLocalNMR(into: model)
    }

    private func loadLocalNMR(into model: WebAppModel) {
        model.notice = (String(localized: "Lokaler QM-NMR-Server wird gestartet …"), nil)
        Task { @MainActor in
            do {
                let url = try await LocalNMRServer.shared.ensureStarted()
                model.notice = nil
                model.webView.load(URLRequest(url: url))
            } catch {
                model.notice = (error.localizedDescription, nil)
            }
        }
    }

    /// Webseite des KI-Assistenten als Tab (auch aus dem Chat heraus).
    func openWebsite(of assistant: AIAssistant, from anchor: NSWindow?) {
        openTab(WebApp.assistant(assistant), from: anchor)
    }

    private func openChat(assistant: AIAssistant, agent: AIAgent, from anchor: NSWindow?) {
        let key = "chat-\(agent.rawValue)"
        if let existing = windows[key] {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = AIChatWindow(model: AIChatModel(agent: agent, assistant: assistant) { [weak self] in
            guard let store = self?.journalStore, store.isLoaded else { throw CocoaError(.fileReadUnknown) }
            return store.projects
        })
        refreshJournalIfConnected()
        windows[key] = window
        window.onClose = { [weak self] in self?.windows[key] = nil }
        attachAsTab(window, to: anchor)
    }

    private func openTab(_ app: WebApp, from anchor: NSWindow?) {
        if let existing = windows[app.id] as? WebAppWindow, existing.isVisible {
            existing.model.ensureLoaded(app.url)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let model = WebAppModel(app: app)
        model.webView.load(URLRequest(url: app.url))
        let window = WebAppWindow(model: model)
        windows[app.id] = window
        window.onClose = { [weak self] in self?.windows[app.id] = nil }
        attachAsTab(window, to: anchor)
    }

    /// Fenster, das die Webseite selbst öffnet (target="_blank", window.open). Mit festen Abmessungen (typisch für
    /// Anmelde-Pop-ups) als eigenes kleines Fenster, sonst als weiterer Tab.
    func openChild(_ model: WebAppModel, features: WKWindowFeatures, parent: NSWindow?) {
        let window = WebAppWindow(model: model)
        extraWindows.insert(window)
        window.onClose = { [weak self, weak window] in if let window { self?.extraWindows.remove(window) } }
        if let w = features.width?.doubleValue, let h = features.height?.doubleValue {
            window.setContentSize(NSSize(width: max(w, 420), height: max(h, 420)))
            if let parent { window.setFrameOrigin(NSPoint(x: parent.frame.midX - window.frame.width / 2, y: parent.frame.midY - window.frame.height / 2)) }
            window.tabbingMode = .disallowed
            window.applyChemJournalAppearance()
            window.makeKeyAndOrderFront(nil)
        } else {
            attachAsTab(window, to: parent)
        }
    }

    private func attachAsTab(_ window: NSWindow, to anchor: NSWindow?) {
        window.applyChemJournalAppearance()
        let host = anchor ?? NSApp.keyWindow ?? NSApp.mainWindow
        if let host, host.isVisible {
            window.tabbingIdentifier = host.tabbingIdentifier
            window.setFrame(host.frame, display: false)
            host.addTabbedWindow(window, ordered: .above)
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Fenster

extension NSWindow {
    /// Hell/Dunkel wie in ChemJournal eingestellt („System“ = wie macOS).
    func applyChemJournalAppearance() {
        let wanted: NSAppearance? = switch UserDefaults.standard.string(forKey: "appTheme") {
        case AppTheme.dark.rawValue: NSAppearance(named: .darkAqua)
        case AppTheme.light.rawValue: NSAppearance(named: .aqua)
        default: nil
        }
        if appearance?.name != wanted?.name { appearance = wanted }
    }
}

final class WebAppWindow: NSWindow, NSWindowDelegate, NSToolbarDelegate {
    let model: WebAppModel
    var onClose: () -> Void = {}

    init(model: WebAppModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        title = model.app.title
        subtitle = model.app.subtitle
        delegate = self
        minSize = NSSize(width: 480, height: 360)
        contentView = NSHostingView(rootView: WebAppView(model: model))
        model.window = self

        let toolbar = NSToolbar(identifier: "webApp")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        self.toolbar = toolbar
        toolbarStyle = .unified
        model.onChange = { [weak self] in self?.refreshToolbar() }
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClose()
    }

    // Tastenkürzel wie in Safari
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "r": model.webView.reload(); return true
        case "[": model.webView.goBack(); return true
        case "]": model.webView.goForward(); return true
        case "+", "=": model.zoom(by: 0.1); return true
        case "-": model.zoom(by: -0.1); return true
        case "0": model.webView.pageZoom = 1; return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    // MARK: Symbolleiste: Zurück/Vor, Neu laden, Seite, Web-Apps, In Safari öffnen

    private static let navigation = NSToolbarItem.Identifier("navigation")
    private static let reload = NSToolbarItem.Identifier("reload")
    private static let address = NSToolbarItem.Identifier("address")
    private static let safari = NSToolbarItem.Identifier("safari")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.navigation, Self.reload, .flexibleSpace, Self.address, .flexibleSpace] + WebAppButtons.identifiers + [Self.safari]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    private var navigationGroup: NSToolbarItemGroup?
    private var reloadItem: NSToolbarItem?
    private var addressField: NSTextField?

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if let item = WebAppButtons.item(for: id) { return item }
        switch id {
        case Self.navigation:
            let group = NSToolbarItemGroup(itemIdentifier: id,
                                           images: [NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: String(localized: "Zurück"))!,
                                                    NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: String(localized: "Vor"))!],
                                           selectionMode: .momentary, labels: [String(localized: "Zurück"), String(localized: "Vor")],
                                           target: self, action: #selector(navigate(_:)))
            group.controlRepresentation = .expanded
            navigationGroup = group
            refreshToolbar()
            return group
        case Self.reload:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: String(localized: "Neu laden"))
            item.label = String(localized: "Neu laden")
            item.toolTip = String(localized: "Seite neu laden (⌘R)")
            item.target = self
            item.action = #selector(reloadOrStop)
            item.isBordered = true
            reloadItem = item
            return item
        case Self.address:
            let item = NSToolbarItem(itemIdentifier: id)
            let field = NSTextField(labelWithString: model.app.subtitle)
            field.alignment = .center
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingMiddle
            field.font = .systemFont(ofSize: NSFont.smallSystemFontSize + 1)
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
            field.widthAnchor.constraint(lessThanOrEqualToConstant: 520).isActive = true
            addressField = field
            item.view = field
            item.label = String(localized: "Adresse")
            refreshToolbar()
            return item
        case Self.safari:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "safari", accessibilityDescription: String(localized: "In Safari öffnen"))
            item.label = String(localized: "In Safari öffnen")
            item.toolTip = String(localized: "Diese Seite im Standardbrowser öffnen")
            item.target = self
            item.action = #selector(openInBrowser)
            item.isBordered = true
            return item
        default:
            return nil
        }
    }

    func refreshToolbar() {
        navigationGroup?.subitems.first?.isEnabled = model.canGoBack
        navigationGroup?.subitems.last?.isEnabled = model.canGoForward
        if let reloadItem {
            reloadItem.image = NSImage(systemSymbolName: model.isLoading ? "xmark" : "arrow.clockwise",
                                       accessibilityDescription: model.isLoading ? String(localized: "Laden stoppen") : String(localized: "Neu laden"))
        }
        let host = model.url?.host() ?? model.app.subtitle
        addressField?.stringValue = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        addressField?.toolTip = model.url?.absoluteString
        // Tab-Titel: Name der Web-App, darunter (im Fenster) der Seitentitel
        if !model.pageTitle.isEmpty { subtitle = model.pageTitle }
    }

    @objc private func navigate(_ sender: NSToolbarItemGroup) {
        if sender.selectedIndex == 0 { model.webView.goBack() } else { model.webView.goForward() }
    }
    @objc private func reloadOrStop() { if model.isLoading { model.webView.stopLoading() } else { model.webView.reload() } }
    @objc private func openInBrowser() { if let url = model.url ?? Optional(model.app.url) { NSWorkspace.shared.open(url) } }
}

@MainActor
final class WebAppButtons: NSObject {
    static let shared = WebAppButtons()
    static var identifiers: [NSToolbarItem.Identifier] { WebApp.all.map { .init("web-" + $0.id) } }

    static func item(for id: NSToolbarItem.Identifier) -> NSToolbarItem? {
        guard let app = WebApp.all.first(where: { "web-" + $0.id == id.rawValue }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = app.title
        item.toolTip = app.title
        item.image = app.symbol.hasPrefix("method.") ? NSImage(named: app.symbol) : NSImage(systemSymbolName: app.symbol, accessibilityDescription: app.title)
        item.target = shared
        item.action = #selector(open(_:))
        item.isBordered = true
        return item
    }

    @objc private func open(_ sender: NSToolbarItem) {
        if let app = WebApp.all.first(where: { "web-" + $0.id == sender.itemIdentifier.rawValue }) {
            WebAppController.shared.open(app, from: NSApp.keyWindow)
        }
    }
}

struct WebAppToolbarButtons: ToolbarContent {
    @AppStorage(AIAssistant.defaultsKey) private var assistant = AIAssistant.claude.rawValue

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) { button(.nmrPredictor) }
        ToolbarItem(placement: .navigation) { button(.sciFinder) }
        ToolbarItem(placement: .navigation) { button(.assistant(AIAssistant(rawValue: assistant) ?? .claude)) }
    }

    private func button(_ app: WebApp) -> some View {
        Button { WebAppController.shared.open(app, from: NSApp.keyWindow) } label: {
            Label { Text(verbatim: app.title) } icon: {
                if app.symbol.hasPrefix("method.") {
                    app.image.resizable().scaledToFit().frame(width: 18, height: 18)
                } else { app.image }
            }
        }.help(app.title)
    }
}

// MARK: - Inhalt eines Tabs

@MainActor
final class WebAppModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let app: WebApp
    let webView: WKWebView
    weak var window: NSWindow?
    var onChange: () -> Void = {}

    @Published var pageTitle = ""
    @Published var url: URL?
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress = 0.0
    /// Hinweis unten im Fenster (Download fertig, Fehler …).
    @Published var notice: (text: String, file: URL?)?

    private var observations: [NSKeyValueObservation] = []

    /// Wie Safari: manche Seiten (Google-Anmeldung, SciFinder) lassen eingebettete Browser sonst nicht zu.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    static func configuration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // Anmeldungen bleiben über Neustarts erhalten
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        return config
    }

    convenience init(app: WebApp) { self.init(app: app, configuration: WebAppModel.configuration()) }

    init(app: WebApp, configuration: WKWebViewConfiguration) {
        self.app = app
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.customUserAgent = Self.userAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [
            webView.observe(\.title) { [weak self] wv, _ in MainActor.assumeIsolated { self?.pageTitle = wv.title ?? ""; self?.onChange() } },
            webView.observe(\.url) { [weak self] wv, _ in MainActor.assumeIsolated { self?.url = wv.url; self?.onChange() } },
            webView.observe(\.canGoBack) { [weak self] wv, _ in MainActor.assumeIsolated { self?.canGoBack = wv.canGoBack; self?.onChange() } },
            webView.observe(\.canGoForward) { [weak self] wv, _ in MainActor.assumeIsolated { self?.canGoForward = wv.canGoForward; self?.onChange() } },
            webView.observe(\.isLoading) { [weak self] wv, _ in MainActor.assumeIsolated { self?.isLoading = wv.isLoading; self?.onChange() } },
            webView.observe(\.estimatedProgress) { [weak self] wv, _ in MainActor.assumeIsolated { self?.progress = wv.estimatedProgress } },
        ]
    }

    /// Nach einem Absturz des Webinhalts oder wenn noch nichts geladen ist: Startseite laden.
    func ensureLoaded(_ start: URL) { if webView.url == nil { webView.load(URLRequest(url: start)) } }

    func zoom(by delta: CGFloat) { webView.pageZoom = min(3, max(0.5, webView.pageZoom + delta)) }

    func stop() {
        webView.stopLoading()
        observations.removeAll()
        // Ton/Video sofort beenden, wenn der Tab geschlossen wird
        webView.loadHTMLString("", baseURL: nil)
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { decisionHandler(.download); return }
        // mailto:, tel:, App-Links … an macOS geben
        if let url = action.request.url, let scheme = url.scheme?.lowercased(), !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        // ⌘-Klick auf einen Link: neuer Tab
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command), let url = action.request.url {
            let child = WebAppModel(app: app)
            child.webView.load(URLRequest(url: url))
            WebAppController.shared.openChild(child, features: WKWindowFeatures(), parent: window)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        if response.isForMainFrame, !response.canShowMIMEType || disposition.hasPrefix("attachment") {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { report(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { report(error) }

    private func report(_ error: Error) {
        let e = error as NSError
        // Abgebrochene Ladevorgänge (neue Navigation, Download) sind kein Fehler
        guard !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled), e.code != 102 else { return }
        notice = (String(localized: "Seite konnte nicht geladen werden: \(e.localizedDescription)"), nil)
    }

    // MARK: Neue Fenster, Dialoge, Dateien

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Die Konfiguration der Seite übernehmen (window.opener bleibt erhalten – nötig für Anmelde-Pop-ups)
        let child = WebAppModel(app: app, configuration: configuration)
        WebAppController.shared.openChild(child, features: windowFeatures, parent: window)
        return child.webView
    }

    func webViewDidClose(_ webView: WKWebView) { window?.close() }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host() ?? app.title
        alert.informativeText = message
        present(alert) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host() ?? app.title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Abbrechen"))
        present(alert) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(string: defaultText ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Abbrechen"))
        present(alert) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    private func present(_ alert: NSAlert, completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        if let window { alert.beginSheetModal(for: window) { r in MainActor.assumeIsolated { completion(r) } } } else { completion(alert.runModal()) }
    }

    /// Datei-Upload (z. B. Struktur in SciFinder, Anhang in Claude).
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        if let window {
            panel.beginSheetModal(for: window) { r in MainActor.assumeIsolated { completionHandler(r == .OK ? panel.urls : nil) } }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }

    /// Mikrofon/Kamera (Spracheingabe in KI-Assistenten): macOS fragt wie gewohnt nach.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }

    // MARK: Downloads (in den Ordner „Downloads“)

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor (URL?) -> Void) {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let name = suggestedFilename.isEmpty ? "Download" : safeFileName(suggestedFilename, fallback: "Download")
        var target = folder.appendingPathComponent(name)
        let base = target.deletingPathExtension().lastPathComponent, ext = target.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        pendingDownloads[ObjectIdentifier(download)] = target
        notice = (String(localized: "Lädt herunter: \(target.lastPathComponent) …"), nil)
        completionHandler(target)
    }

    private var pendingDownloads: [ObjectIdentifier: URL] = [:]

    func downloadDidFinish(_ download: WKDownload) {
        let file = pendingDownloads.removeValue(forKey: ObjectIdentifier(download))
        notice = (String(localized: "Gespeichert in „Downloads“: \(file?.lastPathComponent ?? "")"), file)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        pendingDownloads.removeValue(forKey: ObjectIdentifier(download))
        notice = (String(localized: "Download fehlgeschlagen: \(error.localizedDescription)"), nil)
    }
}

struct WebAppView: View {
    @ObservedObject var model: WebAppModel

    var body: some View {
        WebViewContainer(webView: model.webView)
            .overlay(alignment: .top) {
                if model.isLoading {
                    GeometryReader { geo in
                        Rectangle().fill(Color.accentColor).frame(width: geo.size.width * max(0.05, model.progress), height: 2)
                            .animation(.easeOut(duration: 0.2), value: model.progress)
                    }
                    .frame(height: 2)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if let notice = model.notice {
                    HStack(spacing: 10) {
                        Image(systemName: notice.file == nil ? "info.circle" : "arrow.down.circle")
                        Text(verbatim: notice.text).lineLimit(1)
                        if let file = notice.file {
                            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(.link)
                        }
                        Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 6, y: 2)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: model.notice?.text)
    }
}

private struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// Gespeicherte Anmeldungen und Daten aller Web-Apps löschen (Einstellungen).
@MainActor
func clearWebAppData(completion: @escaping @MainActor () -> Void) {
    let store = WKWebsiteDataStore.default()
    store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
        MainActor.assumeIsolated { completion() }
    }
}
