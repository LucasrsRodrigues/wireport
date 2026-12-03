import Foundation
import HTTPCore
import Model

/// Formatos que o sheet Importar reconhece (Figma 06). Os não suportados são detectados e avisados, sem importar.
public enum ImportFormat: String, CaseIterable, Sendable, Hashable {
    case postmanCollection, postmanEnvironment, postmanDump, curl, openAPI, insomnia, httpie, httpFile

    public var label: String {
        switch self {
        case .postmanCollection: "Postman Collection v2.1"
        case .postmanEnvironment: "Postman Environment"
        case .postmanDump: "Exportação completa do Postman"
        case .curl: "cURL"
        case .openAPI: "OpenAPI 3 · Swagger 2"
        case .insomnia: "Insomnia v4"
        case .httpie: "HTTPie (Desktop/CLI)"
        case .httpFile: "Arquivos .http"
        }
    }

    public var supported: Bool {
        switch self {
        case .postmanCollection, .postmanEnvironment, .postmanDump, .curl: true
        default: false
        }
    }
}

/// Um item que pode entrar: arquivo, coleção de dentro de uma exportação completa, ou cURL colado.
public struct ImportCandidate: Identifiable, Sendable {
    public enum Payload: Sendable {
        case collection(Collection, PostmanImporter.Report)
        case environment(APIEnvironment)
        case request(Request)
        case none
    }

    public let id = UUID()
    public var name: String
    public var format: ImportFormat?
    public var payload: Payload
    public var summary: String
    /// Por que não dá para importar (formato não suportado, arquivo inválido).
    public var problem: String?
    public var selected: Bool

    public var importable: Bool { problem == nil }

    init(name: String, format: ImportFormat?, payload: Payload, summary: String, problem: String? = nil) {
        self.name = name
        self.format = format
        self.payload = payload
        self.summary = summary
        self.problem = problem
        self.selected = problem == nil
    }
}

/// Uma linha de “O que muda ao trazer”.
public struct ImportNote: Hashable, Sendable {
    public enum Tone: Sendable { case ok, warning }
    public var tone: Tone
    public var text: String
}

public enum ImportPreview {
    // MARK: Arquivos

    public static func analyze(data: Data, fileName: String) -> [ImportCandidate] {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "http" || ext == "rest" {
            return [unsupported(fileName, .httpFile)]
        }
        let text = String(decoding: data.prefix(4096), as: UTF8.self)
        if ["yaml", "yml"].contains(ext) {
            return text.contains("openapi:") || text.contains("swagger:")
                ? [unsupported(fileName, .openAPI)]
                : [ImportCandidate(name: fileName, format: nil, payload: .none, summary: "", problem: "YAML que não é OpenAPI")]
        }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            if CurlImporter.looksLikeCurl(String(decoding: data, as: UTF8.self)), let c = analyze(text: String(decoding: data, as: UTF8.self)) {
                return [c]
            }
            return [ImportCandidate(name: fileName, format: nil, payload: .none, summary: "", problem: "Não é JSON nem um comando cURL")]
        }
        if root["openapi"] != nil || root["swagger"] != nil { return [unsupported(fileName, .openAPI)] }
        if (root["_type"] as? String) == "export" || root["__export_format"] != nil { return [unsupported(fileName, .insomnia)] }
        if let meta = root["meta"] as? [String: Any], (meta["format"] as? String)?.lowercased() == "httpie" { return [unsupported(fileName, .httpie)] }

        // Exportação completa antiga do Postman: {"collections": [...], "environments": [...]}.
        if root["collections"] is [Any] || root["environments"] is [Any] {
            var out: [ImportCandidate] = []
            for c in root["collections"] as? [[String: Any]] ?? [] {
                guard let d = try? JSONSerialization.data(withJSONObject: c) else { continue }
                if let item = collectionCandidate(d, name: (c["info"] as? [String: Any])?["name"] as? String ?? "Coleção", format: .postmanDump) {
                    out.append(item)
                } else {
                    out.append(ImportCandidate(name: (c["name"] as? String) ?? "Coleção", format: .postmanDump, payload: .none, summary: "",
                                               problem: "Coleção no formato v1 — exporte de novo como v2.1"))
                }
            }
            for e in root["environments"] as? [[String: Any]] ?? [] {
                guard let d = try? JSONSerialization.data(withJSONObject: e), let env = try? PostmanImporter.environment(from: d) else { continue }
                out.append(environmentCandidate(env, name: env.name, format: .postmanDump))
            }
            return out.isEmpty ? [ImportCandidate(name: fileName, format: .postmanDump, payload: .none, summary: "", problem: "Exportação vazia")] : out
        }

        switch PostmanImporter.detect(data) {
        case .collection:
            if let c = collectionCandidate(data, name: fileName, format: .postmanCollection) { return [c] }
            return [ImportCandidate(name: fileName, format: .postmanCollection, payload: .none, summary: "", problem: "Coleção com erro de formato")]
        case .environment:
            if let env = try? PostmanImporter.environment(from: data) { return [environmentCandidate(env, name: fileName, format: .postmanEnvironment)] }
            return [ImportCandidate(name: fileName, format: .postmanEnvironment, payload: .none, summary: "", problem: "Ambiente com erro de formato")]
        case .unknown:
            return [ImportCandidate(name: fileName, format: nil, payload: .none, summary: "", problem: "JSON que não é do Postman")]
        }
    }

    /// Uma pasta (exportação completa nova do Postman é uma pasta com coleções e ambientes): todos os .json dentro.
    public static func files(in folder: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        return e.compactMap { $0 as? URL }
            .filter { ["json", "http", "rest", "yaml", "yml"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
    }

    // MARK: Texto colado

    /// cURL colado com ⌘V.
    public static func analyze(text: String) -> ImportCandidate? {
        guard CurlImporter.looksLikeCurl(text), let parsed = try? CurlImporter.parse(text) else { return nil }
        var r = parsed.request
        if r.name.isEmpty { r.name = CurlImporter.defaultName(method: r.method, url: r.url) }
        let host = URL(string: r.url)?.host() ?? r.url
        var parts = ["cURL", "\(r.method.rawValue) \(host)\(URL(string: r.url)?.path() ?? "")"]
        if !r.headers.isEmpty { parts.append("\(r.headers.count) headers") }
        if r.body != .none { parts.append("corpo \(r.body.kindName)") }
        return ImportCandidate(name: r.name, format: .curl, payload: .request(r), summary: parts.joined(separator: " · "))
    }

    // MARK: Resumos

    static func collectionCandidate(_ data: Data, name: String, format: ImportFormat) -> ImportCandidate? {
        guard let (c, report) = try? PostmanImporter.collection(from: data) else { return nil }
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let info = ((root?["collection"] as? [String: Any]) ?? root)?["info"] as? [String: Any]
        let schema = (info?["schema"] as? String) ?? ""
        let version = schema.contains("v2.0") ? "v2.0" : "v2.1"
        var parts = ["Coleção \(version)", plural(report.requests, "pedido", "pedidos"), plural(report.folders, "pasta", "pastas")]
        if !c.variables.isEmpty { parts.append(plural(c.variables.count, "variável", "variáveis")) }
        if c.auth != .none && c.auth != .inherit { parts.append("auth \(c.auth.kindName.replacingOccurrences(of: " Token", with: ""))") }
        if report.scripts > 0 { parts.append(plural(report.scripts, "script", "scripts")) }
        return ImportCandidate(name: name, format: format, payload: .collection(c, report), summary: parts.joined(separator: " · "))
    }

    static func environmentCandidate(_ env: APIEnvironment, name: String, format: ImportFormat) -> ImportCandidate {
        let secrets = env.variables.filter(\.secret).count
        var summary = "Ambiente · " + plural(env.variables.count, "variável", "variáveis")
        if secrets > 0 { summary += " (\(secrets) marcada\(secrets == 1 ? "" : "s") como secreta\(secrets == 1 ? "" : "s"))" }
        if env.isProduction { summary += " · vai entrar com proteção de produção" }
        return ImportCandidate(name: name, format: format, payload: .environment(env), summary: summary)
    }

    static func unsupported(_ name: String, _ format: ImportFormat) -> ImportCandidate {
        ImportCandidate(name: name, format: format, payload: .none, summary: "", problem: "\(format.label) ainda não é importado")
    }

    static func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    // MARK: O que muda ao trazer (Figma 06, spec 3)

    public static func notes(for candidates: [ImportCandidate]) -> [ImportNote] {
        let chosen = candidates.filter { $0.selected && $0.importable }
        var notes: [ImportNote] = []
        var scripts: [String] = []
        var reportWarnings: [String] = []
        var envs: [APIEnvironment] = []
        for c in chosen {
            switch c.payload {
            case .collection(let col, let report):
                scripts += allScripts(col)
                reportWarnings += report.warnings
            case .environment(let env):
                envs.append(env)
            default:
                break
            }
        }
        let live = scripts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !live.isEmpty {
            notes.append(ImportNote(tone: .ok, text: "Scripts pm.test, pm.expect, pm.environment e pm.sendRequest funcionam igual"))
        }
        let visualizer = live.filter { $0.contains("pm.visualizer") }.count
        if visualizer > 0 {
            notes.append(ImportNote(tone: .warning, text: "\(visualizer) script\(visualizer == 1 ? " usa" : "s usam") pm.visualizer — vai ficar guardado, mas não roda"))
        }
        let requires = live.filter { $0.contains("require(") }.count
        if requires > 0 {
            notes.append(ImportNote(tone: .warning, text: "\(requires) script\(requires == 1 ? " usa" : "s usam") require(...) — bibliotecas como crypto-js ainda não rodam"))
        }
        if !envs.isEmpty {
            let secrets = envs.flatMap(\.variables).filter(\.secret).count
            notes.append(ImportNote(tone: .warning, text: "Valores atuais do Postman não vêm no arquivo" + (secrets > 0 ? "; secretas ficam vazias até você preencher" : "")))
        }
        if envs.contains(where: \.isProduction) {
            notes.append(ImportNote(tone: .ok, text: "Ambientes com “prod” no nome entram marcados como Produção (pede confirmação antes de enviar)"))
        }
        notes += Array(Set(reportWarnings)).sorted().map { ImportNote(tone: .warning, text: $0) }
        return notes
    }

    static func allScripts(_ c: Collection) -> [String] {
        var out = [c.preRequestScript, c.testScript]
        func walk(_ items: [Item]) {
            for item in items {
                switch item {
                case .request(let r): out += [r.preRequestScript, r.testScript]
                case .folder(let f):
                    out += [f.preRequestScript, f.testScript]
                    walk(f.items)
                }
            }
        }
        walk(c.items)
        return out
    }

    // MARK: Conflito (Figma 06, spec 4)

    /// “Loja API” já existe → “Loja API (2)”.
    public static func uniqueName(_ name: String, existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        var n = 2
        while taken.contains("\(name) (\(n))".lowercased()) { n += 1 }
        return "\(name) (\(n))"
    }
}
