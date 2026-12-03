import Foundation
import HTTPCore
import Model

/// Gera código a partir do pedido já resolvido (Figma 10 — Gerar código).
public enum CodeExporter {
    public enum Language: String, CaseIterable, Sendable, Identifiable {
        case curl = "cURL"
        case httpie = "HTTPie"
        case fetch = "JavaScript (fetch)"
        case python = "Python (requests)"
        case swift = "Swift (URLSession)"
        public var id: String { rawValue }
    }

    public static func code(_ request: HTTPRequest, language: Language) -> String {
        switch language {
        case .curl: curl(request)
        case .httpie: httpie(request)
        case .fetch: fetch(request)
        case .python: python(request)
        case .swift: swift(request)
        }
    }

    /// Aspas simples de shell: `'` vira `'\''`.
    static func shellQuote(_ s: String) -> String {
        if !s.isEmpty, s.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=@,%+".contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func bodyText(_ r: HTTPRequest) -> String? {
        guard let body = r.body, !body.isEmpty else { return nil }
        return String(data: body, encoding: .utf8)
    }

    public static func curl(_ r: HTTPRequest) -> String {
        var parts = ["curl"]
        // curl já usa GET sem corpo e POST com corpo; só escreve -X quando é outra coisa.
        let implied: HTTPMethod = bodyText(r) == nil ? .get : .post
        if r.method != implied { parts.append("-X \(r.method.rawValue)") }
        parts.append(shellQuote(r.url.absoluteString))
        for h in r.headers { parts.append("-H " + shellQuote("\(h.name): \(h.value)")) }
        if let body = bodyText(r) { parts.append("--data-raw " + shellQuote(body)) }
        return parts.joined(separator: parts.count > 2 ? " \\\n  " : " ")
    }

    public static func httpie(_ r: HTTPRequest) -> String {
        var parts = ["http"]
        if let body = bodyText(r) { parts.append("--raw " + shellQuote(body)) }
        parts.append(r.method.rawValue)
        parts.append(shellQuote(r.url.absoluteString))
        for h in r.headers { parts.append(shellQuote("\(h.name):\(h.value)")) }
        return parts.joined(separator: " ")
    }

    private static func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])
        let arr = data.map { String(decoding: $0, as: UTF8.self) } ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }

    public static func fetch(_ r: HTTPRequest) -> String {
        var lines = ["const response = await fetch(\(jsString(r.url.absoluteString)), {", "  method: \(jsString(r.method.rawValue)),"]
        if !r.headers.isEmpty {
            lines.append("  headers: {")
            for h in r.headers { lines.append("    \(jsString(h.name)): \(jsString(h.value)),") }
            lines.append("  },")
        }
        if let body = bodyText(r) { lines.append("  body: \(jsString(body)),") }
        lines.append("});")
        lines.append("console.log(response.status, await response.text());")
        return lines.joined(separator: "\n")
    }

    public static func python(_ r: HTTPRequest) -> String {
        var lines = ["import requests", ""]
        lines.append("response = requests.request(")
        lines.append("    \(jsString(r.method.rawValue)),")
        lines.append("    \(jsString(r.url.absoluteString)),")
        if !r.headers.isEmpty {
            lines.append("    headers={")
            for h in r.headers { lines.append("        \(jsString(h.name)): \(jsString(h.value)),") }
            lines.append("    },")
        }
        if let body = bodyText(r) { lines.append("    data=\(jsString(body)).encode(),") }
        lines.append(")")
        lines.append("print(response.status_code, response.text)")
        return lines.joined(separator: "\n")
    }

    public static func swift(_ r: HTTPRequest) -> String {
        var lines = ["import Foundation", ""]
        lines.append("var request = URLRequest(url: URL(string: \(jsString(r.url.absoluteString)))!)")
        lines.append("request.httpMethod = \(jsString(r.method.rawValue))")
        for h in r.headers { lines.append("request.setValue(\(jsString(h.value)), forHTTPHeaderField: \(jsString(h.name)))") }
        if let body = bodyText(r) {
            lines.append("request.httpBody = Data(\"\"\"")
            lines.append(body.replacingOccurrences(of: "\\", with: "\\\\"))
            lines.append("\"\"\".utf8)")
        }
        lines.append("")
        lines.append("let (data, response) = try await URLSession.shared.data(for: request)")
        lines.append("print((response as! HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))")
        return lines.joined(separator: "\n")
    }
}
