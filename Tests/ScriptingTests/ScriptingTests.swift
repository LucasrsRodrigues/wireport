import Foundation
import Testing
import HTTPCore
@testable import Scripting

@Suite struct ScriptingTests {
    let engine = ScriptEngine(timeLimit: 1) { req in
        HTTPResponse(status: 200, reason: "OK", url: req.url, headers: [HTTPHeader("Content-Type", "application/json")],
                     body: Data(#"{"access_token":"tok-\#(req.method.rawValue)"}"#.utf8))
    }

    func response(_ body: String, status: Int = 200) -> HTTPResponse {
        var r = HTTPResponse(status: status, reason: status == 200 ? "OK" : "Not Found", url: URL(string: "https://api.test/x")!,
                             headers: [HTTPHeader("Content-Type", "application/json"), HTTPHeader("Set-Cookie", "sid=abc; Path=/")],
                             body: Data(body.utf8))
        r.timings.total = 0.184
        return r
    }

    func input(_ phase: ScriptPhase, _ code: String, response: HTTPResponse? = nil) -> ScriptInput {
        var i = ScriptInput(phase: phase, scripts: [ScriptSource(.request, name: "Listar", code: code)],
                            request: ScriptRequest(method: "GET", url: "{{baseUrl}}/v1/orders?page=1", headers: [ScriptHeader("Accept", "application/json")], body: nil),
                            response: response)
        i.environment = ["baseUrl": "https://api.test", "page": "1"]
        i.environmentName = "Staging"
        i.globals = ["g": "global"]
        i.layers = [.init("request", ["id": "r"]), .init("collection", [:]), .init("environment", [:]), .init("globals", [:])]
        return i
    }

    @Test func testsAndAssertions() {
        let code = """
        pm.test("status é 200", () => { pm.expect(pm.response.code).to.equal(200); });
        pm.test("o pedido tem uma lista de itens", () => {
          const body = pm.response.json();
          pm.expect(body.data[0].items).to.be.an("array");
        });
        pm.test("responde em menos de 500 ms", () => { pm.expect(pm.response.responseTime).to.be.below(500); });
        pm.test("chai", () => {
          pm.response.to.have.status(200);
          pm.response.to.be.ok;
          pm.response.to.have.header("content-type");
          pm.expect(pm.response.json()).to.have.property("data").that.is.an("array").with.lengthOf(1);
          pm.expect([1, 2]).to.include(2);
          pm.expect({ a: 1, b: 2 }).to.include({ a: 1 });
          pm.expect("abc").to.not.include("z");
          pm.expect({ a: [1] }).to.eql({ a: [1] });
          pm.expect(pm.cookies.get("sid")).to.equal("abc");
          pm.expect(3).to.be.oneOf([1, 3]);
        });
        tests["legado"] = responseCode.code === 200;
        """
        let out = engine.runBlocking(input(.test, code, response: response(#"{"data":[{"items":3}]}"#)))
        #expect(out.failure == nil)
        #expect(out.tests.map(\.passed) == [true, false, true, true, true])
        let failed = out.tests[1]
        #expect(failed.error == "AssertionError: esperado 3 ser um array")
        #expect(failed.line == 4)
        #expect(out.tests.last?.name == "legado")
    }

    @Test func variablesAndConsole() {
        let code = """
        const page = Number(pm.environment.get("page"));
        pm.environment.set("nextPage", page + 1);
        pm.globals.unset("g");
        pm.collectionVariables.set("c", { a: 1 });
        console.log("base", pm.variables.get("baseUrl"), pm.variables.get("id"));
        console.log(pm.variables.replaceIn("{{baseUrl}}/x"));
        """
        let out = engine.runBlocking(input(.test, code, response: response("{}")))
        #expect(out.failure == nil)
        #expect(out.changes == [VariableChange(scope: "environment", key: "nextPage", value: "2"),
                                VariableChange(scope: "globals", key: "g", value: nil),
                                VariableChange(scope: "collectionVariables", key: "c", value: #"{"a":1}"#)])
        #expect(out.console.first?.text == "environment.set nextPage = 2   (Staging)")
        #expect(out.console.map(\.text).contains("base https://api.test r"))
        #expect(out.console.last?.text == "https://api.test/x")
    }

    @Test func preRequestChangesRequestAndCanFail() {
        let code = """
        pm.request.headers.upsert({ key: "X-Sig", value: btoa("abc") });
        pm.request.headers.remove("Accept");
        pm.request.url = pm.request.url.toString().replace("page=1", "page=2");
        pm.environment.set("ts", "123");
        """
        let out = engine.runBlocking(input(.prerequest, code))
        #expect(out.requestChanged)
        #expect(out.request.headers == [ScriptHeader("X-Sig", "YWJj")])
        #expect(out.request.url.hasSuffix("page=2"))

        let bad = engine.runBlocking(input(.prerequest, "const a = 1;\nnaoExiste();\npm.environment.set('x','y');"))
        #expect(bad.failure?.line == 2)
        #expect(bad.failure?.message.contains("ReferenceError") == true)
        #expect(bad.changes.isEmpty)
    }

    @Test func sendRequestUsesClient() {
        let code = """
        pm.sendRequest({ url: "{{baseUrl}}/login", method: "POST", body: { mode: "raw", raw: "{}" } }, (err, res) => {
          pm.environment.set("token", res.json().access_token);
        });
        """
        let out = engine.runBlocking(input(.prerequest, code))
        #expect(out.failure == nil)
        #expect(out.changes.first?.value == "tok-POST")
    }

    @Test func timeLimitStopsLoops() {
        let start = Date()
        let out = engine.runBlocking(input(.test, "while (true) {}", response: response("{}")))
        #expect(out.failure?.message.contains("limite") == true)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func scriptsShareStateAndScope() {
        var i = input(.test, "", response: response("{}"))
        i.scripts = [ScriptSource(.collection, name: "Loja", code: "const x = 1; pm.variables.set('v', 'col');"),
                     ScriptSource(.request, name: "Listar", code: "const x = 2; pm.test('vê a coleção', () => pm.expect(pm.variables.get('v')).to.equal('col'));")]
        let out = engine.runBlocking(i)
        #expect(out.failure == nil)
        #expect(out.tests.map(\.passed) == [true])
        #expect(out.tests.first?.source == "pedido")
    }
}
