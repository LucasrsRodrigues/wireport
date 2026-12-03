import Foundation
import HTTPCore

/// Linha chave/valor das tabelas Params, Headers, Form e Variáveis (Figma 07 “KV Row”).
public struct KeyValue: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var key: String
    public var value: String
    public var enabled = true
    public var description = ""

    public init(_ key: String, _ value: String, enabled: Bool = true, description: String = "") {
        self.key = key
        self.value = value
        self.enabled = enabled
        self.description = description
    }

    private enum CodingKeys: String, CodingKey { case id, key, value, enabled, description }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}

extension Array where Element == KeyValue {
    /// Só as linhas ligadas e com chave, em dicionário (a última vence, como no Postman).
    public var activeDictionary: [String: String] {
        var d: [String: String] = [:]
        for kv in self where kv.enabled && !kv.key.isEmpty { d[kv.key] = kv.value }
        return d
    }
}

/// Autenticação (Figma 03). `inherit` sobe para a pasta e depois para a coleção.
public enum Auth: Codable, Hashable, Sendable {
    case inherit
    case none
    case basic(username: String, password: String)
    case bearer(token: String)
    case apiKey(key: String, value: String, location: APIKeyLocation)

    public enum APIKeyLocation: String, Codable, Hashable, Sendable, CaseIterable { case header, query }

    public var kindName: String {
        switch self {
        case .inherit: "Herdar"
        case .none: "Nenhuma"
        case .basic: "Basic"
        case .bearer: "Bearer Token"
        case .apiKey: "API Key"
        }
    }
}

/// Corpo do pedido (aba Body).
public enum Body: Codable, Hashable, Sendable {
    case none
    case json(String)
    case text(String, contentType: String)
    case urlEncoded([KeyValue])
    case multipart([KeyValue])

    public var kindName: String {
        switch self {
        case .none: "Nenhum"
        case .json: "JSON"
        case .text: "Texto"
        case .urlEncoded: "Form URL-encoded"
        case .multipart: "Multipart"
        }
    }
}

/// Onde a regra de captura lê (Figma 11).
public enum CaptureSource: String, Codable, Hashable, Sendable, CaseIterable {
    case body, header, cookie, status, time

    public var label: String {
        switch self {
        case .body: "Corpo (JSONPath)"
        case .header: "Header"
        case .cookie: "Cookie"
        case .status: "Status"
        case .time: "Tempo"
        }
    }
}

/// Onde a variável capturada é gravada.
public enum VariableTarget: String, Codable, Hashable, Sendable, CaseIterable {
    case environment, collection, globals

    public var label: String {
        switch self {
        case .environment: "Ambiente"
        case .collection: "Coleção"
        case .globals: "Globais"
        }
    }
}

/// “Capturar da resposta” sem código: `$.data.token` → `{{token}}` (Figma 11).
public struct CaptureRule: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var enabled = true
    public var source: CaptureSource
    /// JSONPath para corpo; nome para header/cookie; ignorado para status/tempo.
    public var path: String
    public var variable: String
    public var target: VariableTarget = .environment
    /// Por padrão só roda em respostas 2xx.
    public var onlyOnSuccess = true

    public init(source: CaptureSource, path: String, variable: String, target: VariableTarget = .environment, onlyOnSuccess: Bool = true) {
        self.source = source
        self.path = path
        self.variable = variable
        self.target = target
        self.onlyOnSuccess = onlyOnSuccess
    }
}

/// Um pedido salvo numa coleção.
public struct Request: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var method: HTTPMethod = .get
    /// URL com `{{variáveis}}`. A query faz parte dela: a aba Params lê e escreve aqui.
    public var url: String
    /// Params desligados na aba Params: ficam fora da URL, mas não somem da tabela.
    public var disabledParams: [KeyValue] = []
    public var headers: [KeyValue] = []
    public var auth: Auth = .inherit
    public var body: Body = .none
    public var variables: [KeyValue] = []
    public var captures: [CaptureRule] = []
    public var preRequestScript = ""
    public var testScript = ""
    public var description = ""

    public init(name: String, method: HTTPMethod = .get, url: String) {
        self.name = name
        self.method = method
        self.url = url
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, method, url, disabledParams, headers, auth, body, variables, captures, preRequestScript, testScript, description
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Pedido"
        method = try c.decodeIfPresent(HTTPMethod.self, forKey: .method) ?? .get
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        disabledParams = try c.decodeIfPresent([KeyValue].self, forKey: .disabledParams) ?? []
        headers = try c.decodeIfPresent([KeyValue].self, forKey: .headers) ?? []
        auth = try c.decodeIfPresent(Auth.self, forKey: .auth) ?? .inherit
        body = try c.decodeIfPresent(Body.self, forKey: .body) ?? .none
        variables = try c.decodeIfPresent([KeyValue].self, forKey: .variables) ?? []
        captures = try c.decodeIfPresent([CaptureRule].self, forKey: .captures) ?? []
        preRequestScript = try c.decodeIfPresent(String.self, forKey: .preRequestScript) ?? ""
        testScript = try c.decodeIfPresent(String.self, forKey: .testScript) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}

public struct Folder: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var items: [Item] = []
    public var auth: Auth = .inherit
    public var variables: [KeyValue] = []
    public var preRequestScript = ""
    public var testScript = ""
    public var description = ""

    public init(name: String, items: [Item] = [], auth: Auth = .inherit) {
        self.name = name
        self.items = items
        self.auth = auth
    }
}

/// Nó da árvore da coleção.
public enum Item: Codable, Hashable, Identifiable, Sendable {
    case request(Request)
    case folder(Folder)

    public var id: UUID {
        switch self {
        case .request(let r): r.id
        case .folder(let f): f.id
        }
    }

    public var name: String {
        switch self {
        case .request(let r): r.name
        case .folder(let f): f.name
        }
    }

    private enum CodingKeys: String, CodingKey { case type, request, folder }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "folder": self = .folder(try c.decode(Folder.self, forKey: .folder))
        default: self = .request(try c.decode(Request.self, forKey: .request))
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .request(let r):
            try c.encode("request", forKey: .type)
            try c.encode(r, forKey: .request)
        case .folder(let f):
            try c.encode("folder", forKey: .type)
            try c.encode(f, forKey: .folder)
        }
    }
}

public struct Collection: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var description = ""
    public var items: [Item] = []
    /// A coleção é a raiz: aqui `inherit` vale como “nenhuma”.
    public var auth: Auth = .none
    public var variables: [KeyValue] = []
    public var preRequestScript = ""
    public var testScript = ""
    /// Pedido que renova o token quando outro pedido da coleção recebe 401 (Figma 11). `nil` = desligado.
    public var renewRequestID: UUID?
    /// Runner (Figma 05): ordem escolhida e pedidos desmarcados. `nil` = ordem da árvore, todos marcados.
    public var runOrder: [UUID]?
    public var runSkipped: [UUID]?

    public init(name: String, items: [Item] = [], auth: Auth = .none, variables: [KeyValue] = []) {
        self.name = name
        self.items = items
        self.auth = auth
        self.variables = variables
    }
}

/// Variável de ambiente: valor inicial (vai para export/git) e atual (só nesta máquina), Figma 02.
public struct EnvVariable: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var key: String
    public var initialValue: String
    public var currentValue: String
    public var enabled = true
    /// Secreta: o valor atual fica no Keychain e aparece mascarado.
    public var secret = false

    public init(_ key: String, _ value: String, secret: Bool = false, enabled: Bool = true) {
        self.key = key
        self.initialValue = value
        self.currentValue = value
        self.secret = secret
        self.enabled = enabled
    }

    /// O valor usado no envio: o atual, ou o inicial se o atual estiver vazio.
    public var effectiveValue: String { currentValue.isEmpty ? initialValue : currentValue }
}

public struct APIEnvironment: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var variables: [EnvVariable] = []
    /// Produção: pede confirmação antes de POST/PUT/PATCH/DELETE (Figma 07e).
    public var isProduction = false

    public init(name: String, variables: [EnvVariable] = [], isProduction: Bool = false) {
        self.name = name
        self.variables = variables
        self.isProduction = isProduction
    }

    public var activeDictionary: [String: String] {
        var d: [String: String] = [:]
        for v in variables where v.enabled && !v.key.isEmpty { d[v.key] = v.effectiveValue }
        return d
    }

    public mutating func set(_ key: String, _ value: String) {
        if let i = variables.firstIndex(where: { $0.key == key }) {
            variables[i].currentValue = value
        } else {
            var v = EnvVariable(key, "")
            v.currentValue = value
            variables.append(v)
        }
    }
}

extension Request {
    /// Linhas da aba Params: as da URL (ligadas) e as desligadas guardadas à parte.
    public var params: [KeyValue] {
        get { QueryParams.parse(url) + disabledParams }
        set {
            url = QueryParams.apply(newValue, to: url)
            disabledParams = newValue.filter { !$0.enabled }
        }
    }
}

extension Array where Element == KeyValue {
    public mutating func set(_ key: String, _ value: String) {
        if let i = firstIndex(where: { $0.key == key }) { self[i].value = value } else { append(KeyValue(key, value)) }
    }
}

// MARK: - Navegação na árvore

extension Collection {
    /// Todos os pedidos, em ordem, com a cadeia de pastas de cada um.
    public var allRequests: [(request: Request, folders: [Folder])] {
        var out: [(Request, [Folder])] = []
        func walk(_ items: [Item], _ path: [Folder]) {
            for item in items {
                switch item {
                case .request(let r): out.append((r, path))
                case .folder(let f): walk(f.items, path + [f])
                }
            }
        }
        walk(items, [])
        return out
    }

    /// Pastas da raiz até o pedido (vazia se o pedido está na raiz). `nil` se não achou.
    public func folderPath(to requestID: UUID) -> [Folder]? {
        allRequests.first { $0.request.id == requestID }?.folders
    }

    /// Pedidos na ordem do Runner: a ordem salva primeiro, os novos no fim (na ordem da árvore).
    public var runList: [Request] {
        let all = allRequests.map(\.request)
        guard let order = runOrder else { return all }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let known = order.compactMap { byID[$0] }
        let seen = Set(known.map(\.id))
        return known + all.filter { !seen.contains($0.id) }
    }

    public func request(_ id: UUID) -> Request? {
        allRequests.first { $0.request.id == id }?.request
    }

    /// Troca um pedido em qualquer nível da árvore. Devolve `false` se não achou.
    @discardableResult
    public mutating func update(_ request: Request) -> Bool {
        func walk(_ items: inout [Item]) -> Bool {
            for i in items.indices {
                switch items[i] {
                case .request(let r) where r.id == request.id:
                    items[i] = .request(request)
                    return true
                case .folder(var f):
                    if walk(&f.items) { items[i] = .folder(f); return true }
                default: break
                }
            }
            return false
        }
        return walk(&items)
    }

    @discardableResult
    public mutating func updateFolder(_ folder: Folder) -> Bool {
        func walk(_ items: inout [Item]) -> Bool {
            for i in items.indices {
                guard case .folder(var f) = items[i] else { continue }
                if f.id == folder.id { items[i] = .folder(folder); return true }
                if walk(&f.items) { items[i] = .folder(f); return true }
            }
            return false
        }
        return walk(&items)
    }

    @discardableResult
    public mutating func remove(_ id: UUID) -> Bool {
        func walk(_ items: inout [Item]) -> Bool {
            if let i = items.firstIndex(where: { $0.id == id }) { items.remove(at: i); return true }
            for i in items.indices {
                guard case .folder(var f) = items[i] else { continue }
                if walk(&f.items) { items[i] = .folder(f); return true }
            }
            return false
        }
        return walk(&items)
    }

    /// Pedidos que usam a auth da coleção (Figma 03 “Quem usa”): os que herdam até a raiz.
    public var requestsInheritingCollectionAuth: [Request] {
        allRequests.filter { AuthResolver.resolve(request: $0.request, folders: $0.folders, collection: self).source == .collection }
            .map(\.request)
    }
}
