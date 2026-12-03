import AppKit
import DesignSystem
import HTTPCore
import Model
import Scripting
import SwiftUI
import UniformTypeIdentifiers

/// Painel da resposta (Figma 01 e estados 07a–e).
struct ResponsePane: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab

    var body: some View {
        Group {
            switch tab.state {
            case .idle: IdleState(tab: tab)
            case .sending(let since): SendingState(tab: tab, since: since)
            case .failed(let error): FailedState(tab: tab, error: error)
            case .done(let response): ResponseContent(tab: tab, response: response)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Background.window)
        .animation(DS.Motion.base, value: stateKey)
    }

    private var stateKey: Int {
        switch tab.state {
        case .idle: 0
        case .sending: 1
        case .failed: 2
        case .done: 3
        }
    }
}

// MARK: - Estados (Figma 07)

struct IdleState: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab
    var body: some View {
        VStack(spacing: DS.Space.m) {
            IconBubble("paperplane", tint: DS.Status.info, soft: DS.Status.infoSoft)
            Text("Pronto para enviar").font(DS.Font.title3)
            HStack(spacing: 4) {
                Text("Aperte")
                KeyCap("⌘")
                KeyCap("↩")
                Text("ou clique em Enviar.")
            }
            .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
            let missing = app.resolver(for: tab).missing(in: tab.request.url)
            if !missing.isEmpty {
                VStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Status.warning)
                        Text("Sem valor no ambiente \(app.activeEnvironment?.name ?? "atual"):")
                    }
                    HStack { ForEach(missing, id: \.self) { VariableChip($0, resolved: false) } }
                    Button("Abrir ambiente") {
                        if let id = app.activeEnvironmentID { app.editingEnvironment = id } else { app.editingGlobals = true }
                    }
                    .buttonStyle(.link)
                }
                .font(DS.Font.callout)
                .padding(DS.Space.m)
                .background(DS.Status.warningSoft, in: RoundedRectangle(cornerRadius: DS.Radius.l))
                .padding(.top, DS.Space.s)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(DS.Fill.primary, in: RoundedRectangle(cornerRadius: DS.Radius.s))
    }
}

struct SendingState: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab
    let since: Date

    var body: some View {
        VStack(spacing: DS.Space.m) {
            ProgressView().controlSize(.regular)
            TimelineView(.periodic(from: since, by: 0.1)) { ctx in
                Text("Enviando… \(Format.duration(ctx.date.timeIntervalSince(since)))")
                    .font(DS.Font.codeStatus).foregroundStyle(DS.Label.secondary).monospacedDigit()
            }
            Text(tab.request.method.rawValue + " " + app.resolver(for: tab).resolve(tab.request.url))
                .font(DS.Font.codeSmall).foregroundStyle(DS.Label.tertiary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 360)
            Button("Cancelar") { app.cancel(tab) }
            Text("esc cancela · sem limite de tempo (Ajustes)").font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FailedState: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab
    let error: SendError

    var body: some View {
        VStack(spacing: DS.Space.m) {
            if error.stage == .cancelled {
                IconBubble("stop.circle", tint: DSColor(0x6B7280, dark: 0xA1A1AA), soft: DS.Fill.secondary)
                Text("Envio cancelado").font(DS.Font.title3)
            } else {
                IconBubble(icon, tint: DS.Status.danger, soft: DS.Status.dangerSoft)
                Text(title).font(DS.Font.title3)
                Text(error.message).font(DS.Font.body).foregroundStyle(DS.Label.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 380).textSelection(.enabled)
                StageStrip(failed: error.stage)
                if error.stage == .script, !tab.console.isEmpty {
                    ConsoleBox(lines: tab.console).frame(maxWidth: 460, maxHeight: 160)
                }
            }
            HStack {
                Button("Tentar de novo") { app.send(tab) }.keyboardShortcut(.return, modifiers: .command)
                if error.stage == .script {
                    Button("Abrir script") { tab.section = .scripts }
                }
                if error.stage == .tls {
                    Button("Desligar verificação de SSL") {
                        UserDefaults.standard.set(false, forKey: Pref.verifySSL)
                        app.send(tab)
                    }
                }
            }
            .padding(.top, DS.Space.xs)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var icon: String {
        switch error.stage {
        case .dns: "network.slash"
        case .tcp: "bolt.horizontal.circle"
        case .tls: "lock.slash"
        case .url: "link.badge.plus"
        case .script: "curlybraces"
        default: "exclamationmark.triangle"
        }
    }

    private var title: String {
        switch error.stage {
        case .url: "Não deu para montar o pedido"
        case .dns: "Servidor não encontrado"
        case .tcp: "Não conectou"
        case .tls: "Conexão segura falhou"
        case .http: "Resposta inválida"
        case .script: "O script parou o envio"
        default: "O envio falhou"
        }
    }
}

/// DNS → TCP → TLS → HTTP, marcando onde parou (Figma 07c).
struct StageStrip: View {
    let failed: SendError.Stage
    private let stages: [(SendError.Stage, String)] = [(.dns, "DNS"), (.tcp, "TCP"), (.tls, "TLS"), (.http, "HTTP")]

    var body: some View {
        if let index = stages.firstIndex(where: { $0.0 == failed }) {
            HStack(spacing: 6) {
                ForEach(Array(stages.enumerated()), id: \.offset) { i, s in
                    HStack(spacing: 4) {
                        Image(systemName: i < index ? "checkmark.circle.fill" : i == index ? "xmark.circle.fill" : "circle")
                            .foregroundStyle(i < index ? DS.Status.success : i == index ? DS.Status.danger : DSColor(0x787880, 0.4, dark: 0x787880, 0.6))
                        Text(s.1).foregroundStyle(i <= index ? DS.Label.primary : DS.Label.tertiary)
                    }
                    if i < stages.count - 1 { Rectangle().fill(DS.separator).frame(width: 16, height: 1) }
                }
            }
            .font(DS.Font.caption)
        }
    }
}

// MARK: - Resposta

struct ResponseContent: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab
    let response: HTTPResponse

    var body: some View {
        VStack(spacing: 0) {
            StatusLine(tab: tab, response: response)
            SectionTabs(sectionTabs, selection: $tab.responseSection)
                .padding(.horizontal, DS.Space.l + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            Group {
                switch tab.responseSection {
                case .body: BodyView(tab: tab, response: response)
                case .headers: HeadersTable(headers: response.headers)
                case .cookies: CookiesView(response: response)
                case .tests: TestsView(tab: tab)
                case .captures: CapturesView(results: tab.captureResults)
                case .timeline: TimelineDetail(tab: tab, response: response)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            FooterLine(response: response)
        }
    }

    private var sectionTabs: [SectionTabs<ResponseSection>.Tab] {
        var t: [SectionTabs<ResponseSection>.Tab] = [
            .init(.body, "Corpo"),
            .init(.headers, "Headers", badge: "\(response.headers.count)"),
            .init(.cookies, "Cookies", badge: Cookies.parse(response.headers).isEmpty ? nil : "\(Cookies.parse(response.headers).count)"),
        ]
        if !tab.testResults.isEmpty || !tab.console.isEmpty || !tab.scriptFailures.isEmpty {
            let ran = tab.testResults.filter { !$0.skipped }
            let ok = ran.filter(\.passed).count
            let clean = ok == ran.count && tab.scriptFailures.isEmpty
            t.append(.init(.tests, "Testes", badge: ran.isEmpty ? (tab.scriptFailures.isEmpty ? nil : "!") : "\(ok)/\(ran.count)",
                           badgeTint: clean ? Color(nsColor: DS.Status.success.nsColor) : Color(nsColor: DS.Status.danger.nsColor)))
        }
        if !tab.captureResults.isEmpty {
            let ok = tab.captureResults.filter { $0.value != nil }.count
            t.append(.init(.captures, "Capturas", badge: "\(ok)/\(tab.captureResults.count)",
                           badgeTint: ok == tab.captureResults.count ? Color(nsColor: DS.Status.success.nsColor) : Color(nsColor: DS.Status.warning.nsColor)))
        }
        t.append(.init(.timeline, "Linha do tempo"))
        return t
    }
}

/// “● 200 OK  184 ms · 1,2 KB · agora” + copiar / salvar (Figma 01).
struct StatusLine: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab
    let response: HTTPResponse

    var body: some View {
        HStack(spacing: DS.Space.s) {
            StatusPill("\(response.status) \(response.reason)", tone: StatusPill.tone(forStatus: response.status))
            Group {
                Text(Format.duration(response.timings.total))
                Text("·")
                Text(Format.size(response.size))
                Text("·")
                TimelineView(.periodic(from: response.sentAt, by: 30)) { _ in Text(Format.ago(response.sentAt)) }
            }
            .font(DS.Font.codeSmall)
            .foregroundStyle(DS.Label.secondary)
            if let via = tab.renewedVia {
                Label("renovado via \(via)", systemImage: "arrow.clockwise")
                    .font(DS.Font.callout).foregroundStyle(DS.Status.info)
                    .help("O primeiro envio voltou 401; o Wireport rodou “\(via)”, guardou o token novo e repetiu este pedido.")
            }
            if !response.redirects.isEmpty {
                Text("↪ \(response.redirects.count)").font(DS.Font.codeSmall).foregroundStyle(DS.Status.info)
                    .help("\(response.redirects.count) redirecionamento(s) — veja a Linha do tempo")
            }
            Spacer()
            IconButton("doc.on.doc", help: "Copiar corpo") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(decoding: response.body, as: UTF8.self), forType: .string)
                app.showToast("Corpo copiado")
            }
            IconButton("square.and.arrow.down", help: "Salvar corpo em arquivo…") { saveBody() }
        }
        .padding(.horizontal, DS.Space.l + 4)
        .frame(height: 44)
    }

    private func saveBody() {
        let panel = NSSavePanel()
        let ext: String = {
            let ct = response.contentType?.lowercased() ?? ""
            if ct.contains("json") { return "json" }
            if ct.contains("html") { return "html" }
            if ct.contains("png") { return "png" }
            if ct.contains("jpeg") { return "jpg" }
            if ct.contains("pdf") { return "pdf" }
            if ct.contains("xml") { return "xml" }
            return ct.hasPrefix("text/") ? "txt" : "bin"
        }()
        panel.nameFieldStringValue = "resposta.\(ext)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try response.body.write(to: url) } catch { app.showToast("Não salvou: \(error.localizedDescription)", error: true) }
    }
}

struct BodyView: View {
    @Environment(AppModel.self) private var app
    @Bindable var tab: RequestTab
    let response: HTTPResponse
    @State private var saving: SaveTarget?

    var body: some View {
        let preview = Rules.preview(response.body)
        let text: String? = if case .text(let t) = preview { t } else { nil }
        let isJSON = text.map { JSONText.isJSON($0) } ?? false
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.s) {
                Picker("", selection: $tab.pretty) {
                    Text("Pretty").tag(true)
                    Text("Raw").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                .disabled(text == nil)
                Tag(kindLabel(isJSON: isJSON))
                Spacer()
                if tab.showSearch {
                    TextField("Buscar", text: $tab.search).textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 160)
                        .onExitCommand { tab.showSearch = false; tab.search = "" }
                }
                IconButton("text.word.spacing", help: tab.wrap ? "Não quebrar linhas" : "Quebrar linhas") { tab.wrap.toggle() }
                IconButton("magnifyingglass", help: "Buscar no corpo (⌘F)") { tab.showSearch.toggle(); if !tab.showSearch { tab.search = "" } }
            }
            .padding(.horizontal, DS.Space.l)
            .frame(height: 38)

            switch preview {
            case .text(let raw):
                let filtered = filteredText(raw, isJSON: isJSON)
                let source = filtered ?? raw
                let shown = tab.pretty && isJSON && source.utf8.count <= Rules.autoFormatLimit ? (JSONText.pretty(source) ?? source) : source
                if let path = tab.filterPath {
                    FilterBar(path: path, missing: filtered == nil) { tab.filterPath = nil }
                }
                CodeView(text: .constant(shown), editable: false, json: isJSON, resolver: nil, wrap: tab.wrap, search: tab.search,
                         valueMenu: { hit, rect in menu(for: hit, rect: rect, shown: shown) })
                    .background(DS.Background.code)
                    .popover(item: $saving, attachmentAnchor: .rect(.rect(saving?.anchor ?? .zero)), arrowEdge: .bottom) { target in
                        SaveVariablePopover(target: target) { name, asRule in
                            app.storeValue(target.value, as: name, path: target.path, asRule: asRule, in: tab)
                            saving = nil
                        } cancel: { saving = nil }
                    }
            case .binary:
                BinaryNotice(response: response, title: "Corpo binário", detail: "Não dá para mostrar como texto.")
            case .tooLarge:
                BinaryNotice(response: response, title: "Corpo grande demais", detail: "Acima de 15 MB o Wireport não mostra o corpo, para não travar.")
            }
        }
    }

    /// Com filtro ativo: só o pedaço do corpo naquele caminho (como JSON). `nil` se não existe.
    private func filteredText(_ raw: String, isJSON: Bool) -> String? {
        guard let path = tab.filterPath, isJSON,
              let json = try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed),
              let value = JSONPath.value(at: path, in: json) else { return nil }
        return JSONPath.literal(value)
    }

    /// Menu do clique direito num valor (Figma 11).
    private func menu(for hit: JSONLocator.Hit, rect: CGRect, shown: String) -> [ValueMenuItem] {
        guard let json = try? JSONSerialization.jsonObject(with: Data(shown.utf8), options: .fragmentsAllowed),
              let value = JSONPath.value(at: hit.path, in: json) else { return [] }
        // Com filtro, o texto mostrado começa no caminho filtrado.
        let base = tab.filterPath.flatMap { try? JSONPath.parse($0) } ?? []
        let segments = base + hit.segments
        let path = JSONPath.format(segments)
        let text = JSONPath.stringify(value)
        let literal = JSONPath.literal(value)
        let short = literal.count > 24 ? String(literal.prefix(23)) + "…" : literal
        return [
            ValueMenuItem(title: "Copiar valor", key: "c") { copy(text) },
            ValueMenuItem(title: "Copiar caminho  \(path)") { copy(path) },
            ValueMenuItem(title: "Guardar como variável…", separatorBefore: true) {
                saving = SaveTarget(path: path, value: text, name: VariableName.suggest(for: segments), anchor: rect)
            },
            ValueMenuItem(title: "Usar num teste: é igual a \(short)") {
                app.addEqualityTest(path: path, accessor: JSONPath.jsAccessor(segments), literal: literal, in: tab)
            },
            ValueMenuItem(title: "Filtrar resposta por este caminho") { tab.filterPath = path },
        ]
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func kindLabel(isJSON: Bool) -> String {
        if isJSON { return "JSON" }
        let ct = (response.contentType ?? "").split(separator: ";").first.map(String.init) ?? ""
        return ct.isEmpty ? "Texto" : ct
    }
}

struct BinaryNotice: View {
    let response: HTTPResponse
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: DS.Space.m) {
            if let image = NSImage(data: response.body), response.body.count < 20_000_000 {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 360, maxHeight: 260)
                    .background(DS.Fill.quaternary).clipShape(RoundedRectangle(cornerRadius: DS.Radius.l))
                Text("\(response.contentType ?? "imagem") · \(Int(image.size.width))×\(Int(image.size.height)) · \(Format.size(response.body.count))")
                    .font(DS.Font.codeSmall).foregroundStyle(DS.Label.secondary)
            } else {
                IconBubble("doc.zipper", tint: DS.Status.info, soft: DS.Status.infoSoft)
                Text(title).font(DS.Font.title3)
                Text("\(detail)\n\(response.contentType ?? "tipo desconhecido") · \(Format.size(response.body.count))")
                    .font(DS.Font.callout).foregroundStyle(DS.Label.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HeadersTable: View {
    let headers: [HTTPHeader]
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
                        Text(h.name).font(DS.Font.code).foregroundStyle(DS.Code.key).frame(width: 190, alignment: .leading)
                            .lineLimit(1).truncationMode(.middle)
                        Text(h.value).font(DS.Font.code).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .textSelection(.enabled)
                    .padding(.horizontal, DS.Space.l + 4).padding(.vertical, 6)
                    Divider().padding(.leading, DS.Space.l + 4)
                }
            }
        }
    }
}

enum Cookies {
    struct Cookie: Hashable { var name: String; var value: String; var attributes: String }

    static func parse(_ headers: [HTTPHeader]) -> [Cookie] {
        headers.filter { $0.name.caseInsensitiveCompare("Set-Cookie") == .orderedSame }.flatMap { h -> [Cookie] in
            // allHeaderFields junta vários Set-Cookie com “, ”; separa só onde vem “nome=”.
            var parts: [String] = []
            for piece in h.value.components(separatedBy: ", ") {
                let head = piece.split(separator: ";").first.map(String.init) ?? ""
                let name = head.split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
                if head.contains("="), !name.contains(" ") || parts.isEmpty {
                    parts.append(piece)
                } else {
                    parts[parts.count - 1] += ", " + piece   // pedaço de Expires=Wed, 21 Oct…
                }
            }
            return parts.compactMap { part in
                let fields = part.split(separator: ";", maxSplits: 1)
                let kv = fields.first?.split(separator: "=", maxSplits: 1) ?? []
                guard kv.count == 2 else { return nil }
                return Cookie(name: kv[0].trimmingCharacters(in: .whitespaces), value: String(kv[1]),
                              attributes: fields.count > 1 ? fields[1].trimmingCharacters(in: .whitespaces) : "")
            }
        }
    }
}

struct CookiesView: View {
    let response: HTTPResponse
    var body: some View {
        let cookies = Cookies.parse(response.headers)
        if cookies.isEmpty {
            Text("A resposta não trouxe cookies.").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(cookies, id: \.self) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(c.name).font(DS.Font.code).foregroundStyle(DS.Code.key)
                                Text(c.value).font(DS.Font.code)
                            }
                            if !c.attributes.isEmpty { Text(c.attributes).font(DS.Font.codeSmall).foregroundStyle(DS.Label.tertiary) }
                        }
                        .textSelection(.enabled)
                        .padding(.horizontal, DS.Space.l + 4).padding(.vertical, 8)
                        Divider()
                    }
                }
            }
        }
    }
}

struct CapturesView: View {
    let results: [CaptureResult]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.offset) { _, r in
                    HStack(spacing: DS.Space.s) {
                        Image(systemName: r.value != nil ? "checkmark.circle.fill" : r.skipped ? "minus.circle" : "exclamationmark.triangle.fill")
                            .foregroundStyle(r.value != nil ? DS.Status.success : r.skipped ? DSColor(0x6B7280, dark: 0xA1A1AA) : DS.Status.warning)
                        VariableChip(r.rule.variable)
                        Text("←").foregroundStyle(DS.Label.tertiary)
                        Text(r.rule.source == .body || r.rule.source == .header || r.rule.source == .cookie ? r.rule.path : r.rule.source.label)
                            .font(DS.Font.codeSmall).foregroundStyle(DS.Label.secondary)
                        Spacer()
                        if let v = r.value {
                            Text(v).font(DS.Font.codeSmall).lineLimit(1).truncationMode(.tail).frame(maxWidth: 240, alignment: .trailing)
                                .textSelection(.enabled)
                        } else if let e = r.error {
                            Text(e).font(DS.Font.subheadline).foregroundStyle(DS.Label.secondary)
                        }
                    }
                    .padding(.horizontal, DS.Space.l + 4).padding(.vertical, 8)
                    Divider()
                }
                Text("Gravadas em: " + Set(results.filter { $0.value != nil }.map(\.rule.target.label)).sorted().joined(separator: ", "))
                    .font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary).padding(DS.Space.l + 4)
            }
        }
    }
}

/// Resultados dos scripts pm.* (Figma 04): “3 de 4 passaram”, barra por teste, filtro Todos/Falhas e console.
struct TestsView: View {
    @Bindable var tab: RequestTab
    @State private var onlyFailures = false

    var body: some View {
        let ran = tab.testResults.filter { !$0.skipped }
        let failed = tab.testResults.filter { !$0.passed }
        let shown = onlyFailures ? failed : tab.testResults
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(summary(ran: ran)).font(DS.Font.headline)
                    Spacer()
                    if !failed.isEmpty {
                        Picker("", selection: $onlyFailures) {
                            Text("Todos").tag(false)
                            Text("Falhas \(failed.count)").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                    }
                }
                .padding(.horizontal, DS.Space.l + 4).padding(.top, DS.Space.m)
                if !tab.testResults.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(Array(tab.testResults.enumerated()), id: \.offset) { _, t in
                            Capsule().fill(t.skipped ? AnyShapeStyle(DS.Fill.primary) : t.passed ? AnyShapeStyle(DS.Status.success) : AnyShapeStyle(DS.Status.danger))
                                .frame(height: 4)
                        }
                    }
                    .padding(.horizontal, DS.Space.l + 4).padding(.top, DS.Space.s)
                }
                Divider().padding(.top, DS.Space.m)

                ForEach(Array(tab.scriptFailures.enumerated()), id: \.offset) { _, f in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Status.danger)
                        Text(AppModel.describe(f)).foregroundStyle(DS.Status.danger).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(DS.Font.body)
                    .padding(.horizontal, DS.Space.l + 4).padding(.vertical, 7)
                }
                ForEach(Array(shown.enumerated()), id: \.offset) { _, t in TestRow(test: t) }

                HStack {
                    Label("Console", systemImage: "chevron.right").font(DS.Font.subheadline.weight(.semibold))
                        .foregroundStyle(DS.Label.secondary)
                    Spacer()
                    if !tab.console.isEmpty { Button("Limpar") { tab.console = [] }.buttonStyle(.link).font(DS.Font.subheadline) }
                }
                .padding(.horizontal, DS.Space.l + 4).padding(.top, DS.Space.l)
                ConsoleBox(lines: tab.console)
                    .padding(.horizontal, DS.Space.l + 4).padding(.top, DS.Space.xs).padding(.bottom, DS.Space.l)
            }
        }
    }

    private func summary(ran: [TestResult]) -> String {
        if ran.isEmpty { return tab.scriptFailures.isEmpty ? "Nenhum pm.test neste envio" : "O script parou antes dos testes" }
        let ok = ran.filter(\.passed).count
        if ok == ran.count { return ran.count == 1 ? "1 teste passou" : "Todos os \(ran.count) passaram" }
        return "\(ok) de \(ran.count) passaram"
    }
}

struct TestRow: View {
    let test: TestResult

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: test.skipped ? "minus.circle" : test.passed ? "checkmark.circle" : "xmark.circle")
                .foregroundStyle(test.skipped ? AnyShapeStyle(DS.Label.tertiary) : test.passed ? AnyShapeStyle(DS.Status.success) : AnyShapeStyle(DS.Status.danger))
            Text((test.phase == .prerequest ? "(Antes do pedido) " : "") + test.name)
                .foregroundStyle(test.skipped ? DS.Label.tertiary : DS.Label.primary)
                .lineLimit(1)
            if test.source != "pedido" {
                Text(test.source).font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary).lineLimit(1)
            }
            Spacer(minLength: DS.Space.m)
            if let e = test.error, !test.passed {
                Text(e.replacingOccurrences(of: "AssertionError: ", with: ""))
                    .font(DS.Font.callout).foregroundStyle(DS.Status.danger).lineLimit(2).multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
                    .help((test.line.map { "Linha \($0) · " } ?? "") + e)
            } else {
                Text(test.skipped ? "pulado" : "\(Int(test.ms)) ms").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
            }
        }
        .font(DS.Font.body)
        .padding(.horizontal, DS.Space.l + 4)
        .padding(.vertical, 6)
    }
}

/// Saída de console.log e mudanças de variáveis (Figma 04, spec 6).
struct ConsoleBox: View {
    let lines: [ConsoleLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if lines.isEmpty {
                Text("Vazio. console.log(...) e pm.environment.set(...) aparecem aqui.")
                    .font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(line.level == "error" ? "×" : line.level == "warn" ? "!" : "›").foregroundStyle(DS.Label.tertiary)
                    Text(prefix(line) + line.text)
                        .foregroundStyle(color(line))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(DS.Font.codeSmall)
            }
        }
        .padding(DS.Space.s + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Background.code, in: RoundedRectangle(cornerRadius: DS.Radius.l))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))
    }

    private func prefix(_ l: ConsoleLine) -> String {
        var p = l.phase == .prerequest ? "antes: " : ""
        if l.source != "pedido", !l.source.isEmpty { p += "[\(l.source)] " }
        return p
    }

    private func color(_ l: ConsoleLine) -> AnyShapeStyle {
        switch l.level {
        case "error": AnyShapeStyle(DS.Status.danger)
        case "warn": AnyShapeStyle(DS.Status.warning)
        case "var": AnyShapeStyle(DS.Code.variable)
        default: AnyShapeStyle(DS.Label.secondary)
        }
    }
}

/// Linha do tempo: barras DNS/TCP/TLS/espera/download, redirecionamentos e o que foi enviado.
struct TimelineDetail: View {
    let tab: RequestTab
    let response: HTTPResponse

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                let t = response.timings
                let phases: [(String, TimeInterval?, DSColor)] = [
                    ("DNS", t.dns, DS.Method.head), ("TCP", t.tcp, DS.Method.put), ("TLS", t.tls, DS.Method.patch),
                    ("Esperando (TTFB)", t.ttfb, DS.Method.post),
                    ("Download", t.ttfb.map { max(0, t.total - $0 - (t.dns ?? 0) - (t.tcp ?? 0) - (t.tls ?? 0)) }, DS.Method.get),
                ]
                let total = max(t.total, 0.001)
                let starts = phases.indices.map { i in phases.prefix(i).compactMap(\.1).reduce(0, +) }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(phases.enumerated()), id: \.offset) { i, p in
                        if let d = p.1 {
                            let start = starts[i]
                            HStack(spacing: DS.Space.s) {
                                Text(p.0).font(DS.Font.callout).frame(width: 120, alignment: .leading)
                                GeometryReader { g in
                                    RoundedRectangle(cornerRadius: 2).fill(p.2)
                                        .frame(width: max(2, g.size.width * d / total), height: 8)
                                        .offset(x: g.size.width * min(start, total) / total)
                                        .frame(maxHeight: .infinity)
                                }
                                .frame(height: 14)
                                Text(Format.duration(d)).font(DS.Font.codeSmall).foregroundStyle(DS.Label.secondary).frame(width: 64, alignment: .trailing)
                            }
                        }
                    }
                    HStack {
                        Text("Total").font(DS.Font.headline).frame(width: 120, alignment: .leading)
                        Spacer()
                        Text(Format.duration(t.total)).font(DS.Font.codeStatus)
                    }
                    if t.dns == nil && t.tcp == nil {
                        Text("Conexão reaproveitada: sem DNS/TCP/TLS neste envio.").font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
                    }
                }

                if !response.redirects.isEmpty {
                    SectionHeader(title: "Redirecionamentos")
                    ForEach(Array(response.redirects.enumerated()), id: \.offset) { _, hop in
                        HStack(spacing: DS.Space.s) {
                            StatusPill("\(hop.status)", tone: .info)
                            Text(hop.to.absoluteString).font(DS.Font.codeSmall).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        }
                    }
                }

                SectionHeader(title: "Pedido enviado")
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(tab.request.method.rawValue) \(response.url.absoluteString)").font(DS.Font.code).foregroundStyle(DS.Label.primary)
                    ForEach(Array(response.requestHeaders.enumerated()), id: \.offset) { _, h in
                        (Text(h.name + ": ").foregroundStyle(DS.Code.key) + Text(h.value)).font(DS.Font.codeSmall)
                    }
                }
                .textSelection(.enabled)
                .padding(DS.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Background.code, in: RoundedRectangle(cornerRadius: DS.Radius.l))
            }
            .padding(DS.Space.l + 4)
        }
    }
}

/// Rodapé: HTTP/2 · TLS 1.3 · IP · DNS · TCP · TLS · TTFB (Figma 01).
struct FooterLine: View {
    let response: HTTPResponse
    var body: some View {
        let t = response.timings
        var parts = [response.httpVersion]
        if let tls = response.tlsVersion { parts.append(tls) }
        if let ip = response.remoteAddress { parts.append(ip) }
        var steps: [String] = []
        if let d = t.dns { steps.append("DNS \(Format.duration(d))") }
        if let d = t.tcp { steps.append("TCP \(Format.duration(d))") }
        if let d = t.tls { steps.append("TLS \(Format.duration(d))") }
        if let d = t.ttfb { steps.append("TTFB \(Format.duration(d))") }
        return HStack(spacing: DS.Space.m) {
            ForEach(parts, id: \.self) { Text($0) }
            Text(steps.joined(separator: " · "))
            Spacer()
        }
        .font(DS.Font.footnote)
        .foregroundStyle(DS.Label.tertiary)
        .padding(.horizontal, DS.Space.l + 4)
        .frame(height: 28)
        .textSelection(.enabled)
    }
}

struct SaveTarget: Identifiable {
    var id: String { path }
    var path: String
    var value: String
    var name: String
    var anchor: CGRect
}

/// Popover “Guardar $.user.id” (Figma 11): nome + “Atualizar a cada resposta (vira regra)”.
struct SaveVariablePopover: View {
    @Environment(AppModel.self) private var app
    let target: SaveTarget
    let save: (_ name: String, _ asRule: Bool) -> Void
    let cancel: () -> Void
    @State private var name = ""
    @State private var asRule = true
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("Guardar \(target.path)").font(DS.Font.bodyEmphasized).lineLimit(1).truncationMode(.middle)
            HStack(spacing: DS.Space.s) {
                Text("Nome").foregroundStyle(DS.Label.secondary)
                TextField("", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(DS.Font.code)
                    .focused($focused)
                    .onSubmit(submit)
            }
            Toggle("Atualizar a cada resposta (vira regra)", isOn: $asRule)
                .toggleStyle(.checkbox)
            Text("Vai para \(app.activeEnvironment.map { "o ambiente \($0.name)" } ?? "as variáveis globais") · valor \(preview)")
                .font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary).lineLimit(1).truncationMode(.middle)
            HStack {
                Button("Cancelar", action: cancel).keyboardShortcut(.cancelAction)
                Button("Guardar", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!VariableName.isValid(name))
            }
        }
        .padding(DS.Space.l)
        .frame(width: 300)
        .onAppear { name = target.name; focused = true }
    }

    private var preview: String { target.value.count > 28 ? String(target.value.prefix(27)) + "…" : target.value }

    private func submit() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard VariableName.isValid(n) else { return }
        save(n, asRule)
    }
}

/// Barra “Filtrado por $.user” acima do corpo.
struct FilterBar: View {
    let path: String
    let missing: Bool
    let clear: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(DS.Label.secondary)
            Text(missing ? "\(path) não existe nesta resposta — mostrando tudo" : "Filtrado por \(path)")
                .font(DS.Font.callout).foregroundStyle(missing ? AnyShapeStyle(DS.Label.secondary) : AnyShapeStyle(DS.Label.primary))
            Spacer()
            Button("Mostrar tudo", action: clear).buttonStyle(.link).font(DS.Font.callout)
        }
        .padding(.horizontal, DS.Space.l)
        .frame(height: 28)
        .background(DS.accentSoft)
    }
}
