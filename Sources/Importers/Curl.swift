import Foundation
import HTTPCore
import Model

/// Lê um comando `curl` (o que “Copy as cURL” do navegador gera) e vira um `Request`.
public enum CurlImporter {
    public enum ParseError: Error, Equatable, LocalizedError {
        case notCurl
        case noURL
        case unterminatedQuote

        public var errorDescription: String? {
            switch self {
            case .notCurl: "O texto não começa com curl."
            case .noURL: "Não achei a URL no comando."
            case .unterminatedQuote: "Aspas sem fechar no comando."
            }
        }
    }

    /// Resultado: o pedido e as opções que o curl pediu (-k, -L).
    public struct Parsed: Equatable, Sendable {
        public var request: Request
        public var insecure = false
        public var followRedirects: Bool?
    }

    public static func looksLikeCurl(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("curl ")
    }

    /// Divide como um shell POSIX: aspas simples, duplas, `\`, `\` + quebra de linha, e `$'…'`.
    static func tokenize(_ text: String) throws -> [String] {
        var tokens: [String] = []
        var current = ""
        var inToken = false
        var chars = Array(text)
        var i = 0
        // `^` + quebra de linha (cmd do Windows) também vira espaço.
        chars = chars.map { $0 == "\r" ? " " : $0 }
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "\\":
                if i + 1 < chars.count {
                    if chars[i + 1] == "\n" { i += 2; continue }
                    current.append(chars[i + 1]); inToken = true; i += 2
                } else { i += 1 }
            case "'":
                inToken = true
                i += 1
                while i < chars.count && chars[i] != "'" { current.append(chars[i]); i += 1 }
                guard i < chars.count else { throw ParseError.unterminatedQuote }
                i += 1
            case "$" where i + 1 < chars.count && chars[i + 1] == "'":
                inToken = true
                i += 2
                while i < chars.count && chars[i] != "'" {
                    if chars[i] == "\\", i + 1 < chars.count {
                        let n = chars[i + 1]
                        switch n {
                        case "n": current.append("\n")
                        case "t": current.append("\t")
                        case "r": current.append("\r")
                        default: current.append(n)
                        }
                        i += 2
                    } else { current.append(chars[i]); i += 1 }
                }
                guard i < chars.count else { throw ParseError.unterminatedQuote }
                i += 1
            case "\"":
                inToken = true
                i += 1
                while i < chars.count && chars[i] != "\"" {
                    if chars[i] == "\\", i + 1 < chars.count, "\"\\$`\n".contains(chars[i + 1]) {
                        if chars[i + 1] != "\n" { current.append(chars[i + 1]) }
                        i += 2
                    } else { current.append(chars[i]); i += 1 }
                }
                guard i < chars.count else { throw ParseError.unterminatedQuote }
                i += 1
            case " ", "\t", "\n":
                if inToken { tokens.append(current); current = ""; inToken = false }
                i += 1
            case "^" where i + 1 < chars.count && chars[i + 1] == "\n":
                i += 2
            default:
                current.append(c); inToken = true; i += 1
            }
        }
        if inToken { tokens.append(current) }
        return tokens
    }

    public static func parse(_ text: String) throws -> Parsed {
        var tokens = try tokenize(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard tokens.first?.lowercased() == "curl" else { throw ParseError.notCurl }
        tokens.removeFirst()

        var method: String?
        var url: String?
        var headers: [KeyValue] = []
        var dataParts: [String] = []
        var urlencodeParts: [String] = []
        var formParts: [KeyValue] = []
        var user: String?
        var useGet = false
        var head = false
        var insecure = false
        var follow: Bool?
        var jsonFlag = false

        var i = 0
        func next() -> String? { i += 1; return i < tokens.count ? tokens[i] : nil }
        while i < tokens.count {
            var t = tokens[i]
            var inline: String?
            // `--header=valor` e `-XPOST`.
            if t.hasPrefix("--"), let eq = t.firstIndex(of: "=") {
                inline = String(t[t.index(after: eq)...]); t = String(t[..<eq])
            } else if t.count > 2, t.hasPrefix("-"), !t.hasPrefix("--"), "XHdbuAeF".contains(t[t.index(after: t.startIndex)]) {
                inline = String(t.dropFirst(2)); t = String(t.prefix(2))
            }
            func arg() -> String? { inline ?? next() }
            switch t {
            case "-X", "--request": method = arg()
            case "-H", "--header":
                if let h = arg(), let colon = h.firstIndex(of: ":") {
                    let name = h[..<colon].trimmingCharacters(in: .whitespaces)
                    let value = h[h.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    headers.append(KeyValue(name, value))
                }
            case "-d", "--data", "--data-raw", "--data-binary", "--data-ascii":
                if let d = arg() { dataParts.append(d) }
            case "--json":
                if let d = arg() { dataParts.append(d); jsonFlag = true }
            case "--data-urlencode":
                if let d = arg() { urlencodeParts.append(d) }
            case "-F", "--form", "--form-string":
                if let f = arg(), let eq = f.firstIndex(of: "=") {
                    formParts.append(KeyValue(String(f[..<eq]), String(f[f.index(after: eq)...])))
                }
            case "-u", "--user": user = arg()
            case "-A", "--user-agent": if let a = arg() { headers.append(KeyValue("User-Agent", a)) }
            case "-e", "--referer": if let r = arg() { headers.append(KeyValue("Referer", r)) }
            case "-b", "--cookie": if let c = arg() { headers.append(KeyValue("Cookie", c)) }
            case "--url": url = arg()
            case "-G", "--get": useGet = true
            case "-I", "--head": head = true
            case "-k", "--insecure": insecure = true
            case "-L", "--location": follow = true
            case "--compressed", "-s", "--silent", "-v", "--verbose", "-i", "--include", "-S", "--show-error", "-f", "--fail":
                break
            case "-o", "--output", "-m", "--max-time", "--connect-timeout", "-w", "--write-out", "-x", "--proxy":
                _ = arg()
            default:
                if !t.hasPrefix("-") && url == nil { url = t }
            }
            i += 1
        }

        guard let rawURL = url else { throw ParseError.noURL }
        var r = Request(name: "", url: rawURL)
        r.headers = headers

        if let user {
            let parts = user.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            r.auth = .basic(username: String(parts[0]), password: parts.count > 1 ? String(parts[1]) : "")
        } else {
            r.auth = .inherit
        }
        // Authorization: Bearer vira auth Bearer (fica mais limpo na aba Auth).
        if let idx = r.headers.firstIndex(where: { $0.key.caseInsensitiveCompare("Authorization") == .orderedSame }),
           r.headers[idx].value.lowercased().hasPrefix("bearer ") {
            r.auth = .bearer(token: String(r.headers[idx].value.dropFirst(7)))
            r.headers.remove(at: idx)
        }

        let contentType = r.headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value.lowercased()
        let hasBody = !dataParts.isEmpty || !urlencodeParts.isEmpty || !formParts.isEmpty

        if useGet {
            // -G: os dados viram query.
            let q = (dataParts + urlencodeParts).joined(separator: "&")
            if !q.isEmpty { r.url += (r.url.contains("?") ? "&" : "?") + q }
        } else if !formParts.isEmpty {
            r.body = .multipart(formParts)
        } else if !urlencodeParts.isEmpty && dataParts.isEmpty {
            r.body = .urlEncoded(urlencodeParts.map { part in
                let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return KeyValue(String(kv[0]), kv.count > 1 ? String(kv[1]) : "")
            })
        } else if hasBody {
            let joined = (dataParts + urlencodeParts).joined(separator: "&")
            let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
            let looksJSON = trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
            if jsonFlag || contentType?.contains("json") == true || (contentType == nil && looksJSON) {
                r.body = .json(joined)
                r.headers.removeAll { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame && $0.value.lowercased().contains("application/json") }
            } else if contentType == nil || contentType?.contains("x-www-form-urlencoded") == true {
                r.body = .urlEncoded(QueryParams.parse("?" + joined))
                r.headers.removeAll { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }
            } else {
                r.body = .text(joined, contentType: contentType ?? "text/plain")
                r.headers.removeAll { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }
            }
        }

        if let method { r.method = HTTPMethod(method) }
        else if head { r.method = .head }
        else if hasBody && !useGet { r.method = .post }
        else { r.method = .get }

        r.name = defaultName(method: r.method, url: r.url)
        return Parsed(request: r, insecure: insecure, followRedirects: follow)
    }

    /// “GET /users/42” a partir da URL, para pedidos novos colados.
    public static func defaultName(method: HTTPMethod, url: String) -> String {
        var path = url
        if let scheme = path.range(of: "://") { path = String(path[scheme.upperBound...]) }
        if let slash = path.firstIndex(of: "/") { path = String(path[slash...]) } else { path = "/" }
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        return "\(method.rawValue) \(path)"
    }
}
