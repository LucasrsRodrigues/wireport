import Foundation

/// Classe do status pelo primeiro dígito (MECHANICS.md §6). A cor vem do DesignSystem.
public enum StatusClass: Sendable, Hashable {
    case informational, success, redirect, clientError, serverError, other

    public init(_ code: Int) {
        switch code / 100 {
        case 1: self = .informational
        case 2: self = .success
        case 3: self = .redirect
        case 4: self = .clientError
        case 5: self = .serverError
        default: self = .other
        }
    }
}

/// Regras lidas do original (docs/MECHANICS.md). Formatação segue o Figma em português
/// (“184 ms”, “1,2 KB”, “agora”) em vez do “184ms” colado do original.
public enum Rules {
    /// Acima disso o corpo não é mostrado, só tipo, tamanho e Salvar (MECHANICS.md §4).
    public static let previewLimit = 15_000_000
    /// JSON maior que isso não é formatado sozinho (Figma 08 — Ajustes).
    public static let autoFormatLimit = 5 * 1024 * 1024

    /// Frase do status quando o servidor não manda uma (HTTP/2 nunca manda).
    public static func reasonPhrase(_ code: Int) -> String {
        reasons[code] ?? HTTPURLResponse.localizedString(forStatusCode: code).capitalized
    }

    private static let reasons: [Int: String] = [
        100: "Continue", 101: "Switching Protocols", 102: "Processing", 103: "Early Hints",
        200: "OK", 201: "Created", 202: "Accepted", 203: "Non-Authoritative Information", 204: "No Content",
        205: "Reset Content", 206: "Partial Content", 207: "Multi-Status",
        300: "Multiple Choices", 301: "Moved Permanently", 302: "Moved Temporarily", 303: "See Other",
        304: "Not Modified", 307: "Temporary Redirect", 308: "Permanent Redirect",
        400: "Bad Request", 401: "Unauthorized", 402: "Payment Required", 403: "Forbidden", 404: "Not Found",
        405: "Method Not Allowed", 406: "Not Acceptable", 407: "Proxy Authentication Required", 408: "Request Timeout",
        409: "Conflict", 410: "Gone", 411: "Length Required", 412: "Precondition Failed", 413: "Payload Too Large",
        414: "URI Too Long", 415: "Unsupported Media Type", 416: "Range Not Satisfiable", 417: "Expectation Failed",
        418: "I'm a teapot", 422: "Unprocessable Entity", 423: "Locked", 425: "Too Early", 426: "Upgrade Required",
        428: "Precondition Required", 429: "Too Many Requests", 431: "Request Header Fields Too Large",
        451: "Unavailable For Legal Reasons",
        500: "Internal Server Error", 501: "Not Implemented", 502: "Bad Gateway", 503: "Service Unavailable",
        504: "Gateway Timeout", 505: "HTTP Version Not Supported", 507: "Insufficient Storage", 511: "Network Authentication Required",
    ]

    /// `len("HTTP/1.1 " + code + " " + reason + "\r\n") + Σ(nome + valor + 4) + corpo + 2` (MECHANICS.md §4).
    public static func responseSize(status: Int, reason: String, headers: [HTTPHeader], bodyCount: Int) -> Int {
        let statusLine = "HTTP/1.1 \(status) \(reason)\r\n".utf8.count
        let headerBytes = headers.reduce(0) { $0 + $1.name.utf8.count + $1.value.utf8.count + 4 }
        return statusLine + headerBytes + bodyCount + 2
    }

    /// Binário = um byte zero nos primeiros 1024 bytes (MECHANICS.md §4).
    public static func isBinary(_ data: Data) -> Bool {
        data.prefix(1024).contains(0)
    }

    public enum Preview: Equatable, Sendable {
        case text(String)
        case binary
        case tooLarge
    }

    public static func preview(_ data: Data) -> Preview {
        if data.count > previewLimit { return .tooLarge }
        if isBinary(data) { return .binary }
        return .text(String(decoding: data, as: UTF8.self))
    }
}

/// Textos de tamanho, tempo e “há quanto tempo” (Figma 01, linha de status da resposta).
public enum Format {
    private static func decimal(_ value: Double, digits: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Divide por 1024 enquanto ≥ 1024. B sem casas; KB com uma casa abaixo de 10; MB+ com uma casa.
    public static func size(_ bytes: Int) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var i = 0
        while value >= 1024 && i < units.count - 1 { value /= 1024; i += 1 }
        let digits = i == 0 ? 0 : (i == 1 && value >= 10 ? 0 : 1)
        let rounded = digits == 0 ? value.rounded() : (value * 10).rounded() / 10
        return "\(decimal(rounded, digits: digits)) \(units[i])"
    }

    /// “184 ms”, “1,2 s”, “2 s”, “1 min 3,4 s”, “1 h 2 min” (pretty-ms do original, em português).
    public static func duration(_ seconds: TimeInterval) -> String {
        let ms = seconds * 1000
        if ms < 1000 { return "\(Int(ms.rounded())) ms" }
        if seconds < 60 { return "\(decimal((seconds * 10).rounded() / 10, digits: 1)) s" }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            let rest = (seconds - Double(minutes * 60)) * 10
            let s = rest.rounded() / 10
            return s == 0 ? "\(minutes) min" : "\(minutes) min \(decimal(s, digits: 1)) s"
        }
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// “agora”, “há 4 min”, “há 2 h”, “há 3 d” (MECHANICS.md §5, em português).
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = now.timeIntervalSince(date)
        if s < 60 { return "agora" }
        if s < 3600 { return "há \(Int(s / 60)) min" }
        if s < 86_400 { return "há \(Int(s / 3600)) h" }
        return "há \(Int(s / 86_400)) d"
    }
}
