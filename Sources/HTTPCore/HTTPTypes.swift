import Foundation

/// Métodos que a barra de URL oferece (Figma 07 “Method Badge”). Outros verbos passam como `.custom`.
public enum HTTPMethod: Hashable, Sendable, Codable, CustomStringConvertible {
    case get, head, post, put, patch, delete, options
    case custom(String)

    public static let standard: [HTTPMethod] = [.get, .post, .put, .patch, .delete, .head, .options]

    public init(_ raw: String) {
        switch raw.uppercased() {
        case "GET": self = .get
        case "HEAD": self = .head
        case "POST": self = .post
        case "PUT": self = .put
        case "PATCH": self = .patch
        case "DELETE": self = .delete
        case "OPTIONS": self = .options
        default: self = .custom(raw.uppercased())
        }
    }

    public var rawValue: String {
        switch self {
        case .get: "GET"
        case .head: "HEAD"
        case .post: "POST"
        case .put: "PUT"
        case .patch: "PATCH"
        case .delete: "DELETE"
        case .options: "OPTIONS"
        case .custom(let s): s
        }
    }

    /// Nome curto para listas (DELETE → DEL, OPTIONS → OPT), como no Figma.
    public var shortName: String {
        switch self {
        case .delete: "DEL"
        case .options: "OPT"
        default: rawValue
        }
    }

    /// Altera dados no servidor: é o que pede confirmação em ambientes de Produção (Figma 07e).
    public var isMutating: Bool {
        switch self {
        case .post, .put, .patch, .delete: true
        case .custom: true
        default: false
        }
    }

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
}

/// Header em ordem (a ordem importa para quem lê, e nomes podem repetir).
public struct HTTPHeader: Hashable, Sendable, Codable {
    public var name: String
    public var value: String
    public init(_ name: String, _ value: String) { self.name = name; self.value = value }
}

extension Array where Element == HTTPHeader {
    public subscript(name: String) -> String? {
        first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
    public func contains(name: String) -> Bool { self[name] != nil }
}

/// Pedido já resolvido (sem `{{variáveis}}`), pronto para a rede.
public struct HTTPRequest: Sendable, Hashable {
    public var method: HTTPMethod
    public var url: URL
    public var headers: [HTTPHeader]
    public var body: Data?

    public init(method: HTTPMethod = .get, url: URL, headers: [HTTPHeader] = [], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// Opções de envio (Figma 08 — Ajustes › Pedidos). Padrões vêm do original (MECHANICS.md §2–3).
public struct SendOptions: Sendable, Hashable, Codable {
    public var followRedirects = true
    /// Limite padrão da biblioteca follow-redirects usada pelo original.
    public var maxRedirects = 21
    public var verifySSL = true
    /// `nil` = sem limite (padrão do original). Esc cancela.
    public var timeout: TimeInterval?
    public var userAgent = "Wireport/1.0 (macOS)"

    public init() {}
}

/// Tempos por etapa (rodapé da resposta e aba Linha do tempo).
public struct Timings: Sendable, Hashable, Codable {
    public var dns: TimeInterval?
    public var tcp: TimeInterval?
    public var tls: TimeInterval?
    /// Do envio do pedido ao primeiro byte da resposta.
    public var ttfb: TimeInterval?
    /// Total, como o original: do instante antes de enviar até o corpo inteiro chegar.
    public var total: TimeInterval = 0
    public init() {}
}

/// Um salto de redirecionamento (Linha do tempo).
public struct RedirectHop: Sendable, Hashable, Codable {
    public var status: Int
    public var from: URL
    public var to: URL
}

/// Resposta recebida, com tudo que a tela 01 mostra.
public struct HTTPResponse: Sendable, Hashable, Codable {
    public var status: Int
    public var reason: String
    /// "HTTP/1.1", "HTTP/2", "HTTP/3".
    public var httpVersion: String
    public var url: URL
    public var headers: [HTTPHeader]
    public var body: Data
    public var timings: Timings
    public var redirects: [RedirectHop]
    public var remoteAddress: String?
    public var tlsVersion: String?
    public var sentAt: Date
    /// Headers que realmente saíram (inclui os que o URLSession põe sozinho, quando conhecidos).
    public var requestHeaders: [HTTPHeader]

    public init(status: Int, reason: String, httpVersion: String = "HTTP/1.1", url: URL, headers: [HTTPHeader], body: Data,
                timings: Timings = Timings(), redirects: [RedirectHop] = [], remoteAddress: String? = nil, tlsVersion: String? = nil,
                sentAt: Date = Date(), requestHeaders: [HTTPHeader] = []) {
        self.status = status
        self.reason = reason
        self.httpVersion = httpVersion
        self.url = url
        self.headers = headers
        self.body = body
        self.timings = timings
        self.redirects = redirects
        self.remoteAddress = remoteAddress
        self.tlsVersion = tlsVersion
        self.sentAt = sentAt
        self.requestHeaders = requestHeaders
    }

    public var statusClass: StatusClass { StatusClass(status) }
    /// Tamanho pela fórmula do original (MECHANICS.md §4).
    public var size: Int { Rules.responseSize(status: status, reason: reason, headers: headers, bodyCount: body.count) }
    public var contentType: String? { headers["Content-Type"] }
}

/// Por que um envio falhou (Figma 07c mostra a etapa).
public struct SendError: Error, Sendable, Hashable {
    public enum Stage: String, Sendable, Hashable { case url, dns, tcp, tls, http, cancelled, unknown
        /// Erro no script “Antes do pedido”: o pedido nem saiu.
        case script }
    public var stage: Stage
    public var message: String
    public var timings: Timings
    public init(stage: Stage, message: String, timings: Timings = Timings()) {
        self.stage = stage
        self.message = message
        self.timings = timings
    }
}
