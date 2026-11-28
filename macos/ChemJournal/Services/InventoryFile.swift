import Foundation

nonisolated enum InventoryFile {
    static func read(_ url: URL, sheet: String? = nil) throws -> InventoryTable {
        switch url.pathExtension.lowercased() {
        case "xlsx": return try excel(url, sheet: sheet)
        case "csv", "tsv": return try delimited(url)
        default: throw InventoryError.format
        }
    }

    private static func excel(_ url: URL, sheet: String?) throws -> InventoryTable {
        var sheets: [(name: String, id: String)] = []
        try parse(try part("xl/workbook.xml", from: url), start: { name, attrs in
            if name == "sheet", let title = attrs["name"], let id = attrs["r:id"] ?? attrs.first(where: { $0.key.hasSuffix(":id") })?.value {
                sheets.append((title, id))
            }
        })
        var paths: [String: String] = [:]
        var stringsPath: String?
        try parse(try part("xl/_rels/workbook.xml.rels", from: url), start: { name, attrs in
            guard name == "Relationship", attrs["TargetMode"] != "External",
                  let path = attrs["Target"], let id = attrs["Id"], let type = attrs["Type"] else { return }
            let part = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: "/xl/", isDirectory: true))
                .standardizedFileURL.path.dropFirst()
            if type.hasSuffix("/worksheet") { paths[id] = String(part) }
            if type.hasSuffix("/sharedStrings") { stringsPath = String(part) }
        })
        let available = sheets.filter { paths[$0.id] != nil }
        guard let selected = (sheet == nil ? available.first : available.first { $0.name == sheet }),
              let selectedPath = paths[selected.id] else { throw InventoryError.sheet }
        var strings: [String] = []
        if let stringsPath {
            var item = "", text = false, phonetic = false
            try parse(try part(stringsPath, from: url), start: { tag, _ in
                if tag == "si" { item = "" }
                if tag == "rPh" { phonetic = true }
                if tag == "t" { text = !phonetic }
            }, content: { if text { item += $0 } }, end: { tag in
                if tag == "t" { text = false }
                if tag == "rPh" { phonetic = false }
                if tag == "si" { strings.append(item) }
            })
        }
        var rows: [InventoryTable.Row] = [], cells: [Int: String] = [:]
        var number = 0, column = -1, type = "", buffer = "", collect = false, phonetic = false
        try parse(try part(selectedPath, from: url), start: { tag, attrs in
            switch tag {
            case "row":
                number = attrs["r"].flatMap(Int.init) ?? (number + 1)
                cells = [:]; column = -1
            case "c":
                column = attrs["r"].flatMap(columnIndex) ?? (column + 1)
                type = attrs["t"] ?? ""; buffer = ""
            case "rPh": phonetic = true
            case "v", "t": collect = !phonetic
            default: break
            }
        }, content: { if collect { buffer += $0 } }, end: { tag in
            switch tag {
            case "v", "t": collect = false
            case "rPh": phonetic = false
            case "c":
                let value: String
                if type == "s" {
                    guard let i = Int(buffer), strings.indices.contains(i) else { throw InventoryError.format }
                    value = strings[i]
                } else { value = buffer }
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { cells[column] = clean }
            case "row":
                if !cells.isEmpty { rows.append(.init(number: number, cells: cells)) }
            default: break
            }
        })
        return InventoryTable(sheets: available.map(\.name), sheet: selected.name, rows: rows)
    }

    private static func columnIndex(_ reference: String) -> Int? {
        let letters = reference.utf8.prefix { (65...90).contains($0) }
        guard !letters.isEmpty, letters.count <= 3 else { return nil }
        return letters.reduce(0) { $0 * 26 + Int($1) - 64 } - 1
    }

    // Read one archive member into memory. No worksheet or formula is executed or unpacked to disk.
    private static func part(_ name: String, from file: URL) throws -> Data {
        guard !name.isEmpty, !name.hasPrefix("-"), name.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]\\")) == nil else { throw InventoryError.format }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", file.path, name]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        try process.run()
        defer { try? pipe.fileHandleForReading.close(); process.waitUntilExit() }
        var data = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            guard data.count + chunk.count <= 128 * 1024 * 1024 else { process.terminate(); throw InventoryError.format }
            data.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw InventoryError.format }
        return data
    }

    private static func parse(_ data: Data, start: @escaping (String, [String: String]) -> Void,
                              content: @escaping (String) -> Void = { _ in },
                              end: @escaping (String) throws -> Void = { _ in }) throws {
        let reader = XMLParser(data: data)
        let events = InventoryXML(start: start, content: content, end: end)
        reader.delegate = events
        reader.shouldResolveExternalEntities = false
        guard reader.parse(), events.error == nil else { throw events.error ?? InventoryError.format }
    }

    private static func delimited(_ url: URL) throws -> InventoryTable {
        let data = try Data(contentsOf: url)
        var value: String?
        if data.starts(with: [0xff,0xfe]) || data.starts(with: [0xfe,0xff]) { value = String(data: data, encoding: .utf16) }
        else { value = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) }
        guard var text = value else { throw InventoryError.format }
        if text.first == "\u{feff}" { text.removeFirst() }
        let delimiters: [Character] = url.pathExtension.lowercased() == "tsv" ? ["\t"] : [";", ",", "\t"]
        // Count separators outside quotes in the first records, including files with a title above the header.
        var scores = [Character: Int](), quoted = false, lines = 0
        for c in text.prefix(16_384) {
            if c == "\"" { quoted.toggle() }
            if !quoted, delimiters.contains(c) { scores[c, default: 0] += 1 }
            if !quoted, c.isNewline { lines += 1; if lines == 10 { break } }
        }
        let delimiter = delimiters.max { scores[$0, default: 0] < scores[$1, default: 0] } ?? ","
        var rows: [InventoryTable.Row] = [], cells: [Int: String] = [:], column = 0, row = 1
        var field = "", inside = false, i = text.startIndex
        func finishField() {
            let clean = field.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { cells[column] = clean }
            field = ""; column += 1
        }
        func finishRow() {
            finishField()
            if !cells.isEmpty { rows.append(.init(number: row, cells: cells)) }
            cells = [:]; column = 0; row += 1
        }
        while i < text.endIndex {
            let c = text[i]
            i = text.index(after: i)
            if c == "\"", inside || field.isEmpty {
                if inside, i < text.endIndex, text[i] == "\"" { field.append(c); i = text.index(after: i) }
                else { inside.toggle() }
            } else if !inside && c == delimiter { finishField() }
            else if !inside && c.isNewline { finishRow() }
            else { field.append(c) }
        }
        guard !inside else { throw InventoryError.format }
        finishRow()
        return InventoryTable(sheets: [""], sheet: "", rows: rows)
    }
}

nonisolated private final class InventoryXML: NSObject, XMLParserDelegate {
    let start: (String, [String: String]) -> Void
    let content: (String) -> Void
    let end: (String) throws -> Void
    var error: Error?
    init(start: @escaping (String, [String: String]) -> Void, content: @escaping (String) -> Void,
         end: @escaping (String) throws -> Void) { self.start = start; self.content = content; self.end = end }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) { start(name.components(separatedBy: ":").last ?? name, attributes) }
    func parser(_ parser: XMLParser, foundCharacters string: String) { content(string) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        do { try end(name.components(separatedBy: ":").last ?? name) } catch { self.error = error; parser.abortParsing() }
    }
}
