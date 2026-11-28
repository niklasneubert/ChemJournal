import SwiftUI
import WebKit

/// Textfeld mit automatischer Formel-Vorschau.
///
/// - Im Feld: LaTeX-Quelltext bearbeiten (`$…$`, `\ce{…}`).
/// - Feld verlassen: Formeln werden im Hintergrund gesetzt; ist das fertig, blendet die Vorschau weich ein
///   (kein Aufblitzen des Quelltexts).
/// - Klick auf die Vorschau: zurück in den Quelltext, Cursor sofort im Feld.
/// - Text ohne Formeln bleibt einfach als Text stehen.
/// - Mit `boldCompoundNumbers` erscheinen Verbindungsnummern wie (1) oder (2a) in der Vorschau fett und ohne Klammern.
struct LaTeXEditorView: View {
    var title: LocalizedStringKey?
    @Binding var text: String
    var boldCompoundNumbers = false
    /// Mindesthöhe des Feldes (Stufen-Texte 80, Felder in Aufreinigung & Analytik kleiner).
    var minHeight: CGFloat = 80

    @FocusState private var isFocused: Bool
    /// Text, den die Vorschau gerade fertig gesetzt anzeigt.
    @State private var renderedText: String?
    @State private var previewHeight: CGFloat = 0

    private var hasFormulas: Bool {
        Self.containsFormulas(text) || (boldCompoundNumbers && Self.containsCompoundNumbers(text))
    }
    private var showPreview: Bool { !isFocused && hasFormulas && renderedText == text }

    var body: some View {
        VStack(alignment: .leading) {
            if let title { Text(title).font(.headline) }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .scrollDisabled(true)
                    .font(.body)
                    .focused($isFocused)
                    .frame(minHeight: minHeight)
                    .frame(height: showPreview ? max(previewHeight, minHeight) : nil)
                    .padding(8)
                    .opacity(showPreview ? 0 : 1)

                if hasFormulas {
                    MathJaxView(text: text, boldCompoundNumbers: boldCompoundNumbers, shouldRender: !isFocused) { rendered, height in
                        previewHeight = height
                        withAnimation(.easeOut(duration: 0.15)) { renderedText = rendered }
                    }
                    // Versteckt: 1 pt hoch, damit sie das Feld beim Tippen nicht vergrößert, aber weiter setzt
                    .frame(height: showPreview ? max(previewHeight, minHeight) + 16 : 1)
                    .opacity(showPreview ? 1 : 0)
                    .overlay {
                        // Klick auf die Vorschau → Quelltext bearbeiten
                        if showPreview {
                            Color.clear.contentShape(Rectangle())
                                .onTapGesture { isFocused = true }
                                .pointerStyle(.horizontalText)
                        }
                    }
                    .accessibilityHidden(!showPreview)
                }
            }
            .clipped()
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(isFocused ? Color.accentColor.opacity(0.5) : Color.gray.opacity(0.2), lineWidth: 1))
            .animation(.easeOut(duration: 0.15), value: showPreview)
        }
    }

    /// Nur Text mit `$…$` oder `\ce{…}` braucht MathJax.
    static func containsFormulas(_ text: String) -> Bool {
        text.contains("$") || text.contains("\\ce{")
    }

    /// Gleiche Umwandlung wie bisher: HTML maskieren, Zeilenumbrüche, nacktes `\ce{…}` in `$…$` setzen.
    /// Mit `boldCompoundNumbers` werden Verbindungsnummern außerhalb von Formeln fett, ohne Klammern: "(1)" → "<b>1</b>".
    static func previewHTML(_ text: String, boldCompoundNumbers: Bool = false) -> String {
        var fmt = htmlEscaped(text).replacingOccurrences(of: "\n", with: "<br>")
        fmt = fmt.replacingOccurrences(of: #"(?<!\$)\\ce\{([^}]+)\}"#, with: #"$\\ce{$1}$"#, options: .regularExpression)
        return boldCompoundNumbers ? boldingCompoundNumbers(fmt) : fmt
    }

    /// Verbindungsnummer in Klammern: Zahl mit höchstens drei Stellen, optional ein Kleinbuchstabe – (1), (12), (2a).
    /// "(5 mL)", "(2 h)" oder "(95%)" passen nicht.
    private static let compoundNumberPattern = #"\((\d{1,3}[a-z]?)\)"#

    static func containsCompoundNumbers(_ text: String) -> Bool {
        text.range(of: compoundNumberPattern, options: .regularExpression) != nil
    }

    /// Formeln (`$…$`, `$$…$$`) bleiben unangetastet, sonst würde MathJax das `<b>` mitten in der Formel sehen.
    private static let mathSpan = try! NSRegularExpression(pattern: #"\$\$[\s\S]*?\$\$|\$[^$]*\$"#)

    private static func boldingCompoundNumbers(_ html: String) -> String {
        func bold(_ part: Substring) -> String {
            String(part).replacingOccurrences(of: compoundNumberPattern, with: "<b>$1</b>", options: .regularExpression)
        }
        var out = ""
        var last = html.startIndex
        for match in mathSpan.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(match.range, in: html) else { continue }
            out += bold(html[last..<r.lowerBound]) + html[r]
            last = r.upperBound
        }
        return out + bold(html[last...])
    }
}

/// MathJax-Vorschau. Die Seite wird nur einmal geladen; neue Inhalte werden per JavaScript abseits des
/// Sichtbereichs gesetzt und erst dann eingetauscht. Meldet danach die Höhe des Inhalts.
/// Formel-Vorschau über einem einzeiligen Textfeld: Enthält der Text `$…$` oder `\ce{…}`, erscheint die Formel gesetzt,
/// solange das Feld nicht bearbeitet wird. Klick darauf → zurück in den Quelltext. Gespeichert wird immer der
/// Quelltext (das Feld schreibt bei jedem Tastendruck), die Vorschau ist nur Anzeige.
struct LaTeXLinePreview: ViewModifier {
    let text: String
    let isEditing: Bool
    var style: MathJaxStyle = .line()
    /// Feld mit Rahmen: Vorschau deckt nur das Innere ab. Randloses Feld: Feldtext wird ausgeblendet.
    var boxed = true
    let onTap: () -> Void
    @State private var rendered: String?

    func body(content: Content) -> some View {
        let hasFormulas = LaTeXEditorView.containsFormulas(text)
        let show = hasFormulas && !isEditing && rendered == text
        content
            .opacity(!boxed && show ? 0 : 1)
            .overlay {
                if hasFormulas {
                    MathJaxView(text: text, style: style, shouldRender: !isEditing) { r, _ in
                        withAnimation(.easeOut(duration: 0.12)) { rendered = r }
                    }
                    .background(boxed ? Color(NSColor.textBackgroundColor) : Color.clear)
                    .padding(boxed ? 3 : 0)
                    .opacity(show ? 1 : 0)
                    .overlay {
                        if show {
                            Color.clear.contentShape(Rectangle()).onTapGesture(perform: onTap).pointerStyle(.horizontalText)
                        }
                    }
                    .allowsHitTesting(show)
                    .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    func latexPreview(_ text: String, isEditing: Bool, style: MathJaxStyle = .line(), boxed: Bool = true,
                      onTap: @escaping () -> Void) -> some View {
        modifier(LaTeXLinePreview(text: text, isEditing: isEditing, style: style, boxed: boxed, onTap: onTap))
    }
}

/// Nur-Lese-Text mit gesetzten Formeln (z. B. Zusammenfassung einer eingeklappten Karte). Ohne Formeln: `fallback`.
struct LaTeXText<Fallback: View>: View {
    let text: String
    var style: MathJaxStyle = .summary()
    @ViewBuilder var fallback: () -> Fallback
    @State private var height: CGFloat = 0

    var body: some View {
        if LaTeXEditorView.containsFormulas(text) {
            MathJaxView(text: text, style: style, shouldRender: true) { _, h in height = h }
                .frame(height: max(height, 16))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            fallback()
        }
    }
}

/// Darstellung der MathJax-Vorschau: Block (mehrzeilig, wie bisher) oder einzeilig für Textfelder.
struct MathJaxStyle: Equatable {
    var fontSize: CGFloat = 13
    var bold = false
    var singleLine = false
    var secondary = false
    var padding = "8px 13px"

    static let block = MathJaxStyle()
    static func line(_ fontSize: CGFloat = 13, bold: Bool = false, secondary: Bool = false, padding: String = "0 4px") -> MathJaxStyle {
        MathJaxStyle(fontSize: fontSize, bold: bold, singleLine: true, secondary: secondary, padding: padding)
    }
    static func summary(_ fontSize: CGFloat = 12) -> MathJaxStyle {
        MathJaxStyle(fontSize: fontSize, secondary: true, padding: "0")
    }

    var json: String {
        "{\"fontSize\":\(fontSize),\"bold\":\(bold),\"singleLine\":\(singleLine),\"secondary\":\(secondary),\"padding\":\"\(padding)\"}"
    }
}

struct MathJaxView: NSViewRepresentable {
    var text: String
    var boldCompoundNumbers = false
    var style: MathJaxStyle = .block
    /// Nur setzen, wenn das Feld nicht bearbeitet wird (spart Arbeit beim Tippen).
    var shouldRender: Bool
    var onRendered: (_ text: String, _ height: CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptHandler(context.coordinator), name: "rendered")
        MathJaxResource.install(in: config, startup: "typeset: false")
        let wv = PassthroughWebView(frame: .zero, configuration: config)
        wv.setValue(false, forKey: "drawsBackground")
        wv.navigationDelegate = context.coordinator
        context.coordinator.webView = wv
        wv.loadHTMLString(Self.page, baseURL: nil)
        return wv
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.onRendered = onRendered
        context.coordinator.boldCompoundNumbers = boldCompoundNumbers
        context.coordinator.setStyle(style)
        guard shouldRender else { return }
        context.coordinator.request(text)
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "rendered")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var webView: WKWebView?
        var onRendered: ((String, CGFloat) -> Void)?
        var boldCompoundNumbers = false
        private var isLoaded = false
        private var requested: String?
        private var inFlight: String?
        private var lastRendered: String?
        private var style = MathJaxStyle.block
        private var appliedStyle: MathJaxStyle?

        func setStyle(_ s: MathJaxStyle) {
            guard s != style else { return }
            style = s
            lastRendered = nil   // neu setzen in der neuen Darstellung
            applyStyleIfNeeded()
        }

        private func applyStyleIfNeeded() {
            guard isLoaded, appliedStyle != style, let webView else { return }
            appliedStyle = style
            webView.evaluateJavaScript("setStyle(\(style.json))")
        }

        func request(_ text: String) {
            guard text != lastRendered || inFlight != nil else { return }
            requested = text
            sendIfPossible()
        }

        private func sendIfPossible() {
            applyStyleIfNeeded()
            guard isLoaded, inFlight == nil, let text = requested, let webView else { return }
            requested = nil
            if text == lastRendered { return }
            inFlight = text
            let html = LaTeXEditorView.previewHTML(text, boldCompoundNumbers: boldCompoundNumbers)
            guard let data = try? JSONEncoder().encode(html), let json = String(data: data, encoding: .utf8) else { return }
            webView.evaluateJavaScript("render(\(json))")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoaded = true
            sendIfPossible()
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            // Nur die eigene Seite laden; Links aus dem Text nicht im Feld öffnen
            decisionHandler(action.navigationType == .other ? .allow : .cancel)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let height = (message.body as? NSNumber).map { CGFloat(truncating: $0) } ?? 0
            if let text = inFlight {
                lastRendered = text
                inFlight = nil
                onRendered?(text, height)
            } else if let text = lastRendered {
                onRendered?(text, height)   // Breite geändert → neue Höhe
            }
            sendIfPossible()
        }
    }

    /// Verhindert den Retain-Zyklus WKUserContentController → Handler.
    private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            target?.userContentController(c, didReceive: m)
        }
    }

    /// Nimmt keine Maus-/Scroll-Ereignisse an: Klicks gehen an das Feld, das Mausrad scrollt die Seite.
    private final class PassthroughWebView: WKWebView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    /// Feste Seite mit `render(html)`. MathJax kommt aus der App (`MathJaxResource`) – funktioniert offline.
    static let page = """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <script>
    let busy = Promise.resolve();
    function report() {
      const h = document.getElementById('content').getBoundingClientRect().height;
      window.webkit.messageHandlers.rendered.postMessage(Math.ceil(h));
    }
    function ready() {
      return new Promise(resolve => {
        const t0 = Date.now();
        (function wait() {
          if (window.MathJax && MathJax.typesetPromise && MathJax.startup && MathJax.startup.promise) {
            MathJax.startup.promise.then(resolve);
          } else if (Date.now() - t0 > 4000) { resolve(); }   // MathJax fehlt: Text ungesetzt zeigen
          else { setTimeout(wait, 30); }
        })();
      });
    }
    function render(html) {
      busy = busy.then(async () => {
        const stage = document.getElementById('stage');
        stage.style.width = document.getElementById('content').clientWidth + 'px';
        stage.innerHTML = html;
        await ready();
        if (window.MathJax && MathJax.typesetPromise) {
          try { MathJax.typesetClear(); await MathJax.typesetPromise([stage]); } catch (e) {}
        }
        const content = document.getElementById('content');
        content.replaceChildren(...stage.childNodes);
        report();
      });
    }
    function setStyle(s) {
      const b = document.body.style;
      b.fontSize = s.fontSize + 'px';
      b.fontWeight = s.bold ? '700' : '400';
      b.color = s.secondary ? 'color-mix(in srgb, CanvasText 55%, transparent)' : '';
      document.body.classList.toggle('line', s.singleLine);
      for (const id of ['content', 'stage']) document.getElementById(id).style.padding = s.padding;
    }
    new ResizeObserver(() => report()).observe(document.documentElement);
    </script>
    <style>
      :root { color-scheme: light dark; }
      html, body { margin: 0; padding: 0; overflow: hidden; background: transparent; }
      body { font: 13px -apple-system, BlinkMacSystemFont, sans-serif; line-height: 1.35; }
      #content { padding: 8px 13px; overflow-wrap: anywhere; }
      #stage { position: absolute; left: -10000px; top: 0; visibility: hidden; padding: 8px 13px; box-sizing: border-box; }
      /* Einzeilig (Textfelder): senkrecht mittig, kein Umbruch, zu lange Zeilen mit … */
      body.line { height: 100vh; display: flex; align-items: center; }
      body.line #content { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; width: 100%; box-sizing: border-box; }
      body.line #stage { white-space: nowrap; }
    </style></head>
    <body><div id="content"></div><div id="stage"></div></body></html>
    """
}
