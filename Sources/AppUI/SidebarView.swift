import DesignSystem
import HTTPCore
import Model
import SwiftUI

/// Barra lateral (Figma 07 “App Sidebar”): Coleções | Ambientes | Histórico, filtro, árvore, Importar.
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    let toggleSidebar: () -> Void

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            // Linha dos botões da janela (fica sob o semáforo).
            HStack {
                Spacer()
                IconButton("sidebar.left", help: "Ocultar barra lateral (⌃⌘S)", action: toggleSidebar)
            }
            .padding(.leading, 80)
            .padding(.trailing, DS.Space.s)
            .frame(height: 52)
            .gesture(WindowDragGesture())

            Picker("Seção", selection: $app.sidebarSection) {
                Text("Coleções").tag(SidebarSection.collections)
                Text("Ambientes").tag(SidebarSection.environments)
                Text("Histórico").tag(SidebarSection.history)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, DS.Space.m)

            HStack(spacing: DS.Space.xs) {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease").foregroundStyle(DS.Label.tertiary).font(.system(size: 11))
                    TextField("Filtrar", text: $app.sidebarFilter).textFieldStyle(.plain).font(DS.Font.body)
                    if !app.sidebarFilter.isEmpty {
                        Button { app.sidebarFilter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(DS.Label.tertiary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(DS.Fill.secondary, in: RoundedRectangle(cornerRadius: DS.Radius.m))
                Menu {
                    Button("Nova coleção") { app.newCollection() }
                    Button("Nova aba") { app.newTab() }
                    Button("Novo ambiente") { app.newEnvironment() }
                    Divider()
                    Button("Importar…") { app.importFiles() }
                } label: {
                    Image(systemName: "plus").frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Novo")
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.top, DS.Space.s)
            .padding(.bottom, DS.Space.xs)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    switch app.sidebarSection {
                    case .collections: CollectionsList()
                    case .environments: EnvironmentsList()
                    case .history: HistoryList()
                    }
                }
                .padding(.horizontal, DS.Space.s)
                .padding(.vertical, DS.Space.xs)
            }

            Divider()
            Button { app.importFiles() } label: {
                HStack {
                    Image(systemName: "square.and.arrow.down")
                    Text("Importar…")
                    Spacer()
                    Text("⇧⌘I").font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary)
                }
                .font(DS.Font.callout)
                .foregroundStyle(DS.Label.secondary)
                .padding(.horizontal, DS.Space.m)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(DS.Background.sidebar)
        .ignoresSafeArea(.container, edges: .top)
    }
}

// MARK: - Coleções

struct CollectionsList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.collections.isEmpty {
            SidebarEmpty(icon: "tray", text: "Nenhuma coleção ainda.", action: "Importar do Postman…") { app.importFiles() }
        }
        ForEach(app.collections) { c in
            let filter = app.sidebarFilter.trimmingCharacters(in: .whitespaces)
            let items = filter.isEmpty ? c.items : Self.filter(c.items, filter)
            if filter.isEmpty || !items.isEmpty || c.name.localizedCaseInsensitiveContains(filter) {
                SidebarRow(depth: 0, expanded: filter.isEmpty ? app.expanded.contains(c.id) : true, isFolder: true,
                           count: c.allRequests.count, selected: false) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 12)).foregroundStyle(DS.Label.secondary)
                    Text(c.name).font(DS.Font.bodyEmphasized).lineLimit(1)
                } toggle: { toggle(c.id) }
                .contextMenu {
                    Button("Executar coleção…") { app.openRunner(c.id) }
                    Divider()
                    Button("Novo pedido") { app.newRequest(in: c.id) }
                    Button("Nova pasta") { app.newFolder(in: c.id) }
                    Divider()
                    Button("Renomear…") { app.renaming = .collection(c.id, c.name) }
                    Divider()
                    Button("Apagar coleção", role: .destructive) { app.deleteCollection(c.id) }
                }
                if !filter.isEmpty || app.expanded.contains(c.id) {
                    ItemRows(items: items, collectionID: c.id, depth: 1, forceOpen: !filter.isEmpty)
                }
            }
        }
    }

    private func toggle(_ id: UUID) {
        withAnimation(DS.Motion.base) {
            if app.expanded.contains(id) { app.expanded.remove(id) } else { app.expanded.insert(id) }
        }
    }

    /// Mantém pastas que têm algo que bate com o filtro (nome, URL ou método).
    static func filter(_ items: [Item], _ q: String) -> [Item] {
        items.compactMap { item in
            switch item {
            case .request(let r):
                return r.name.localizedCaseInsensitiveContains(q) || r.url.localizedCaseInsensitiveContains(q)
                    || r.method.rawValue.caseInsensitiveCompare(q) == .orderedSame ? item : nil
            case .folder(var f):
                if f.name.localizedCaseInsensitiveContains(q) { return item }
                f.items = filter(f.items, q)
                return f.items.isEmpty ? nil : .folder(f)
            }
        }
    }
}

struct ItemRows: View {
    @Environment(AppModel.self) private var app
    let items: [Item]
    let collectionID: UUID
    let depth: Int
    let forceOpen: Bool

    var body: some View {
        ForEach(items) { item in
            switch item {
            case .folder(let f):
                let open = forceOpen || app.expanded.contains(f.id)
                SidebarRow(depth: depth, expanded: open, isFolder: true, count: Self.count(f.items), selected: false) {
                    Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(DS.Label.secondary)
                    Text(f.name).font(DS.Font.body).lineLimit(1)
                } toggle: {
                    withAnimation(DS.Motion.base) {
                        if app.expanded.contains(f.id) { app.expanded.remove(f.id) } else { app.expanded.insert(f.id) }
                    }
                }
                .contextMenu {
                    Button("Novo pedido aqui") { app.newRequest(in: collectionID, folderID: f.id) }
                    Button("Renomear…") { app.renaming = .item(collectionID, f.id, f.name) }
                    Divider()
                    Button("Apagar pasta", role: .destructive) { app.delete(item: f.id, in: collectionID) }
                }
                if open { ItemRows(items: f.items, collectionID: collectionID, depth: depth + 1, forceOpen: forceOpen) }
            case .request(let r):
                let selected = app.selectedTab?.request.id == r.id
                SidebarRow(depth: depth, expanded: false, isFolder: false, count: nil, selected: selected) {
                    MethodBadge(r.method.rawValue).frame(width: 36, alignment: .leading)
                    Text(r.name).font(DS.Font.body).lineLimit(1)
                } toggle: {}
                .onTapGesture { app.open(r.id, in: collectionID) }
                .contextMenu {
                    Button("Abrir") { app.open(r.id, in: collectionID) }
                    Button("Duplicar") { app.duplicate(request: r.id, in: collectionID) }
                    Button("Renomear…") { app.renaming = .item(collectionID, r.id, r.name) }
                    Divider()
                    Button("Apagar pedido", role: .destructive) { app.delete(item: r.id, in: collectionID) }
                }
                .help(r.url)
            }
        }
    }

    static func count(_ items: [Item]) -> Int {
        items.reduce(0) { n, item in
            if case .folder(let f) = item { return n + count(f.items) }
            return n + 1
        }
    }
}

/// Linha da barra lateral (Figma 07 “Sidebar Row”): seta para pastas, conteúdo, contagem.
struct SidebarRow<Content: View>: View {
    let depth: Int
    let expanded: Bool
    let isFolder: Bool
    let count: Int?
    let selected: Bool
    @ViewBuilder let content: () -> Content
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if isFolder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DS.Label.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
            }
            .frame(width: 12)
            content()
            Spacer(minLength: 4)
            if let count { Text("\(count)").font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary) }
        }
        .padding(.leading, CGFloat(depth) * 14 + 4)
        .padding(.trailing, 8)
        .frame(height: 26)
        .background(selected ? AnyShapeStyle(DS.accentSoft) : AnyShapeStyle(hovering ? DS.Fill.secondary : DS.Fill.quaternary.opacity(0)),
                    in: RoundedRectangle(cornerRadius: DS.Radius.m))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if isFolder { toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

struct SidebarEmpty: View {
    let icon: String
    let text: String
    var action: String?
    var perform: (() -> Void)?
    var body: some View {
        VStack(spacing: DS.Space.s) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(DS.Label.tertiary)
            Text(text).font(DS.Font.callout).foregroundStyle(DS.Label.secondary).multilineTextAlignment(.center)
            if let action, let perform { Button(action, action: perform).controlSize(.small) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Space.xl)
    }
}

// MARK: - Ambientes

struct EnvironmentsList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let q = app.sidebarFilter
        ForEach(app.environments.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }) { env in
            let active = env.id == app.activeEnvironmentID
            SidebarRow(depth: 0, expanded: false, isFolder: false, count: env.variables.count, selected: active) {
                Circle().fill(env.isProduction ? AnyShapeStyle(DS.Status.danger) : AnyShapeStyle(DS.Status.success)).frame(width: 7, height: 7)
                Text(env.name).font(active ? DS.Font.bodyEmphasized : DS.Font.body).lineLimit(1)
                if env.isProduction { Tag("Produção") }
            } toggle: {}
            .onTapGesture(count: 2) { app.editingEnvironment = env.id }
            .onTapGesture { app.activeEnvironmentID = env.id }
            .contextMenu {
                Button("Usar este ambiente") { app.activeEnvironmentID = env.id }
                Button("Editar…") { app.editingEnvironment = env.id }
                Button("Renomear…") { app.renaming = .environment(env.id, env.name) }
                Divider()
                Button("Apagar ambiente", role: .destructive) { app.deleteEnvironment(env.id) }
            }
            .help("Clique para usar; dois cliques para editar")
        }
        SidebarRow(depth: 0, expanded: false, isFolder: false, count: app.globals.count, selected: false) {
            Image(systemName: "globe").font(.system(size: 11)).foregroundStyle(DS.Label.secondary)
            Text("Globais").font(DS.Font.body)
        } toggle: {}
        .onTapGesture { app.editingGlobals = true }
        .padding(.top, DS.Space.s)
        Button("Novo ambiente") { app.newEnvironment() }
            .buttonStyle(.link).font(DS.Font.callout).padding(.leading, 22).padding(.top, DS.Space.s)
    }
}

// MARK: - Histórico

struct HistoryList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let q = app.sidebarFilter
        let entries = app.history.filter { q.isEmpty || $0.resolvedURL.localizedCaseInsensitiveContains(q) }
        if entries.isEmpty {
            SidebarEmpty(icon: "clock", text: q.isEmpty ? "Os pedidos enviados aparecem aqui." : "Nada no histórico com “\(q)”.")
        }
        let groups = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.date) }
        ForEach(groups.keys.sorted(by: >), id: \.self) { day in
            Text(Self.dayLabel(day)).font(DS.Font.caption).foregroundStyle(DS.Label.tertiary).textCase(.uppercase)
                .padding(.leading, 8).padding(.top, DS.Space.s).padding(.bottom, 2)
            ForEach(groups[day] ?? []) { entry in
                HistoryRow(entry: entry)
            }
        }
        if !entries.isEmpty {
            Button("Limpar histórico") { app.clearHistory() }
                .buttonStyle(.link).font(DS.Font.callout).padding(.leading, 8).padding(.top, DS.Space.m)
        }
    }

    static func dayLabel(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Hoje" }
        if Calendar.current.isDateInYesterday(d) { return "Ontem" }
        return d.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "pt_BR")))
    }
}

struct HistoryRow: View {
    @Environment(AppModel.self) private var app
    let entry: HistoryEntry
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            MethodBadge(entry.request.method.rawValue).frame(width: 36, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.path(entry.resolvedURL)).font(DS.Font.callout).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    if let s = entry.status {
                        Text("\(s)").foregroundStyle(Self.color(s))
                    } else {
                        Text("falhou").foregroundStyle(DS.Status.danger)
                    }
                    if let d = entry.duration { Text("· " + Format.duration(d)) }
                    Text("· " + Format.ago(entry.date))
                }
                .font(DS.Font.footnote)
                .foregroundStyle(DS.Label.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(hovering ? AnyShapeStyle(DS.Fill.secondary) : AnyShapeStyle(DS.Fill.quaternary.opacity(0)), in: RoundedRectangle(cornerRadius: DS.Radius.m))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            var r = entry.request
            r.id = UUID()
            app.newTab(r)
        }
        .help(entry.resolvedURL)
    }

    static func path(_ url: String) -> String {
        guard let u = URL(string: url) else { return url }
        return (u.host() ?? "") + u.path() + (u.query().map { "?" + $0 } ?? "")
    }

    static func color(_ status: Int) -> DSColor {
        switch status / 100 {
        case 2: DS.Status.success
        case 3, 1: DS.Status.info
        case 4: DS.Status.warning
        default: DS.Status.danger
        }
    }
}
