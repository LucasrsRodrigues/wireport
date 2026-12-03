import Foundation
import HTTPCore
import Model
import Scripting

/// Liga os scripts pm.* (Scripting) ao modelo do app: monta a entrada e devolve as mudanças.
enum ScriptBridge {
    /// O pedido como o script vê: com `{{variáveis}}`, só headers ligados, corpo se for texto.
    static func scriptRequest(from r: Request) -> ScriptRequest {
        ScriptRequest(method: r.method.rawValue, url: r.url,
                      headers: r.headers.filter { $0.enabled && !$0.key.isEmpty }.map { ScriptHeader($0.key, $0.value) },
                      body: bodyText(r.body))
    }

    static func bodyText(_ body: Model.Body) -> String? {
        switch body {
        case .json(let s): s
        case .text(let s, _): s
        default: nil
        }
    }

    /// Aplica o que o “Antes do pedido” mudou em `pm.request` (só nesta ida; a aba não muda).
    static func applying(_ sr: ScriptRequest, to r: Request) -> Request {
        var r = r
        r.method = HTTPMethod(sr.method)
        r.url = sr.url
        r.headers = r.headers.filter { !$0.enabled } + sr.headers.map { KeyValue($0.key, $0.value) }
        if let text = sr.body, text != bodyText(r.body) {
            if case .text(_, let ct) = r.body { r.body = .text(text, contentType: ct) } else { r.body = .json(text) }
        }
        return r
    }

    /// Ordem do Postman: coleção → pastas → pedido (Figma 04, spec 1).
    static func sources(_ phase: ScriptPhase, request: Request, folders: [Folder], collection: Model.Collection?) -> [ScriptSource] {
        func code(_ pre: String, _ test: String) -> String { phase == .prerequest ? pre : test }
        var out: [ScriptSource] = []
        if let c = collection { out.append(ScriptSource(.collection, name: c.name, code: code(c.preRequestScript, c.testScript))) }
        for f in folders { out.append(ScriptSource(.folder, name: f.name, code: code(f.preRequestScript, f.testScript))) }
        out.append(ScriptSource(.request, name: request.name, code: code(request.preRequestScript, request.testScript)))
        return out
    }

    static func scopeName(_ s: VariableScope) -> String {
        switch s {
        case .request: "request"
        case .folder: "folder"
        case .collection: "collection"
        case .environment: "environment"
        case .globals: "globals"
        case .dynamic: "dynamic"
        }
    }
}

extension AppModel {
    /// Roda os scripts da fase e grava as mudanças de variáveis. `nil` quando não há script nenhum.
    func runScripts(_ phase: ScriptPhase, request: Request, collectionID: UUID?, response: HTTPResponse?,
                    options: SendOptions, data: [String: String] = [:], iteration: ScriptIteration? = nil) async -> ScriptOutcome? {
        let c = collection(collectionID)
        let folders = c?.folderPath(to: request.id) ?? []
        let sources = ScriptBridge.sources(phase, request: request, folders: folders, collection: c)
        guard sources.contains(where: { !ScriptEngine.isBlank($0.code) }) else { return nil }

        var input = ScriptInput(phase: phase, scripts: sources, request: ScriptBridge.scriptRequest(from: request), response: response)
        input.requestName = request.name
        input.requestID = request.id.uuidString
        let env = activeEnvironment
        input.environment = env?.activeDictionary ?? [:]
        input.environmentName = env?.name
        input.collection = c?.variables.activeDictionary ?? [:]
        input.globals = globals.activeDictionary
        let resolver = VariableResolver(request: request, folders: folders, collection: c, environment: env, globals: globals)
        input.layers = resolver.layers.map { ScriptInput.Layer(ScriptBridge.scopeName($0.scope), $0.values) }
        input.iterationData = data
        if let iteration { input.iteration = iteration }

        let client = client
        let engine = ScriptEngine { req in try await client.send(req, options: options) }
        let outcome = await engine.run(input)
        applyScriptChanges(outcome.changes, collectionID: collectionID)
        return outcome
    }

    /// pm.environment / pm.globals / pm.collectionVariables. Sem ambiente ativo, “environment” vai para as globais.
    func applyScriptChanges(_ changes: [VariableChange], collectionID: UUID?) {
        guard !changes.isEmpty else { return }
        var envChanged = false, globalsChanged = false, collectionChanged = false
        let envIndex = environments.firstIndex { $0.id == activeEnvironmentID }
        let colIndex = collections.firstIndex { $0.id == collectionID }
        for change in changes {
            switch change.scope {
            case "environment" where envIndex != nil:
                let i = envIndex!
                if let v = change.value { environments[i].set(change.key, v) } else { environments[i].variables.removeAll { $0.key == change.key } }
                envChanged = true
            case "environment", "globals":
                if let v = change.value { globals.set(change.key, v) } else { globals.removeAll { $0.key == change.key } }
                globalsChanged = true
            case "collectionVariables":
                guard let i = colIndex else { continue }
                if let v = change.value { collections[i].variables.set(change.key, v) } else { collections[i].variables.removeAll { $0.key == change.key } }
                collectionChanged = true
            default:
                continue
            }
        }
        if envChanged { saveEnvironments() }
        if globalsChanged { saveGlobals() }
        if collectionChanged, let i = colIndex { save(collections[i]) }
    }
}
