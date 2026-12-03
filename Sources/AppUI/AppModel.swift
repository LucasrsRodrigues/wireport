import AppKit
import Foundation
import HTTPCore
import Importers
import Model
import Observation
import Scripting
import SwiftUI

/// Chaves do UserDefaults (Ajustes, Figma 08).
public enum Pref {
    public static let appearance = "appearance"          // "auto" | "light" | "dark"
    public static let followRedirects = "followRedirects"
    public static let verifySSL = "verifySSL"
    public static let timeout = "timeout"                // segundos; 0 = sem limite
    public static let userAgent = "userAgent"
    public static let activeEnvironment = "activeEnvironment"
    public static let confirmProduction = "confirmProduction"
    public static let saveHistory = "saveHistory"

    public static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            appearance: "auto", followRedirects: true, verifySSL: true, timeout: 0.0,
            userAgent: "Wireport/1.0 (macOS)", confirmProduction: true, saveHistory: true,
        ])
    }
}

/// Seções do editor do pedido (Figma 01).
enum EditorSection: String, Hashable, CaseIterable { case params, headers, auth, body, capture, scripts, tests, settings }
/// Seções da resposta.
enum ResponseSection: String, Hashable { case body, headers, cookies, tests, captures, timeline }
enum SidebarSection: String, Hashable { case collections, environments, history }

enum ResponseState {
    case idle
    case sending(Date)
    case done(HTTPResponse)
    case failed(SendError)
}

/// O que está no sheet Importar, antes de confirmar.
struct ImportDraft {
    var candidates: [ImportCandidate] = []
    var detected: Set<ImportFormat> { Set(candidates.compactMap(\.format)) }
    var chosen: [ImportCandidate] { candidates.filter { $0.selected && $0.importable } }
}

/// Uma aba aberta. Edita uma cópia (`request`); Salvar grava na coleção.
@MainActor @Observable
final class RequestTab: Identifiable {
    let id = UUID()
    /// `nil` = pedido solto (colado, do histórico): Salvar pergunta onde guardar.
    var collectionID: UUID?
    var request: Request
    var saved: Request?
    var state: ResponseState = .idle
    var captureResults: [CaptureResult] = []
    /// Scripts pm.* do último envio (Figma 04): testes, console e erros que pararam um script.
    var testResults: [TestResult] = []
    var console: [ConsoleLine] = []
    var scriptFailures: [ScriptFailure] = []
    /// Nome do Login que renovou o token antes desta resposta (401 → renovou → repetiu).
    var renewedVia: String?
    var section: EditorSection = .params
    var responseSection: ResponseSection = .body
    var pretty = true
    var wrap = false
    var search = ""
    var showSearch = false
    /// “Filtrar resposta por este caminho”: mostra só esse pedaço do corpo.
    var filterPath: String?
    @ObservationIgnored var task: Task<Void, Never>?

    init(request: Request, collectionID: UUID?, saved: Request?) {
        self.request = request
        self.collectionID = collectionID
        self.saved = saved
    }

    var isDirty: Bool {
        if let saved { return saved != request }
        return !request.url.isEmpty
    }

    var isSending: Bool { if case .sending = state { true } else { false } }
    var response: HTTPResponse? { if case .done(let r) = state { r } else { nil } }
    var title: String { request.name.isEmpty ? (request.url.isEmpty ? "Novo pedido" : CurlImporter.defaultName(method: request.method, url: request.url)) : request.name }
}

/// Pedido de confirmação antes de mandar algo para Produção (Figma 07e).
struct ProductionConfirm: Identifiable {
    let id = UUID()
    let tab: RequestTab
    let environment: String
}

struct Toast: Equatable, Identifiable {
    let id = UUID()
    var text: String
    var isError = false
}

@MainActor @Observable
public final class AppModel {
    public static let shared = AppModel(store: WorkspaceStore())

    let store: WorkspaceStore
    @ObservationIgnored let client: HTTPClient
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    var collections: [Model.Collection] = []
    var environments: [APIEnvironment] = []
    var globals: [KeyValue] = []
    /// Runner (Figma 05): uma execução por coleção, e qual a janela mostra.
    var runs: [UUID: CollectionRun] = [:]
    var runnerCollectionID: UUID?
    var runnerOpenRequest = 0
    /// Sheet Importar aberto (Figma 06).
    var importDraft: ImportDraft?
    var history: [HistoryEntry] = []
    var activeEnvironmentID: UUID? {
        didSet { UserDefaults.standard.set(activeEnvironmentID?.uuidString, forKey: Pref.activeEnvironment) }
    }

    var tabs: [RequestTab] = []
    var selectedTabID: UUID?
    var sidebarSection: SidebarSection = .collections
    var sidebarFilter = ""
    var expanded: Set<UUID> = []

    var confirm: ProductionConfirm?
    var editingEnvironment: UUID?
    var editingGlobals = false
    var showCode = false
    var showQuickSearch = false
    var quickSearchQuery = ""
    var renaming: RenameTarget?
    var toast: Toast?
    /// Bloqueia leitura/gravação em disco (Snapshots).
    var persist = true

    init(store: WorkspaceStore, client: HTTPClient = HTTPClient(cookies: .shared)) {
        self.store = store
        self.client = client
        Pref.registerDefaults()
    }

    /// Carrega do disco; na primeira vez cria a coleção de exemplo.
    func load() {
        guard persist else { return }
        collections = store.loadCollections()
        environments = store.loadEnvironments()
        globals = store.loadGlobals()
        history = store.loadHistory()
        if collections.isEmpty && environments.isEmpty {
            let (c, envs) = Samples.starter()
            collections = [c]
            environments = envs
            save(c)
            saveEnvironments()
        }
        if let raw = UserDefaults.standard.string(forKey: Pref.activeEnvironment), let id = UUID(uuidString: raw),
           environments.contains(where: { $0.id == id }) {
            activeEnvironmentID = id
        } else {
            activeEnvironmentID = environments.first?.id
        }
        expanded = Set(collections.prefix(1).map(\.id))
        if tabs.isEmpty, let first = collections.first?.allRequests.first {
            open(first.request.id, in: collections[0].id)
        }
    }

    // MARK: Consultas

    var selectedTab: RequestTab? { tabs.first { $0.id == selectedTabID } }
    var activeEnvironment: APIEnvironment? { environments.first { $0.id == activeEnvironmentID } }

    func collection(_ id: UUID?) -> Model.Collection? { collections.first { $0.id == id } }

    func folders(for tab: RequestTab) -> [Folder] {
        collection(tab.collectionID)?.folderPath(to: tab.request.id) ?? []
    }

    func resolver(for tab: RequestTab) -> VariableResolver {
        VariableResolver(request: tab.request, folders: folders(for: tab), collection: collection(tab.collectionID),
                         environment: activeEnvironment, globals: globals)
    }

    var options: SendOptions {
        let d = UserDefaults.standard
        var o = SendOptions()
        o.followRedirects = d.bool(forKey: Pref.followRedirects)
        o.verifySSL = d.bool(forKey: Pref.verifySSL)
        let t = d.double(forKey: Pref.timeout)
        o.timeout = t > 0 ? t : nil
        o.userAgent = d.string(forKey: Pref.userAgent) ?? o.userAgent
        return o
    }

    // MARK: Abas

    func open(_ requestID: UUID, in collectionID: UUID) {
        if let tab = tabs.first(where: { $0.request.id == requestID }) {
            selectedTabID = tab.id
            return
        }
        guard let r = collection(collectionID)?.request(requestID) else { return }
        let tab = RequestTab(request: r, collectionID: collectionID, saved: r)
        // Substitui a aba atual se ela é um pedido salvo sem mudanças e sem resposta (como uma “prévia”).
        if let current = selectedTab, !current.isDirty, current.collectionID != nil, case .idle = current.state,
           let i = tabs.firstIndex(where: { $0.id == current.id }) {
            tabs[i] = tab
        } else {
            tabs.append(tab)
        }
        selectedTabID = tab.id
    }

    func newTab(_ request: Request = Request(name: "", url: "")) {
        let tab = RequestTab(request: request, collectionID: nil, saved: nil)
        tab.section = .params
        tabs.append(tab)
        selectedTabID = tab.id
    }

    func close(_ tab: RequestTab) {
        tab.task?.cancel()
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: i)
        if selectedTabID == tab.id {
            selectedTabID = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id
        }
    }

    func selectTab(offset: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == selectedTabID }), !tabs.isEmpty else { return }
        selectedTabID = tabs[(i + offset + tabs.count) % tabs.count].id
    }

    /// Colar `curl …` na barra de URL (ou ⌘N com cURL na área de transferência).
    func applyCurl(_ text: String, to tab: RequestTab) {
        do {
            let parsed = try CurlImporter.parse(text)
            var r = parsed.request
            r.id = tab.request.id
            if !tab.request.name.isEmpty { r.name = tab.request.name }
            tab.request = r
            tab.section = r.body == .none ? .headers : .body
            showToast("cURL importado: \(r.method.rawValue) com \(r.headers.count) headers")
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    // MARK: Enviar

    func send(_ tab: RequestTab, confirmed: Bool = false) {
        guard !tab.isSending else { return }
        if !confirmed, UserDefaults.standard.bool(forKey: Pref.confirmProduction),
           let env = activeEnvironment, env.isProduction, tab.request.method.isMutating {
            confirm = ProductionConfirm(tab: tab, environment: env.name)
            return
        }
        tab.state = .sending(Date())
        tab.captureResults = []
        tab.renewedVia = nil
        tab.testResults = []
        tab.console = []
        tab.scriptFailures = []
        let snapshot = tab.request
        let options = options
        tab.task = Task { await self.run(tab, snapshot: snapshot, options: options) }
    }

    /// Monta o pedido com as variáveis de agora (depois de uma renovação, o token já é o novo).
    func build(_ request: Request, collectionID: UUID?, strict: Bool) throws -> HTTPRequest {
        let c = collection(collectionID)
        let folders = c?.folderPath(to: request.id) ?? []
        let resolver = VariableResolver(request: request, folders: folders, collection: c, environment: activeEnvironment, globals: globals)
        return try RequestBuilder.build(request, folders: folders, collection: c, resolver: resolver, strict: strict)
    }

    private func run(_ tab: RequestTab, snapshot original: Request, options: SendOptions) async {
        let ex = await execute(original, collectionID: tab.collectionID, options: options, recordHistory: true)
        tab.task = nil
        tab.testResults = ex.tests
        tab.console = ex.console
        tab.scriptFailures = ex.failures
        tab.captureResults = ex.captures
        tab.renewedVia = ex.renewedVia
        if let response = ex.response {
            tab.state = .done(response)
            tab.responseSection = .body
        } else if let error = ex.error {
            if error.stage == .cancelled, case .failed = tab.state {} else { tab.state = .failed(error) }
        }
    }

    /// Resultado de um envio completo: scripts, pedido, renovação no 401, capturas e testes.
    struct Execution {
        var response: HTTPResponse?
        var error: SendError?
        var url: URL?
        var tests: [TestResult] = []
        var console: [ConsoleLine] = []
        var failures: [ScriptFailure] = []
        var captures: [CaptureResult] = []
        var renewedVia: String?
        /// `pm.execution.setNextRequest(...)` (só o Runner usa).
        var next: NextRequest?
    }

    /// O caminho de um envio, usado pela aba e pelo Runner (Figma 04, 05 e 11).
    /// `data`: colunas da iteração do Runner, viram `{{variáveis}}` com prioridade abaixo das do pedido.
    func execute(_ original: Request, collectionID: UUID?, options: SendOptions, data: [String: String] = [:],
                 iteration: ScriptIteration? = nil, recordHistory: Bool) async -> Execution {
        var ex = Execution()
        var original = original
        if !data.isEmpty {
            original.variables = data.sorted { $0.key < $1.key }.map { KeyValue($0.key, $0.value) } + original.variables
        }
        // Antes do pedido: pode mudar variáveis e o próprio pedido; um erro para o envio.
        var snapshot = original
        if let pre = await runScripts(.prerequest, request: snapshot, collectionID: collectionID, response: nil,
                                      options: options, data: data, iteration: iteration) {
            ex.tests += pre.tests
            ex.console += pre.console
            ex.next = pre.next
            if let f = pre.failure {
                ex.failures.append(f)
                ex.error = SendError(stage: .script, message: Self.describe(f))
                return ex
            }
            if pre.skipRequest {
                ex.error = SendError(stage: .script, message: "O script Antes do pedido pulou este envio (pm.execution.skipRequest).")
                return ex
            }
            if pre.requestChanged { snapshot = ScriptBridge.applying(pre.request, to: snapshot) }
        }
        if Task.isCancelled { ex.error = SendError(stage: .cancelled, message: "Envio cancelado."); return ex }
        let http: HTTPRequest
        do {
            http = try build(snapshot, collectionID: collectionID, strict: true)
        } catch {
            ex.error = SendError(stage: .url, message: error.localizedDescription)
            return ex
        }
        ex.url = http.url
        do {
            var sent = http
            var response = try await client.send(http, options: options)
            // 401 numa coleção com “Renovar sozinho”: roda o Login e repete uma vez (Figma 11).
            if let login = AutoRenew.loginToRun(status: response.status, requestID: snapshot.id,
                                                collection: collection(collectionID), alreadyRetried: false) {
                if await renew(with: login, collectionID: collectionID, options: options), !Task.isCancelled {
                    sent = try build(snapshot, collectionID: collectionID, strict: false)
                    response = try await client.send(sent, options: options)
                    ex.renewedVia = login.name
                }
            }
            ex.url = sent.url
            ex.response = response
            ex.captures = CaptureEngine.run(snapshot.captures, on: response)
            apply(ex.captures, collectionID: collectionID, announce: recordHistory)
            if recordHistory {
                record(HistoryEntry(request: original, resolvedURL: sent.url.absoluteString, status: response.status,
                                    duration: response.timings.total, size: response.size, error: nil))
            }
            // Depois da resposta: testes e variáveis (depois das capturas sem código).
            if let post = await runScripts(.test, request: snapshot, collectionID: collectionID, response: response,
                                           options: options, data: data, iteration: iteration) {
                ex.tests += post.tests
                ex.console += post.console
                if let n = post.next { ex.next = n }
                if let f = post.failure { ex.failures.append(f) }
            }
        } catch {
            let e = (error as? SendError) ?? SendError(stage: .unknown, message: error.localizedDescription)
            ex.error = e
            if recordHistory, e.stage != .cancelled {
                record(HistoryEntry(request: original, resolvedURL: http.url.absoluteString, status: nil,
                                    duration: e.timings.total, size: nil, error: e.message))
            }
        }
        return ex
    }

    static func describe(_ f: ScriptFailure) -> String {
        let phase = f.phase == .prerequest ? "Antes do pedido" : "Depois da resposta"
        let source = f.source == "pedido" ? "" : " (\(f.source))"
        return "\(phase)\(source)\(f.line.map { " · Linha \($0)" } ?? "") · \(f.message)"
    }

    /// Envia o pedido de login e grava as capturas. `true` se respondeu 2xx e capturou algo.
    private func renew(with login: Request, collectionID: UUID?, options: SendOptions) async -> Bool {
        var login = login
        if let pre = await runScripts(.prerequest, request: login, collectionID: collectionID, response: nil, options: options) {
            if pre.failure != nil || pre.skipRequest {
                showToast("401: o script de “\(login.name)” falhou antes de renovar", error: true)
                return false
            }
            if pre.requestChanged { login = ScriptBridge.applying(pre.request, to: login) }
        }
        guard let http = try? build(login, collectionID: collectionID, strict: false) else { return false }
        do {
            let response = try await client.send(http, options: options)
            record(HistoryEntry(request: login, resolvedURL: http.url.absoluteString, status: response.status,
                                duration: response.timings.total, size: response.size, error: nil))
            let results = CaptureEngine.run(login.captures, on: response)
            // Coleções do Postman guardam o token por script (pm.environment.set) em vez de regra.
            let post = await runScripts(.test, request: login, collectionID: collectionID, response: response, options: options)
            let scriptSet = post?.changes.contains { $0.value != nil } ?? false
            guard response.statusClass == .success, scriptSet || results.contains(where: { $0.value != nil }) else {
                showToast("401: “\(login.name)” não renovou o token (status \(response.status))", error: true)
                return false
            }
            apply(results, collectionID: collectionID, announce: false)
            showToast("Token renovado com “\(login.name)” e pedido repetido")
            return true
        } catch {
            showToast("401: “\(login.name)” falhou ao renovar", error: true)
            return false
        }
    }

    func cancel(_ tab: RequestTab) {
        tab.task?.cancel()
        tab.task = nil
        if tab.isSending { tab.state = .failed(SendError(stage: .cancelled, message: "Envio cancelado.")) }
    }

    /// Clique direito → Guardar como variável (Figma 11). Grava no ambiente ativo (ou nas globais, sem ambiente);
    /// com `asRule`, também vira regra de captura do pedido, para atualizar a cada resposta.
    func storeValue(_ value: String, as name: String, path: String, asRule: Bool, in tab: RequestTab) {
        let place: String
        if let i = environments.firstIndex(where: { $0.id == activeEnvironmentID }) {
            environments[i].set(name, value)
            saveEnvironments()
            place = environments[i].name
        } else {
            globals.set(name, value)
            saveGlobals()
            place = "Globais"
        }
        if asRule {
            if let i = tab.request.captures.firstIndex(where: { $0.variable == name }) {
                tab.request.captures[i].source = .body
                tab.request.captures[i].path = path
                tab.request.captures[i].enabled = true
            } else {
                tab.request.captures.append(CaptureRule(source: .body, path: path, variable: name))
            }
        }
        showToast("Guardado em {{\(name)}} (\(place))" + (asRule ? " · vira regra ao salvar o pedido" : ""))
    }

    /// Clique direito → Usar num teste: acrescenta um `pm.test` na aba Testes.
    func addEqualityTest(path: String, accessor: String, literal: String, in tab: RequestTab) {
        let line = "pm.test(\"\(path) é igual a \(literal.replacingOccurrences(of: "\"", with: "'"))\", () => {\n  pm.expect(pm.response.json()\(accessor)).to.eql(\(literal));\n});\n"
        let current = tab.request.testScript
        tab.request.testScript = current.isEmpty || current.hasSuffix("\n") ? current + line : current + "\n" + line
        showToast("Teste adicionado na aba Testes")
    }

    /// Liga/desliga “Renovar sozinho” com este pedido como Login da coleção.
    func setRenewer(_ requestID: UUID?, in collectionID: UUID) {
        guard let i = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        collections[i].renewRequestID = requestID
        save(collections[i])
    }

    /// Grava os valores capturados nos escopos escolhidos (Figma 11).
    private func apply(_ results: [CaptureResult], collectionID: UUID?, announce: Bool = true) {
        var envChanged = false, globalsChanged = false
        for result in results {
            guard let value = result.value else { continue }
            switch result.rule.target {
            case .environment:
                if let i = environments.firstIndex(where: { $0.id == activeEnvironmentID }) {
                    environments[i].set(result.rule.variable, value)
                    envChanged = true
                } else {
                    globals.set(result.rule.variable, value)
                    globalsChanged = true
                }
            case .collection:
                if let i = collections.firstIndex(where: { $0.id == collectionID }) {
                    collections[i].variables.set(result.rule.variable, value)
                    save(collections[i])
                }
            case .globals:
                globals.set(result.rule.variable, value)
                globalsChanged = true
            }
        }
        if envChanged { saveEnvironments() }
        if globalsChanged { saveGlobals() }
        let captured = results.filter { $0.value != nil }.map { "{{\($0.rule.variable)}}" }
        if announce, !captured.isEmpty { showToast("Capturado: " + captured.joined(separator: ", ")) }
    }

    private func record(_ entry: HistoryEntry) {
        guard UserDefaults.standard.bool(forKey: Pref.saveHistory) else { return }
        history.insert(entry, at: 0)
        if history.count > WorkspaceStore.historyLimit { history.removeLast(history.count - WorkspaceStore.historyLimit) }
        guard persist else { return }
        try? store.save(history: history)
    }

    func clearHistory() {
        history = []
        if persist { try? store.save(history: []) }
    }

    // MARK: Salvar e editar coleções

    func save(_ tab: RequestTab) {
        if tab.request.name.isEmpty { tab.request.name = tab.title }
        if let cid = tab.collectionID, let i = collections.firstIndex(where: { $0.id == cid }) {
            if !collections[i].update(tab.request) { collections[i].items.append(.request(tab.request)) }
            save(collections[i])
        } else {
            // Pedido solto vai para “Meus pedidos” (criada se precisar).
            let i: Int
            if let found = collections.firstIndex(where: { $0.name == "Meus pedidos" }) { i = found } else {
                collections.append(Model.Collection(name: "Meus pedidos"))
                i = collections.count - 1
            }
            tab.request.id = UUID()
            collections[i].items.append(.request(tab.request))
            tab.collectionID = collections[i].id
            expanded.insert(collections[i].id)
            save(collections[i])
            showToast("Salvo em “Meus pedidos”")
        }
        tab.saved = tab.request
    }

    func save(_ collection: Model.Collection) {
        guard persist else { return }
        do { try store.save(collection) } catch { showToast("Não foi possível salvar: \(error.localizedDescription)", error: true) }
    }

    func update(_ collection: Model.Collection) {
        guard let i = collections.firstIndex(where: { $0.id == collection.id }) else { return }
        collections[i] = collection
        save(collection)
    }

    func saveEnvironments() {
        guard persist else { return }
        try? store.save(environments: environments)
    }

    func saveGlobals() {
        guard persist else { return }
        try? store.save(globals: globals)
    }

    func newCollection() {
        let c = Model.Collection(name: "Nova coleção")
        collections.append(c)
        expanded.insert(c.id)
        save(c)
        renaming = .collection(c.id, c.name)
    }

    func newRequest(in collectionID: UUID, folderID: UUID? = nil) {
        guard let i = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        let r = Request(name: "Novo pedido", url: "")
        if let folderID, case .folder(var f)? = find(folderID, in: collections[i].items) {
            f.items.append(.request(r))
            collections[i].updateFolder(f)
            expanded.insert(folderID)
        } else {
            collections[i].items.append(.request(r))
        }
        expanded.insert(collectionID)
        save(collections[i])
        open(r.id, in: collectionID)
    }

    func newFolder(in collectionID: UUID) {
        guard let i = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        let f = Folder(name: "Nova pasta")
        collections[i].items.append(.folder(f))
        expanded.insert(collectionID)
        save(collections[i])
        renaming = .item(collectionID, f.id, f.name)
    }

    func find(_ id: UUID, in items: [Item]) -> Item? {
        for item in items {
            if item.id == id { return item }
            if case .folder(let f) = item, let found = find(id, in: f.items) { return found }
        }
        return nil
    }

    func delete(item id: UUID, in collectionID: UUID) {
        guard let i = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        collections[i].remove(id)
        save(collections[i])
        for tab in tabs where tab.request.id == id { close(tab) }
    }

    func duplicate(request id: UUID, in collectionID: UUID) {
        guard let i = collections.firstIndex(where: { $0.id == collectionID }), var r = collections[i].request(id) else { return }
        r.id = UUID()
        r.name += " (cópia)"
        // Fica ao lado do original: no mesmo nível.
        func insert(_ items: inout [Item]) -> Bool {
            if let k = items.firstIndex(where: { $0.id == id }) { items.insert(.request(r), at: k + 1); return true }
            for k in items.indices {
                guard case .folder(var f) = items[k] else { continue }
                if insert(&f.items) { items[k] = .folder(f); return true }
            }
            return false
        }
        _ = insert(&collections[i].items)
        save(collections[i])
        open(r.id, in: collectionID)
    }

    func deleteCollection(_ id: UUID) {
        collections.removeAll { $0.id == id }
        if persist { store.delete(collection: id) }
        for tab in tabs where tab.collectionID == id { close(tab) }
    }

    func rename(_ target: RenameTarget, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        switch target {
        case .collection(let id, _):
            guard let i = collections.firstIndex(where: { $0.id == id }) else { return }
            collections[i].name = name
            save(collections[i])
        case .item(let cid, let id, _):
            guard let i = collections.firstIndex(where: { $0.id == cid }), let item = find(id, in: collections[i].items) else { return }
            switch item {
            case .request(var r):
                r.name = name
                collections[i].update(r)
                for tab in tabs where tab.request.id == id {
                    tab.request.name = name
                    tab.saved?.name = name
                }
            case .folder(var f):
                f.name = name
                collections[i].updateFolder(f)
            }
            save(collections[i])
        case .environment(let id, _):
            guard let i = environments.firstIndex(where: { $0.id == id }) else { return }
            environments[i].name = name
            saveEnvironments()
        }
    }

    // MARK: Ambientes

    func newEnvironment() {
        let e = APIEnvironment(name: "Novo ambiente", variables: [EnvVariable("baseUrl", "")])
        environments.append(e)
        saveEnvironments()
        editingEnvironment = e.id
    }

    func deleteEnvironment(_ id: UUID) {
        if let i = environments.firstIndex(where: { $0.id == id }) {
            for v in environments[i].variables where v.secret { store.keychain.delete(account: "\(id.uuidString)/\(v.id.uuidString)") }
        }
        environments.removeAll { $0.id == id }
        if activeEnvironmentID == id { activeEnvironmentID = environments.first?.id }
        saveEnvironments()
    }

    // MARK: Importar

    /// ⇧⌘I, botão Importar…: abre o sheet vazio (Figma 06).
    func importFiles() { beginImport() }

    /// Abre o sheet Importar; arquivos soltos na janela já entram analisados (Figma 06, spec 1).
    func beginImport(_ urls: [URL] = []) {
        if importDraft == nil { importDraft = ImportDraft() }
        addToImport(urls)
    }

    func chooseImportFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Coleções e ambientes do Postman (v2.1), exportação completa ou pasta"
        panel.prompt = "Escolher"
        guard panel.runModal() == .OK else { return }
        addToImport(panel.urls)
    }

    func addToImport(_ urls: [URL]) {
        guard importDraft != nil else { return }
        for url in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                for file in ImportPreview.files(in: url) { addFile(file) }
            } else {
                addFile(url)
            }
        }
    }

    private func addFile(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else {
            showToast("Não consegui ler \(url.lastPathComponent)", error: true)
            return
        }
        importDraft?.candidates += ImportPreview.analyze(data: data, fileName: url.lastPathComponent)
    }

    /// ⌘V no sheet: arquivos copiados no Finder ou um comando cURL.
    func pasteIntoImport() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            addToImport(urls)
        } else if let text = pb.string(forType: .string) {
            if let c = ImportPreview.analyze(text: text) {
                importDraft?.candidates.append(c)
            } else {
                showToast("O que está copiado não é um comando cURL nem um arquivo", error: true)
            }
        }
    }

    /// Traz os itens marcados. Nome repetido vira “Nome (2)” (Figma 06, spec 4).
    func commitImport() {
        guard let draft = importDraft else { return }
        var names: [String] = []
        for c in draft.candidates where c.selected && c.importable {
            switch c.payload {
            case .collection(var col, _):
                col.name = ImportPreview.uniqueName(col.name, existing: collections.map(\.name))
                collections.append(col)
                expanded.insert(col.id)
                save(col)
                sidebarSection = .collections
                names.append(col.name)
            case .environment(var env):
                env.name = ImportPreview.uniqueName(env.name, existing: environments.map(\.name))
                environments.append(env)
                saveEnvironments()
                if activeEnvironmentID == nil, !env.isProduction { activeEnvironmentID = env.id }
                names.append(env.name)
            case .request(let r):
                newTab(r)
                names.append(r.name)
            case .none:
                continue
            }
        }
        importDraft = nil
        if !names.isEmpty { showToast("Importado: " + names.joined(separator: ", ")) }
    }

    // MARK: Aviso

    func showToast(_ text: String, error: Bool = false) {
        toast = Toast(text: text, isError: error)
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { self.toast = nil }
        }
    }
}

enum RenameTarget: Identifiable, Equatable {
    case collection(UUID, String)
    case item(UUID, UUID, String)
    case environment(UUID, String)

    var id: String {
        switch self {
        case .collection(let id, _): "c\(id)"
        case .item(_, let id, _): "i\(id)"
        case .environment(let id, _): "e\(id)"
        }
    }

    var currentName: String {
        switch self {
        case .collection(_, let n), .item(_, _, let n), .environment(_, let n): n
        }
    }
}
