import DesignSystem
import HTTPCore
import Model
import Scripting
import SwiftUI
import UniformTypeIdentifiers

/// Janela “Executar · Coleção” (Figma 05). Não bloqueia a janela principal.
public struct RunnerWindow: View {
    @Environment(AppModel.self) private var app
    public init() {}

    public var body: some View {
        if let id = app.runnerCollectionID, let c = app.collection(id), let run = app.run(for: id) {
            RunnerView(run: run, collection: c)
                .navigationTitle("Executar · \(c.name)")
        } else {
            VStack(spacing: DS.Space.s) {
                Image(systemName: "play.circle").font(.system(size: 28)).foregroundStyle(DS.Label.tertiary)
                Text("Escolha uma coleção para executar").foregroundStyle(DS.Label.secondary)
                Text("Clique direito na coleção → Executar coleção…, ou ⇧⌘R").font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct RunnerView: View {
    @Environment(AppModel.self) private var app
    @Bindable var run: CollectionRun
    let collection: Model.Collection

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(DS.Label.secondary)
                Text("Executar · \(collection.name)").font(DS.Font.headline)
                Spacer()
                EnvironmentPicker()
            }
            .padding(.leading, 84)
            .padding(.trailing, DS.Space.m)
            .frame(height: 44)
            .background(DS.Background.toolbar)
            Divider()
            HStack(spacing: 0) {
                RunnerOptions(run: run, collection: collection)
                    .frame(width: 270)
                    .background(DS.Background.sidebar)
                Divider()
                RunnerResults(run: run)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let row = run.row(run.selectedRow) {
                    Divider()
                    RunnerInspector(row: row) { run.selectedRow = nil }
                        .frame(width: 380)
                        .transition(.move(edge: .trailing))
                }
            }
        }
        .background(DS.Background.window)
        .ignoresSafeArea(.container, edges: .top)
        .animation(DS.Motion.base, value: run.selectedRow)
    }
}

// MARK: - Opções (coluna da esquerda)

struct RunnerOptions: View {
    @Environment(AppModel.self) private var app
    @Bindable var run: CollectionRun
    let collection: Model.Collection
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.s) {
                field("Iterações") {
                    TextField("", value: $run.iterations, format: .number).textFieldStyle(.roundedBorder).disabled(run.isRunning)
                }
                field("Atraso entre pedidos") {
                    HStack(spacing: 4) {
                        TextField("", value: $run.delayMs, format: .number).textFieldStyle(.roundedBorder).disabled(run.isRunning)
                        Text("ms").font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                    }
                }
            }
            field("Dados por iteração") {
                if let name = run.dataName {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text").foregroundStyle(DS.Label.secondary)
                        Text(name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { run.clearData() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(DS.Label.secondary).help("Tirar os dados")
                            .disabled(run.isRunning)
                    }
                    .font(DS.Font.body)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(DS.Background.window, in: RoundedRectangle(cornerRadius: DS.Radius.m))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.m).strokeBorder(DS.separator))
                    Text(dataSummary).font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button("Escolher CSV ou JSON…") { importing = true }.disabled(run.isRunning)
                    Text("Cada linha vira uma iteração; cada coluna, uma {{variável}}.")
                        .font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Parar na primeira falha", isOn: $run.stopOnFailure)
                Toggle("Guardar respostas para inspecionar", isOn: $run.keepResponses)
                Toggle("Manter variáveis alteradas pelos scripts", isOn: $run.keepVariables)
            }
            .toggleStyle(.checkbox)
            .disabled(run.isRunning)

            HStack {
                Text("Ordem · arraste para mudar").font(DS.Font.subheadline.weight(.semibold)).foregroundStyle(DS.Label.secondary)
                Spacer()
                Text("\(run.order.count - run.skipped.count) de \(run.order.count)").font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
            }
            .padding(.top, DS.Space.xs)
            List {
                ForEach(run.order, id: \.self) { id in
                    if let r = collection.request(id) {
                        HStack(spacing: 6) {
                            Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundStyle(DS.Label.tertiary)
                            Toggle("", isOn: Binding(get: { !run.skipped.contains(id) }, set: { on in
                                if on { run.skipped.remove(id) } else { run.skipped.insert(id) }
                                app.saveRunSelection(run)
                            }))
                            .toggleStyle(.checkbox).labelsHidden()
                            MethodBadge(r.method.rawValue).frame(width: 40, alignment: .leading)
                            Text(r.name).lineLimit(1)
                                .foregroundStyle(run.skipped.contains(id) ? DS.Label.tertiary : DS.Label.primary)
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                    }
                }
                .onMove { from, to in
                    run.order.move(fromOffsets: from, toOffset: to)
                    app.saveRunSelection(run)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .disabled(run.isRunning)

            HStack {
                Button("Parar") { run.stop() }.disabled(!run.isRunning)
                Spacer()
                Button {
                    run.start(app)
                } label: {
                    Label(run.results.isEmpty ? "Executar" : "Executar de novo",
                          systemImage: run.results.isEmpty ? "play.fill" : "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(run.isRunning || run.order.count == run.skipped.count)
            }
        }
        .padding(DS.Space.l)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .json, .plainText]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try run.loadData(try Data(contentsOf: url), name: url.lastPathComponent)
            } catch {
                app.showToast(error.localizedDescription, error: true)
            }
        }
    }

    private var dataSummary: String {
        let cols = run.dataColumns
        let lines = run.dataRows.count == 1 ? "1 linha" : "\(run.dataRows.count) linhas"
        guard !cols.isEmpty else { return lines }
        return "\(lines) · colunas \(cols.joined(separator: ", ")) viram \(cols.map { "{{\($0)}}" }.joined(separator: ", "))"
    }

    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(DS.Font.subheadline.weight(.semibold)).foregroundStyle(DS.Label.secondary)
            content()
        }
    }
}

// MARK: - Progresso e tabela

struct RunnerResults: View {
    @Bindable var run: CollectionRun

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DS.Font.title3)
                    Text(subtitle).font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
                }
                Spacer()
                counter("\(run.testsPassed)", "passaram", DS.Status.success)
                counter("\(run.failures)", "falharam", run.failures > 0 ? DS.Status.danger : nil)
                counter(run.results.isEmpty ? "—" : Format.duration(run.elapsed), "tempo", nil)
                counter(run.averageMs.map { "\($0) ms" } ?? "—", "média", nil)
            }
            .padding(.horizontal, DS.Space.l + 4).padding(.top, DS.Space.l)

            ProgressView(value: Double(run.finished), total: Double(max(1, run.totalPlanned)))
                .progressViewStyle(.linear)
                .tint(run.failures > 0 && !run.isRunning ? Color(nsColor: DS.Status.danger.nsColor) : DS.accent)
                .animation(.linear(duration: 0.2), value: run.finished)
                .padding(.horizontal, DS.Space.l + 4).padding(.top, DS.Space.m)

            if run.results.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(run.results.indices, id: \.self) { i in
                            Button { run.shownIteration = i } label: {
                                HStack(spacing: 4) {
                                    if run.results[i].contains(where: \.isFailure) {
                                        Circle().fill(DS.Status.danger).frame(width: 5, height: 5)
                                    }
                                    Text(run.iterationLabel(i))
                                }
                                .font(DS.Font.subheadline)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(i == run.shownIteration ? AnyShapeStyle(DS.Background.window) : AnyShapeStyle(DS.Fill.secondary),
                                            in: RoundedRectangle(cornerRadius: DS.Radius.m))
                                .overlay(RoundedRectangle(cornerRadius: DS.Radius.m)
                                    .strokeBorder(i == run.shownIteration ? DS.separator : .clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, DS.Space.l + 4)
                }
                .padding(.top, DS.Space.m)
            }

            HStack(spacing: 0) {
                Text("Pedido").frame(maxWidth: .infinity, alignment: .leading)
                Text("Status").frame(width: 170, alignment: .leading)
                Text("Tempo").frame(width: 70, alignment: .leading)
                Text("Testes").frame(width: 56, alignment: .leading)
            }
            .font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
            .padding(.horizontal, DS.Space.l + 4).padding(.top, DS.Space.m).padding(.bottom, 4)
            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        RunnerRow(row: row, selected: row.id == run.selectedRow)
                            .contentShape(Rectangle())
                            .onTapGesture { if row.state != .queued { run.selectedRow = row.id == run.selectedRow ? nil : row.id } }
                    }
                }
            }
        }
    }

    private var rows: [CollectionRun.Row] {
        if run.results.indices.contains(run.shownIteration) { return run.results[run.shownIteration] }
        // Antes da primeira execução: o plano, tudo na fila.
        return []
    }

    private var title: String {
        if run.results.isEmpty { return "Pronto para executar" }
        if run.isRunning { return "Iteração \(run.currentIteration + 1) de \(run.results.count)" }
        return run.wasStopped ? "Parado" : (run.results.count == 1 ? "Terminou" : "Terminou · \(run.results.count) iterações")
    }

    private var subtitle: String {
        if run.results.isEmpty {
            let n = run.order.count - run.skipped.count
            return "\(n) pedidos × \(max(1, run.iterations)) iteraç\(run.iterations == 1 ? "ão" : "ões") · ⌘↩ executa"
        }
        if run.isRunning { return "rodando · " + (run.currentName ?? "…") }
        return "em \(Format.duration(run.elapsed)) · \(run.finished) pedidos enviados"
    }

    private func counter(_ value: String, _ label: String, _ tint: DSColor?) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(DS.Label.primary))
            Text(label).font(DS.Font.footnote).foregroundStyle(DS.Label.tertiary)
        }
        .frame(minWidth: 52, alignment: .trailing)
    }
}

struct RunnerRow: View {
    let row: CollectionRun.Row
    let selected: Bool
    @State private var spin = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: DS.Space.s) {
                MethodBadge(row.method.rawValue).frame(width: 44, alignment: .leading)
                Text(row.name).lineLimit(1).foregroundStyle(row.state == .queued || row.state == .skipped ? DS.Label.tertiary : DS.Label.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            status.frame(width: 170, alignment: .leading)
            Text(row.ms.map { "\($0) ms" } ?? "—").font(DS.Font.codeSmall).foregroundStyle(DS.Label.secondary)
                .frame(width: 70, alignment: .leading)
            Text(row.testsRun == 0 ? "—" : "\(row.testsPassed)/\(row.testsRun)")
                .font(DS.Font.codeSmall)
                .foregroundStyle(row.testsRun == 0 ? AnyShapeStyle(DS.Label.tertiary)
                                 : row.testsPassed == row.testsRun ? AnyShapeStyle(DS.Status.success) : AnyShapeStyle(DS.Status.danger))
                .frame(width: 56, alignment: .leading)
        }
        .font(DS.Font.body)
        .padding(.horizontal, DS.Space.l + 4)
        .frame(height: 30)
        .background(background)
    }

    @ViewBuilder private var status: some View {
        switch row.state {
        case .queued: Text("na fila").foregroundStyle(DS.Label.tertiary)
        case .skipped: Text("pulado").foregroundStyle(DS.Label.tertiary)
        case .sending:
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: spin)
                    .onAppear { spin = true }
                Text("enviando…")
            }
            .foregroundStyle(DS.accent)
        case .done:
            if let s = row.status { StatusPill("\(s) \(row.reason)", tone: StatusPill.tone(forStatus: s)) }
        case .failed:
            Text(row.error ?? "falhou").foregroundStyle(DS.Status.danger).lineLimit(1).help(row.error ?? "")
        }
    }

    private var background: AnyShapeStyle {
        if selected { return AnyShapeStyle(DS.accentSoft) }
        if row.state != .queued, row.state != .sending, row.isFailure { return AnyShapeStyle(DS.Status.dangerSoft) }
        return AnyShapeStyle(Color.clear)
    }
}

// MARK: - Inspector (Figma 05, spec 5)

struct RunnerInspector: View {
    let row: CollectionRun.Row
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.s) {
                MethodBadge(row.method.rawValue)
                Text(row.name).font(DS.Font.headline).lineLimit(1)
                Spacer()
                IconButton("xmark", help: "Fechar") { close() }
            }
            .padding(.horizontal, DS.Space.l).frame(height: 44)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    HStack(spacing: DS.Space.s) {
                        if let s = row.status { StatusPill("\(s) \(row.reason)", tone: StatusPill.tone(forStatus: s)) }
                        if let ms = row.ms { Text("\(ms) ms").font(DS.Font.codeSmall).foregroundStyle(DS.Label.secondary) }
                    }
                    if let e = row.error {
                        Text(e).font(DS.Font.callout).foregroundStyle(DS.Status.danger).textSelection(.enabled)
                    }
                    if !row.tests.isEmpty || !row.failures.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(row.failures.enumerated()), id: \.offset) { _, f in
                                Text(AppModel.describe(f)).font(DS.Font.callout).foregroundStyle(DS.Status.danger)
                                    .padding(.vertical, 4)
                            }
                            ForEach(Array(row.tests.enumerated()), id: \.offset) { _, t in TestRow(test: t).padding(.horizontal, -(DS.Space.l + 4)) }
                        }
                    }
                    if !row.console.isEmpty { ConsoleBox(lines: row.console) }
                    if let r = row.response {
                        Text("Corpo").font(DS.Font.subheadline.weight(.semibold)).foregroundStyle(DS.Label.secondary)
                        Text(bodyText(r)).font(DS.Font.codeSmall).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(DS.Space.s)
                            .background(DS.Background.code, in: RoundedRectangle(cornerRadius: DS.Radius.l))
                    } else if row.state == .done {
                        Text("A resposta não foi guardada. Ligue “Guardar respostas para inspecionar” e execute de novo.")
                            .font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
                    }
                }
                .padding(DS.Space.l)
            }
        }
        .background(DS.Background.window)
    }

    private func bodyText(_ r: HTTPResponse) -> String {
        guard case .text(let raw) = Rules.preview(r.body) else { return "(corpo binário, \(Format.size(r.body.count)))" }
        let shown = JSONText.isJSON(raw) ? (JSONText.pretty(raw) ?? raw) : raw
        return shown.count > 20_000 ? String(shown.prefix(20_000)) + "\n…" : shown
    }
}
