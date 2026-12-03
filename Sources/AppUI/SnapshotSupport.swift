import AppKit
import HTTPCore
import Importers
import Model
import Scripting
import SwiftUI

/// Telas prontas para `swift run Snapshots`: dados da “Loja API” do Figma, sem rede e sem disco.
@MainActor
public enum SnapshotSupport {
    public enum Scene: String, CaseIterable, Sendable {
        case main = "01-janela-principal"
        case idle = "07a-pronto"
        case sending = "07b-enviando"
        case failed = "07c-falha"
        case capture = "11-capturar"
        case narrow = "01b-janela-estreita"
        case quickSearch = "09-busca-rapida"
        case renewed = "11b-renovado"
        case scripts = "04-scripts-testes"
        case runner = "05-runner"
        case importSheet = "06-importar"
        case filtered = "11c-filtrado"
        case savePopover = "11d-guardar-variavel"
    }

    public static func window(_ scene: Scene, dark: Bool) async -> NSWindow {
        let app = AppModel(store: WorkspaceStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("wireport-snapshots"),
                                                 keychain: MemorySecretStore()))
        app.persist = false
        let (c, envs) = Samples.storeAPI()
        app.collections = [c]
        app.environments = envs
        app.activeEnvironmentID = envs[1].id
        app.expanded = Set([c.id] + c.items.prefix(1).map(\.id))

        let list = c.allRequests[0].request
        app.open(list.id, in: c.id)
        if let create = c.allRequests.first(where: { $0.request.name == "Criar pedido" }) {
            var r = create.request
            app.tabs.append(RequestTab(request: r, collectionID: c.id, saved: r))
            r.name = "Buscar cliente"
            r.method = .get
            r.url = "{{baseUrl}}/v1/customers/cus_31A"
            r.body = .none
            app.tabs.append(RequestTab(request: r, collectionID: c.id, saved: r))
            app.tabs[1].request.body = .json("{}")   // ponto de “não salvo”
        }
        let tab = app.tabs[0]
        app.history = [HistoryEntry(date: Date().addingTimeInterval(-90), request: list, resolvedURL: "https://staging.api.loja.com/v1/orders?status=paid&page=1",
                                    status: 200, duration: 0.184, size: 1229, error: nil)]

        switch scene {
        case .main, .narrow:
            tab.state = .done(Samples.ordersResponse())
        case .quickSearch:
            tab.state = .done(Samples.ordersResponse())
            app.history.insert(HistoryEntry(date: Date().addingTimeInterval(-720), request: Request(name: "", method: .patch, url: ""),
                                            resolvedURL: "https://staging.api.loja.com/v1/orders/ord_8F2K1", status: 409, duration: 0.2, size: 90, error: nil), at: 0)
            app.quickSearchQuery = "pedido"
            app.showQuickSearch = true
        case .scripts:
            let response = Samples.ordersResponse()
            tab.state = .done(response)
            tab.section = .tests
            tab.responseSection = .tests
            tab.request.preRequestScript = "console.log(\"assinatura HMAC calculada (sha256)\");\npm.test(\"assina o corpo\", () => pm.expect(pm.request.method).to.equal(\"GET\"));"
            tab.request.testScript = """
            pm.test("status é 200", () => {
              pm.expect(pm.response.code).to.equal(200);
            });

            pm.test("o pedido tem uma lista de itens", () => {
              const body = pm.response.json();
              pm.expect(body.data[0].items).to.be.an("array");
            });

            pm.test("responde em menos de 500 ms", () => {
              pm.expect(pm.response.responseTime).to.be.below(500);
            });

            // guarda a próxima página para "Listar pedidos" (pág. 2)
            pm.environment.set("nextPage", pm.response.json().page + 1);
            """
            let engine = ScriptEngine { _ in response }
            func input(_ phase: ScriptPhase) -> ScriptInput {
                var i = ScriptInput(phase: phase, scripts: ScriptBridge.sources(phase, request: tab.request, folders: [], collection: nil),
                                    request: ScriptBridge.scriptRequest(from: tab.request), response: phase == .test ? response : nil)
                i.environmentName = "Staging"
                return i
            }
            let pre = engine.runBlocking(input(.prerequest)), post = engine.runBlocking(input(.test))
            tab.testResults = post.tests + pre.tests
            tab.console = pre.console + post.console
        case .filtered, .savePopover, .runner, .importSheet:
            tab.state = .done(Samples.ordersResponse())
            tab.filterPath = scene == .filtered ? "$.data[0].customer" : nil
        case .renewed:
            tab.state = .done(Samples.ordersResponse())
            tab.renewedVia = "Login"
        case .idle:
            tab.request.url = "{{baseUrl}}/v1/orders/{{orderId}}"
        case .sending:
            tab.state = .sending(Date().addingTimeInterval(-1.4))
        case .failed:
            tab.state = .failed(SendError(stage: .tls, message: "O certificado do servidor não é confiável. Você pode desligar a verificação de SSL em Ajustes."))
        case .capture:
            if let login = c.allRequests.first(where: { $0.request.name == "Login" })?.request {
                app.open(login.id, in: c.id)
                let t = app.selectedTab!
                t.section = .capture
                var resp = Samples.ordersResponse()
                resp.body = Data(#"{"data":{"access_token":"eyJhbGciOiJIUzI1NiJ9.novo","expires_in":3600}}"#.utf8)
                t.state = .done(resp)
                t.captureResults = CaptureEngine.run(login.captures, on: resp)
                t.responseSection = .captures
            }
        }

        if scene == .runner {
            let run = app.run(for: c.id)!
            try? run.loadData(Data("status,page\npending,1\npaid,2\nshipped,3\n".utf8), name: "pedidos-teste.csv")
            if let cancel = c.allRequests.first(where: { $0.request.method == .delete })?.request.id { run.skipped.insert(cancel) }
            let list = run.order.compactMap { c.request($0) }.filter { !run.skipped.contains($0.id) }
            func row(_ r: Request, _ status: Int?, _ ms: Int?, _ passed: Int, _ total: Int, _ state: CollectionRun.RowState = .done) -> CollectionRun.Row {
                var row = CollectionRun.Row(requestID: r.id, name: r.name, method: r.method, state: state)
                row.status = status
                row.reason = status.map { Rules.reasonPhrase($0) } ?? ""
                row.ms = ms
                row.tests = (0..<total).map { i in TestResult(name: "t\(i)", passed: i < passed, skipped: false, error: i < passed ? nil : "falhou",
                                                              line: nil, ms: 1, source: "pedido", phase: .test) }
                return row
            }
            let samples: [(Int?, Int?, Int, Int)] = [(200, 142, 2, 2), (200, 96, 3, 4), (201, 188, 3, 3), (409, 74, 1, 2), (200, 61, 2, 2)]
            let first = list.enumerated().map { i, r in row(r, 200, 80 + i * 13, 2, 2) }
            var second = list.enumerated().map { i, r in
                i < samples.count ? row(r, samples[i].0, samples[i].1, samples[i].2, samples[i].3) : row(r, nil, nil, 0, 0, .queued)
            }
            if second.count > samples.count { second[samples.count].state = .sending }
            run.results = [first, second, list.map { row($0, nil, nil, 0, 0, .queued) }]
            run.currentIteration = 1
            run.shownIteration = 1
            run.isRunning = true
            run.elapsed = 1.8
            app.runnerCollectionID = c.id
            let size = CGSize(width: 1180, height: 720)
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = NSHostingView(rootView: RunnerWindow().environment(app).frame(width: size.width, height: size.height))
            w.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
            w.orderFrontRegardless()
            return w
        }
        if scene == .importSheet {
            let col = #"""
            {"info":{"name":"Loja API","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
             "auth":{"type":"bearer"},"variable":[{"key":"baseUrl"},{"key":"version"},{"key":"page"}],
             "event":[{"listen":"test","script":{"exec":["pm.visualizer.set('x')"]}}],
             "item":[{"name":"Pedidos","item":[{"name":"Listar","request":{"url":"x"},"event":[{"listen":"test","script":{"exec":["pm.test('a',()=>{})"]}}]},{"name":"Criar","request":{"url":"x"}}]},
                     {"name":"Clientes","item":[{"name":"Buscar","request":{"url":"x"}}]},{"name":"Auth","item":[{"name":"Login","request":{"url":"x"}}]}]}
            """#
            let staging = #"{"name":"Staging","values":[{"key":"baseUrl","value":"x"},{"key":"token","type":"secret"},{"key":"password","type":"secret"},{"key":"a"},{"key":"b"},{"key":"c"}]}"#
            let prod = #"{"name":"Produção","values":[{"key":"baseUrl","value":"x"},{"key":"a"},{"key":"b"},{"key":"c"},{"key":"d"},{"key":"e"}]}"#
            var draft = ImportDraft()
            draft.candidates = ImportPreview.analyze(data: Data(col.utf8), fileName: "Loja API.postman_collection.json")
                + ImportPreview.analyze(data: Data(staging.utf8), fileName: "Staging.postman_environment.json")
                + ImportPreview.analyze(data: Data(prod.utf8), fileName: "Produção.postman_environment.json")
            draft.candidates[2].selected = false
            app.importDraft = draft
            let host = NSHostingView(rootView: ImportSheet().environment(app).background(Color(nsColor: .windowBackgroundColor)))
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 580, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = host
            w.setContentSize(host.fittingSize)
            w.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
            w.orderFrontRegardless()
            return w
        }
        if scene == .savePopover {
            let target = SaveTarget(path: "$.data[0].customer.id", value: "cus_31A",
                                    name: VariableName.suggest(for: (try? JSONPath.parse("$.data[0].customer.id")) ?? []), anchor: .zero)
            let pop = SaveVariablePopover(target: target, save: { _, _ in }, cancel: {}).environment(app)
                .background(Color(nsColor: .windowBackgroundColor))
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 190), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = NSHostingView(rootView: pop)
            w.setContentSize(w.contentView!.fittingSize)
            w.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
            w.orderFrontRegardless()
            return w
        }
        let size = scene == .narrow ? CGSize(width: 1000, height: 820) : CGSize(width: 1440, height: 900)
        let root = RootView().environment(app).frame(width: size.width, height: size.height)
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = NSHostingView(rootView: root)
        w.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
        w.orderFrontRegardless()
        return w
    }

    /// PNG da janela inteira (2x).
    public static func png(_ w: NSWindow) -> Data? {
        guard let v = w.contentView?.superview ?? w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
