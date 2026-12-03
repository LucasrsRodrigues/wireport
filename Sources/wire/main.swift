import Foundation
import HTTPCore
import Importers
import Model

// wire — linha de comando do Wireport (Onda 0). Usa o mesmo núcleo do app.
//
//   wire GET https://httpbin.org/get Accept:application/json
//   wire POST https://httpbin.org/post --json '{"a":1}'
//   wire curl "curl -X POST https://... -d 'x=1'"
//   wire import colecao.postman_collection.json
//   wire run colecao.json [--env ambiente.json]    envia todos os pedidos, roda as capturas
//   wire code curl|httpie|fetch|python|swift GET https://...

let usage = """
uso:
  wire <MÉTODO> <url> [Nome:valor ...] [--json '<corpo>'] [-k] [--no-follow] [-v]
  wire curl '<comando curl>'
  wire import <arquivo.json>
  wire run <coleção.json> [--env <ambiente.json>]
  wire code <curl|httpie|fetch|python|swift> <MÉTODO> <url> [Nome:valor ...]
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func printResponse(_ r: HTTPResponse, verbose: Bool) {
    print("\(r.httpVersion) \(r.status) \(r.reason)  ·  \(Format.duration(r.timings.total))  ·  \(Format.size(r.size))")
    if verbose {
        var steps: [String] = []
        if let d = r.timings.dns { steps.append("DNS \(Format.duration(d))") }
        if let t = r.timings.tcp { steps.append("TCP \(Format.duration(t))") }
        if let t = r.timings.tls { steps.append("TLS \(Format.duration(t))") }
        if let t = r.timings.ttfb { steps.append("TTFB \(Format.duration(t))") }
        if !steps.isEmpty { print(steps.joined(separator: "  ")) }
        if let ip = r.remoteAddress { print("IP \(ip)\(r.tlsVersion.map { "  ·  \($0)" } ?? "")") }
        for hop in r.redirects { print("↪ \(hop.status) \(hop.from.absoluteString) → \(hop.to.absoluteString)") }
        for h in r.headers { print("\(h.name): \(h.value)") }
        print("")
    }
    switch Rules.preview(r.body) {
    case .tooLarge: print("(corpo grande demais para mostrar: \(Format.size(r.body.count)))")
    case .binary: print("(corpo binário: \(r.contentType ?? "?"), \(Format.size(r.body.count)))")
    case .text(let text):
        if let obj = try? JSONSerialization.jsonObject(with: r.body, options: [.fragmentsAllowed]),
           let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .withoutEscapingSlashes, .fragmentsAllowed]) {
            print(String(decoding: pretty, as: UTF8.self))
        } else {
            print(text)
        }
    }
}

func send(_ request: Request, options: SendOptions, resolver: VariableResolver = .empty,
          folders: [Folder] = [], collection: Collection? = nil, verbose: Bool) async -> HTTPResponse? {
    do {
        let http = try RequestBuilder.build(request, folders: folders, collection: collection, resolver: resolver)
        let response = try await HTTPClient().send(http, options: options)
        printResponse(response, verbose: verbose)
        return response
    } catch let e as SendError {
        print("✕ falhou em \(e.stage.rawValue.uppercased()): \(e.message)")
    } catch {
        print("✕ \(error.localizedDescription)")
    }
    return nil
}

/// `Nome:valor` → header; `--json x` → corpo JSON.
func parseRequest(_ args: [String]) -> (Request, SendOptions, Bool) {
    guard args.count >= 2 else { fail(usage) }
    var r = Request(name: "", method: HTTPMethod(args[0]), url: args[1])
    var options = SendOptions()
    var verbose = false
    var i = 2
    while i < args.count {
        let a = args[i]
        switch a {
        case "--json":
            i += 1
            guard i < args.count else { fail("--json precisa de um corpo") }
            r.body = .json(args[i])
        case "-k", "--insecure": options.verifySSL = false
        case "--no-follow": options.followRedirects = false
        case "-v", "--verbose": verbose = true
        default:
            if let colon = a.firstIndex(of: ":") {
                r.headers.append(KeyValue(String(a[..<colon]), String(a[a.index(after: colon)...])))
            } else {
                fail("argumento desconhecido: \(a)")
            }
        }
        i += 1
    }
    return (r, options, verbose)
}

func readFile(_ path: String) -> Data {
    guard let data = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath) else { fail("não consegui ler \(path)") }
    return data
}

func printTree(_ items: [Item], indent: String = "  ") {
    for item in items {
        switch item {
        case .folder(let f):
            print("\(indent)▸ \(f.name)\(f.auth != .inherit ? "  [auth: \(f.auth.kindName)]" : "")")
            printTree(f.items, indent: indent + "  ")
        case .request(let r):
            let method = r.method.shortName.padding(toLength: 6, withPad: " ", startingAt: 0)
            print("\(indent)\(method) \(r.name)  \(r.url)")
        }
    }
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage) }

switch command.lowercased() {
case "curl":
    guard args.count >= 2 else { fail(usage) }
    let text = args.count == 2 ? args[1] : "curl " + args.dropFirst().joined(separator: " ")
    do {
        let parsed = try CurlImporter.parse(text.lowercased().hasPrefix("curl") ? text : "curl " + text)
        var options = SendOptions()
        options.verifySSL = !parsed.insecure
        print("→ \(parsed.request.method) \(parsed.request.url)")
        _ = await send(parsed.request, options: options, verbose: true)
    } catch {
        fail(error.localizedDescription)
    }

case "import":
    guard args.count >= 2 else { fail(usage) }
    let data = readFile(args[1])
    switch PostmanImporter.detect(data) {
    case .collection:
        do {
            let (c, report) = try PostmanImporter.collection(from: data)
            print("Coleção “\(c.name)”: \(report.requests) pedidos, \(report.folders) pastas, \(report.scripts) scripts")
            if c.auth != .none { print("  auth da coleção: \(c.auth.kindName)") }
            if !c.variables.isEmpty { print("  variáveis: " + c.variables.map(\.key).joined(separator: ", ")) }
            printTree(c.items)
            for w in report.warnings { print("⚠︎ \(w)") }
        } catch { fail(error.localizedDescription) }
    case .environment:
        do {
            let env = try PostmanImporter.environment(from: data)
            print("Ambiente “\(env.name)”\(env.isProduction ? " (Produção)" : ""): \(env.variables.count) variáveis")
            for v in env.variables { print("  \(v.key) = \(v.secret ? "••••••" : v.initialValue)") }
        } catch { fail(error.localizedDescription) }
    case .unknown:
        fail("formato não reconhecido (esperava coleção ou ambiente do Postman)")
    }

case "run":
    guard args.count >= 2 else { fail(usage) }
    var collection: Collection
    do { collection = try PostmanImporter.collection(from: readFile(args[1])).0 } catch { fail(error.localizedDescription) }
    var environment: APIEnvironment?
    if let i = args.firstIndex(of: "--env"), i + 1 < args.count {
        do { environment = try PostmanImporter.environment(from: readFile(args[i + 1])) } catch { fail(error.localizedDescription) }
    }
    var passed = 0, failed = 0
    for (request, folders) in collection.allRequests {
        let resolver = VariableResolver(request: request, folders: folders, collection: collection, environment: environment, globals: [])
        print("\n━━ \(request.method) \(request.name)")
        if let response = await send(request, options: SendOptions(), resolver: resolver, folders: folders, collection: collection, verbose: false) {
            response.statusClass == .success ? (passed += 1) : (failed += 1)
            for result in CaptureEngine.run(request.captures, on: response) {
                if let value = result.value {
                    print("  ⤷ {{\(result.rule.variable)}} ← \(value.prefix(40))")
                    switch result.rule.target {
                    case .environment: environment?.set(result.rule.variable, value)
                    case .collection: collection.variables.set(result.rule.variable, value)
                    case .globals: break
                    }
                }
            }
        } else {
            failed += 1
        }
    }
    print("\n\(passed) ok, \(failed) com erro")

case "code":
    guard args.count >= 4, let lang = CodeExporter.Language.allCases.first(where: { $0.rawValue.lowercased().hasPrefix(args[1].lowercased()) }) else {
        fail(usage)
    }
    let (r, _, _) = parseRequest(Array(args.dropFirst(2)))
    do { print(CodeExporter.code(try RequestBuilder.build(r, resolver: .empty), language: lang)) } catch { fail(error.localizedDescription) }

default:
    let (r, options, verbose) = parseRequest(args)
    let response = await send(r, options: options, verbose: verbose)
    exit(response == nil ? 1 : 0)
}
