import Foundation
import HTTPCore

/// JSONPath simples: `$.data.token`, `data.items[0].id`, `$['x-y'].z`, `$.list[-1]`.
/// Cobre o que as regras de captura precisam; filtros e `..` ficam para depois.
public enum JSONPath {
    public enum Segment: Equatable, Sendable { case key(String), index(Int) }

    public enum PathError: Error, Equatable { case syntax(String) }

    public static func parse(_ path: String) throws -> [Segment] {
        var s = Substring(path.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("$") { s = s.dropFirst() }
        var out: [Segment] = []
        while !s.isEmpty {
            if s.hasPrefix(".") {
                s = s.dropFirst()
                let name = s.prefix { $0 != "." && $0 != "[" }
                guard !name.isEmpty else { throw PathError.syntax(path) }
                out.append(.key(String(name)))
                s = s.dropFirst(name.count)
            } else if s.hasPrefix("[") {
                s = s.dropFirst()
                if s.hasPrefix("'") || s.hasPrefix("\"") {
                    let quote = s.first!
                    s = s.dropFirst()
                    guard let end = s.firstIndex(of: quote) else { throw PathError.syntax(path) }
                    out.append(.key(String(s[..<end])))
                    s = s[s.index(after: end)...]
                    guard s.hasPrefix("]") else { throw PathError.syntax(path) }
                    s = s.dropFirst()
                } else {
                    guard let end = s.firstIndex(of: "]"), let n = Int(s[..<end].trimmingCharacters(in: .whitespaces)) else {
                        throw PathError.syntax(path)
                    }
                    out.append(.index(n))
                    s = s[s.index(after: end)...]
                }
            } else if out.isEmpty {
                // Sem `$.` no começo: `data.token`.
                let name = s.prefix { $0 != "." && $0 != "[" }
                out.append(.key(String(name)))
                s = s.dropFirst(name.count)
            } else {
                throw PathError.syntax(path)
            }
        }
        return out
    }

    /// Valor no caminho, ou `nil` se não existir.
    public static func value(at path: String, in json: Any) -> Any? {
        guard let segments = try? parse(path) else { return nil }
        var current: Any = json
        for seg in segments {
            switch seg {
            case .key(let k):
                guard let dict = current as? [String: Any], let next = dict[k] else { return nil }
                current = next
            case .index(let i):
                guard let arr = current as? [Any] else { return nil }
                let idx = i < 0 ? arr.count + i : i
                guard arr.indices.contains(idx) else { return nil }
                current = arr[idx]
            }
        }
        return current
    }

    /// Texto para gravar numa variável: string sem aspas, número/bool como texto, objeto/lista como JSON.
    public static func stringify(_ value: Any) -> String {
        switch value {
        case let s as String: return s
        case is NSNull: return "null"
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        default:
            if JSONSerialization.isValidJSONObject(value),
               let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) {
                return String(decoding: data, as: UTF8.self)
            }
            return "\(value)"
        }
    }
}

/// Resultado de uma regra (mostrado na aba Capturar e no rodapé: “token ← eyJhb…”).
public struct CaptureResult: Hashable, Sendable {
    public var rule: CaptureRule
    public var value: String?
    public var skipped: Bool
    public var error: String?
}

public enum CaptureEngine {
    /// Roda as regras ligadas contra a resposta. Não grava nada: quem chama decide onde salvar.
    public static func run(_ rules: [CaptureRule], on response: HTTPResponse) -> [CaptureResult] {
        lazy var json: Any? = try? JSONSerialization.jsonObject(with: response.body, options: [.fragmentsAllowed])
        var out: [CaptureResult] = []
        for rule in rules where rule.enabled && !rule.variable.isEmpty {
            if rule.onlyOnSuccess && response.statusClass != .success {
                out.append(CaptureResult(rule: rule, value: nil, skipped: true, error: "Ignorada: status \(response.status)"))
                continue
            }
            switch rule.source {
            case .body:
                guard let json else {
                    out.append(CaptureResult(rule: rule, value: nil, skipped: false, error: "O corpo não é JSON."))
                    continue
                }
                if let v = JSONPath.value(at: rule.path, in: json) {
                    out.append(CaptureResult(rule: rule, value: JSONPath.stringify(v), skipped: false, error: nil))
                } else {
                    out.append(CaptureResult(rule: rule, value: nil, skipped: false, error: "\(rule.path) não existe na resposta."))
                }
            case .header:
                if let v = response.headers[rule.path] {
                    out.append(CaptureResult(rule: rule, value: v, skipped: false, error: nil))
                } else {
                    out.append(CaptureResult(rule: rule, value: nil, skipped: false, error: "Header \(rule.path) não veio."))
                }
            case .cookie:
                if let v = cookie(named: rule.path, in: response.headers) {
                    out.append(CaptureResult(rule: rule, value: v, skipped: false, error: nil))
                } else {
                    out.append(CaptureResult(rule: rule, value: nil, skipped: false, error: "Cookie \(rule.path) não veio."))
                }
            case .status:
                out.append(CaptureResult(rule: rule, value: String(response.status), skipped: false, error: nil))
            case .time:
                out.append(CaptureResult(rule: rule, value: String(Int((response.timings.total * 1000).rounded())), skipped: false, error: nil))
            }
        }
        return out
    }

    static func cookie(named name: String, in headers: [HTTPHeader]) -> String? {
        // allHeaderFields junta vários Set-Cookie com vírgula; separa pelo começo de cada “nome=”.
        for h in headers where h.name.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
            for part in h.value.components(separatedBy: CharacterSet(charactersIn: ",;")) {
                let kv = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
                if kv.count == 2, kv[0] == name { return String(kv[1]) }
            }
        }
        return nil
    }
}
