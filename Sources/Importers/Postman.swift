import Foundation
import HTTPCore
import Model

/// Importa coleções e ambientes no formato Postman v2.0/v2.1 (o que o “Export” do Postman gera).
public enum PostmanImporter {
    public enum ImportError: Error, Equatable, LocalizedError {
        case notJSON
        case notPostmanCollection
        case notPostmanEnvironment

        public var errorDescription: String? {
            switch self {
            case .notJSON: "O arquivo não é JSON."
            case .notPostmanCollection: "Não parece uma coleção do Postman (falta info/item)."
            case .notPostmanEnvironment: "Não parece um ambiente do Postman (falta values)."
            }
        }
    }

    /// Avisos de coisas que não foram trazidas (mostrados no sheet Importar, Figma 06).
    public struct Report: Sendable, Equatable {
        public var requests = 0
        public var folders = 0
        public var scripts = 0
        public var warnings: [String] = []
    }

    // MARK: Coleção

    public static func collection(from data: Data) throws -> (Collection, Report) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ImportError.notJSON }
        // Algumas exportações vêm embrulhadas em {"collection": {...}} (API do Postman).
        let obj = (root["collection"] as? [String: Any]) ?? root
        guard let info = obj["info"] as? [String: Any], let items = obj["item"] as? [Any] else {
            throw ImportError.notPostmanCollection
        }
        var report = Report()
        var c = Collection(name: (info["name"] as? String) ?? "Coleção importada")
        c.description = description(info["description"])
        c.items = items.compactMap { item($0, report: &report) }
        c.auth = auth(obj["auth"], report: &report) ?? .none
        if c.auth == .inherit { c.auth = .none }
        c.variables = keyValues(obj["variable"])
        (c.preRequestScript, c.testScript) = scripts(obj["event"], report: &report)
        return (c, report)
    }

    private static func item(_ any: Any, report: inout Report) -> Item? {
        guard let obj = any as? [String: Any] else { return nil }
        let name = (obj["name"] as? String) ?? "Sem nome"
        if let children = obj["item"] as? [Any] {
            report.folders += 1
            var f = Folder(name: name)
            f.items = children.compactMap { item($0, report: &report) }
            f.auth = auth(obj["auth"], report: &report) ?? .inherit
            f.description = description(obj["description"])
            f.variables = keyValues(obj["variable"])
            (f.preRequestScript, f.testScript) = scripts(obj["event"], report: &report)
            return .folder(f)
        }
        report.requests += 1
        // `request` pode ser só a URL em texto.
        if let urlOnly = obj["request"] as? String { return .request(Request(name: name, url: urlOnly)) }
        let req = (obj["request"] as? [String: Any]) ?? [:]
        var r = Request(name: name, method: HTTPMethod((req["method"] as? String) ?? "GET"), url: url(req["url"]))
        r.headers = keyValues(req["header"])
        r.auth = auth(req["auth"], report: &report) ?? .inherit
        r.body = body(req["body"], report: &report, requestName: name)
        r.description = description(req["description"])
        (r.preRequestScript, r.testScript) = scripts(obj["event"], report: &report)
        return .request(r)
    }

    private static func description(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let o = any as? [String: Any] { return (o["content"] as? String) ?? "" }
        return ""
    }

    /// `url` é texto ou objeto `{raw, host, path, query}`. Preferimos `raw`.
    private static func url(_ any: Any?) -> String {
        if let s = any as? String { return s }
        guard let o = any as? [String: Any] else { return "" }
        if let raw = o["raw"] as? String { return raw }
        let proto = (o["protocol"] as? String).map { $0 + "://" } ?? ""
        let host = ((o["host"] as? [String]) ?? []).joined(separator: ".")
        let path = ((o["path"] as? [Any]) ?? []).map { "\($0)" }.joined(separator: "/")
        var s = proto + host + (path.isEmpty ? "" : "/" + path)
        let query = keyValues(o["query"]).filter(\.enabled)
        if !query.isEmpty { s += "?" + query.map { "\($0.key)=\($0.value)" }.joined(separator: "&") }
        return s
    }

    /// Tabelas `[{key, value, disabled, description}]` (header, query, variable, urlencoded…).
    static func keyValues(_ any: Any?) -> [KeyValue] {
        guard let list = any as? [Any] else { return [] }
        return list.compactMap { el in
            guard let o = el as? [String: Any] else { return nil }
            let key = (o["key"] as? String) ?? (o["name"] as? String) ?? ""
            let value: String
            switch o["value"] {
            case let s as String: value = s
            case nil, is NSNull: value = ""
            case let other?: value = JSONPath.stringify(other)
            }
            return KeyValue(key, value, enabled: !((o["disabled"] as? Bool) ?? false), description: description(o["description"]))
        }
    }

    private static func auth(_ any: Any?, report: inout Report) -> Auth? {
        guard let o = any as? [String: Any], let type = o["type"] as? String else { return nil }
        // v2.1: [{key, value}]; v2.0: {key: value}.
        func params(_ name: String) -> [String: String] {
            if let list = o[name] as? [[String: Any]] {
                var d: [String: String] = [:]
                for p in list { if let k = p["key"] as? String { d[k] = (p["value"] as? String) ?? (p["value"].map { "\($0)" } ?? "") } }
                return d
            }
            return (o[name] as? [String: String]) ?? [:]
        }
        switch type {
        case "noauth": return Auth.none
        case "inherit": return .inherit
        case "basic":
            let p = params("basic")
            return .basic(username: p["username"] ?? "", password: p["password"] ?? "")
        case "bearer":
            return .bearer(token: params("bearer")["token"] ?? "")
        case "apikey":
            let p = params("apikey")
            return .apiKey(key: p["key"] ?? "", value: p["value"] ?? "", location: p["in"] == "query" ? .query : .header)
        default:
            report.warnings.append("Auth \(type) ainda não é suportada; ficou como Herdar.")
            return .inherit
        }
    }

    private static func body(_ any: Any?, report: inout Report, requestName: String) -> Body {
        guard let o = any as? [String: Any], let mode = o["mode"] as? String else { return .none }
        if (o["disabled"] as? Bool) == true { return .none }
        switch mode {
        case "raw":
            let raw = (o["raw"] as? String) ?? ""
            let language = ((o["options"] as? [String: Any])?["raw"] as? [String: Any])?["language"] as? String
            if language == "json" { return .json(raw) }
            let type: String = switch language {
            case "xml": "application/xml"
            case "html": "text/html"
            case "javascript": "application/javascript"
            default: "text/plain"
            }
            // Sem language mas com cara de JSON: trata como JSON.
            if language == nil, let first = raw.trimmingCharacters(in: .whitespacesAndNewlines).first, first == "{" || first == "[" {
                return .json(raw)
            }
            return raw.isEmpty ? .none : .text(raw, contentType: type)
        case "urlencoded":
            return .urlEncoded(keyValues(o["urlencoded"]))
        case "formdata":
            let list = (o["formdata"] as? [[String: Any]]) ?? []
            if list.contains(where: { ($0["type"] as? String) == "file" }) {
                report.warnings.append("“\(requestName)”: campos de arquivo no form-data ainda não são suportados.")
            }
            return .multipart(keyValues(list.filter { ($0["type"] as? String) != "file" }))
        case "graphql":
            let g = (o["graphql"] as? [String: Any]) ?? [:]
            var payload: [String: Any] = ["query": (g["query"] as? String) ?? ""]
            if let vars = g["variables"] as? String, let data = vars.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) {
                payload["variables"] = parsed
            }
            let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .withoutEscapingSlashes])) ?? Data()
            return .json(String(decoding: data, as: UTF8.self))
        default:
            report.warnings.append("“\(requestName)”: corpo \(mode) ainda não é suportado.")
            return .none
        }
    }

    private static func scripts(_ any: Any?, report: inout Report) -> (pre: String, test: String) {
        var pre = "", test = ""
        for ev in (any as? [[String: Any]]) ?? [] {
            let script = ev["script"] as? [String: Any]
            let code: String = switch script?["exec"] {
            case let lines as [String]: lines.joined(separator: "\n")
            case let s as String: s
            default: ""
            }
            guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            report.scripts += 1
            switch ev["listen"] as? String {
            case "prerequest": pre = code
            case "test": test = code
            default: break
            }
        }
        return (pre, test)
    }

    // MARK: Ambiente

    public static func environment(from data: Data) throws -> APIEnvironment {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ImportError.notJSON }
        let obj = (root["environment"] as? [String: Any]) ?? root
        guard let values = obj["values"] as? [[String: Any]] else { throw ImportError.notPostmanEnvironment }
        let name = (obj["name"] as? String) ?? "Ambiente importado"
        var env = APIEnvironment(name: name)
        env.isProduction = name.range(of: "prod", options: .caseInsensitive) != nil
        env.variables = values.compactMap { v in
            guard let key = v["key"] as? String else { return nil }
            let value = (v["value"] as? String) ?? (v["value"].map { "\($0)" } ?? "")
            return EnvVariable(key, value, secret: (v["type"] as? String) == "secret", enabled: (v["enabled"] as? Bool) ?? true)
        }
        return env
    }

    /// Diz o que é o arquivo sem importar (o sheet Importar mostra antes de confirmar).
    public enum Kind: Equatable, Sendable { case collection, environment, unknown }
    public static func detect(_ data: Data) -> Kind {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unknown }
        let obj = (root["collection"] as? [String: Any]) ?? (root["environment"] as? [String: Any]) ?? root
        if obj["info"] != nil && obj["item"] != nil { return .collection }
        if obj["values"] != nil { return .environment }
        return .unknown
    }
}
