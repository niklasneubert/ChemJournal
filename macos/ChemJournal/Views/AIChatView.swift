import AppKit
import Combine
import SwiftUI
import WebKit

// Fenster des KI-Chats: ein Tab neben ChemJournal (wie die Web-Apps), herausziehbar als eigenes Fenster. Oben der
// Verlauf (Markdown, Formeln über MathJax wie im Journal), unten das Eingabefeld.

// MARK: - Fenster

final class AIChatWindow: NSWindow, NSWindowDelegate, NSToolbarDelegate {
    let model: AIChatModel
    var onClose: () -> Void = {}

    init(model: AIChatModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        title = model.assistant.title
        subtitle = String(localized: "KI-Chat über \(model.agent.title)")
        delegate = self
        minSize = NSSize(width: 420, height: 360)
        contentView = NSHostingView(rootView: AIChatView(model: model))

        let toolbar = NSToolbar(identifier: "aiChat")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        self.toolbar = toolbar
        toolbarStyle = .unified
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        onClose()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "." { model.stop(); return true }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Symbolleiste: Neues Gespräch, Web-Apps, Webseite

    private static let newChat = NSToolbarItem.Identifier("newChat")
    private static let apps = NSToolbarItem.Identifier("apps")
    private static let website = NSToolbarItem.Identifier("website")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.newChat, .flexibleSpace, Self.apps, Self.website]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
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
        case Self.apps:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "globe", accessibilityDescription: String(localized: "Web-Apps"))
            item.label = String(localized: "Web-Apps")
            item.toolTip = String(localized: "Weitere Web-App in einem neuen Tab öffnen")
            item.menu = WebAppMenu.make(anchor: self)
            item.showsIndicator = true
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

    @objc private func startNewChat() { model.newConversation() }
    @objc private func openWebsite() { WebAppController.shared.openWebsite(of: model.assistant, from: self) }
}

// MARK: - Inhalt

struct AIChatView: View {
    @ObservedObject var model: AIChatModel
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ChatTranscriptView(messages: model.messages) { action in
                    switch action {
                    case .login: model.agent.startLogin()
                    case .website: if let window = NSApp.keyWindow { WebAppController.shared.openWebsite(of: model.assistant, from: window) }
                    }
                }
                if model.messages.isEmpty { emptyState }
            }
            composer
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear { inputFocused = true }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tint)
            Text(verbatim: model.assistant.title)
                .font(.title2.weight(.semibold))
            if model.agent.isInstalled {
                Text("Deine Fragen gehen an \(model.agent.title) auf diesem Mac – mit deiner Anmeldung, ohne Zugriff auf deine Dateien oder dein Journal. Formeln und \\ce{…} werden wie im Journal gesetzt.")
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
            TextField(String(localized: "Frage an \(model.assistant.title) …"), text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(1...10)
                .focused($inputFocused)
                .onSubmit { model.send() }
                .padding(.vertical, 4)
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
                .help("Senden (↩) – neue Zeile mit ⌥↩")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)))
        .padding(12)
    }
}

// MARK: - Verlauf

enum ChatTranscriptAction { case login, website }

/// Verlauf in einer Webansicht: Markdown als HTML, Formeln über MathJax. Während eine Antwort einläuft, wird nur
/// ihr Text erneuert; Formeln werden gesetzt, sobald sie fertig ist.
struct ChatTranscriptView: NSViewRepresentable {
    var messages: [AIChatMessage]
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
        context.coordinator.update(messages)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "chat")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var webView: WKWebView?
        var onAction: ((ChatTranscriptAction) -> Void)?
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
                case .assistant, .notice: html = ChatMarkdown.html(m.text)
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
    html, body { margin: 0; background: transparent; }
    body { font: 13.5px/1.55 -apple-system, BlinkMacSystemFont, sans-serif; color: var(--text); -webkit-font-smoothing: antialiased; }
    #chat { max-width: 820px; margin: 0 auto; padding: 18px 22px 8px; }
    .msg { margin: 0 0 16px; display: flex; flex-direction: column; }
    .msg.user { align-items: flex-end; }
    .msg.user .bubble { background: var(--user); padding: 8px 12px; border-radius: 14px; max-width: 78%; white-space: normal; }
    .msg.notice .bubble { background: var(--notice); border: 1px solid var(--noticeBorder); padding: 10px 12px; border-radius: 10px; }
    .bubble > :first-child { margin-top: 0; } .bubble > :last-child { margin-bottom: 0; }
    p { margin: 0 0 .65em; } ul, ol { margin: 0 0 .65em; padding-left: 1.5em; } li { margin: .15em 0; }
    h1, h2, h3, h4, h5, h6 { margin: .9em 0 .4em; line-height: 1.3; }
    h1 { font-size: 1.35em; } h2 { font-size: 1.22em; } h3 { font-size: 1.1em; } h4, h5, h6 { font-size: 1em; }
    code { font: 12px ui-monospace, SFMono-Regular, Menlo, monospace; background: var(--code); padding: 1px 4px; border-radius: 4px; }
    pre { background: var(--code); padding: 10px 12px; border-radius: 8px; overflow-x: auto; margin: 0 0 .65em; }
    pre code { background: none; padding: 0; white-space: pre; }
    blockquote { margin: 0 0 .65em; padding-left: 10px; border-left: 3px solid var(--border); color: var(--muted); }
    table { border-collapse: collapse; margin: 0 0 .75em; font-size: .95em; display: block; overflow-x: auto; }
    th, td { border: 1px solid var(--border); padding: 4px 9px; text-align: left; vertical-align: top; }
    th { background: var(--code); }
    hr { border: none; border-top: 1px solid var(--border); margin: 1em 0; }
    a { color: var(--link); }
    mjx-container[display="true"] { margin: .6em 0 !important; overflow-x: auto; overflow-y: hidden; }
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

    static func html(_ source: String) -> String {
        let (text, math) = protectMath(source.replacingOccurrences(of: "\r\n", with: "\n"))
        let html = blocks(text.components(separatedBy: "\n"))
        return restore(html, math)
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

    private static func restore(_ html: String, _ math: [String]) -> String {
        guard !math.isEmpty else { return html }
        var out = html
        for (n, tex) in math.enumerated().reversed() {
            out = out.replacingOccurrences(of: open + String(n) + close, with: escape(tex))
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
