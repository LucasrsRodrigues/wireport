import Foundation
import Testing
@testable import HTTPCore

@Suite struct RulesTests {
    @Test func responseSizeFollowsOriginalFormula() {
        // "HTTP/1.1 200 OK\r\n" = 17; "Content-Type" + "text/plain" + 4 = 26; corpo 5; +2.
        let size = Rules.responseSize(status: 200, reason: "OK", headers: [HTTPHeader("Content-Type", "text/plain")], bodyCount: 5)
        #expect(size == 17 + 26 + 5 + 2)
    }

    @Test func binaryDetection() {
        #expect(Rules.isBinary(Data([0x89, 0x50, 0x00, 0x47])))
        #expect(!Rules.isBinary(Data("{\"a\":1}".utf8)))
        // Zero depois dos primeiros 1024 bytes não conta.
        #expect(!Rules.isBinary(Data(repeating: 0x41, count: 1024) + Data([0])))
    }

    @Test func previewLimit() {
        #expect(Rules.preview(Data(count: Rules.previewLimit + 1)) == .tooLarge)
        #expect(Rules.preview(Data("oi".utf8)) == .text("oi"))
    }

    @Test func statusClasses() {
        #expect(StatusClass(101) == .informational)
        #expect(StatusClass(204) == .success)
        #expect(StatusClass(304) == .redirect)
        #expect(StatusClass(404) == .clientError)
        #expect(StatusClass(503) == .serverError)
        #expect(Rules.reasonPhrase(418) == "I'm a teapot")
    }

    @Test func sizeFormat() {
        #expect(Format.size(512) == "512 B")
        #expect(Format.size(1229) == "1,2 KB")
        #expect(Format.size(20 * 1024) == "20 KB")
        #expect(Format.size(Int(2.5 * 1024 * 1024)) == "2,5 MB")
    }

    @Test func durationFormat() {
        #expect(Format.duration(0.184) == "184 ms")
        #expect(Format.duration(1.234) == "1,2 s")
        #expect(Format.duration(2) == "2 s")
        #expect(Format.duration(63.4) == "1 min 3,4 s")
        #expect(Format.duration(3720) == "1 h 2 min")
    }

    @Test func agoFormat() {
        let now = Date()
        #expect(Format.ago(now.addingTimeInterval(-5), now: now) == "agora")
        #expect(Format.ago(now.addingTimeInterval(-240), now: now) == "há 4 min")
        #expect(Format.ago(now.addingTimeInterval(-7200), now: now) == "há 2 h")
        #expect(Format.ago(now.addingTimeInterval(-3 * 86_400), now: now) == "há 3 d")
    }

    @Test func methodNames() {
        #expect(HTTPMethod("delete") == .delete)
        #expect(HTTPMethod.delete.shortName == "DEL")
        #expect(HTTPMethod("PURGE") == .custom("PURGE"))
        #expect(HTTPMethod.get.isMutating == false)
        #expect(HTTPMethod.post.isMutating)
    }
}

/// URLProtocol falso: responde pelo caminho da URL.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let status = Int(url.lastPathComponent) ?? 200
        let headers = ["Content-Type": "application/json", "X-Echo-Method": request.httpMethod ?? "",
                       "X-Echo-Agent": request.value(forHTTPHeaderField: "User-Agent") ?? ""]
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{\"ok\":true}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite struct ClientTests {
    @Test func sendsAndParsesResponse() async throws {
        let client = HTTPClient(protocolClasses: [StubProtocol.self])
        let r = try await client.send(HTTPRequest(method: .patch, url: URL(string: "https://example.test/x/201")!))
        #expect(r.status == 201)
        #expect(r.reason == "Created")
        #expect(r.headers["x-echo-method"] == "PATCH")
        #expect(r.headers["X-Echo-Agent"] == "Wireport/1.0 (macOS)")
        #expect(String(decoding: r.body, as: UTF8.self) == "{\"ok\":true}")
        #expect(r.timings.total > 0)
    }

    @Test func customUserAgentWins() async throws {
        let client = HTTPClient(protocolClasses: [StubProtocol.self])
        let r = try await client.send(HTTPRequest(url: URL(string: "https://example.test/200")!, headers: [HTTPHeader("User-Agent", "eu")]))
        #expect(r.headers["X-Echo-Agent"] == "eu")
    }

    @Test func mapsURLErrors() {
        #expect(HTTPClient.map(URLError(.cannotFindHost), timings: Timings()).stage == .dns)
        #expect(HTTPClient.map(URLError(.serverCertificateUntrusted), timings: Timings()).stage == .tls)
        #expect(HTTPClient.map(URLError(.cancelled), timings: Timings()).stage == .cancelled)
        #expect(HTTPClient.versionName("h2") == "HTTP/2")
    }
}
