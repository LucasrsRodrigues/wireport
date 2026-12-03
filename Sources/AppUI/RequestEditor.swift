import DesignSystem
import HTTPCore
import Importers
import Model
import Scripting
import SwiftUI

/// Editor + resposta lado a lado; abaixo de 880 pt de largura a resposta desce (Figma 08, layout).
struct RequestWorkspace: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab

    var body: some View {
        VStack(spacing: 0) {
            RequestHeader(tab: tab)
            Divider()
            GeometryReader { geo in
                if geo.size.width >= 880 {
                    HSplitView {
                        RequestSections(tab: tab).frame(minWidth: 420, idealWidth: geo.size.width * 0.52)
                        ResponsePane(tab: tab).frame(minWidth: 360)
                    }
                } else {
                    VSplitView {
                        RequestSections(tab: tab).frame(minHeight: 220, idealHeight: geo.size.height * 0.45)
                        ResponsePane(tab: tab).frame(minHeight: 240)
                    }
                }
            }
        }
    }
}

/// Migalha (Coleção › Pasta › Pedido) + Salvar, e a barra de URL (Figma 07 “URL Bar”).
struct RequestHeader: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: 6) {
                if let c = app.collection(tab.collectionID) {
                    Text(c.name).foregroundStyle(DS.Label.secondary)
                    ForEach(app.folders(for: tab)) { f in
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.Label.tertiary)
                        Text(f.name).foregroundStyle(DS.Label.secondary)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.Label.tertiary)
                } else {
                    Text("Não salvo").foregroundStyle(DS.Label.tertiary)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.Label.tertiary)
                }
                TextField("Nome do pedido", text: $tab.request.name, prompt: Text(tab.title))
                    .textFieldStyle(.plain)
                    .font(DS.Font.headline)
                    .fixedSize()
                Spacer()
                Button("Salvar") { app.save(tab) }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!tab.isDirty && tab.collectionID != nil)
                    .help("Salvar na coleção (⌘S)")
                Menu {
                    Button("Gerar código…") { app.showCode = true }
                    Button("Copiar como cURL") { copyCurl() }
                    Divider()
                    if let saved = tab.saved, tab.isDirty {
                        Button("Desfazer mudanças") { tab.request = saved }
                    }
                    Button("Duplicar em aba nova") {
                        var r = tab.request
                        r.id = UUID()
                        app.newTab(r)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .frame(width: 28)
            }
            .font(DS.Font.body)

            URLBar(tab: tab)
        }
        .padding(.horizontal, DS.Space.l + 4)
        .padding(.vertical, DS.Space.m)
    }

    private func copyCurl() {
        let r = app.resolver(for: tab)
        guard let http = try? RequestBuilder.build(tab.request, folders: app.folders(for: tab), collection: app.collection(tab.collectionID), resolver: r) else {
            app.showToast("Complete a URL antes de copiar.", error: true)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CodeExporter.curl(http), forType: .string)
        app.showToast("cURL copiado")
    }
}

struct URLBar: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab

    var body: some View {
        let resolver = app.resolver(for: tab)
        HStack(spacing: DS.Space.s) {
            HStack(spacing: 0) {
                Menu {
                    ForEach(HTTPMethod.standard, id: \.self) { m in
                        Button { tab.request.method = m } label: { Text(m.rawValue) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        MethodBadge(tab.request.method.rawValue, short: false)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(DS.Label.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Método")
                Divider().padding(.vertical, 6)
                CodeField(text: $tab.request.url, resolver: resolver, placeholder: "https://api.exemplo.com/recurso  ou cole um curl",
                          font: .monospacedSystemFont(ofSize: 13, weight: .regular),
                          onSubmit: { app.send(tab) },
                          onPasteCurl: { app.applyCurl($0, to: tab) })
                    .padding(.horizontal, 10)
            }
            .frame(height: 34)
            .background(DS.Background.window, in: RoundedRectangle(cornerRadius: DS.Radius.l))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))

            if tab.isSending {
                Button { app.cancel(tab) } label: {
                    Label("Cancelar", systemImage: "xmark").frame(minWidth: 80)
                }
                .controlSize(.large)
                .keyboardShortcut(.escape, modifiers: [])
                .help("Cancelar (esc)")
            } else {
                Button { app.send(tab) } label: {
                    Label("Enviar", systemImage: "paperplane.fill").frame(minWidth: 80)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Enviar (⌘↩)")
            }
        }
    }
}

// MARK: - Seções do pedido

struct RequestSections: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTabs(tabsList, selection: $tab.section)
                .padding(.horizontal, DS.Space.l + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, DS.Space.xs)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    switch tab.section {
                    case .params: ParamsSection(tab: tab)
                    case .headers: HeadersSection(tab: tab)
                    case .auth: AuthSection(tab: tab)
                    case .body: BodySection(tab: tab)
                    case .capture: CaptureSection(tab: tab)
                    case .scripts: ScriptSection(tab: tab, phase: .prerequest, text: $tab.request.preRequestScript)
                    case .tests: ScriptSection(tab: tab, phase: .test, text: $tab.request.testScript)
                    case .settings: RequestSettingsSection()
                    }
                }
                .padding(.horizontal, DS.Space.l + 4)
                .padding(.vertical, DS.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDisabled(tab.section == .body)
        }
    }

    private var tabsList: [SectionTabs<EditorSection>.Tab] {
        let r = tab.request
        func count(_ n: Int) -> String? { n > 0 ? "\(n)" : nil }
        let authBadge: String? = r.auth == .inherit ? "herdada" : nil
        let bodyBadge: String? = r.body == .none ? nil : r.body.kindName
        let testsCount = r.testScript.components(separatedBy: "pm.test(").count - 1
        return [
            .init(.params, "Params", badge: count(r.params.filter(\.enabled).count)),
            .init(.headers, "Headers", badge: count(r.headers.filter(\.enabled).count)),
            .init(.auth, "Auth", badge: authBadge),
            .init(.body, "Body", badge: bodyBadge),
            .init(.capture, "Capturar", badge: count(r.captures.filter(\.enabled).count)),
            .init(.scripts, "Scripts", badge: r.preRequestScript.isEmpty ? nil : "•"),
            .init(.tests, "Testes", badge: count(testsCount)),
            .init(.settings, "Ajustes"),
        ]
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String?
    var action: (() -> Void)?
    var body: some View {
        HStack {
            Text(title).font(DS.Font.headline).foregroundStyle(DS.Label.primary)
            Spacer()
            if let trailing, let action { Button(trailing, action: action).buttonStyle(.link).font(DS.Font.callout) }
        }
    }
}

struct ParamsSection: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab
    @State private var bulk = false
    @State private var bulkText = ""

    var body: some View {
        SectionHeader(title: "Parâmetros de consulta", trailing: bulk ? "Ver tabela" : "Editar em massa") {
            if bulk { tab.request.params = BulkText.parse(bulkText, separator: "=") } else { bulkText = BulkText.format(tab.request.params, separator: "=") }
            bulk.toggle()
        }
        if bulk {
            BulkEditor(text: $bulkText, hint: "Um por linha: chave=valor. Linhas com // ficam desligadas.")
                .onChange(of: bulkText) { _, t in tab.request.params = BulkText.parse(t, separator: "=") }
        } else {
            KVTable(rows: $tab.request.params, resolver: app.resolver(for: tab), keyPlaceholder: "Chave")
        }
        let pathVars = Self.pathVariables(tab.request.url)
        SectionHeader(title: "Parâmetros de caminho")
        if pathVars.isEmpty {
            Text("Use :nome no caminho (ex.: /orders/:id) para criar um.").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
        } else {
            Text("Por enquanto os valores de :\(pathVars.joined(separator: ", :")) vêm de {{variáveis}} com o mesmo nome; troque :id por {{id}} na URL.")
                .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
        }
        InheritedAuthNote(tab: tab)
    }

    static func pathVariables(_ url: String) -> [String] {
        var path = url
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        return path.split(separator: "/").filter { $0.hasPrefix(":") && $0.count > 1 }.map { String($0.dropFirst()) }
    }
}

/// “Auth herdada de Loja API · Bearer {{token}}  Abrir Loja API” (Figma 01).
struct InheritedAuthNote: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab

    var body: some View {
        if tab.request.auth == .inherit {
            let (auth, source) = AuthResolver.resolve(request: tab.request, folders: app.folders(for: tab), collection: app.collection(tab.collectionID))
            if auth != .none {
                HStack(spacing: 6) {
                    Image(systemName: "lock").foregroundStyle(DS.Label.secondary)
                    Text(AuthResolver.label(source, collection: app.collection(tab.collectionID)) + " · " + auth.kindName)
                        .foregroundStyle(DS.Label.secondary)
                    if case .bearer(let token) = auth, token.hasPrefix("{{"), token.hasSuffix("}}") {
                        let name = String(token.dropFirst(2).dropLast(2))
                        VariableChip(name, resolved: app.resolver(for: tab).lookup(name) != nil)
                    }
                    Spacer()
                    Button("Ver auth") { tab.section = .auth }.buttonStyle(.link)
                }
                .font(DS.Font.callout)
                .padding(DS.Space.m)
                .background(DS.Fill.quaternary, in: RoundedRectangle(cornerRadius: DS.Radius.l))
            }
        }
    }
}

struct HeadersSection: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab
    @State private var bulk = false
    @State private var bulkText = ""

    var body: some View {
        SectionHeader(title: "Headers", trailing: bulk ? "Ver tabela" : "Editar em massa") {
            if bulk { tab.request.headers = BulkText.parse(bulkText, separator: ":") } else { bulkText = BulkText.format(tab.request.headers, separator: ": ") }
            bulk.toggle()
        }
        if bulk {
            BulkEditor(text: $bulkText, hint: "Um por linha: Nome: valor. Linhas com // ficam desligadas.")
                .onChange(of: bulkText) { _, t in tab.request.headers = BulkText.parse(t, separator: ":") }
        } else {
            KVTable(rows: $tab.request.headers, resolver: app.resolver(for: tab), keyPlaceholder: "Header", suggestions: Self.common)
        }
        let auto = autoHeaders
        if !auto.isEmpty {
            SectionHeader(title: "Gerados ao enviar")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(auto, id: \.0) { name, value in
                    HStack(spacing: DS.Space.s) {
                        Text(name).font(DS.Font.code).foregroundStyle(DS.Label.secondary).frame(width: 140, alignment: .leading)
                        Text(value).font(DS.Font.code).foregroundStyle(DS.Label.tertiary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
    }

    /// O que o Wireport acrescenta sozinho (auth herdada, Content-Type do corpo, User-Agent).
    private var autoHeaders: [(String, String)] {
        let r = tab.request
        var out: [(String, String)] = []
        let has = { (n: String) in r.headers.contains { $0.enabled && $0.key.caseInsensitiveCompare(n) == .orderedSame } }
        let (auth, _) = AuthResolver.resolve(request: r, folders: app.folders(for: tab), collection: app.collection(tab.collectionID))
        switch auth {
        case .basic: if !has("Authorization") { out.append(("Authorization", "Basic …")) }
        case .bearer(let t): if !has("Authorization") { out.append(("Authorization", "Bearer \(t)")) }
        case .apiKey(let k, let v, .header): if !has(k) { out.append((k, v)) }
        default: break
        }
        switch r.body {
        case .json: if !has("Content-Type") { out.append(("Content-Type", "application/json")) }
        case .urlEncoded: if !has("Content-Type") { out.append(("Content-Type", "application/x-www-form-urlencoded")) }
        case .multipart: if !has("Content-Type") { out.append(("Content-Type", "multipart/form-data; boundary=…")) }
        case .text(_, let t): if !has("Content-Type") { out.append(("Content-Type", t)) }
        case .none: break
        }
        if !has("User-Agent") { out.append(("User-Agent", UserDefaults.standard.string(forKey: Pref.userAgent) ?? "Wireport/1.0 (macOS)")) }
        return out
    }

    static let common = ["Accept", "Accept-Language", "Authorization", "Cache-Control", "Content-Type", "Cookie", "If-None-Match",
                         "Origin", "Referer", "User-Agent", "X-API-Key", "X-Request-Id"]
}

struct AuthSection: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab

    enum Kind: String, CaseIterable, Identifiable {
        case inherit = "Herdar", none = "Nenhuma", basic = "Basic", bearer = "Bearer Token", apiKey = "API Key"
        var id: String { rawValue }
    }

    var body: some View {
        let kind = Binding<Kind>(
            get: {
                switch tab.request.auth {
                case .inherit: .inherit
                case .none: .none
                case .basic: .basic
                case .bearer: .bearer
                case .apiKey: .apiKey
                }
            },
            set: { k in
                switch k {
                case .inherit: tab.request.auth = .inherit
                case .none: tab.request.auth = .none
                case .basic: tab.request.auth = .basic(username: "", password: "")
                case .bearer: tab.request.auth = .bearer(token: "{{token}}")
                case .apiKey: tab.request.auth = .apiKey(key: "X-API-Key", value: "", location: .header)
                }
            })
        Picker("Tipo", selection: kind) {
            ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
        }
        .frame(maxWidth: 280)
        AuthFields(auth: $tab.request.auth, resolver: app.resolver(for: tab))
        if tab.request.auth == .inherit {
            let (auth, source) = AuthResolver.resolve(request: tab.request, folders: app.folders(for: tab), collection: app.collection(tab.collectionID))
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(AuthResolver.label(source, collection: app.collection(tab.collectionID))).font(DS.Font.headline)
                Text(auth == .none ? "Nenhuma autenticação acima deste pedido." : "Este pedido usa \(auth.kindName) de cima. Mude lá e todos que herdam acompanham.")
                    .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                if let cid = tab.collectionID, source == .collection {
                    Button("Editar auth da coleção…") { collectionAuthEditor = cid }
                        .controlSize(.small)
                }
            }
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Fill.quaternary, in: RoundedRectangle(cornerRadius: DS.Radius.l))
        }
        if tab.request.auth != .inherit && tab.collectionID != nil {
            Text("Escolha Herdar para usar a auth da pasta ou da coleção.").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
        }
        EmptyView().sheet(item: Binding(get: { collectionAuthEditor.map(EnvID.init) }, set: { collectionAuthEditor = $0?.id })) { c in
            CollectionAuthSheet(collectionID: c.id)
        }
    }

    @State private var collectionAuthEditor: UUID?
}

/// Campos de cada tipo de auth (usado no pedido e na coleção).
struct AuthFields: View {
    @Binding var auth: Auth
    let resolver: VariableResolver

    var body: some View {
        switch auth {
        case .basic(let user, let pass):
            LabeledField("Usuário") { CodeField(text: Binding(get: { user }, set: { auth = .basic(username: $0, password: pass) }), resolver: resolver).frame(height: 26).fieldBox() }
            LabeledField("Senha") { CodeField(text: Binding(get: { pass }, set: { auth = .basic(username: user, password: $0) }), resolver: resolver).frame(height: 26).fieldBox() }
        case .bearer(let token):
            LabeledField("Token") { CodeField(text: Binding(get: { token }, set: { auth = .bearer(token: $0) }), resolver: resolver, placeholder: "{{token}}").frame(height: 26).fieldBox() }
            Text("Vai como Authorization: Bearer <token>. Use uma {{variável}} para o token ficar no ambiente, não no pedido.")
                .font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
        case .apiKey(let key, let value, let loc):
            LabeledField("Nome") { CodeField(text: Binding(get: { key }, set: { auth = .apiKey(key: $0, value: value, location: loc) }), resolver: resolver).frame(height: 26).fieldBox() }
            LabeledField("Valor") { CodeField(text: Binding(get: { value }, set: { auth = .apiKey(key: key, value: $0, location: loc) }), resolver: resolver).frame(height: 26).fieldBox() }
            LabeledField("Enviar em") {
                Picker("", selection: Binding(get: { loc }, set: { auth = .apiKey(key: key, value: value, location: $0) })) {
                    Text("Header").tag(Auth.APIKeyLocation.header)
                    Text("Query").tag(Auth.APIKeyLocation.query)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        case .inherit, .none:
            EmptyView()
        }
    }
}

struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    init(_ label: String, @ViewBuilder content: @escaping () -> Content) { self.label = label; self.content = content }
    var body: some View {
        HStack(spacing: DS.Space.m) {
            Text(label).font(DS.Font.body).foregroundStyle(DS.Label.secondary).frame(width: 80, alignment: .trailing)
            content()
        }
    }
}

extension View {
    /// Caixa de campo (borda fina, fundo da janela).
    func fieldBox() -> some View {
        padding(.horizontal, 8)
            .background(DS.Background.window, in: RoundedRectangle(cornerRadius: DS.Radius.m))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.m).strokeBorder(DS.separator))
    }
}

struct BodySection: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab

    enum Kind: String, CaseIterable, Identifiable {
        case none = "Nenhum", json = "JSON", text = "Texto", form = "Form", multipart = "Multipart"
        var id: String { rawValue }
    }

    var body: some View {
        let kind = Binding<Kind>(
            get: {
                switch tab.request.body {
                case .none: .none
                case .json: .json
                case .text: .text
                case .urlEncoded: .form
                case .multipart: .multipart
                }
            },
            set: { k in
                let current = Self.text(of: tab.request.body)
                let fields = Self.fields(of: tab.request.body)
                switch k {
                case .none: tab.request.body = .none
                case .json: tab.request.body = .json(current.isEmpty ? "{\n  \n}" : current)
                case .text: tab.request.body = .text(current, contentType: "text/plain")
                case .form: tab.request.body = .urlEncoded(fields)
                case .multipart: tab.request.body = .multipart(fields)
                }
            })
        HStack {
            Picker("Corpo", selection: kind) { ForEach(Kind.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            if case .json(let text) = tab.request.body {
                if !JSONText.isJSON(app.resolver(for: tab).resolve(text)) && !text.contains("{{") {
                    Label("JSON inválido", systemImage: "exclamationmark.triangle").font(DS.Font.callout).foregroundStyle(DS.Status.warning)
                }
                Button("Formatar") { if let p = JSONText.pretty(text) { tab.request.body = .json(p) } }
                    .controlSize(.small)
                    .disabled(JSONText.pretty(text) == nil)
            }
            if case .text(let t, let type) = tab.request.body {
                TextField("Content-Type", text: Binding(get: { type }, set: { tab.request.body = .text(t, contentType: $0) }))
                    .textFieldStyle(.roundedBorder).frame(width: 200).controlSize(.small)
            }
        }
        switch tab.request.body {
        case .none:
            Text("Este pedido não envia corpo.").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
        case .json(let text):
            editor(Binding(get: { text }, set: { tab.request.body = .json($0) }), json: true)
        case .text(let text, let type):
            editor(Binding(get: { text }, set: { tab.request.body = .text($0, contentType: type) }), json: false)
        case .urlEncoded(let fields):
            KVTable(rows: Binding(get: { fields }, set: { tab.request.body = .urlEncoded($0) }), resolver: app.resolver(for: tab), keyPlaceholder: "Campo")
        case .multipart(let fields):
            KVTable(rows: Binding(get: { fields }, set: { tab.request.body = .multipart($0) }), resolver: app.resolver(for: tab), keyPlaceholder: "Campo")
            Text("Campos de arquivo chegam numa próxima versão.").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
        }
    }

    private func editor(_ text: Binding<String>, json: Bool) -> some View {
        CodeView(text: text, editable: true, json: json, resolver: app.resolver(for: tab))
            .frame(minHeight: 260, maxHeight: .infinity)
            .background(DS.Background.code, in: RoundedRectangle(cornerRadius: DS.Radius.l))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l))
    }

    static func text(of body: Model.Body) -> String {
        switch body {
        case .json(let t), .text(let t, _): t
        default: ""
        }
    }

    static func fields(of body: Model.Body) -> [KeyValue] {
        switch body {
        case .urlEncoded(let f), .multipart(let f): f
        default: []
        }
    }
}

/// Regras “Capturar da resposta” (Figma 11): fonte, caminho → {{variável}}, onde gravar.
struct CaptureSection: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab

    var body: some View {
        SectionHeader(title: "Capturar da resposta")
        Text("Depois de cada resposta 2xx, o Wireport lê os valores abaixo e grava nas variáveis. Ex.: $.data.access_token → {{token}} no Login, e todos os pedidos que usam Bearer {{token}} passam a funcionar.")
            .font(DS.Font.callout).foregroundStyle(DS.Label.secondary).fixedSize(horizontal: false, vertical: true)

        VStack(spacing: 0) {
            HStack(spacing: DS.Space.s) {
                Color.clear.frame(width: 18)
                Text("Fonte").frame(width: 112, alignment: .leading)
                Text("Caminho").frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 14)
                Text("Variável").frame(width: 120, alignment: .leading)
                Text("Gravar em").frame(width: 100, alignment: .leading)
                Color.clear.frame(width: 20)
            }
            .font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
            .padding(.horizontal, DS.Space.s).frame(height: 26)
            ForEach($tab.request.captures) { $rule in
                Divider()
                CaptureRow(rule: $rule, result: tab.captureResults.first { $0.rule.id == rule.id }) {
                    tab.request.captures.removeAll { $0.id == rule.id }
                }
            }
        }
        .background(DS.Background.window, in: RoundedRectangle(cornerRadius: DS.Radius.l))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))

        HStack {
            Button {
                tab.request.captures.append(CaptureRule(source: .body, path: "$.", variable: ""))
            } label: { Label("Adicionar regra", systemImage: "plus") }
            Menu("Modelos") {
                Button("Token do corpo ($.access_token → {{token}})") {
                    tab.request.captures.append(CaptureRule(source: .body, path: "$.access_token", variable: "token"))
                }
                Button("ID criado ($.id → {{lastId}})") {
                    tab.request.captures.append(CaptureRule(source: .body, path: "$.id", variable: "lastId"))
                }
                Button("Header Location → {{location}}") {
                    tab.request.captures.append(CaptureRule(source: .header, path: "Location", variable: "location", onlyOnSuccess: false))
                }
            }
            .fixedSize()
        }
        .controlSize(.small)

        if let cid = tab.collectionID, let c = app.collection(cid), c.request(tab.request.id) != nil {
            RenewBox(tab: tab, collection: c)
        }
    }
}

/// “Renovar sozinho” (Figma 11): este pedido vira o Login da coleção para 401.
struct RenewBox: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab
    let collection: Model.Collection

    var body: some View {
        let isRenewer = collection.renewRequestID == tab.request.id
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Toggle(isOn: Binding(get: { isRenewer }, set: { app.setRenewer($0 ? tab.request.id : nil, in: collection.id) })) {
                Text("Renovar sozinho: quando um pedido da \(collection.name) receber 401, rodar \(tab.title) e repetir uma vez")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            if let other = collection.renewRequestID, other != tab.request.id, let o = collection.request(other) {
                Text("Hoje quem renova é “\(o.name)”. Ligar aqui troca.").foregroundStyle(DS.Label.secondary)
            }
            if isRenewer {
                let users = collection.requestsInheritingCollectionAuth.count
                Text("Usado por \(users) pedidos via Auth da coleção → \(authText)").foregroundStyle(DS.Label.secondary)
                if !tab.request.captures.contains(where: \.enabled) {
                    Label("Sem regra de captura ligada, o login não atualiza o token.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DS.Status.warning)
                }
                if tab.isDirty {
                    Text("Salve o pedido (⌘S) para a renovação usar esta versão.").foregroundStyle(DS.Label.tertiary)
                }
            }
        }
        .font(DS.Font.callout)
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Fill.quaternary, in: RoundedRectangle(cornerRadius: DS.Radius.l))
    }

    private var authText: String {
        switch collection.auth {
        case .bearer(let t): "Bearer \(t)"
        case .basic: "Basic"
        case .apiKey(let k, let v, _): "\(k): \(v)"
        default: "nenhuma auth (o 401 ainda dispara a renovação)"
        }
    }
}

struct CaptureRow: View {
    @Binding var rule: CaptureRule
    let result: CaptureResult?
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: DS.Space.s) {
                Toggle("", isOn: $rule.enabled).labelsHidden().toggleStyle(.checkbox).frame(width: 18)
                Picker("", selection: $rule.source) {
                    ForEach(CaptureSource.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden().frame(width: 112)
                TextField(placeholder, text: $rule.path)
                    .textFieldStyle(.plain).font(DS.Font.code)
                    .disabled(rule.source == .status || rule.source == .time)
                    .frame(maxWidth: .infinity)
                Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(DS.Label.tertiary).frame(width: 14)
                HStack(spacing: 0) {
                    Text("{{").foregroundStyle(DS.Code.variable)
                    TextField("token", text: $rule.variable).textFieldStyle(.plain)
                    Text("}}").foregroundStyle(DS.Code.variable)
                }
                .font(DS.Font.code)
                .frame(width: 120)
                Picker("", selection: $rule.target) {
                    ForEach(VariableTarget.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden().frame(width: 100)
                Button(action: remove) { Image(systemName: "minus.circle").foregroundStyle(DS.Label.tertiary) }
                    .buttonStyle(.plain).frame(width: 20).help("Remover regra")
            }
            HStack(spacing: DS.Space.s) {
                Color.clear.frame(width: 18)
                Toggle("Só em respostas 2xx", isOn: $rule.onlyOnSuccess).toggleStyle(.checkbox).font(DS.Font.subheadline)
                Spacer()
                if let result {
                    if let v = result.value {
                        Text("último: \(v.prefix(48))\(v.count > 48 ? "…" : "")").font(DS.Font.codeSmall).foregroundStyle(DS.Status.success).lineLimit(1)
                    } else if let e = result.error {
                        Text(e).font(DS.Font.subheadline).foregroundStyle(result.skipped ? AnyShapeStyle(DS.Label.tertiary) : AnyShapeStyle(DS.Status.warning)).lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, 6)
        .opacity(rule.enabled ? 1 : 0.55)
    }

    private var placeholder: String {
        switch rule.source {
        case .body: "$.data.token"
        case .header: "X-Request-Id"
        case .cookie: "session"
        case .status, .time: "—"
        }
    }
}

struct ScriptSection: View {
    let tab: RequestTab
    let phase: ScriptPhase
    @Binding var text: String

    var body: some View {
        HStack {
            SectionHeader(title: phase == .prerequest ? "Antes do pedido" : "Depois da resposta")
            Spacer()
            Menu("Snippets") {
                ForEach(Snippet.all(phase), id: \.title) { s in
                    Button(s.title) { insert(s.code) }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().foregroundStyle(DS.accent)
        }
        Text(phase == .prerequest
             ? "Roda antes de montar o pedido: pode mudar variáveis e o próprio pedido (pm.request). Um erro aqui impede o envio."
             : "Roda depois da resposta, depois das capturas: pm.test, pm.expect, pm.environment.set…")
            .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
            .fixedSize(horizontal: false, vertical: true)
        CodeView(text: $text, editable: true, json: false, resolver: nil)
            .frame(minHeight: 280)
            .background(DS.Background.code, in: RoundedRectangle(cornerRadius: DS.Radius.l))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l))
        if let problem {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                Image(systemName: "xmark.circle")
                Text(problem).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(DS.Font.callout)
            .foregroundStyle(DS.Status.danger)
            .padding(.horizontal, DS.Space.m).padding(.vertical, DS.Space.s)
            .background(DS.Status.dangerSoft, in: RoundedRectangle(cornerRadius: DS.Radius.l))
        }
        Label("API pm.* compatível com Postman · roda em JavaScriptCore, limite de 5 s por script", systemImage: "curlybraces")
            .font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
    }

    /// Primeiro problema deste script no último envio: erro que parou o script ou teste que falhou (Figma 04, “Linha 7 · …”).
    private var problem: String? {
        if let f = tab.scriptFailures.first(where: { $0.phase == phase && $0.source == "pedido" }) {
            return (f.line.map { "Linha \($0) · " } ?? "") + f.message
        }
        if let t = tab.testResults.first(where: { $0.phase == phase && $0.source == "pedido" && !$0.passed }), let e = t.error {
            return (t.line.map { "Linha \($0) · " } ?? "") + e
        }
        return nil
    }

    private func insert(_ code: String) {
        let trimmed = text.trimmingCharacters(in: .newlines)
        text = trimmed.isEmpty ? code + "\n" : trimmed + "\n\n" + code + "\n"
    }
}

/// Trechos prontos (Figma 04, spec 2: status, tempo, salvar variável).
struct Snippet {
    let title: String
    let code: String

    static func all(_ phase: ScriptPhase) -> [Snippet] {
        switch phase {
        case .prerequest: [
            Snippet(title: "Guardar variável no ambiente", code: "pm.environment.set(\"nome\", \"valor\");"),
            Snippet(title: "Timestamp em {{timestamp}}", code: "pm.environment.set(\"timestamp\", Date.now());"),
            Snippet(title: "Adicionar header", code: "pm.request.headers.upsert({ key: \"X-Request-Id\", value: pm.variables.replaceIn(\"{{$guid}}\") });"),
            Snippet(title: "Buscar token antes (pm.sendRequest)", code: """
                pm.sendRequest({
                  url: pm.variables.replaceIn("{{baseUrl}}/auth/login"),
                  method: "POST",
                  header: { "Content-Type": "application/json" },
                  body: { mode: "raw", raw: JSON.stringify({ email: "{{email}}", password: "{{password}}" }) }
                }, (err, res) => {
                  if (!err) pm.environment.set("token", res.json().access_token);
                });
                """),
            Snippet(title: "Log no console", code: "console.log(pm.request.url.toString());"),
        ]
        case .test: [
            Snippet(title: "Status é 200", code: "pm.test(\"status é 200\", () => {\n  pm.response.to.have.status(200);\n});"),
            Snippet(title: "Responde em menos de 500 ms", code: "pm.test(\"responde em menos de 500 ms\", () => {\n  pm.expect(pm.response.responseTime).to.be.below(500);\n});"),
            Snippet(title: "Corpo tem um campo", code: "pm.test(\"corpo tem id\", () => {\n  pm.expect(pm.response.json()).to.have.property(\"id\");\n});"),
            Snippet(title: "Header Content-Type é JSON", code: "pm.test(\"é JSON\", () => {\n  pm.expect(pm.response.headers.get(\"Content-Type\")).to.include(\"application/json\");\n});"),
            Snippet(title: "Guardar valor do corpo numa variável", code: "pm.environment.set(\"token\", pm.response.json().access_token);"),
        ]
        }
    }
}

struct RequestSettingsSection: View {
    @AppStorage(Pref.followRedirects) private var follow = true
    @AppStorage(Pref.verifySSL) private var verify = true
    @AppStorage(Pref.timeout) private var timeout = 0.0

    var body: some View {
        SectionHeader(title: "Envio")
        Toggle("Seguir redirecionamentos (até 21)", isOn: $follow)
        Toggle("Verificar certificado SSL", isOn: $verify)
        if !verify {
            Label("Sem verificação, qualquer certificado é aceito. Use só em ambientes de teste.", systemImage: "exclamationmark.triangle")
                .font(DS.Font.callout).foregroundStyle(DS.Status.warning)
        }
        HStack {
            Text("Tempo limite")
            Picker("", selection: $timeout) {
                Text("Sem limite").tag(0.0)
                Text("10 s").tag(10.0)
                Text("30 s").tag(30.0)
                Text("1 min").tag(60.0)
                Text("5 min").tag(300.0)
            }
            .labelsHidden().fixedSize()
        }
        Text("Valem para todos os pedidos (Ajustes › Pedidos).").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
    }
}

// MARK: - Edição em massa

enum BulkText {
    static func format(_ rows: [KeyValue], separator: String) -> String {
        rows.filter { !$0.key.isEmpty }.map { ($0.enabled ? "" : "//") + $0.key + separator + $0.value }.joined(separator: "\n")
    }

    static func parse(_ text: String, separator: Character) -> [KeyValue] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            var enabled = true
            if line.hasPrefix("//") { enabled = false; line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            guard !line.isEmpty else { return nil }
            if let i = line.firstIndex(of: separator) {
                return KeyValue(line[..<i].trimmingCharacters(in: .whitespaces), line[line.index(after: i)...].trimmingCharacters(in: .whitespaces), enabled: enabled)
            }
            return KeyValue(line, "", enabled: enabled)
        }
    }
}

struct BulkEditor: View {
    @Binding var text: String
    let hint: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CodeView(text: $text, editable: true, json: false, resolver: nil, lineNumbers: false)
                .frame(minHeight: 160)
                .background(DS.Background.code, in: RoundedRectangle(cornerRadius: DS.Radius.l))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l))
            Text(hint).font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
        }
    }
}
