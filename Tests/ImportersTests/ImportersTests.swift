import Foundation
import Testing
import HTTPCore
import Model
@testable import Importers

@Suite struct PostmanTests {
    let collectionJSON = Data(#"""
    {
      "info": {"_postman_id": "1", "name": "Loja API", "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
      "auth": {"type": "bearer", "bearer": [{"key": "token", "value": "{{token}}", "type": "string"}]},
      "variable": [{"key": "baseUrl", "value": "https://api.loja.test"}],
      "event": [{"listen": "prerequest", "script": {"exec": ["console.log('oi')"], "type": "text/javascript"}}],
      "item": [
        {"name": "Auth", "item": [
          {"name": "Login", "request": {"auth": {"type": "noauth"}, "method": "POST",
            "header": [{"key": "Accept", "value": "application/json"}, {"key": "X-Old", "value": "1", "disabled": true}],
            "body": {"mode": "raw", "raw": "{\"user\":\"{{user}}\"}", "options": {"raw": {"language": "json"}}},
            "url": {"raw": "{{baseUrl}}/login", "host": ["{{baseUrl}}"], "path": ["login"]}},
           "event": [{"listen": "test", "script": {"exec": ["pm.test('ok', () => pm.response.to.have.status(200));"]}}]}
        ]},
        {"name": "Produtos", "request": {"method": "GET", "header": [], "url": "{{baseUrl}}/products?page=1"}},
        {"name": "Form", "request": {"method": "POST", "url": "{{baseUrl}}/form",
          "body": {"mode": "urlencoded", "urlencoded": [{"key": "a", "value": "1"}]}}},
        {"name": "Upload", "request": {"method": "POST", "url": "{{baseUrl}}/up",
          "body": {"mode": "formdata", "formdata": [{"key": "name", "value": "x", "type": "text"}, {"key": "file", "type": "file", "src": "/tmp/a"}]}}},
        {"name": "Digest", "request": {"method": "GET", "url": "{{baseUrl}}/d", "auth": {"type": "digest", "digest": []}}}
      ]
    }
    """#.utf8)

    @Test func importsCollection() throws {
        let (c, report) = try PostmanImporter.collection(from: collectionJSON)
        #expect(c.name == "Loja API")
        #expect(c.auth == .bearer(token: "{{token}}"))
        #expect(c.variables.activeDictionary == ["baseUrl": "https://api.loja.test"])
        #expect(c.preRequestScript == "console.log('oi')")
        #expect(report.requests == 5)
        #expect(report.folders == 1)
        #expect(report.scripts == 2)
        #expect(report.warnings.count == 2)

        guard case .folder(let auth) = c.items[0], case .request(let login) = auth.items[0] else {
            Issue.record("estrutura"); return
        }
        #expect(auth.name == "Auth")
        #expect(login.method == .post)
        #expect(login.auth == Auth.none)
        #expect(login.url == "{{baseUrl}}/login")
        #expect(login.headers.count == 2)
        #expect(login.headers[1].enabled == false)
        #expect(login.body == .json("{\"user\":\"{{user}}\"}"))
        #expect(login.testScript.contains("pm.test"))

        guard case .request(let products) = c.items[1] else { Issue.record("produtos"); return }
        #expect(products.url == "{{baseUrl}}/products?page=1")
        #expect(products.auth == .inherit)
        guard case .request(let form) = c.items[2], case .request(let upload) = c.items[3] else { return }
        #expect(form.body == .urlEncoded([KeyValue("a", "1")]) || form.body.kindName == "Form URL-encoded")
        if case .multipart(let fields) = upload.body { #expect(fields.map(\.key) == ["name"]) } else { Issue.record("multipart") }
    }

    @Test func importsEnvironment() throws {
        let data = Data(#"""
        {"name": "Produção", "values": [
          {"key": "baseUrl", "value": "https://api.loja.com", "enabled": true},
          {"key": "token", "value": "abc", "type": "secret", "enabled": true},
          {"key": "old", "value": "1", "enabled": false}
        ], "_postman_variable_scope": "environment"}
        """#.utf8)
        #expect(PostmanImporter.detect(data) == .environment)
        let env = try PostmanImporter.environment(from: data)
        #expect(env.name == "Produção")
        #expect(env.isProduction)
        #expect(env.variables[1].secret)
        #expect(env.activeDictionary == ["baseUrl": "https://api.loja.com", "token": "abc"])
    }

    @Test func detectsKinds() {
        #expect(PostmanImporter.detect(collectionJSON) == .collection)
        #expect(PostmanImporter.detect(Data("[]".utf8)) == .unknown)
        #expect(throws: PostmanImporter.ImportError.notPostmanCollection) { try PostmanImporter.collection(from: Data("{}".utf8)) }
    }
}

@Suite struct CurlTests {
    @Test func chromeCopyAsCurl() throws {
        let text = """
        curl 'https://api.test/v1/orders?limit=5' \\
          -H 'accept: application/json' \\
          -H 'authorization: Bearer eyJabc' \\
          -H 'content-type: application/json' \\
          --data-raw '{"item":"it'\\''s"}' \\
          --compressed
        """
        let p = try CurlImporter.parse(text)
        #expect(p.request.method == .post)
        #expect(p.request.url == "https://api.test/v1/orders?limit=5")
        #expect(p.request.auth == .bearer(token: "eyJabc"))
        #expect(p.request.headers.map(\.key) == ["accept"])
        #expect(p.request.body == .json("{\"item\":\"it's\"}"))
        #expect(p.request.name == "POST /v1/orders")
    }

    @Test func flags() throws {
        var p = try CurlImporter.parse(#"curl -XPUT -u admin:se:nha -k -L "https://a.test/x" -d "a=1&b=2""#)
        #expect(p.request.method == .put)
        #expect(p.request.auth == .basic(username: "admin", password: "se:nha"))
        #expect(p.insecure)
        #expect(p.followRedirects == true)
        #expect(p.request.body == .urlEncoded([KeyValue("a", "1"), KeyValue("b", "2")]) || p.request.body.kindName == "Form URL-encoded")

        p = try CurlImporter.parse("curl -G https://a.test/s --data-urlencode 'q=x y' -I")
        #expect(p.request.method == .head)
        #expect(p.request.url == "https://a.test/s?q=x y")

        p = try CurlImporter.parse("curl https://a.test -F name=x -F 'file=@a.png'")
        #expect(p.request.method == .post)
        if case .multipart(let f) = p.request.body { #expect(f.count == 2) } else { Issue.record("multipart") }

        p = try CurlImporter.parse("curl --request=DELETE --url https://a.test/1 --header='X-A: 1'")
        #expect(p.request.method == .delete)
        #expect(p.request.headers.first?.value == "1")
    }

    @Test func errors() {
        #expect(throws: CurlImporter.ParseError.notCurl) { try CurlImporter.parse("wget x") }
        #expect(throws: CurlImporter.ParseError.unterminatedQuote) { try CurlImporter.parse("curl 'https://a") }
        #expect(throws: CurlImporter.ParseError.noURL) { try CurlImporter.parse("curl -X GET") }
        #expect(CurlImporter.looksLikeCurl("  curl https://x"))
    }
}

@Suite struct ExportTests {
    let request = HTTPRequest(method: .post, url: URL(string: "https://api.test/users")!,
                              headers: [HTTPHeader("Content-Type", "application/json"), HTTPHeader("X-Note", "it's")],
                              body: Data("{\"a\":1}".utf8))

    @Test func curlRoundTrip() throws {
        let code = CodeExporter.curl(request)
        #expect(!code.contains("-X POST"))
        #expect(code.contains("'X-Note: it'\\''s'"))
        let back = try CurlImporter.parse(code)
        #expect(back.request.method == .post)
        #expect(back.request.url == "https://api.test/users")
        #expect(back.request.body == .json("{\"a\":1}"))
        #expect(back.request.headers.contains { $0.key == "X-Note" && $0.value == "it's" })
    }

    @Test func otherLanguages() {
        #expect(CodeExporter.httpie(request).hasPrefix("http --raw '{\"a\":1}' POST https://api.test/users"))
        #expect(CodeExporter.fetch(request).contains("method: \"POST\""))
        #expect(CodeExporter.python(request).contains("requests.request("))
        #expect(CodeExporter.swift(request).contains("request.httpMethod = \"POST\""))
        let get = HTTPRequest(url: URL(string: "https://a.test")!)
        #expect(CodeExporter.curl(get) == "curl https://a.test")
        let del = HTTPRequest(method: .delete, url: URL(string: "https://a.test")!)
        #expect(CodeExporter.curl(del).contains("-X DELETE"))
    }
}

@Suite struct ImportPreviewTests {
    let collection = Data(#"""
    {"info":{"name":"Loja API","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
     "auth":{"type":"bearer","bearer":[{"key":"token","value":"{{token}}"}]},
     "variable":[{"key":"baseUrl","value":"https://x"}],
     "item":[{"name":"Pedidos","item":[
        {"name":"Listar","request":{"method":"GET","url":"{{baseUrl}}/orders"},
         "event":[{"listen":"test","script":{"exec":["pm.test('ok', () => {});","pm.visualizer.set('x')"]}}]}]},
       {"name":"Login","request":{"method":"POST","url":"{{baseUrl}}/login"}}]}
    """#.utf8)
    let environment = Data(#"{"name":"Produção","values":[{"key":"token","value":"","type":"secret"},{"key":"baseUrl","value":"https://x"}]}"#.utf8)

    @Test func summariesAndNotes() throws {
        let col = try #require(ImportPreview.analyze(data: collection, fileName: "Loja API.postman_collection.json").first)
        #expect(col.format == .postmanCollection)
        #expect(col.summary == "Coleção v2.1 · 2 pedidos · 1 pasta · 1 variável · auth Bearer · 1 script")
        let env = try #require(ImportPreview.analyze(data: environment, fileName: "Produção.postman_environment.json").first)
        #expect(env.summary == "Ambiente · 2 variáveis (1 marcada como secreta) · vai entrar com proteção de produção")
        let notes = ImportPreview.notes(for: [col, env]).map(\.text)
        #expect(notes.contains("Scripts pm.test, pm.expect, pm.environment e pm.sendRequest funcionam igual"))
        #expect(notes.contains("1 script usa pm.visualizer — vai ficar guardado, mas não roda"))
        #expect(notes.contains("Valores atuais do Postman não vêm no arquivo; secretas ficam vazias até você preencher"))
    }

    @Test func detectsOtherFormats() {
        #expect(ImportPreview.analyze(data: Data(#"{"openapi":"3.0.0"}"#.utf8), fileName: "api.json").first?.format == .openAPI)
        #expect(ImportPreview.analyze(data: Data(#"{"_type":"export","__export_format":4}"#.utf8), fileName: "i.json").first?.format == .insomnia)
        #expect(ImportPreview.analyze(data: Data("GET https://x".utf8), fileName: "a.http").first?.importable == false)
        #expect(ImportPreview.analyze(data: Data("oi".utf8), fileName: "a.json").first?.problem != nil)
        let curl = ImportPreview.analyze(text: "curl -X POST https://api.test/v1/orders -H 'A: b' -d '{}'")
        #expect(curl?.format == .curl)
        #expect(curl?.summary == "cURL · POST api.test/v1/orders · 1 headers · corpo JSON" || curl?.summary.hasPrefix("cURL · POST api.test/v1/orders") == true)
    }

    @Test func dumpAndNames() throws {
        let dump = Data(#"{"collections":[\#(String(decoding: collection, as: UTF8.self))],"environments":[\#(String(decoding: environment, as: UTF8.self))]}"#.utf8)
        let items = ImportPreview.analyze(data: dump, fileName: "backup.json")
        #expect(items.map(\.format) == [.postmanDump, .postmanDump])
        let allImportable = items.allSatisfy { $0.importable }
        #expect(allImportable)
        #expect(ImportPreview.uniqueName("Loja API", existing: ["loja api", "Loja API (2)"]) == "Loja API (3)")
        #expect(ImportPreview.uniqueName("Nova", existing: ["Loja API"]) == "Nova")
    }
}
