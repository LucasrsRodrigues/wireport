import Foundation

/// Envia um `HTTPRequest` com URLSession. Uma sessão por envio, para que cada pedido tenha
/// suas próprias regras de redirecionamento/SSL e métricas limpas. Cancelar a Task cancela o envio.
public final class HTTPClient: @unchecked Sendable {
    /// Só para testes: URLProtocols falsos.
    private let protocolClasses: [AnyClass]
    private let cookies: HTTPCookieStorage?

    public init(protocolClasses: [AnyClass] = [], cookies: HTTPCookieStorage? = nil) {
        self.protocolClasses = protocolClasses
        self.cookies = cookies
    }

    public func send(_ request: HTTPRequest, options: SendOptions = SendOptions()) async throws -> HTTPResponse {
        let config = URLSessionConfiguration.ephemeral
        if !protocolClasses.isEmpty { config.protocolClasses = protocolClasses }
        // “Sem limite de tempo” do original: o URLSession exige um número, então usamos uma semana.
        config.timeoutIntervalForRequest = options.timeout ?? 7 * 86_400
        config.timeoutIntervalForResource = options.timeout ?? 7 * 86_400
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        if let cookies { config.httpCookieStorage = cookies }

        let delegate = SessionDelegate(options: options)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        for header in request.headers { urlRequest.addValue(header.value, forHTTPHeaderField: header.name) }
        if !request.headers.contains(name: "User-Agent") {
            urlRequest.setValue(options.userAgent, forHTTPHeaderField: "User-Agent")
        }
        urlRequest.httpBody = request.body

        let sentAt = Date()
        let clock = ContinuousClock.now
        do {
            let (data, response) = try await session.data(for: urlRequest)
            let elapsed = ContinuousClock.now - clock
            if let error = delegate.redirectError { throw error }
            guard let http = response as? HTTPURLResponse else {
                throw SendError(stage: .http, message: "A resposta não é HTTP.")
            }
            var headers = http.allHeaderFields.compactMap { key, value -> HTTPHeader? in
                guard let k = key as? String else { return nil }
                return HTTPHeader(k, "\(value)")
            }
            headers.sort { $0.name.lowercased() < $1.name.lowercased() }

            let metrics = delegate.metrics
            var timings = Self.timings(from: metrics)
            timings.total = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            let last = metrics?.transactionMetrics.last
            let sent = delegate.sentHeaders ?? request.headers

            return HTTPResponse(
                status: http.statusCode,
                reason: Rules.reasonPhrase(http.statusCode),
                httpVersion: Self.versionName(last?.networkProtocolName),
                url: http.url ?? request.url,
                headers: headers,
                body: data,
                timings: timings,
                redirects: delegate.hops,
                remoteAddress: last?.remoteAddress,
                tlsVersion: Self.tlsName(last?.negotiatedTLSProtocolVersion),
                sentAt: sentAt,
                requestHeaders: sent
            )
        } catch let error as SendError {
            throw error
        } catch {
            var timings = Self.timings(from: delegate.metrics)
            let elapsed = ContinuousClock.now - clock
            timings.total = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            if let redirect = delegate.redirectError { throw redirect }
            throw Self.map(error, timings: timings)
        }
    }

    // MARK: - Métricas

    static func timings(from metrics: URLSessionTaskMetrics?) -> Timings {
        var t = Timings()
        guard let transactions = metrics?.transactionMetrics, let last = transactions.last else { return t }
        func span(_ a: Date?, _ b: Date?) -> TimeInterval? {
            guard let a, let b else { return nil }
            return max(0, b.timeIntervalSince(a))
        }
        // Depois de redirecionar a conexão costuma ser reaproveitada: DNS/TCP/TLS vêm do salto que abriu a conexão.
        let opener = transactions.last { $0.connectStartDate != nil } ?? last
        t.dns = span(opener.domainLookupStartDate, opener.domainLookupEndDate)
        if let tlsStart = opener.secureConnectionStartDate {
            t.tcp = span(opener.connectStartDate, tlsStart)
            t.tls = span(tlsStart, opener.secureConnectionEndDate)
        } else {
            t.tcp = span(opener.connectStartDate, opener.connectEndDate)
        }
        t.ttfb = span(last.requestStartDate, last.responseStartDate)
        return t
    }

    static func versionName(_ proto: String?) -> String {
        switch proto?.lowercased() {
        case "h2", "h2c": "HTTP/2"
        case "h3": "HTTP/3"
        case "http/1.0": "HTTP/1.0"
        default: "HTTP/1.1"
        }
    }

    static func tlsName(_ v: tls_protocol_version_t?) -> String? {
        guard let v else { return nil }
        switch v {
        case .TLSv13: return "TLS 1.3"
        case .TLSv12: return "TLS 1.2"
        case .TLSv11: return "TLS 1.1"
        case .TLSv10: return "TLS 1.0"
        default: return nil
        }
    }

    static func map(_ error: Error, timings: Timings) -> SendError {
        if error is CancellationError { return SendError(stage: .cancelled, message: "Envio cancelado.", timings: timings) }
        guard let e = error as? URLError else {
            return SendError(stage: .unknown, message: error.localizedDescription, timings: timings)
        }
        switch e.code {
        case .cancelled:
            return SendError(stage: .cancelled, message: "Envio cancelado.", timings: timings)
        case .badURL, .unsupportedURL:
            return SendError(stage: .url, message: "URL inválida.", timings: timings)
        case .cannotFindHost, .dnsLookupFailed:
            return SendError(stage: .dns, message: "Não foi possível encontrar o servidor \(e.failingURL?.host() ?? "").", timings: timings)
        case .cannotConnectToHost:
            return SendError(stage: .tcp, message: "O servidor recusou a conexão.", timings: timings)
        case .notConnectedToInternet:
            return SendError(stage: .tcp, message: "Sem conexão com a internet.", timings: timings)
        case .networkConnectionLost:
            return SendError(stage: .tcp, message: "A conexão caiu no meio do envio.", timings: timings)
        case .timedOut:
            return SendError(stage: .tcp, message: "O servidor não respondeu a tempo.", timings: timings)
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected,
             .clientCertificateRequired:
            return SendError(stage: .tls, message: "O certificado do servidor não é confiável. Você pode desligar a verificação de SSL em Ajustes.", timings: timings)
        case .httpTooManyRedirects:
            return SendError(stage: .http, message: "Redirecionamentos demais.", timings: timings)
        case .badServerResponse:
            return SendError(stage: .http, message: "O servidor mandou uma resposta inválida.", timings: timings)
        default:
            return SendError(stage: .unknown, message: e.localizedDescription, timings: timings)
        }
    }
}

/// Recebe os eventos do URLSession. Chamado em fila própria do URLSession, por isso o lock.
private final class SessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let options: SendOptions
    private let lock = NSLock()
    private var _metrics: URLSessionTaskMetrics?
    private var _hops: [RedirectHop] = []
    private var _redirectError: SendError?
    private var _sentHeaders: [HTTPHeader]?

    init(options: SendOptions) { self.options = options }

    var metrics: URLSessionTaskMetrics? { lock.withLock { _metrics } }
    var hops: [RedirectHop] { lock.withLock { _hops } }
    var redirectError: SendError? { lock.withLock { _redirectError } }
    var sentHeaders: [HTTPHeader]? { lock.withLock { _sentHeaders } }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard options.followRedirects else { completionHandler(nil); return }
        let allowed: Bool = lock.withLock {
            if let from = response.url, let to = request.url {
                _hops.append(RedirectHop(status: response.statusCode, from: from, to: to))
            }
            if _hops.count > options.maxRedirects {
                _redirectError = SendError(stage: .http, message: "Mais de \(options.maxRedirects) redirecionamentos.")
                return false
            }
            return true
        }
        if allowed { completionHandler(request) } else { completionHandler(nil); task.cancel() }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if !options.verifySSL,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let sent = task.currentRequest?.allHTTPHeaderFields.map { dict in
            dict.map { HTTPHeader($0.key, $0.value) }.sorted { $0.name.lowercased() < $1.name.lowercased() }
        }
        lock.withLock {
            _metrics = metrics
            _sentHeaders = sent
        }
    }
}
