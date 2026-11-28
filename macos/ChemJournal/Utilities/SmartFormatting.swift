import Foundation

/// Wandelt "(12)" in fette Verbindungsnummern und "\ce{H2O}" in Unicode-Tief-/Hochstellung um.
func applySmartFormatting(to text: String) -> String {
    var result = text
    if let regex = try? NSRegularExpression(pattern: "\\(([0-9]+)\\)") {
        let boldMap: [Character: Character] = ["0":"\u{1D7CE}","1":"\u{1D7CF}","2":"\u{1D7D0}","3":"\u{1D7D1}","4":"\u{1D7D2}","5":"\u{1D7D3}","6":"\u{1D7D4}","7":"\u{1D7D5}","8":"\u{1D7D6}","9":"\u{1D7D7}"]
        for match in regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            if let range = Range(match.range, in: result) {
                var s = ""; for c in String(result[range]) where c.isNumber { s.append(boldMap[c] ?? c) }
                result.replaceSubrange(range, with: s)
            }
        }
    }
    if let ceRegex = try? NSRegularExpression(pattern: "\\\\ce\\{([^}]+)\\}") {
        let subMap: [Character: Character] = ["0":"\u{2080}","1":"\u{2081}","2":"\u{2082}","3":"\u{2083}","4":"\u{2084}","5":"\u{2085}","6":"\u{2086}","7":"\u{2087}","8":"\u{2088}","9":"\u{2089}"]
        let supMap: [Character: Character] = ["0":"\u{2070}","1":"\u{00B9}","2":"\u{00B2}","3":"\u{00B3}","4":"\u{2074}","5":"\u{2075}","6":"\u{2076}","7":"\u{2077}","8":"\u{2078}","9":"\u{2079}","+":"\u{207A}","-":"\u{207B}"]
        for match in ceRegex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            if let fullRange = Range(match.range(at: 0), in: result), let contentRange = Range(match.range(at: 1), in: result) {
                var out = ""; var sup = false
                for c in String(result[contentRange]) {
                    if c == "^" { sup = true; continue }
                    if sup { if let s = supMap[c] { out.append(s) } else { out.append(c); sup = false } }
                    else if c.isNumber { out.append(subMap[c] ?? c) } else { out.append(c) }
                }
                result.replaceSubrange(fullRange, with: out)
            }
        }
    }
    return result
}

/// Entschärft Nutzertext für den HTML-Export (Titel mit "<" oder "&" zerstörten bisher das Layout).
nonisolated func htmlEscaped(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
}

/// Dateiname ohne Zeichen, die macOS-Pfade brechen ("/" und ":").
nonisolated func safeFileName(_ s: String, fallback: String = "Ansatz") -> String {
    let cleaned = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? fallback : cleaned
}

/// LaTeX als lesbarer Klartext, wo keine Formel-Vorschau möglich ist (Seitenleiste, Dateinamen):
/// `$\ce{Pd(PPh3)4}$` → Pd(PPh₃)₄, `$R_f$` → R_f, `$^1$H` → ¹H, `$\mathbf{3}$` → 3. Ohne `$`/`\ce{` unverändert.
nonisolated func plainLaTeX(_ text: String) -> String {
    guard text.contains("$") || text.contains("\\ce{") else { return text }
    let sub: [Character: Character] = ["0":"₀","1":"₁","2":"₂","3":"₃","4":"₄","5":"₅","6":"₆","7":"₇","8":"₈","9":"₉","+":"₊","-":"₋","(":"₍",")":"₎"]
    let sup: [Character: Character] = ["0":"⁰","1":"¹","2":"²","3":"³","4":"⁴","5":"⁵","6":"⁶","7":"⁷","8":"⁸","9":"⁹","+":"⁺","-":"⁻","(":"⁽",")":"⁾","n":"ⁿ"]
    var s = text
    // \ce{…}: Ziffern nach Buchstaben/Klammern tiefgestellt, ^… hochgestellt
    while let r = s.range(of: #"\\ce\{([^{}]*)\}"#, options: .regularExpression) {
        let inner = String(s[r].dropFirst(4).dropLast())
        var out = "", previous: Character?, upper = false, inSub = false
        for c in inner {
            if c == "^" { upper = true; inSub = false; continue }
            if upper { if let u = sup[c] { out.append(u); continue }; upper = false }
            if c.isNumber, inSub || (previous.map { $0.isLetter || $0 == ")" || $0 == "]" } ?? false) {
                out.append(sub[c] ?? c); inSub = true
            } else {
                out.append(c); inSub = false
            }
            previous = c
        }
        s.replaceSubrange(r, with: out)
    }
    // Befehle mit Argument: \mathbf{x} → x, \textit{x} → x …
    s = s.replacingOccurrences(of: #"\\[A-Za-z]+\{([^{}]*)\}"#, with: "$1", options: .regularExpression)
    // Hoch-/Tiefstellungen mit Klammer oder einem Zeichen
    func script(_ pattern: String, _ map: [Character: Character]) {
        while let r = s.range(of: pattern, options: .regularExpression) {
            var body = String(s[r].dropFirst())
            if body.hasPrefix("{") { body = String(body.dropFirst().dropLast()) }
            let mapped = body.map { map[$0] }
            s.replaceSubrange(r, with: mapped.allSatisfy { $0 != nil } ? String(mapped.compactMap { $0 }) : body)
        }
    }
    script(#"\^(\{[^{}]*\}|.)"#, sup)
    script(#"_(\{[^{}]*\}|.)"#, sub)
    // Übrige Befehle (\alpha …) und Dollarzeichen entfernen
    let greek = ["alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "Delta": "Δ", "mu": "μ", "lambda": "λ", "pi": "π", "sigma": "σ", "eta": "η", "nu": "ν"]
    for (k, v) in greek { s = s.replacingOccurrences(of: "\\" + k, with: v) }
    s = s.replacingOccurrences(of: #"\\[A-Za-z]+"#, with: "", options: .regularExpression)
    return s.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
}
