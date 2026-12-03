import Foundation
import Testing
import HTTPCore
import Model
@testable import AppUI
import Scripting
import Importers

/// Servidor falso: /login devolve um token novo; /me só aceita `Bearer novo`.
final class FakeAPI: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var logins = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var status = 200
        var body = #"{"ok":true}"#
        switch url.path {
        case "/login":
            FakeAPI.logins += 1
            body = #"{"access_token":"novo"}"#
        case "/me":
            if request.value(forHTTPHeaderField: "Authorization") != "Bearer novo" { status = 401; body = #"{"error":"expired"}"# }
        default: break
        }
        let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor @Suite(.serialized) struct SendFlowTests {
    func makeApp(renew: Bool) -> (AppModel, Model.Collection) {
        let app = AppModel(store: WorkspaceStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("wireport-ui-tests"),
                                                 keychain: MemorySecretStore()),
                           client: HTTPClient(protocolClasses: [FakeAPI.self]))
        app.persist = false
        UserDefaults.standard.set(true, forKey: Pref.saveHistory)
        var login = Request(name: "Login", method: .post, url: "{{baseUrl}}/login")
        login.auth = .none
        login.captures = [CaptureRule(source: .body, path: "$.access_token", variable: "token")]
        let me = Request(name: "Me", url: "{{baseUrl}}/me")
        var c = Model.Collection(name: "API", items: [.request(login), .request(me)], auth: .bearer(token: "{{token}}"))
        if renew { c.renewRequestID = login.id }
        app.collections = [c]
        app.environments = [APIEnvironment(name: "Teste", variables: [EnvVariable("baseUrl", "https://api.test"), EnvVariable("token", "velho")])]
        app.activeEnvironmentID = app.environments[0].id
        return (app, c)
    }

    func sendAndWait(_ app: AppModel, _ tab: RequestTab) async {
        app.send(tab)
        for _ in 0..<200 where tab.isSending { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func renewsTokenOn401AndRetries() async {
        FakeAPI.logins = 0
        let (app, c) = makeApp(renew: true)
        app.open(c.allRequests[1].request.id, in: c.id)
        let tab = app.selectedTab!
        await sendAndWait(app, tab)
        #expect(tab.response?.status == 200)
        #expect(tab.renewedVia == "Login")
        #expect(FakeAPI.logins == 1)
        #expect(app.activeEnvironment?.activeDictionary["token"] == "novo")
        // Histórico: Login e o Me final.
        #expect(app.history.map(\.request.name) == ["Me", "Login"])

        // Com o token novo, o próximo envio não precisa renovar.
        await sendAndWait(app, tab)
        #expect(tab.response?.status == 200)
        #expect(tab.renewedVia == nil)
        #expect(FakeAPI.logins == 1)
    }

    @Test func withoutRenewKeeps401() async {
        FakeAPI.logins = 0
        let (app, c) = makeApp(renew: false)
        app.open(c.allRequests[1].request.id, in: c.id)
        let tab = app.selectedTab!
        await sendAndWait(app, tab)
        #expect(tab.response?.status == 401)
        #expect(FakeAPI.logins == 0)
    }

    @Test func loginCapturesIntoEnvironment() async {
        let (app, c) = makeApp(renew: true)
        app.open(c.allRequests[0].request.id, in: c.id)
        let tab = app.selectedTab!
        await sendAndWait(app, tab)
        #expect(tab.captureResults.first?.value == "novo")
        #expect(app.activeEnvironment?.activeDictionary["token"] == "novo")
    }

    @Test func storeValueSavesVariableAndRule() {
        let (app, c) = makeApp(renew: false)
        app.open(c.allRequests[1].request.id, in: c.id)
        let tab = app.selectedTab!
        app.storeValue("1077", as: "userId", path: "$.user.id", asRule: true, in: tab)
        #expect(app.activeEnvironment?.variables.first { $0.key == "userId" }?.currentValue == "1077")
        #expect(tab.request.captures.map(\.path) == ["$.user.id"])
        #expect(tab.isDirty)
        // Sem regra: só grava o valor; de novo com regra não duplica.
        app.storeValue("1078", as: "userId", path: "$.user.id", asRule: true, in: tab)
        #expect(tab.request.captures.count == 1)
        app.storeValue("x", as: "solto", path: "$.a", asRule: false, in: tab)
        #expect(tab.request.captures.count == 1)
    }

    @Test func addEqualityTestAppendsPmTest() {
        let (app, c) = makeApp(renew: false)
        app.open(c.allRequests[1].request.id, in: c.id)
        let tab = app.selectedTab!
        app.addEqualityTest(path: "$.user.id", accessor: ".user.id", literal: "1077", in: tab)
        app.addEqualityTest(path: "$.name", accessor: ".name", literal: "\"Ana\"", in: tab)
        #expect(tab.request.testScript.components(separatedBy: "pm.test(").count - 1 == 2)
        #expect(tab.request.testScript.contains("pm.expect(pm.response.json().user.id).to.eql(1077);"))
        #expect(tab.request.testScript.contains("pm.test(\"$.name é igual a 'Ana'\""))
    }

    @Test func scriptsRunAroundSend() async {
        let (app, c) = makeApp(renew: false)
        app.open(c.allRequests[0].request.id, in: c.id)   // Login
        let tab = app.selectedTab!
        tab.request.preRequestScript = """
        pm.environment.set("antes", "1");
        pm.request.headers.upsert({ key: "X-Sig", value: "abc" });
        """
        tab.request.testScript = """
        pm.test("status é 200", () => pm.response.to.have.status(200));
        pm.test("falha de propósito", () => {
          pm.expect(pm.response.json().access_token).to.equal("outro");
        });
        pm.environment.set("token", pm.response.json().access_token);
        console.log("ok");
        """
        await sendAndWait(app, tab)
        for _ in 0..<200 where tab.testResults.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(tab.response?.status == 200)
        #expect(tab.testResults.map(\.passed) == [true, false])
        #expect(tab.testResults[1].line == 3)
        #expect(app.activeEnvironment?.activeDictionary["token"] == "novo")
        #expect(app.activeEnvironment?.activeDictionary["antes"] == "1")
        #expect(tab.console.contains { $0.text == "ok" })
        // A aba continua com o pedido original (o header do script só vale para aquele envio).
        #expect(!tab.request.headers.contains { $0.key == "X-Sig" })
    }

    @Test func preRequestErrorStopsSend() async {
        let (app, c) = makeApp(renew: false)
        app.open(c.allRequests[1].request.id, in: c.id)
        let tab = app.selectedTab!
        tab.request.preRequestScript = "const x = 1;\nnaoExiste();"
        await sendAndWait(app, tab)
        guard case .failed(let e) = tab.state else { Issue.record("devia falhar"); return }
        #expect(e.stage == .script)
        #expect(e.message.contains("Linha 2"))
        #expect(tab.scriptFailures.count == 1)
    }

    @Test func renewWithScriptOnlyLogin() async {
        FakeAPI.logins = 0
        let (app, c) = makeApp(renew: true)
        // Login sem regra de captura, guardando o token por script (como nas coleções do Postman).
        var col = c
        if case .request(var login) = col.items[0] {
            login.captures = []
            login.testScript = "pm.environment.set('token', pm.response.json().access_token);"
            col.items[0] = .request(login)
        }
        app.collections = [col]
        app.open(col.allRequests[1].request.id, in: col.id)
        let tab = app.selectedTab!
        await sendAndWait(app, tab)
        #expect(tab.response?.status == 200)
        #expect(tab.renewedVia == "Login")
        #expect(FakeAPI.logins == 1)
    }

    func waitRun(_ run: CollectionRun) async {
        for _ in 0..<300 where run.isRunning { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func runnerIteratesWithDataAndRestoresVariables() async throws {
        let (app, c) = makeApp(renew: false)
        var col = c
        if case .request(var me) = col.items[1] {
            me.url = "{{baseUrl}}/me?s={{status}}"
            me.testScript = "pm.test('iter', () => pm.expect(pm.iterationData.get('status')).to.be.a('string'));"
            col.items[1] = .request(me)
        }
        app.collections = [col]
        let run = try #require(app.run(for: col.id))
        try run.loadData(Data("status,page\npending,1\npaid,2\n".utf8), name: "dados.csv")
        #expect(run.iterations == 2)
        #expect(run.iterationLabel(1) == "2 · status=paid")
        run.start(app)
        await waitRun(run)
        #expect(run.results.count == 2)
        #expect(run.results.allSatisfy { $0.map(\.status) == [200, 200] })
        #expect(run.testsPassed == 2)
        // Login trocou o token durante a execução; sem “Manter variáveis”, volta ao que era.
        #expect(app.activeEnvironment?.activeDictionary["token"] == "velho")
    }

    @Test func runnerStopsOnFirstFailureAndFollowsNextRequest() async throws {
        let (app, c) = makeApp(renew: false)
        let run = try #require(app.run(for: c.id))
        // Me primeiro: com token velho dá 401 → falha e para.
        run.order = [c.allRequests[1].request.id, c.allRequests[0].request.id]
        run.stopOnFailure = true
        if case .request(var me) = app.collections[0].items[1] {
            me.testScript = "pm.test('200', () => pm.response.to.have.status(200));"
            app.collections[0].items[1] = .request(me)
        }
        run.start(app)
        await waitRun(run)
        #expect(run.results[0].map(\.state) == [.done, .skipped])
        #expect(run.failures == 1)

        // setNextRequest(null) no Login encerra a iteração.
        let run2 = CollectionRun(collection: app.collections[0])
        if case .request(var login) = app.collections[0].items[0] {
            login.testScript = "postman.setNextRequest(null);"
            app.collections[0].items[0] = .request(login)
        }
        run2.keepVariables = true
        run2.start(app)
        await waitRun(run2)
        #expect(run2.results[0].map(\.state) == [.done, .skipped])
        #expect(app.activeEnvironment?.activeDictionary["token"] == "novo")
    }

    @Test func importSheetRenamesAndOpensCurl() throws {
        let (app, _) = makeApp(renew: false)
        let tabs = app.tabs.count
        app.beginImport()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wireport-import-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"info":{"name":"API"},"item":[{"name":"x","request":{"url":"https://x"}}]}"#.utf8).write(to: dir.appendingPathComponent("api.json"))
        try Data(#"{"openapi":"3.0.0"}"#.utf8).write(to: dir.appendingPathComponent("spec.json"))
        app.addToImport([dir])   // pasta inteira
        app.importDraft?.candidates += [ImportPreview.analyze(text: "curl https://api.test/x")!]
        #expect(app.importDraft?.candidates.count == 3)
        #expect(app.importDraft?.chosen.count == 2)
        app.commitImport()
        #expect(app.importDraft == nil)
        #expect(app.collections.map(\.name) == ["API", "API (2)"])
        #expect(app.tabs.count == tabs + 1)
    }
}
