import Foundation
import Testing
import HTTPCore
@testable import Model

@Suite struct VariableTests {
    func resolver() -> VariableResolver {
        var req = Request(name: "r", url: "")
        req.variables = [KeyValue("id", "from-request")]
        var outer = Folder(name: "outer")
        outer.variables = [KeyValue("version", "v1"), KeyValue("scope", "outer")]
        var inner = Folder(name: "inner")
        inner.variables = [KeyValue("scope", "inner")]
        let col = Collection(name: "c", variables: [KeyValue("baseUrl", "https://api.test"), KeyValue("id", "from-collection")])
        let env = APIEnvironment(name: "e", variables: [EnvVariable("token", "abc"), EnvVariable("baseUrl", "https://env.test")])
        return VariableResolver(request: req, folders: [outer, inner], collection: col, environment: env,
                                globals: [KeyValue("token", "global"), KeyValue("g", "1")])
    }

    @Test func priorityOrder() {
        let r = resolver()
        #expect(r.lookup("id")?.scope == .request)
        #expect(r.lookup("scope")?.value == "inner")
        #expect(r.lookup("version")?.scope == .folder)
        #expect(r.lookup("baseUrl")?.value == "https://api.test")
        #expect(r.lookup("token")?.value == "abc")
        #expect(r.lookup("g")?.scope == .globals)
    }

    @Test func resolveKeepsMissingAndEscapes() {
        let r = resolver()
        #expect(r.resolve("{{baseUrl}}/users/{{ id }}") == "https://api.test/users/from-request")
        #expect(r.resolve("{{nada}}/x") == "{{nada}}/x")
        #expect(r.resolve("\\{{token}} e {{token}}") == "{{token}} e abc")
        #expect(r.missing(in: "{{baseUrl}}/{{nada}}") == ["nada"])
    }

    @Test func nestedVariables() {
        let r = VariableResolver(layers: [.init(.environment, ["host": "api.test", "base": "https://{{host}}"])])
        #expect(r.resolve("{{base}}/x") == "https://api.test/x")
    }

    @Test func tokensForHighlighting() {
        let r = resolver()
        let text = "{{baseUrl}}/a/{{nada}}"
        let t = r.tokens(in: text)
        #expect(t.count == 2)
        #expect(t[0].isResolved && t[0].scope == .collection)
        #expect(!t[1].isResolved)
        #expect(String(text[t[1].range]) == "{{nada}}")
    }

    @Test func environmentCurrentOverInitial() {
        var v = EnvVariable("k", "inicial")
        #expect(v.effectiveValue == "inicial")
        v.currentValue = "atual"
        #expect(v.effectiveValue == "atual")
    }
}

@Suite struct AuthTests {
    @Test func inheritanceChain() {
        var req = Request(name: "r", url: "x")
        let folderWithAuth = Folder(name: "Admin", auth: .basic(username: "a", password: "b"))
        let plainFolder = Folder(name: "plain")
        let col = Collection(name: "API", auth: .bearer(token: "{{token}}"))

        var (auth, source) = AuthResolver.resolve(request: req, folders: [plainFolder], collection: col)
        #expect(auth == .bearer(token: "{{token}}"))
        #expect(source == .collection)

        (auth, source) = AuthResolver.resolve(request: req, folders: [folderWithAuth, plainFolder], collection: col)
        #expect(auth == .basic(username: "a", password: "b"))
        #expect(source == .folder(folderWithAuth.id, name: "Admin"))

        req.auth = .none
        (auth, source) = AuthResolver.resolve(request: req, folders: [folderWithAuth], collection: col)
        #expect(auth == .none)
        #expect(source == .request)
    }

    @Test func whoUsesCollectionAuth() {
        var own = Request(name: "own", url: "x")
        own.auth = .none
        let inherits = Request(name: "inherits", url: "x")
        let col = Collection(name: "c", items: [.request(own), .request(inherits),
                                                 .folder(Folder(name: "f", items: [.request(Request(name: "deep", url: "x"))]))],
                             auth: .bearer(token: "t"))
        #expect(col.requestsInheritingCollectionAuth.map(\.name) == ["inherits", "deep"])
    }
}

@Suite struct BuilderTests {
    @Test func buildsWithInheritedBearerAndJSON() throws {
        var req = Request(name: "r", method: .post, url: "{{baseUrl}}/users?x=1")
        req.headers = [KeyValue("X-Off", "1", enabled: false), KeyValue("X-On", "{{g}}")]
        req.body = .json("{\"name\":\"{{g}}\"}")
        let col = Collection(name: "c", auth: .bearer(token: "{{token}}"))
        let resolver = VariableResolver(layers: [.init(.environment, ["baseUrl": "https://api.test", "token": "T", "g": "7"])])
        let http = try RequestBuilder.build(req, collection: col, resolver: resolver)
        #expect(http.url.absoluteString == "https://api.test/users?x=1")
        #expect(http.headers["Authorization"] == "Bearer T")
        #expect(http.headers["X-On"] == "7")
        #expect(http.headers["X-Off"] == nil)
        #expect(http.headers["Content-Type"] == "application/json")
        #expect(String(decoding: http.body!, as: UTF8.self) == "{\"name\":\"7\"}")
    }

    @Test func basicAndApiKeyQuery() throws {
        var req = Request(name: "r", url: "api.test/a")
        req.auth = .basic(username: "user", password: "pass")
        var http = try RequestBuilder.build(req, resolver: .empty)
        #expect(http.url.absoluteString == "http://api.test/a")
        #expect(http.headers["Authorization"] == "Basic dXNlcjpwYXNz")

        req.auth = .apiKey(key: "api_key", value: "k 1", location: .query)
        http = try RequestBuilder.build(req, resolver: .empty)
        #expect(http.url.absoluteString == "http://api.test/a?api_key=k%201")
    }

    @Test func urlEncodedBody() throws {
        var req = Request(name: "r", method: .post, url: "https://a.test")
        req.body = .urlEncoded([KeyValue("a", "1 2"), KeyValue("b", "x+y&z")])
        let http = try RequestBuilder.build(req, resolver: .empty)
        #expect(String(decoding: http.body!, as: UTF8.self) == "a=1%202&b=x%2By%26z")
    }

    @Test func strictReportsMissing() {
        let req = Request(name: "r", url: "{{baseUrl}}/x")
        #expect(throws: RequestBuilder.BuildError.missingVariables(["baseUrl"])) {
            try RequestBuilder.build(req, resolver: .empty, strict: true)
        }
        #expect(throws: RequestBuilder.BuildError.emptyURL) { try RequestBuilder.build(Request(name: "", url: " "), resolver: .empty) }
    }

    @Test func paramsRoundTrip() {
        let url = "{{baseUrl}}/users?page=2&q=a%20b&flag#top"
        let params = QueryParams.parse(url)
        #expect(params.map(\.key) == ["page", "q", "flag"])
        #expect(params[1].value == "a b")
        var edited = params
        edited[0].value = "3"
        edited[2].enabled = false
        #expect(QueryParams.apply(edited, to: url) == "{{baseUrl}}/users?page=3&q=a%20b#top")
        #expect(QueryParams.apply([], to: url) == "{{baseUrl}}/users#top")
        #expect(QueryParams.apply([KeyValue("id", "{{id}}")], to: "x") == "x?id={{id}}")
    }
}

@Suite struct CaptureTests {
    let json: Any = try! JSONSerialization.jsonObject(with: Data("""
    {"data":{"token":"eyJ","user":{"id":42,"admin":true}},"items":[{"id":"a"},{"id":"b"}],"x-y":{"z":null}}
    """.utf8))

    @Test func jsonPath() {
        #expect(JSONPath.stringify(JSONPath.value(at: "$.data.token", in: json)!) == "eyJ")
        #expect(JSONPath.stringify(JSONPath.value(at: "data.user.id", in: json)!) == "42")
        #expect(JSONPath.stringify(JSONPath.value(at: "$.data.user.admin", in: json)!) == "true")
        #expect(JSONPath.stringify(JSONPath.value(at: "$.items[1].id", in: json)!) == "b")
        #expect(JSONPath.stringify(JSONPath.value(at: "$.items[-1].id", in: json)!) == "b")
        #expect(JSONPath.stringify(JSONPath.value(at: "$['x-y'].z", in: json)!) == "null")
        #expect(JSONPath.stringify(JSONPath.value(at: "$.data.user", in: json)!) == "{\"admin\":true,\"id\":42}")
        #expect(JSONPath.value(at: "$.nada", in: json) == nil)
        #expect(JSONPath.value(at: "$.items[9]", in: json) == nil)
    }

    func response(status: Int) -> HTTPResponse {
        HTTPResponse(status: status, reason: "", url: URL(string: "https://a.test")!,
                     headers: [HTTPHeader("X-Request-Id", "r1"), HTTPHeader("Set-Cookie", "session=s3cr3t; Path=/; HttpOnly")],
                     body: Data(#"{"access_token":"tok","expires_in":3600}"#.utf8))
    }

    @Test func runsRules() {
        let rules = [
            CaptureRule(source: .body, path: "$.access_token", variable: "token"),
            CaptureRule(source: .header, path: "x-request-id", variable: "rid"),
            CaptureRule(source: .cookie, path: "session", variable: "sess"),
            CaptureRule(source: .status, path: "", variable: "st", onlyOnSuccess: false),
            CaptureRule(source: .body, path: "$.missing", variable: "m"),
        ]
        let out = CaptureEngine.run(rules, on: response(status: 200))
        #expect(out.map(\.value) == ["tok", "r1", "s3cr3t", "200", nil])
        #expect(out[4].error != nil)
    }

    @Test func skipsNonSuccess() {
        let out = CaptureEngine.run([CaptureRule(source: .body, path: "$.access_token", variable: "token"),
                                     CaptureRule(source: .status, path: "", variable: "st", onlyOnSuccess: false)],
                                    on: response(status: 401))
        #expect(out[0].skipped && out[0].value == nil)
        #expect(out[1].value == "401")
    }
}

@Suite struct StoreTests {
    @Test func roundTripKeepsSecretsOutOfJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wireport-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let secrets = MemorySecretStore()
        let store = WorkspaceStore(root: dir, keychain: secrets)

        var col = Collection(name: "API")
        col.items = [.folder(Folder(name: "Users", items: [.request(Request(name: "List", url: "{{baseUrl}}/users"))]))]
        try store.save(col)
        #expect(store.loadCollections() == [col])

        var env = APIEnvironment(name: "Produção", variables: [EnvVariable("baseUrl", "https://api"), EnvVariable("token", "segredo", secret: true)])
        env.isProduction = true
        try store.save(environments: [env])
        let raw = try String(contentsOf: dir.appendingPathComponent("environments.json"), encoding: .utf8)
        #expect(raw.contains("https://api"))
        #expect(!raw.contains("\"currentValue\" : \"segredo\""))
        let loaded = store.loadEnvironments()
        #expect(loaded[0].variables[1].currentValue == "segredo")
        #expect(loaded[0].isProduction)
    }

    @Test func treeEditing() {
        let deep = Request(name: "deep", url: "x")
        var col = Collection(name: "c", items: [.folder(Folder(name: "f", items: [.request(deep)]))])
        var changed = deep
        changed.name = "renamed"
        let updated = col.update(changed)
        #expect(updated)
        #expect(col.request(deep.id)?.name == "renamed")
        #expect(col.folderPath(to: deep.id)?.map(\.name) == ["f"])
        let removed = col.remove(deep.id)
        #expect(removed)
        #expect(col.allRequests.isEmpty)
    }
}

@Suite struct AutoRenewTests {
    @Test func renewsOnlyOn401WithAnotherLogin() {
        let login = Request(name: "Login", method: .post, url: "x/login")
        let me = Request(name: "Me", url: "x/me")
        var c = Collection(name: "c", items: [.folder(Folder(name: "Auth", items: [.request(login)])), .request(me)])
        #expect(AutoRenew.loginToRun(status: 401, requestID: me.id, collection: c, alreadyRetried: false) == nil)
        c.renewRequestID = login.id
        #expect(AutoRenew.loginToRun(status: 401, requestID: me.id, collection: c, alreadyRetried: false)?.id == login.id)
        #expect(AutoRenew.loginToRun(status: 403, requestID: me.id, collection: c, alreadyRetried: false) == nil)
        #expect(AutoRenew.loginToRun(status: 401, requestID: me.id, collection: c, alreadyRetried: true) == nil)
        // O próprio Login com 401 não entra em laço.
        #expect(AutoRenew.loginToRun(status: 401, requestID: login.id, collection: c, alreadyRetried: false) == nil)
        // Coleção antiga (sem o campo) continua lendo.
        let old = try! JSONDecoder().decode(Collection.self, from: JSONEncoder().encode(Collection(name: "velha")))
        #expect(old.renewRequestID == nil)
    }
}

@Suite struct FuzzyTests {
    @Test func scores() {
        #expect(FuzzyMatch.score("pedido", in: "Listar pedidos") != nil)
        #expect(FuzzyMatch.score("PEDIDOS", in: "listar pedidos") != nil)
        #expect(FuzzyMatch.score("autenticacao", in: "Autenticação") != nil)
        #expect(FuzzyMatch.score("lp", in: "Listar pedidos") != nil)
        #expect(FuzzyMatch.score("xyz", in: "Listar pedidos") == nil)
        #expect(FuzzyMatch.score("criar ped", in: "Criar pedido")! > FuzzyMatch.score("ped", in: "Criar pedido")!)
        // Começo do texto vale mais que o meio.
        #expect(FuzzyMatch.score("pedido", in: "Pedido simples")! > FuzzyMatch.score("pedido", in: "Criar pedido")!)
        #expect(FuzzyMatch.score("", in: "x") == 0)
    }
}

@Suite struct LocatorTests {
    let text = """
    {
      "access_token": "eyJ\\"x",
      "expires_in": 3600,
      "x-req": true,
      "user": {
        "id": 1077,
        "tags": ["a", "b"]
      }
    }
    """

    func at(_ needle: String, plus: Int = 1) -> JSONLocator.Hit? {
        let r = (text as NSString).range(of: needle)
        return JSONLocator.locate(in: text, at: r.location + plus)
    }

    @Test func valuesAndKeys() {
        #expect(at("1077")?.path == "$.user.id")
        #expect(at("\"id\"")?.path == "$.user.id")
        let hit = at("1077")
        #expect(hit.map { (text as NSString).substring(with: $0.range) } == "1077")
        #expect(at("eyJ")?.path == "$.access_token")
        #expect(at("\"b\"")?.path == "$.user.tags[1]")
        #expect(at("true")?.path == "$['x-req']")
        #expect(at("\"user\"")?.path == "$.user")
        #expect(at("{", plus: 0)?.path == "$")
    }

    @Test func pathRoundTrip() throws {
        let json = try JSONSerialization.jsonObject(with: Data(text.utf8))
        for needle in ["1077", "\"b\"", "true", "3600"] {
            let hit = try #require(at(needle))
            #expect(JSONPath.value(at: hit.path, in: json) != nil)
        }
        #expect(JSONPath.jsAccessor(try JSONPath.parse("$.user['x-y'][0]")) == ".user[\"x-y\"][0]")
    }

    @Test func names() throws {
        #expect(VariableName.suggest(for: try JSONPath.parse("$.access_token")) == "accessToken")
        #expect(VariableName.suggest(for: try JSONPath.parse("$.user.id")) == "userId")
        #expect(VariableName.suggest(for: try JSONPath.parse("$.orders[0].id")) == "orderId")
        #expect(VariableName.suggest(for: try JSONPath.parse("$[0]")) == "valor")
        #expect(!VariableName.isValid("a b"))
    }
}

@Suite struct IterationDataTests {
    @Test func csvWithQuotes() throws {
        let csv = "status,page,nota\npending,1,\"a, b\"\r\npaid,2,\"diz \"\"oi\"\"\"\nshipped,3,\n"
        let rows = try IterationData.parse(Data(csv.utf8), fileExtension: "csv")
        #expect(rows.count == 3)
        #expect(rows[0] == ["status": "pending", "page": "1", "nota": "a, b"])
        #expect(rows[1]["nota"] == "diz \"oi\"")
        #expect(rows[2]["nota"] == "")
        let semi = try IterationData.parse(Data("a;b\n1;2".utf8), fileExtension: "csv")
        #expect(semi == [["a": "1", "b": "2"]])
    }

    @Test func json() throws {
        let rows = try IterationData.parse(Data(#"[{"status":"paid","page":2,"ok":true}]"#.utf8), fileExtension: "json")
        #expect(rows == [["status": "paid", "page": "2", "ok": "true"]])
        #expect(throws: IterationData.ParseError.notArray) { try IterationData.parse(Data(#"{"a":1}"#.utf8), fileExtension: "json") }
    }

    @Test func runListKeepsOrderAndAppendsNew() {
        let a = Request(name: "a", url: ""), b = Request(name: "b", url: ""), c = Request(name: "c", url: "")
        var col = Collection(name: "x", items: [.request(a), .request(b), .request(c)])
        #expect(col.runList.map(\.name) == ["a", "b", "c"])
        col.runOrder = [c.id, a.id, UUID()]
        #expect(col.runList.map(\.name) == ["c", "a", "b"])
    }
}
