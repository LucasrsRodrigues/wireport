import Foundation
import HTTPCore
import JavaScriptCore

// MARK: - Entrada e saída

public enum ScriptPhase: String, Codable, Sendable { case prerequest, test }

public struct ScriptHeader: Codable, Hashable, Sendable {
    public var key: String
    public var value: String
    public init(_ key: String, _ value: String) { self.key = key; self.value = value }
}

/// O pedido como o script vê (`pm.request`): ainda com `{{variáveis}}`, sem a auth (como no Postman).
public struct ScriptRequest: Codable, Hashable, Sendable {
    public var method: String
    public var url: String
    public var headers: [ScriptHeader]
    /// `nil` quando o corpo não é texto (form, multipart) ou não existe.
    public var body: String?
    public init(method: String, url: String, headers: [ScriptHeader], body: String?) {
        self.method = method; self.url = url; self.headers = headers; self.body = body
    }
}

/// Um script e de onde veio: coleção → pasta → pedido (Figma 04, spec 1).
public struct ScriptSource: Sendable, Hashable {
    public enum Level: String, Sendable { case collection, folder, request }
    public var level: Level
    public var name: String
    public var code: String
    public init(_ level: Level, name: String, code: String) { self.level = level; self.name = name; self.code = code }

    /// Rótulo nos resultados e no console: “coleção Loja API”, “pasta Pedidos”, “pedido”.
    public var label: String {
        switch level {
        case .collection: "coleção \(name)"
        case .folder: "pasta \(name)"
        case .request: "pedido"
        }
    }
}

/// Iteração do Runner (pm.info.iteration, pm.iterationData).
public struct ScriptIteration: Sendable, Hashable {
    public var index: Int
    public var count: Int
    public init(index: Int, count: Int) { self.index = index; self.count = count }
}

/// `pm.execution.setNextRequest(nome)` / `postman.setNextRequest(null)`.
public enum NextRequest: Sendable, Hashable {
    case named(String)
    case stop
}

public struct ScriptInput: Sendable {
    public struct Layer: Sendable { public var scope: String; public var values: [String: String]
        public init(_ scope: String, _ values: [String: String]) { self.scope = scope; self.values = values } }

    public var phase: ScriptPhase
    public var scripts: [ScriptSource]
    public var request: ScriptRequest
    public var response: HTTPResponse?
    public var requestName = ""
    public var requestID = ""
    public var environment: [String: String] = [:]
    /// Nome do ambiente ativo; `nil` = sem ambiente (pm.environment grava nas globais, como a aba Capturar).
    public var environmentName: String?
    public var collection: [String: String] = [:]
    public var globals: [String: String] = [:]
    /// Ordem de `pm.variables.get` (a mesma do resolvedor do app). Escopos “environment/collection/globals” leem o valor vivo.
    public var layers: [Layer] = []
    /// Colunas da linha de dados da iteração (Runner).
    public var iterationData: [String: String] = [:]
    public var iteration = ScriptIteration(index: 0, count: 1)

    public init(phase: ScriptPhase, scripts: [ScriptSource], request: ScriptRequest, response: HTTPResponse? = nil) {
        self.phase = phase; self.scripts = scripts; self.request = request; self.response = response
    }
}

public struct TestResult: Codable, Hashable, Sendable {
    public var name: String
    public var passed: Bool
    public var skipped: Bool
    public var error: String?
    /// Linha no script (1 = primeira), quando dá para saber.
    public var line: Int?
    public var ms: Double
    public var source: String
    public var phase: ScriptPhase

    public init(name: String, passed: Bool, skipped: Bool = false, error: String? = nil, line: Int? = nil,
                ms: Double = 0, source: String = "pedido", phase: ScriptPhase = .test) {
        self.name = name; self.passed = passed; self.skipped = skipped; self.error = error
        self.line = line; self.ms = ms; self.source = source; self.phase = phase
    }
}

public struct ConsoleLine: Codable, Hashable, Sendable {
    /// log, info, warn, error, var (mudança de variável).
    public var level: String
    public var text: String
    public var source: String
    public var phase: ScriptPhase
    public init(level: String, text: String, source: String, phase: ScriptPhase) {
        self.level = level; self.text = text; self.source = source; self.phase = phase
    }
}

public struct VariableChange: Codable, Hashable, Sendable {
    /// environment, globals ou collectionVariables.
    public var scope: String
    public var key: String
    /// `nil` = unset.
    public var value: String?
}

/// Erro que parou um script (fora de um pm.test).
public struct ScriptFailure: Codable, Hashable, Sendable {
    public var message: String
    public var line: Int?
    public var source: String
    public var phase: ScriptPhase
}

public struct ScriptOutcome: Sendable {
    public var tests: [TestResult] = []
    public var console: [ConsoleLine] = []
    public var changes: [VariableChange] = []
    public var request: ScriptRequest
    public var requestChanged = false
    /// `pm.execution.skipRequest()` no Antes do pedido.
    public var skipRequest = false
    public var next: NextRequest?
    public var failure: ScriptFailure?
}

// MARK: - Motor

/// Roda scripts `pm.*` em JavaScriptCore isolado: um contexto novo por fase, limite de tempo por script (Figma 04, spec 3).
public struct ScriptEngine: Sendable {
    public typealias Send = @Sendable (HTTPRequest) async throws -> HTTPResponse
    let send: Send
    public var timeLimit: Double

    public init(timeLimit: Double = 5, send: @escaping Send) {
        self.timeLimit = timeLimit
        self.send = send
    }

    public static func isBlank(_ code: String) -> Bool {
        code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Roda fora da thread principal (o script pode esperar o pm.sendRequest).
    public func run(_ input: ScriptInput) async -> ScriptOutcome {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: self.runBlocking(input)) }
        }
    }

    public func runBlocking(_ input: ScriptInput) -> ScriptOutcome {
        var outcome = ScriptOutcome(request: input.request)
        let scripts = input.scripts.filter { !Self.isBlank($0.code) }
        guard !scripts.isEmpty else { return outcome }

        guard let ctx = JSContext() else { return outcome }
        Self.setTimeLimit(ctx, seconds: timeLimit)
        var thrown: JSValue?
        ctx.exceptionHandler = { _, e in thrown = e }

        let native = JSValue(newObjectIn: ctx)!
        let send = self.send
        let sendBlock: @convention(block) (String) -> String = { json in Self.blockingSend(json, send: send) }
        let base64Block: @convention(block) (String, Bool) -> String = { s, encode in
            if encode { return Data(s.utf8).base64EncodedString() }
            return Data(base64Encoded: s).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        native.setObject(sendBlock, forKeyedSubscript: "send" as NSString)
        native.setObject(base64Block, forKeyedSubscript: "base64" as NSString)
        ctx.setObject(native, forKeyedSubscript: "__wp_native" as NSString)
        ctx.setObject(Self.inputJSON(input), forKeyedSubscript: "__wp_input" as NSString)
        ctx.evaluateScript(Prelude.source, withSourceURL: URL(string: "wp-prelude"))
        if let e = thrown {
            outcome.failure = ScriptFailure(message: "Falha interna do Wireport: \(e)", line: nil, source: "", phase: input.phase)
            return outcome
        }

        for script in scripts {
            thrown = nil
            ctx.objectForKeyedSubscript("__wp").invokeMethod("begin", withArguments: [script.label])
            // Cada script no seu escopo (const/let de um não vazam para o outro). A 1ª linha do invólucro sai na conta da linha.
            ctx.evaluateScript("(function(){\n" + script.code + "\n})();", withSourceURL: URL(string: "wp-script"))
            if thrown == nil { ctx.objectForKeyedSubscript("__wp").invokeMethod("end", withArguments: []) }
            if let e = thrown {
                outcome.failure = ScriptFailure(message: Self.message(e, limit: timeLimit), line: Self.line(e, ctx: ctx),
                                                source: script.label, phase: input.phase)
                // Antes do pedido: um erro para tudo (o pedido não sai). Depois da resposta: os outros scripts ainda rodam.
                if input.phase == .prerequest { break }
            }
        }

        thrown = nil
        guard let json = ctx.objectForKeyedSubscript("__wp").invokeMethod("result", withArguments: [])?.toString(),
              thrown == nil,
              let decoded = try? JSONDecoder().decode(Raw.self, from: Data(json.utf8)) else { return outcome }
        outcome.tests = decoded.tests
        outcome.console = decoded.console
        outcome.changes = decoded.changes
        outcome.request = decoded.request
        outcome.requestChanged = decoded.requestChanged
        outcome.skipRequest = decoded.skip
        if let n = decoded.next { outcome.next = n.name.map { .named($0) } ?? .stop }
        return outcome
    }

    private struct Raw: Decodable {
        var tests: [TestResult]
        var console: [ConsoleLine]
        var changes: [VariableChange]
        var request: ScriptRequest
        var requestChanged: Bool
        var skip: Bool
        var next: Next?
        struct Next: Decodable { var name: String? }
    }

    // MARK: Entrada em JSON

    static func inputJSON(_ input: ScriptInput) -> String {
        var obj: [String: Any] = [
            "phase": input.phase.rawValue,
            "requestName": input.requestName,
            "requestId": input.requestID,
            "environment": input.environment,
            "collection": input.collection,
            "globals": input.globals,
            "layers": input.layers.map { ["scope": $0.scope, "values": $0.values] },
            "iterationData": input.iterationData,
            "iteration": input.iteration.index,
            "iterationCount": input.iteration.count,
            "request": [
                "method": input.request.method,
                "url": input.request.url,
                "headers": input.request.headers.map { ["key": $0.key, "value": $0.value] },
                "body": input.request.body as Any? ?? NSNull(),
            ] as [String: Any],
        ]
        if let name = input.environmentName { obj["environmentName"] = name }
        if let r = input.response { obj["response"] = responseJSON(r) }
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func responseJSON(_ r: HTTPResponse) -> [String: Any] {
        [
            "code": r.status,
            "status": r.reason,
            "headers": r.headers.map { ["key": $0.name, "value": $0.value] },
            "body": String(decoding: r.body, as: UTF8.self),
            "time": Int((r.timings.total * 1000).rounded()),
            "size": r.body.count,
        ]
    }

    // MARK: pm.sendRequest

    private final class Box: @unchecked Sendable { var value = "" }

    static func blockingSend(_ json: String, send: @escaping Send) -> String {
        func failure(_ m: String) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: ["error": m])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let urlString = obj["url"] as? String else { return failure("Pedido inválido") }
        guard let url = URL(string: urlString), url.scheme != nil else { return failure("URL inválida: \(urlString)") }
        let headers = (obj["headers"] as? [[String: String]] ?? []).map { HTTPHeader($0["key"] ?? "", $0["value"] ?? "") }
        let body = (obj["body"] as? String).map { Data($0.utf8) }
        let request = HTTPRequest(method: HTTPMethod(obj["method"] as? String ?? "GET"), url: url, headers: headers, body: body)

        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let r = try await send(request)
                let data = (try? JSONSerialization.data(withJSONObject: responseJSON(r))) ?? Data()
                box.value = String(decoding: data, as: UTF8.self)
            } catch let e as SendError {
                box.value = failure(e.message)
            } catch {
                box.value = failure(error.localizedDescription)
            }
            done.signal()
        }
        if done.wait(timeout: .now() + 30) == .timedOut { return failure("pm.sendRequest passou de 30 s") }
        return box.value
    }

    // MARK: Erros

    static func message(_ e: JSValue, limit: Double) -> String {
        let text = e.toString() ?? "Erro"
        if text.contains("execution terminated") || text.contains("JavaScript execution") {
            return "O script passou do limite de \(Int(limit.rounded())) s e foi parado"
        }
        return text
    }

    static func line(_ e: JSValue, ctx: JSContext) -> Int? {
        if let n = ctx.objectForKeyedSubscript("__wp").invokeMethod("lineOf", withArguments: [e]), n.isNumber {
            return Int(n.toInt32())
        }
        return nil
    }

    // MARK: Limite de tempo

    private typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?) -> Void

    /// `JSContextGroupSetExecutionTimeLimit` é exportada pelo JavaScriptCore mas não está no cabeçalho público.
    /// Sem callback, o JSC encerra o script quando passa do limite.
    static func setTimeLimit(_ ctx: JSContext, seconds: Double) {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return }
        let set = unsafeBitCast(sym, to: SetLimit.self)
        set(JSContextGetGroup(ctx.jsGlobalContextRef), seconds, nil, nil)
    }
}
