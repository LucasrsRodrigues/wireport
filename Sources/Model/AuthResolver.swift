import Foundation

/// Sobe a cadeia pedido → pasta (mais interna primeiro) → coleção até achar uma auth que não seja “Herdar”.
public enum AuthResolver {
    public enum Source: Hashable, Sendable {
        case request
        case folder(UUID, name: String)
        case collection
    }

    public static func resolve(request: Request, folders: [Folder], collection: Collection?) -> (auth: Auth, source: Source) {
        if request.auth != .inherit { return (request.auth, .request) }
        for folder in folders.reversed() where folder.auth != .inherit {
            return (folder.auth, .folder(folder.id, name: folder.name))
        }
        let root = collection?.auth ?? .none
        return (root == .inherit ? .none : root, .collection)
    }

    /// Texto do rótulo “Herdando de …” (Figma 03).
    public static func label(_ source: Source, collection: Collection?) -> String {
        switch source {
        case .request: "Definida neste pedido"
        case .folder(_, let name): "Herdando da pasta \(name)"
        case .collection: "Herdando da coleção \(collection?.name ?? "")"
        }
    }
}
