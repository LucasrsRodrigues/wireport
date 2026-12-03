import DesignSystem
import HTTPCore
import Model
import SwiftUI

/// Busca rápida ⌘K (Figma 09): pedidos de todas as coleções, histórico e ações.
/// ↑↓ navega, ↩ abre, ⌘↩ abre e envia, ⇥ troca o filtro, esc fecha.
enum PaletteScope: CaseIterable {
    case all, requests, history, actions

    var label: String {
        switch self {
        case .all: "em tudo"
        case .requests: "pedidos"
        case .history: "histórico"
        case .actions: "ações"
        }
    }
}

struct PaletteItem: Identifiable {
    enum Kind { case request, history, action }
    let id: String
    let kind: Kind
    var method: String?
    var icon: String?
    let title: String
    var detail = ""
    var shortcut: String?
    /// Texto onde a busca procura (título + detalhe + URL).
    var haystack: String
    var score = 0
    /// `send`: ⌘↩ (abre e já envia, quando faz sentido).
    let run: @MainActor (_ send: Bool) -> Void
}

@MainActor
enum PaletteIndex {
    static func items(_ app: AppModel, query: String, scope: PaletteScope) -> [PaletteItem] {
        var requests: [PaletteItem] = []
        var history: [PaletteItem] = []
        var actions: [PaletteItem] = []

        if scope == .all || scope == .requests {
            for c in app.collections {
                for (r, folders) in c.allRequests {
                    let path = ([c.name] + folders.map(\.name)).joined(separator: " › ")
                    requests.append(PaletteItem(id: "r\(r.id)", kind: .request, method: r.method.rawValue, title: r.name, detail: path,
                                                haystack: "\(r.name) \(path) \(r.url) \(r.method.rawValue)") { send in
                        app.open(r.id, in: c.id)
                        if send, let tab = app.selectedTab { app.send(tab) }
                    })
                }
            }
        }
        if scope == .all || scope == .history {
            var seen = Set<String>()
            for e in app.history where seen.insert(e.request.method.rawValue + e.resolvedURL).inserted {
                let status = e.status.map { " · \($0)" } ?? " · falhou"
                history.append(PaletteItem(id: "h\(e.id)", kind: .history, method: e.request.method.rawValue,
                                           title: HistoryRow.path(e.resolvedURL) + status,
                                           detail: (e.request.name.isEmpty ? "" : e.request.name + " · ") + Format.ago(e.date),
                                           haystack: "\(e.resolvedURL) \(e.request.name)") { send in
                    var r = e.request
                    r.id = UUID()
                    app.newTab(r)
                    if send, let tab = app.selectedTab { app.send(tab) }
                })
                if history.count >= 50 { break }
            }
        }
        if scope == .all || scope == .actions {
            func action(_ id: String, _ icon: String, _ title: String, detail: String = "", shortcut: String? = nil, _ run: @escaping @MainActor () -> Void) {
                actions.append(PaletteItem(id: "a\(id)", kind: .action, icon: icon, title: title, detail: detail, shortcut: shortcut,
                                           haystack: title + " " + detail) { _ in run() })
            }
            if let tab = app.selectedTab, let cid = tab.collectionID, let c = app.collection(cid) {
                let folder = app.folders(for: tab).last
                action("newHere", "plus", "Novo pedido nesta \(folder == nil ? "coleção" : "pasta")", detail: folder?.name ?? c.name) {
                    app.newRequest(in: cid, folderID: folder?.id)
                }
            }
            action("newTab", "plus.square", "Nova aba", shortcut: "⌘T") { app.newTab() }
            for env in app.environments where env.id != app.activeEnvironmentID {
                action("env\(env.id)", "globe", "Trocar ambiente: \(env.name)", detail: env.isProduction ? "Produção" : "") {
                    app.activeEnvironmentID = env.id
                    app.showToast("Ambiente: \(env.name)")
                }
            }
            if let env = app.activeEnvironment {
                action("editEnv", "slider.horizontal.3", "Editar ambiente \(env.name)…", shortcut: "⇧⌘E") { app.editingEnvironment = env.id }
            }
            action("globals", "globe.americas", "Variáveis globais…") { app.editingGlobals = true }
            if app.selectedTab != nil {
                action("code", "chevron.left.forwardslash.chevron.right", "Gerar código…", shortcut: "⌥⌘C") { app.showCode = true }
                if let tab = app.selectedTab {
                    action("save", "square.and.arrow.down.on.square", "Salvar pedido", shortcut: "⌘S") { app.save(tab) }
                }
            }
            if let tab = app.selectedTab, let cid = tab.collectionID, let c = app.collection(cid) {
                action("run", "play", "Executar coleção \(c.name)…", shortcut: "⇧⌘R") { app.openRunner(cid) }
            }
            action("import", "square.and.arrow.down", "Importar do Postman…", shortcut: "⇧⌘I") { app.importFiles() }
            action("newCollection", "square.stack.3d.up", "Nova coleção") { app.newCollection() }
        }

        let q = query.trimmingCharacters(in: .whitespaces)
        func rank(_ list: [PaletteItem], limit: Int) -> [PaletteItem] {
            if q.isEmpty { return Array(list.prefix(limit)) }
            let scored = list.compactMap { item -> PaletteItem? in
                guard let s = FuzzyMatch.score(q, in: item.haystack) else { return nil }
                var i = item
                // O título vale mais que o resto.
                i.score = s + (FuzzyMatch.score(q, in: item.title) ?? 0)
                return i
            }
            return Array(scored.sorted { $0.score > $1.score }.prefix(limit))
        }
        let single = scope != .all
        return rank(requests, limit: single ? 50 : 8) + rank(history, limit: single ? 50 : 4) + rank(actions, limit: single ? 50 : 6)
    }
}

struct QuickSearch: View {
    @Environment(AppModel.self) private var app
    @State private var selected = 0
    @State private var scope: PaletteScope = .all
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var app = app
        let items = PaletteIndex.items(app, query: app.quickSearchQuery, scope: scope)
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(DS.Label.secondary)
                TextField("Buscar pedidos, histórico e ações", text: $app.quickSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($focused)
                    .onKeyPress(.downArrow) { move(1, items.count); return .handled }
                    .onKeyPress(.upArrow) { move(-1, items.count); return .handled }
                    .onKeyPress(.tab) { cycleScope(); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                    .onKeyPress(.return, phases: .down) { press in
                        run(items, send: press.modifiers.contains(.command))
                        return .handled
                    }
                Button { cycleScope() } label: { Tag(scope.label) }
                    .buttonStyle(.plain).help("Filtrar por tipo (⇥)")
            }
            .padding(.horizontal, DS.Space.l)
            .frame(height: 50)
            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if items.isEmpty {
                            Text("Nada encontrado para “\(app.quickSearchQuery)”.")
                                .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                                .frame(maxWidth: .infinity).padding(.vertical, DS.Space.xl)
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            if i == 0 || items[i - 1].kind != item.kind {
                                Text(Self.header(item.kind))
                                    .font(DS.Font.caption).foregroundStyle(DS.Label.tertiary)
                                    .padding(.horizontal, DS.Space.l).padding(.top, DS.Space.s).padding(.bottom, 4)
                            }
                            PaletteRow(item: item, selected: i == selected)
                                .id(item.id)
                                .onTapGesture { selected = i; run(items, send: false) }
                                .onHover { if $0 { selected = i } }
                        }
                    }
                    .padding(.horizontal, DS.Space.xs)
                    .padding(.bottom, DS.Space.xs)
                }
                .frame(maxHeight: 380)
                .onChange(of: selected) { _, i in
                    if items.indices.contains(i) { proxy.scrollTo(items[i].id) }
                }
            }
            Divider()
            HStack(spacing: DS.Space.m) {
                Text("↑↓ navegar"); Text("↩ abrir"); Text("⌘↩ abrir e enviar"); Text("⇥ filtrar por tipo"); Text("esc fechar")
                Spacer()
            }
            .font(DS.Font.footnote)
            .foregroundStyle(DS.Label.tertiary)
            .padding(.horizontal, DS.Space.l)
            .frame(height: 30)
        }
        .frame(width: 600)
        .background(DS.Background.elevated, in: RoundedRectangle(cornerRadius: DS.Radius.window))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.window).strokeBorder(DS.separator))
        .shadow(color: .black.opacity(0.22), radius: 30, y: 12)
        .onAppear { focused = true; selected = 0 }
        .onChange(of: app.quickSearchQuery) { selected = 0 }
        .onChange(of: scope) { selected = 0 }
        .accessibilityAddTraits(.isModal)
    }

    static func header(_ kind: PaletteItem.Kind) -> String {
        switch kind {
        case .request: "PEDIDOS"
        case .history: "HISTÓRICO"
        case .action: "AÇÕES"
        }
    }

    private func move(_ delta: Int, _ count: Int) {
        guard count > 0 else { return }
        selected = (selected + delta + count) % count
    }

    private func cycleScope() {
        let all = PaletteScope.allCases
        scope = all[(all.firstIndex(of: scope)! + 1) % all.count]
    }

    private func run(_ items: [PaletteItem], send: Bool) {
        guard items.indices.contains(selected) else { return }
        let item = items[selected]
        close()
        item.run(send)
    }

    private func close() {
        app.showQuickSearch = false
        app.quickSearchQuery = ""
    }
}

struct PaletteRow: View {
    let item: PaletteItem
    let selected: Bool

    var body: some View {
        HStack(spacing: DS.Space.m) {
            Group {
                if let method = item.method {
                    MethodBadge(method)
                } else if let icon = item.icon {
                    Image(systemName: icon).foregroundStyle(DS.Label.secondary)
                }
            }
            .frame(width: 44, alignment: .leading)
            Text(item.title).font(DS.Font.bodyEmphasized).lineLimit(1)
            if !item.detail.isEmpty {
                Text(item.detail).font(DS.Font.callout).foregroundStyle(DS.Label.tertiary).lineLimit(1)
            }
            Spacer(minLength: DS.Space.s)
            if selected {
                Text(item.kind == .action ? "↩ executar" : "↩ abrir").font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary)
            } else if let s = item.shortcut {
                Text(s).font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary)
            }
        }
        .padding(.horizontal, DS.Space.m)
        .frame(height: 32)
        .background(selected ? AnyShapeStyle(DS.accentSoft) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: DS.Radius.m))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
