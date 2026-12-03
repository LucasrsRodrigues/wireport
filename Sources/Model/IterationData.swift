import Foundation

/// Dados por iteração do Runner (Figma 05): CSV com cabeçalho ou JSON `[{…}]`. Cada coluna vira `{{variável}}`.
public enum IterationData {
    public enum ParseError: LocalizedError, Equatable {
        case empty, notArray, csv(String)
        public var errorDescription: String? {
            switch self {
            case .empty: "O arquivo não tem linhas de dados."
            case .notArray: "O JSON precisa ser uma lista de objetos: [{\"coluna\": \"valor\"}, …]."
            case .csv(let m): m
            }
        }
    }

    public static func parse(_ data: Data, fileExtension: String) throws -> [[String: String]] {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
        let isJSON = fileExtension.lowercased() == "json" || text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
        let rows = isJSON ? try json(text) : try csv(text)
        guard !rows.isEmpty else { throw ParseError.empty }
        return rows
    }

    /// Colunas na ordem do arquivo (as do primeiro registro primeiro).
    public static func columns(_ rows: [[String: String]], fileOrder: [String] = []) -> [String] {
        var out = fileOrder
        for r in rows { for k in r.keys.sorted() where !out.contains(k) { out.append(k) } }
        return out
    }

    static func json(_ text: String) throws -> [[String: String]] {
        guard let list = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any] else { throw ParseError.notArray }
        return try list.map { item in
            guard let obj = item as? [String: Any] else { throw ParseError.notArray }
            return obj.mapValues { JSONPath.stringify($0) }
        }
    }

    /// CSV simples (RFC 4180): aspas, aspas dobradas, quebra de linha dentro de aspas. Vírgula ou ponto e vírgula.
    public static func csvTable(_ text: String) -> [[String]] {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let sep: Character = firstLine.filter { $0 == ";" }.count > firstLine.filter { $0 == "," }.count ? ";" : ","
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(text)
        chars.append("\n")
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" {
                quoted = true
            } else if c == sep {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r" || c == "\r\n" {
                if c == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else {
                field.append(c)
            }
            i += 1
        }
        return rows
    }

    static func csv(_ text: String) throws -> [[String: String]] {
        let table = csvTable(text)
        guard let header = table.first?.map({ $0.trimmingCharacters(in: .whitespaces) }), !header.allSatisfy(\.isEmpty) else {
            throw ParseError.empty
        }
        return table.dropFirst().map { cells in
            var d: [String: String] = [:]
            for (i, name) in header.enumerated() where !name.isEmpty { d[name] = i < cells.count ? cells[i] : "" }
            return d
        }
    }
}
