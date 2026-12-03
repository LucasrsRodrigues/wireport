import Foundation
import HTTPCore
import Model

/// Coleção de exemplo da primeira abertura: pedidos reais contra httpbin.org,
/// com auth herdada e uma regra de captura, para mostrar as ideias do app logo de cara.
enum Samples {
    static func starter() -> (Model.Collection, [APIEnvironment]) {
        var get = Request(name: "Pedido simples", method: .get, url: "{{baseUrl}}/get?lang=pt&page=1")
        get.headers = [KeyValue("Accept", "application/json")]

        var login = Request(name: "Login (captura o token)", method: .post, url: "{{baseUrl}}/anything/login")
        login.auth = .none
        login.body = .json("{\n  \"user\": \"{{user}}\",\n  \"token\": \"tok_{{$timestamp}}\"\n}")
        login.captures = [CaptureRule(source: .body, path: "$.json.token", variable: "token")]

        let me = Request(name: "Quem sou eu (Bearer herdado)", method: .get, url: "{{baseUrl}}/bearer")

        var post = Request(name: "Criar pedido", method: .post, url: "{{baseUrl}}/post")
        post.body = .json("{\n  \"item\": \"Caneca\",\n  \"quantidade\": 2,\n  \"presente\": false\n}")

        let status = Request(name: "Erro 404", method: .get, url: "{{baseUrl}}/status/404")
        let redirect = Request(name: "Dois redirecionamentos", method: .get, url: "{{baseUrl}}/redirect/2")
        let image = Request(name: "Imagem (binário)", method: .get, url: "{{baseUrl}}/image/png")

        var auth = Folder(name: "Autenticação", items: [.request(login), .request(me)])
        auth.description = "Rode o Login: a regra Capturar guarda {{token}} no ambiente, e os outros pedidos herdam o Bearer da coleção."

        var collection = Model.Collection(
            name: "Exemplos (httpbin)",
            items: [.request(get), .request(post), .folder(auth),
                    .folder(Folder(name: "Respostas", items: [.request(status), .request(redirect), .request(image)]))],
            auth: .bearer(token: "{{token}}"),
            variables: [KeyValue("user", "marina")]
        )
        // “Quem sou eu” sem token volta 401 → o Login roda, captura {{token}} e o pedido se repete.
        collection.renewRequestID = login.id
        let local = APIEnvironment(name: "httpbin", variables: [EnvVariable("baseUrl", "https://httpbin.org"), EnvVariable("token", "", secret: true)])
        let prod = APIEnvironment(name: "Produção (exemplo)", variables: [EnvVariable("baseUrl", "https://httpbin.org")], isProduction: true)
        return (collection, [local, prod])
    }

    /// Dados das telas do Figma (Loja API) para `swift run Snapshots`.
    static func storeAPI() -> (Model.Collection, [APIEnvironment]) {
        func r(_ name: String, _ m: HTTPMethod, _ url: String) -> Request { Request(name: name, method: m, url: url) }
        var list = r("Listar pedidos", .get, "{{baseUrl}}/v1/orders?status=paid&page=1")
        list.disabledParams = [KeyValue("per_page", "50", enabled: false, description: "máx. 100")]
        list.headers = [KeyValue("Accept", "application/json"), KeyValue("X-Client", "wireport"), KeyValue("X-Trace", "{{traceId}}", enabled: false)]
        var create = r("Criar pedido", .post, "{{baseUrl}}/v1/orders")
        create.body = .json("{\n  \"customer\": \"cus_31A\",\n  \"items\": [{ \"sku\": \"CAN-01\", \"qty\": 2 }]\n}")
        var login = r("Login", .post, "{{baseUrl}}/v1/auth/login")
        login.auth = .none
        login.captures = [CaptureRule(source: .body, path: "$.data.access_token", variable: "token"),
                          CaptureRule(source: .header, path: "X-Request-Id", variable: "lastRequestId", target: .globals)]
        let orders = Folder(name: "Pedidos", items: [.request(list), .request(create), .request(r("Atualizar status", .patch, "{{baseUrl}}/v1/orders/:id")),
                                                    .request(r("Cancelar pedido", .delete, "{{baseUrl}}/v1/orders/:id"))])
        let clients = Folder(name: "Clientes", items: [.request(r("Buscar cliente", .get, "{{baseUrl}}/v1/customers/:id")),
                                                      .request(r("Atualizar cliente", .put, "{{baseUrl}}/v1/customers/:id")),
                                                      .request(r("Endereços", .get, "{{baseUrl}}/v1/customers/:id/addresses"))])
        let auth = Folder(name: "Autenticação", items: [.request(login), .request(r("Renovar token", .post, "{{baseUrl}}/v1/auth/refresh"))])
        var c = Model.Collection(name: "Loja API", items: [.folder(orders), .folder(clients), .folder(auth)],
                                 auth: .bearer(token: "{{token}}"), variables: [KeyValue("version", "v1")])
        c.renewRequestID = login.id
        let staging = APIEnvironment(name: "Staging", variables: [EnvVariable("baseUrl", "https://staging.api.loja.com"),
                                                                     EnvVariable("token", "eyJhbGciOiJIUzI1NiJ9.c3RhZ2luZw", secret: true)])
        let prod = APIEnvironment(name: "Produção", variables: [EnvVariable("baseUrl", "https://api.loja.com"),
                                                                    EnvVariable("token", "", secret: true)], isProduction: true)
        return (c, [APIEnvironment(name: "Local", variables: [EnvVariable("baseUrl", "http://localhost:3000")]), staging, prod])
    }

    static let ordersJSON = """
    {"data":[{"id":"ord_8F2K1","status":"paid","total":249.90,"currency":"BRL","customer":{"id":"cus_31A","name":"Marina Costa"},"items":3,"gift":false,"created_at":"2026-11-30T14:22:05Z"}],"page":1,"per_page":20,"next":"/v1/orders?page=2"}
    """

    static func ordersResponse() -> HTTPResponse {
        var t = Timings()
        t.dns = 0.012; t.tcp = 0.021; t.tls = 0.038; t.ttfb = 0.096; t.total = 0.184
        return HTTPResponse(status: 200, reason: "OK", httpVersion: "HTTP/2", url: URL(string: "https://staging.api.loja.com/v1/orders?status=paid&page=1")!,
                            headers: [HTTPHeader("Content-Type", "application/json; charset=utf-8"), HTTPHeader("Cache-Control", "no-store"),
                                      HTTPHeader("Date", "Wed, 02 Dec 2026 14:22:05 GMT"), HTTPHeader("Server", "cloudflare"),
                                      HTTPHeader("Set-Cookie", "session=s_91ab; Path=/; HttpOnly; Secure"), HTTPHeader("X-Request-Id", "req_7Hq2")],
                            body: Data(ordersJSON.utf8), timings: t, remoteAddress: "104.18.32.7:443", tlsVersion: "TLS 1.3",
                            sentAt: Date(), requestHeaders: [HTTPHeader("Accept", "application/json"), HTTPHeader("Authorization", "Bearer eyJhbGciOiJIUzI1NiJ9…"),
                                                             HTTPHeader("User-Agent", "Wireport/1.0 (macOS)")])
    }
}
