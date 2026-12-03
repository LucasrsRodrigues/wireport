import Foundation

/// De onde veio o valor de uma variável. A ordem dos casos é a prioridade (Figma 02):
/// pedido › pasta › coleção › ambiente › globais.
public enum VariableScope: Int, Comparable, Sendable, CaseIterable, Codable {
    case request, folder, collection, environment, globals, dynamic

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .request: "Pedido"
        case .folder: "Pasta"
        case .collection: "Coleção"
        case .environment: "Ambiente"
        case .globals: "Globais"
        case .dynamic: "Dinâmica"
        }
    }
}

/// Um `{{nome}}` achado num texto, para destacar na barra de URL e nas tabelas.
public struct VariableToken: Hashable, Sendable {
    public var range: Range<String.Index>
    public var name: String
    public var value: String?
    public var scope: VariableScope?
    public var isResolved: Bool { value != nil }
}

/// Resolve `{{NOME}}` olhando os escopos em ordem. `\{{NOME}}` fica literal como `{{NOME}}`.
/// Valores que contêm outras variáveis são resolvidos de novo (até 10 níveis).
public struct VariableResolver: Sendable {
    public struct Layer: Sendable {
        public var scope: VariableScope
        public var values: [String: String]
        public init(_ scope: VariableScope, _ values: [String: String]) { self.scope = scope; self.values = values }
    }

    /// Mais prioritária primeiro. Pastas: a mais interna primeiro.
    public var layers: [Layer]
    /// Para testes: valor fixo de `{{$timestamp}}` etc.
    public var now: @Sendable () -> Date = { Date() }

    public init(layers: [Layer]) {
        self.layers = layers.sorted { $0.scope < $1.scope }
    }

    public static let empty = VariableResolver(layers: [])

    public func lookup(_ name: String) -> (value: String, scope: VariableScope)? {
        let key = name.trimmingCharacters(in: .whitespaces)
        for layer in layers {
            if let v = layer.values[key] { return (v, layer.scope) }
        }
        if let v = dynamic(key) { return (v, .dynamic) }
        return nil
    }

    /// Variáveis dinâmicas do Postman mais usadas.
    private func dynamic(_ name: String) -> String? {
        switch name {
        case "$guid", "$randomUUID": return UUID().uuidString.lowercased()
        case "$timestamp": return String(Int(now().timeIntervalSince1970))
        case "$isoTimestamp": return ISO8601DateFormatter().string(from: now())
        case "$randomInt": return String(Int.random(in: 0...1000))
        default: return nil
        }
    }

    /// Texto final. Variável sem valor fica como está (`{{NOME}}`), como o Postman.
    public func resolve(_ text: String) -> String { resolve(text, depth: 0) }

    private func resolve(_ text: String, depth: Int) -> String {
        guard text.contains("{{") else { return text }
        var out = ""
        var i = text.startIndex
        while i < text.endIndex {
            if text[i] == "\\", text[i...].dropFirst().hasPrefix("{{") {
                // Escape: `\{{` vira `{{` literal, e o `}}` correspondente também passa direto.
                let start = text.index(i, offsetBy: 1)
                if let close = text.range(of: "}}", range: start..<text.endIndex) {
                    out += text[start..<close.upperBound]
                    i = close.upperBound
                } else {
                    out += text[start...]
                    i = text.endIndex
                }
                continue
            }
            if text[i...].hasPrefix("{{"), let close = text.range(of: "}}", range: text.index(i, offsetBy: 2)..<text.endIndex) {
                let name = String(text[text.index(i, offsetBy: 2)..<close.lowerBound])
                if !name.contains("{{"), let found = lookup(name) {
                    out += depth < 10 ? resolve(found.value, depth: depth + 1) : found.value
                } else {
                    out += text[i..<close.upperBound]
                }
                i = close.upperBound
                continue
            }
            out.append(text[i])
            i = text.index(after: i)
        }
        return out
    }

    /// Todos os `{{nome}}` de um texto, com valor e escopo (ou ausente). Ignora os escapados.
    public func tokens(in text: String) -> [VariableToken] {
        var found: [VariableToken] = []
        var i = text.startIndex
        while i < text.endIndex {
            if text[i] == "\\", text[i...].dropFirst().hasPrefix("{{") {
                let start = text.index(i, offsetBy: 1)
                i = text.range(of: "}}", range: start..<text.endIndex)?.upperBound ?? text.endIndex
                continue
            }
            if text[i...].hasPrefix("{{"), let close = text.range(of: "}}", range: text.index(i, offsetBy: 2)..<text.endIndex) {
                let name = String(text[text.index(i, offsetBy: 2)..<close.lowerBound])
                let hit = lookup(name)
                found.append(VariableToken(range: i..<close.upperBound, name: name.trimmingCharacters(in: .whitespaces),
                                           value: hit?.value, scope: hit?.scope))
                i = close.upperBound
                continue
            }
            i = text.index(after: i)
        }
        return found
    }

    /// Nomes usados no texto que não têm valor em nenhum escopo (Figma 07d).
    public func missing(in text: String) -> [String] {
        tokens(in: text).filter { !$0.isResolved }.map(\.name)
    }
}

extension VariableResolver {
    /// Monta as camadas para um pedido dentro da coleção.
    public init(request: Request?, folders: [Folder], collection: Collection?, environment: APIEnvironment?, globals: [KeyValue]) {
        var layers: [Layer] = []
        if let request { layers.append(Layer(.request, request.variables.activeDictionary)) }
        // Pasta mais interna vence: junta de fora para dentro, sobrescrevendo.
        var folderValues: [String: String] = [:]
        for folder in folders { folderValues.merge(folder.variables.activeDictionary) { _, inner in inner } }
        layers.append(Layer(.folder, folderValues))
        if let collection { layers.append(Layer(.collection, collection.variables.activeDictionary)) }
        if let environment { layers.append(Layer(.environment, environment.activeDictionary)) }
        layers.append(Layer(.globals, globals.activeDictionary))
        self.init(layers: layers)
    }
}
