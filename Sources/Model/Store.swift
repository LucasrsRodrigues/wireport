import Foundation
import HTTPCore
import Security

/// Um envio no Histórico (barra lateral). Guarda o pedido como foi e um resumo da resposta.
public struct HistoryEntry: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var date: Date
    public var request: Request
    public var resolvedURL: String
    public var status: Int?
    public var duration: TimeInterval?
    public var size: Int?
    public var error: String?

    public init(date: Date = Date(), request: Request, resolvedURL: String, status: Int?, duration: TimeInterval?, size: Int?, error: String?) {
        self.date = date
        self.request = request
        self.resolvedURL = resolvedURL
        self.status = status
        self.duration = duration
        self.size = size
        self.error = error
    }
}

/// Tudo que fica salvo. Coleções em arquivos separados (legíveis, bons para git),
/// ambientes num arquivo, globais e histórico em outros. Secretas no Keychain.
///
///     ~/Library/Application Support/Wireport/
///       collections/<uuid>.json
///       environments.json   globals.json   history.json   state.json
public struct WorkspaceStore: Sendable {
    public let root: URL
    public var keychain: SecretStore

    public init(root: URL = WorkspaceStore.defaultRoot, keychain: SecretStore = KeychainSecretStore()) {
        self.root = root
        self.keychain = keychain
    }

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wireport", isDirectory: true)
    }

    private var collectionsDir: URL { root.appendingPathComponent("collections", isDirectory: true) }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(value).write(to: url, options: .atomic)
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    // MARK: Coleções

    public func loadCollections() -> [Collection] {
        let files = (try? FileManager.default.contentsOfDirectory(at: collectionsDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { read(Collection.self, from: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func save(_ collection: Collection) throws {
        try write(collection, to: collectionsDir.appendingPathComponent("\(collection.id.uuidString).json"))
    }

    public func delete(collection id: UUID) {
        try? FileManager.default.removeItem(at: collectionsDir.appendingPathComponent("\(id.uuidString).json"))
    }

    // MARK: Ambientes (valor atual das secretas vai para o Keychain, nunca para o JSON)

    public func loadEnvironments() -> [APIEnvironment] {
        var envs = read([APIEnvironment].self, from: root.appendingPathComponent("environments.json")) ?? []
        for e in envs.indices {
            for v in envs[e].variables.indices where envs[e].variables[v].secret {
                envs[e].variables[v].currentValue = keychain.get(account: secretAccount(envs[e].id, envs[e].variables[v].id)) ?? ""
            }
        }
        return envs
    }

    public func save(environments: [APIEnvironment]) throws {
        var stripped = environments
        for e in stripped.indices {
            for v in stripped[e].variables.indices where stripped[e].variables[v].secret {
                let account = secretAccount(stripped[e].id, stripped[e].variables[v].id)
                keychain.set(stripped[e].variables[v].currentValue, account: account)
                stripped[e].variables[v].currentValue = ""
            }
        }
        try write(stripped, to: root.appendingPathComponent("environments.json"))
    }

    private func secretAccount(_ env: UUID, _ variable: UUID) -> String { "\(env.uuidString)/\(variable.uuidString)" }

    // MARK: Globais, histórico, estado da janela

    public func loadGlobals() -> [KeyValue] { read([KeyValue].self, from: root.appendingPathComponent("globals.json")) ?? [] }
    public func save(globals: [KeyValue]) throws { try write(globals, to: root.appendingPathComponent("globals.json")) }

    public static let historyLimit = 500
    public func loadHistory() -> [HistoryEntry] { read([HistoryEntry].self, from: root.appendingPathComponent("history.json")) ?? [] }
    public func save(history: [HistoryEntry]) throws {
        try write(Array(history.prefix(Self.historyLimit)), to: root.appendingPathComponent("history.json"))
    }

    public func loadState<T: Decodable>(_ type: T.Type) -> T? { read(type, from: root.appendingPathComponent("state.json")) }
    public func save<T: Encodable>(state: T) throws { try write(state, to: root.appendingPathComponent("state.json")) }
}

/// Onde ficam valores secretos. O app usa o Keychain; os testes usam memória.
public protocol SecretStore: Sendable {
    func get(account: String) -> String?
    func set(_ value: String, account: String)
    func delete(account: String)
}

public struct KeychainSecretStore: SecretStore {
    public let service: String
    public init(service: String = "app.wireport.secrets") { self.service = service }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func get(account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public func set(_ value: String, account: String) {
        if value.isEmpty { delete(account: account); return }
        let data = Data(value.utf8)
        let status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(account)
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(q as CFDictionary, nil)
        }
    }

    public func delete(account: String) { SecItemDelete(query(account) as CFDictionary) }
}

public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    public init() {}
    public func get(account: String) -> String? { lock.withLock { values[account] } }
    public func set(_ value: String, account: String) { lock.withLock { values[account] = value } }
    public func delete(account: String) { lock.withLock { values[account] = nil } }
}
