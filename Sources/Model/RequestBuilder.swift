import Foundation
import HTTPCore

/// Transforma um `Request` salvo (com variáveis e auth herdada) num `HTTPRequest` pronto para a rede.
public enum RequestBuilder {
    public enum BuildError: Error, Equatable, LocalizedError {
        case emptyURL
        case invalidURL(String)
        case missingVariables([String])

        public var errorDescription: String? {
            switch self {
            case .emptyURL: "Digite uma URL."
            case .invalidURL(let u): "URL inválida: \(u)"
            case .missingVariables(let names): "Variáveis sem valor: " + names.map { "{{\($0)}}" }.joined(separator: ", ")
            }
        }
    }

    public static func build(_ request: Request, folders: [Folder] = [], collection: Collection? = nil,
                             resolver: VariableResolver, strict: Bool = false) throws -> HTTPRequest {
        let rawURL = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawURL.isEmpty else { throw BuildError.emptyURL }
        if strict {
            let missing = resolver.missing(in: rawURL) + request.headers.filter(\.enabled).flatMap { resolver.missing(in: $0.key + $0.value) }
            if !missing.isEmpty { throw BuildError.missingVariables(Array(NSOrderedSet(array: missing)) as? [String] ?? missing) }
        }

        var urlString = resolver.resolve(rawURL)
        // Como o HTTPie e o Postman: sem esquema, assume http://
        if !urlString.contains("://") { urlString = "http://" + urlString }
        guard var components = URLComponents(string: urlString) ?? URLComponents(string: Self.percentEncodeLoosely(urlString)),
              components.host?.isEmpty == false else {
            throw BuildError.invalidURL(urlString)
        }

        var headers: [HTTPHeader] = request.headers
            .filter { $0.enabled && !$0.key.isEmpty }
            .map { HTTPHeader(resolver.resolve($0.key), resolver.resolve($0.value)) }

        // Auth herdada.
        let (auth, _) = AuthResolver.resolve(request: request, folders: folders, collection: collection)
        switch auth {
        case .inherit, .none:
            break
        case .basic(let user, let pass):
            if !headers.contains(name: "Authorization") {
                let token = Data("\(resolver.resolve(user)):\(resolver.resolve(pass))".utf8).base64EncodedString()
                headers.append(HTTPHeader("Authorization", "Basic \(token)"))
            }
        case .bearer(let token):
            if !headers.contains(name: "Authorization") {
                headers.append(HTTPHeader("Authorization", "Bearer \(resolver.resolve(token))"))
            }
        case .apiKey(let key, let value, let location):
            let k = resolver.resolve(key), v = resolver.resolve(value)
            switch location {
            case .header: if !headers.contains(name: k) { headers.append(HTTPHeader(k, v)) }
            case .query:
                var items = components.queryItems ?? []
                items.append(URLQueryItem(name: k, value: v))
                components.queryItems = items
            }
        }

        // Corpo.
        var body: Data?
        func setContentType(_ value: String) {
            if !headers.contains(name: "Content-Type") { headers.append(HTTPHeader("Content-Type", value)) }
        }
        switch request.body {
        case .none:
            break
        case .json(let text):
            body = Data(resolver.resolve(text).utf8)
            setContentType("application/json")
        case .text(let text, let type):
            body = Data(resolver.resolve(text).utf8)
            setContentType(type.isEmpty ? "text/plain" : type)
        case .urlEncoded(let fields):
            var c = URLComponents()
            c.queryItems = fields.filter { $0.enabled && !$0.key.isEmpty }
                .map { URLQueryItem(name: resolver.resolve($0.key), value: resolver.resolve($0.value)) }
            // `+` e `&` dentro de valores precisam ir codificados no corpo.
            body = Data((c.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
            setContentType("application/x-www-form-urlencoded")
        case .multipart(let fields):
            let boundary = "WireportBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
            var data = Data()
            for f in fields where f.enabled && !f.key.isEmpty {
                data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(resolver.resolve(f.key))\"\r\n\r\n".utf8))
                data.append(Data(resolver.resolve(f.value).utf8))
                data.append(Data("\r\n".utf8))
            }
            data.append(Data("--\(boundary)--\r\n".utf8))
            body = data
            setContentType("multipart/form-data; boundary=\(boundary)")
        }

        guard let url = components.url else { throw BuildError.invalidURL(urlString) }
        return HTTPRequest(method: request.method, url: url, headers: headers, body: body)
    }

    /// Codifica espaços e caracteres que o URLComponents recusa, sem mexer nos já codificados.
    static func percentEncodeLoosely(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "#%")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

/// Params ↔ URL: a aba Params edita a query da URL (com `{{variáveis}}` intactas).
public enum QueryParams {
    /// Lê a query do texto da URL sem resolver variáveis.
    public static func parse(_ url: String) -> [KeyValue] {
        guard let q = url.firstIndex(of: "?") else { return [] }
        var query = String(url[url.index(after: q)...])
        if let hash = query.firstIndex(of: "#") { query = String(query[..<hash]) }
        guard !query.isEmpty else { return [] }
        return query.split(separator: "&", omittingEmptySubsequences: false).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(parts[0]).removingPercentEncoding ?? String(parts[0])
            let value = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : ""
            return KeyValue(key, value)
        }
    }

    /// Reescreve a query da URL com as linhas ligadas.
    public static func apply(_ params: [KeyValue], to url: String) -> String {
        var base = url
        var fragment = ""
        if let hash = base.firstIndex(of: "#") { fragment = String(base[hash...]); base = String(base[..<hash]) }
        if let q = base.firstIndex(of: "?") { base = String(base[..<q]) }
        let active = params.filter { $0.enabled && !($0.key.isEmpty && $0.value.isEmpty) }
        guard !active.isEmpty else { return base + fragment }
        let query = active.map { kv in
            kv.value.isEmpty && !kv.key.isEmpty ? encode(kv.key) : "\(encode(kv.key))=\(encode(kv.value))"
        }.joined(separator: "&")
        return base + "?" + query + fragment
    }

    private static func encode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#")
        allowed.insert(charactersIn: "{}")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
