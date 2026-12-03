import AppKit
import DesignSystem
import HTTPCore
import Importers
import Model
import SwiftUI

/// Editor de ambiente (Figma 02): valor inicial × atual, secretas no Keychain, marca de Produção.
struct EnvironmentEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let environmentID: UUID
    @State private var draft: APIEnvironment?
    @State private var reveal: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let binding = Binding($draft) {
                HStack(spacing: DS.Space.m) {
                    Circle().fill(binding.wrappedValue.isProduction ? AnyShapeStyle(DS.Status.danger) : AnyShapeStyle(DS.Status.success)).frame(width: 9, height: 9)
                    TextField("Nome", text: binding.name).textFieldStyle(.plain).font(DS.Font.title2)
                    Spacer()
                    Toggle("Produção", isOn: binding.isProduction).toggleStyle(.switch).controlSize(.small)
                        .help("Pede confirmação antes de POST, PUT, PATCH e DELETE")
                }
                .padding(DS.Space.l + 4)
                Text("Valor inicial vai junto quando você exporta ou versiona. Valor atual fica só neste Mac — é onde o Capturar grava. Secretas ficam no Keychain.")
                    .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                    .padding(.horizontal, DS.Space.l + 4).padding(.bottom, DS.Space.m)
                Divider()
                HStack(spacing: 0) {
                    Color.clear.frame(width: 32)
                    head("Variável"); head("Valor inicial"); head("Valor atual")
                    Text("Secreta").font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary).frame(width: 60)
                    Color.clear.frame(width: 28)
                }
                .frame(height: 26).background(DS.Fill.quaternary)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(0...binding.wrappedValue.variables.count, id: \.self) { i in
                            row(i, binding)
                            Divider()
                        }
                    }
                }
                .frame(minHeight: 240)
                Divider()
                HStack {
                    Button("Apagar ambiente", role: .destructive) {
                        app.deleteEnvironment(environmentID)
                        dismiss()
                    }
                    Spacer()
                    if app.activeEnvironmentID != environmentID {
                        Button("Usar este ambiente") { app.activeEnvironmentID = environmentID }
                    }
                    Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Salvar") { save() }.keyboardShortcut(.defaultAction)
                }
                .padding(DS.Space.l)
            }
        }
        .frame(width: 760, height: 520)
        .onAppear { draft = app.environments.first { $0.id == environmentID } }
    }

    private func head(_ t: String) -> some View {
        Text(t).font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
    }

    @ViewBuilder private func row(_ i: Int, _ env: Binding<APIEnvironment>) -> some View {
        let isNew = i == env.wrappedValue.variables.count
        let v = Binding<EnvVariable>(
            get: { isNew ? EnvVariable("", "") : env.wrappedValue.variables[i] },
            set: { new in
                if isNew { if !new.key.isEmpty || !new.initialValue.isEmpty { env.wrappedValue.variables.append(new) } }
                else { env.wrappedValue.variables[i] = new }
            })
        let hidden = v.wrappedValue.secret && !reveal.contains(v.wrappedValue.id)
        HStack(spacing: 0) {
            Toggle("", isOn: v.enabled).toggleStyle(.checkbox).labelsHidden().frame(width: 32).opacity(isNew ? 0 : 1)
            cell { TextField("nome", text: v.key).textFieldStyle(.plain).font(DS.Font.code) }
            cell {
                if hidden { SecureField("valor", text: v.initialValue).textFieldStyle(.plain).font(DS.Font.code) }
                else { TextField("valor", text: v.initialValue).textFieldStyle(.plain).font(DS.Font.code) }
            }
            cell {
                HStack(spacing: 2) {
                    if hidden { SecureField(v.wrappedValue.initialValue.isEmpty ? "" : "= inicial", text: v.currentValue).textFieldStyle(.plain).font(DS.Font.code) }
                    else { TextField(v.wrappedValue.initialValue.isEmpty ? "" : "= inicial", text: v.currentValue).textFieldStyle(.plain).font(DS.Font.code) }
                    if v.wrappedValue.secret && !isNew {
                        Button {
                            if reveal.contains(v.wrappedValue.id) { reveal.remove(v.wrappedValue.id) } else { reveal.insert(v.wrappedValue.id) }
                        } label: { Image(systemName: hidden ? "eye" : "eye.slash").foregroundStyle(DS.Label.tertiary) }
                        .buttonStyle(.plain).help(hidden ? "Mostrar" : "Ocultar")
                    }
                }
            }
            Toggle("", isOn: v.secret).toggleStyle(.checkbox).labelsHidden().frame(width: 60).opacity(isNew ? 0 : 1)
            Button { if !isNew { env.wrappedValue.variables.remove(at: i) } } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.Label.tertiary).frame(width: 28, height: 30)
            }
            .buttonStyle(.plain).opacity(isNew ? 0 : 1)
        }
        .frame(height: 30)
        .opacity(v.wrappedValue.enabled || isNew ? 1 : 0.5)
    }

    private func cell<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .leading) { Rectangle().fill(DS.separator).frame(width: 1) }
    }

    private func save() {
        guard let draft, let i = app.environments.firstIndex(where: { $0.id == environmentID }) else { dismiss(); return }
        app.environments[i] = draft
        app.saveEnvironments()
        dismiss()
    }
}

struct GlobalsEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [KeyValue] = []

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("Variáveis globais").font(DS.Font.title2)
            Text("Valem em qualquer coleção e ambiente, com a menor prioridade: pedido › pasta › coleção › ambiente › globais.")
                .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
            ScrollView { KVTable(rows: $draft, resolver: .empty, keyPlaceholder: "nome") }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salvar") {
                    app.globals = draft
                    app.saveGlobals()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DS.Space.l + 4)
        .frame(width: 640, height: 440)
        .onAppear { draft = app.globals }
    }
}

/// Auth e variáveis da coleção (Figma 03, com “Quem usa”).
struct CollectionAuthSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let collectionID: UUID
    @State private var draft: Model.Collection?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            if let c = Binding($draft) {
                Text(c.wrappedValue.name).font(DS.Font.title2)
                Text("Autenticação").font(DS.Font.headline)
                Picker("Tipo", selection: Binding(
                    get: { Self.kind(c.wrappedValue.auth) },
                    set: { k in
                        switch k {
                        case "Basic": c.wrappedValue.auth = .basic(username: "", password: "")
                        case "Bearer Token": c.wrappedValue.auth = .bearer(token: "{{token}}")
                        case "API Key": c.wrappedValue.auth = .apiKey(key: "X-API-Key", value: "", location: .header)
                        default: c.wrappedValue.auth = .none
                        }
                    })) {
                    ForEach(["Nenhuma", "Basic", "Bearer Token", "API Key"], id: \.self) { Text($0).tag($0) }
                }
                .frame(maxWidth: 280)
                AuthFields(auth: c.auth, resolver: VariableResolver(request: nil, folders: [], collection: c.wrappedValue,
                                                                    environment: app.activeEnvironment, globals: app.globals))
                let users = c.wrappedValue.requestsInheritingCollectionAuth
                Text("Quem usa (\(users.count))").font(DS.Font.headline).padding(.top, DS.Space.s)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(users) { r in
                            HStack { MethodBadge(r.method.rawValue).frame(width: 36, alignment: .leading); Text(r.name).font(DS.Font.callout) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                HStack {
                    Text("Renovar no 401 com").font(DS.Font.headline)
                    Picker("", selection: c.renewRequestID) {
                        Text("Desligado").tag(UUID?.none)
                        ForEach(c.wrappedValue.allRequests.map(\.request)) { r in
                            Text("\(r.method.rawValue)  \(r.name)").tag(Optional(r.id))
                        }
                    }
                    .labelsHidden().frame(maxWidth: 300)
                }
                .padding(.top, DS.Space.s)
                Text("Quando um pedido desta coleção recebe 401, roda este pedido (as regras Capturar dele atualizam o token) e repete uma vez.")
                    .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                Text("Variáveis da coleção").font(DS.Font.headline).padding(.top, DS.Space.s)
                KVTable(rows: c.variables, resolver: .empty, keyPlaceholder: "nome")
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Salvar") {
                        if let draft { app.update(draft) }
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(DS.Space.l + 4)
        .frame(width: 620, height: 600)
        .onAppear { draft = app.collection(collectionID) }
    }

    static func kind(_ a: Auth) -> String {
        switch a {
        case .basic: "Basic"
        case .bearer: "Bearer Token"
        case .apiKey: "API Key"
        default: "Nenhuma"
        }
    }
}

/// Gerar código (Figma 10).
struct CodeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let tab: RequestTab
    @AppStorage("codeLanguage") private var language = CodeExporter.Language.curl.rawValue
    @State private var resolveVariables = true

    var body: some View {
        let lang = CodeExporter.Language(rawValue: language) ?? .curl
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack {
                Text("Gerar código").font(DS.Font.title2)
                Spacer()
                Toggle("Trocar {{variáveis}} pelos valores", isOn: $resolveVariables).toggleStyle(.checkbox).font(DS.Font.callout)
            }
            Picker("", selection: $language) {
                ForEach(CodeExporter.Language.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden()
            CodeView(text: .constant(code(lang)), editable: false, json: false, resolver: resolveVariables ? nil : app.resolver(for: tab))
                .background(DS.Background.code, in: RoundedRectangle(cornerRadius: DS.Radius.l))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l))
            if resolveVariables, app.activeEnvironment?.variables.contains(where: \.secret) == true {
                Label("O código pode conter valores secretos do ambiente.", systemImage: "exclamationmark.triangle")
                    .font(DS.Font.callout).foregroundStyle(DS.Status.warning)
            }
            HStack {
                Spacer()
                Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code(lang), forType: .string)
                    app.showToast("\(lang.rawValue) copiado")
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DS.Space.l + 4)
        .frame(width: 720, height: 480)
    }

    private func code(_ lang: CodeExporter.Language) -> String {
        let resolver = resolveVariables ? app.resolver(for: tab) : .empty
        do {
            var r = tab.request
            if r.url.isEmpty { return "// Digite uma URL primeiro." }
            if !resolveVariables && !r.url.contains("://") && !r.url.hasPrefix("{{") { r.url = "http://" + r.url }
            let http = try RequestBuilder.build(r, folders: app.folders(for: tab), collection: app.collection(tab.collectionID), resolver: resolver)
            var code = CodeExporter.code(http, language: lang)
            // Sem resolver, a URL vem com %7B%7B…%7D%7D; mostra as chaves de volta.
            if !resolveVariables { code = code.replacingOccurrences(of: "%7B%7B", with: "{{").replacingOccurrences(of: "%7D%7D", with: "}}") }
            return code
        } catch {
            return "// \(error.localizedDescription)"
        }
    }
}

/// Ajustes (Figma 08).
struct SettingsView: View {
    @AppStorage(Pref.appearance) private var appearance = "auto"
    @AppStorage(Pref.followRedirects) private var follow = true
    @AppStorage(Pref.verifySSL) private var verify = true
    @AppStorage(Pref.timeout) private var timeout = 0.0
    @AppStorage(Pref.userAgent) private var userAgent = "Wireport/1.0 (macOS)"
    @AppStorage(Pref.confirmProduction) private var confirmProduction = true
    @AppStorage(Pref.saveHistory) private var saveHistory = true

    var body: some View {
        TabView {
            Form {
                Picker("Aparência", selection: $appearance) {
                    Text("Automática").tag("auto")
                    Text("Clara").tag("light")
                    Text("Escura").tag("dark")
                }
                Toggle("Guardar histórico de envios", isOn: $saveHistory)
                Toggle("Confirmar antes de alterar dados em Produção", isOn: $confirmProduction)
                LabeledContent("Dados") {
                    Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([WorkspaceStore.defaultRoot]) }
                }
            }
            .tabItem { Label("Geral", systemImage: "gearshape") }

            Form {
                Toggle("Seguir redirecionamentos (até 21)", isOn: $follow)
                Toggle("Verificar certificado SSL", isOn: $verify)
                Picker("Tempo limite", selection: $timeout) {
                    Text("Sem limite").tag(0.0)
                    Text("10 s").tag(10.0)
                    Text("30 s").tag(30.0)
                    Text("1 min").tag(60.0)
                    Text("5 min").tag(300.0)
                }
                TextField("User-Agent", text: $userAgent)
            }
            .tabItem { Label("Pedidos", systemImage: "paperplane") }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 320)
    }
}
