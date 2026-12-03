import Foundation

/// Acha o caminho JSON de um ponto do texto (clique direito num valor, Figma 11).
/// Lê o texto como está (Pretty ou Raw), sem reformatar: o intervalo devolvido é o do texto mostrado.
public enum JSONLocator {
    public struct Hit: Equatable, Sendable {
        public var segments: [JSONPath.Segment]
        /// Intervalo do valor no texto (UTF-16, para NSTextView).
        public var range: NSRange
        public var path: String { JSONPath.format(segments) }
    }

    private enum Container {
        case object(key: String?, expectingKey: Bool, start: Int, isTarget: Bool)
        case array(index: Int, start: Int, isTarget: Bool)
    }

    /// Valor sob `offset`. Clicar numa chave devolve o valor dela; clicar em `{`/`[` devolve o objeto/lista inteiro.
    public static func locate(in text: String, at offset: Int) -> Hit? {
        let u = Array(text.utf16)
        guard offset >= 0, offset < u.count else { return nil }
        var stack: [Container] = []
        var targetNext = false
        var i = 0

        func path() -> [JSONPath.Segment] {
            stack.compactMap {
                switch $0 {
                case .object(let key, _, _, _): key.map { .key($0) }
                case .array(let index, _, _): .index(index)
                }
            }
        }
        func isDelimiter(_ c: UInt16) -> Bool {
            c == 0x2C || c == 0x7D || c == 0x5D || c == 0x3A || c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09
        }

        while i < u.count {
            let c = u[i]
            switch c {
            case 0x20, 0x0A, 0x0D, 0x09:
                i += 1
            case 0x3A: // :
                if case .object(let k, _, let s, let t) = stack.last { stack[stack.count - 1] = .object(key: k, expectingKey: false, start: s, isTarget: t) }
                i += 1
            case 0x2C: // ,
                switch stack.last {
                case .object(_, _, let s, let t): stack[stack.count - 1] = .object(key: nil, expectingKey: true, start: s, isTarget: t)
                case .array(let n, let s, let t): stack[stack.count - 1] = .array(index: n + 1, start: s, isTarget: t)
                case nil: break
                }
                i += 1
            case 0x7B, 0x5B: // { [
                let target = targetNext || i == offset
                targetNext = false
                stack.append(c == 0x7B ? .object(key: nil, expectingKey: true, start: i, isTarget: target)
                                       : .array(index: 0, start: i, isTarget: target))
                i += 1
            case 0x7D, 0x5D: // } ]
                guard let top = stack.popLast() else { return nil }
                let (start, target): (Int, Bool) = switch top {
                case .object(_, _, let s, let t): (s, t)
                case .array(_, let s, let t): (s, t)
                }
                if target || i == offset { return Hit(segments: path(), range: NSRange(location: start, length: i + 1 - start)) }
                i += 1
            case 0x22: // "
                let start = i
                i += 1
                while i < u.count, u[i] != 0x22 { i += u[i] == 0x5C ? 2 : 1 }
                let end = min(i + 1, u.count)
                i = end
                let range = NSRange(location: start, length: end - start)
                if case .object(_, true, let s, let t) = stack.last {
                    let raw = String(utf16CodeUnits: Array(u[start..<end]), count: end - start)
                    let key = (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)) as? String
                        ?? String(raw.dropFirst().dropLast())
                    stack[stack.count - 1] = .object(key: key, expectingKey: false, start: s, isTarget: t)
                    if NSLocationInRange(offset, range) { targetNext = true }
                } else if targetNext || NSLocationInRange(offset, range) {
                    return Hit(segments: path(), range: range)
                }
            default: // número, true, false, null
                let start = i
                while i < u.count, !isDelimiter(u[i]) { i += 1 }
                if i == start { i += 1; continue }
                let range = NSRange(location: start, length: i - start)
                if targetNext || NSLocationInRange(offset, range) { return Hit(segments: path(), range: range) }
            }
        }
        return nil
    }
}

extension JSONPath {
    /// `$.user.id`, `$.items[0]`, `$['x-request-id']`.
    public static func format(_ segments: [Segment]) -> String {
        var out = "$"
        for seg in segments {
            switch seg {
            case .index(let n): out += "[\(n)]"
            case .key(let k):
                if isIdentifier(k) { out += "." + k } else { out += "['\(k)']" }
            }
        }
        return out
    }

    /// Acesso em JavaScript (para `pm.test`): `.user.id`, `["x-y"]`, `[0]`.
    public static func jsAccessor(_ segments: [Segment]) -> String {
        segments.map {
            switch $0 {
            case .index(let n): "[\(n)]"
            case .key(let k): isIdentifier(k) ? "." + k : "[\(jsString(k))]"
            }
        }.joined()
    }

    /// Literal JS/JSON de um valor (string com aspas, objeto como JSON).
    public static func literal(_ value: Any) -> String {
        if let s = value as? String { return jsString(s) }
        return stringify(value)
    }

    static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func isIdentifier(_ k: String) -> Bool {
        guard let first = k.unicodeScalars.first, CharacterSet.letters.union(["_", "$"]).contains(first) else { return false }
        return k.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.union(["_", "$"]).contains($0) && $0.isASCII }
    }
}

public enum VariableName {
    /// Nome sugerido a partir do caminho: `$.access_token` → `accessToken`, `$.user.id` → `userId`.
    public static func suggest(for segments: [JSONPath.Segment]) -> String {
        let keys = segments.compactMap { if case .key(let k) = $0 { k } else { nil } }
        guard let last = keys.last else { return "valor" }
        var name = camel(last)
        if ["id", "uuid", "key", "name"].contains(name.lowercased()), keys.count >= 2 {
            var parent = camel(keys[keys.count - 2])
            if parent.hasSuffix("s"), parent.count > 3 { parent.removeLast() }
            name = parent + name.prefix(1).uppercased() + name.dropFirst().lowercased()
        }
        return name.isEmpty ? "valor" : name
    }

    static func camel(_ s: String) -> String {
        let parts = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let first = parts.first else { return "" }
        return first.prefix(1).lowercased() + first.dropFirst() + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    /// Nome aceito em `{{…}}`: sem espaço nem chaves.
    public static func isValid(_ s: String) -> Bool {
        !s.isEmpty && !s.contains(where: { $0.isWhitespace || $0 == "{" || $0 == "}" })
    }
}
