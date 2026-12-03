import Foundation
import HTTPCore
import Model
import Observation
import Scripting

/// Uma execução da coleção (Figma 05): iterações × pedidos marcados, na ordem escolhida.
@MainActor @Observable
final class CollectionRun {
    enum RowState: Equatable { case queued, sending, done, failed, skipped }

    struct Row: Identifiable {
        let id = UUID()
        var requestID: UUID
        var name: String
        var method: HTTPMethod
        var state: RowState = .queued
        var status: Int?
        var reason = ""
        var ms: Int?
        var error: String?
        var tests: [TestResult] = []
        var console: [ConsoleLine] = []
        var failures: [ScriptFailure] = []
        /// Guardada só com “Guardar respostas para inspecionar”.
        var response: HTTPResponse?

        var testsPassed: Int { tests.filter { $0.passed && !$0.skipped }.count }
        var testsRun: Int { tests.filter { !$0.skipped }.count }
        /// Falhou: erro de envio/script ou algum teste vermelho.
        var isFailure: Bool { state == .failed || !failures.isEmpty || testsPassed < testsRun }
    }

    let collectionID: UUID
    // Opções (painel esquerdo)
    var iterations = 1
    var delayMs = 0
    var dataRows: [[String: String]] = []
    var dataColumns: [String] = []
    var dataName: String?
    var stopOnFailure = false
    var keepResponses = true
    var keepVariables = false
    var order: [UUID] = []
    var skipped: Set<UUID> = []

    // Estado
    var results: [[Row]] = []
    var currentIteration = 0
    var shownIteration = 0
    var isRunning = false
    var wasStopped = false
    var startedAt: Date?
    var elapsed: TimeInterval = 0
    var selectedRow: Row.ID?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(collection: Model.Collection) {
        collectionID = collection.id
        order = collection.runList.map(\.id)
        skipped = Set(collection.runSkipped ?? [])
    }

    var allRows: [Row] { results.flatMap { $0 } }
    var testsPassed: Int { allRows.reduce(0) { $0 + $1.testsPassed } }
    /// Testes vermelhos + pedidos que falharam sem teste.
    var failures: Int { allRows.reduce(0) { $0 + ($1.testsRun - $1.testsPassed) + ($1.state == .failed ? 1 : 0) } }
    var averageMs: Int? {
        let times = allRows.compactMap(\.ms)
        return times.isEmpty ? nil : times.reduce(0, +) / times.count
    }
    var totalPlanned: Int { max(1, iterations) * max(1, order.filter { !skipped.contains($0) }.count) }
    var finished: Int { allRows.filter { $0.state != .queued && $0.state != .sending }.count }
    var currentName: String? { results.indices.contains(currentIteration) ? results[currentIteration].first { $0.state == .sending }?.name : nil }

    /// “Iteração 1 · status=pending” (Figma 05).
    func iterationLabel(_ i: Int) -> String {
        let prefix = i == 0 ? "Iteração 1" : "\(i + 1)"
        guard !dataRows.isEmpty, let col = dataColumns.first else { return prefix }
        return prefix + " · \(col)=\(dataRows[i % dataRows.count][col] ?? "")"
    }

    func row(_ id: Row.ID?) -> Row? { allRows.first { $0.id == id } }

    func loadData(_ data: Data, name: String) throws {
        let ext = (name as NSString).pathExtension
        let rows = try IterationData.parse(data, fileExtension: ext)
        dataRows = rows
        let header = ext.lowercased() == "json" ? [] : (IterationData.csvTable(String(decoding: data, as: UTF8.self)).first ?? [])
        dataColumns = IterationData.columns(rows, fileOrder: header.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        dataName = name
        iterations = rows.count
    }

    func clearData() {
        dataRows = []
        dataColumns = []
        dataName = nil
    }

    func stop() {
        guard isRunning else { return }
        wasStopped = true
        task?.cancel()
    }

    func start(_ app: AppModel) {
        guard !isRunning, let collection = app.collection(collectionID) else { return }
        let list = order.compactMap { collection.request($0) }.filter { !skipped.contains($0.id) }
        guard !list.isEmpty else { return }
        let count = max(1, iterations)
        let delay = max(0, delayMs)
        let options = app.options
        let keepVars = keepVariables, keepResp = keepResponses, stopFirst = stopOnFailure
        let data = dataRows

        // Sem “Manter variáveis”, tudo que scripts e capturas mudarem volta ao fim.
        let savedEnvironments = app.environments
        let savedGlobals = app.globals
        let savedCollectionVars = collection.variables

        results = (0..<count).map { _ in list.map { Row(requestID: $0.id, name: $0.name, method: $0.method) } }
        currentIteration = 0
        shownIteration = 0
        selectedRow = nil
        isRunning = true
        wasStopped = false
        startedAt = Date()
        elapsed = 0

        task = Task {
            outer: for it in 0..<count {
                currentIteration = it
                shownIteration = it
                let values = data.isEmpty ? [:] : data[it % data.count]
                var i = 0
                var steps = 0
                while i < list.count, steps < list.count * 10 {
                    steps += 1
                    if Task.isCancelled { break outer }
                    // Lê o pedido de novo: pode ter sido editado e salvo durante a execução.
                    let request = app.collection(collectionID)?.request(list[i].id) ?? list[i]
                    results[it][i].state = .sending
                    let ex = await app.execute(request, collectionID: collectionID, options: options, data: values,
                                               iteration: ScriptIteration(index: it, count: count), recordHistory: false)
                    var row = results[it][i]
                    row.tests = ex.tests
                    row.console = ex.console
                    row.failures = ex.failures
                    if let r = ex.response {
                        row.state = .done
                        row.status = r.status
                        row.reason = r.reason
                        row.ms = Int((r.timings.total * 1000).rounded())
                        if keepResp { row.response = r }
                    } else if let e = ex.error {
                        row.state = e.stage == .cancelled ? .skipped : .failed
                        row.error = e.message
                    }
                    results[it][i] = row
                    elapsed = Date().timeIntervalSince(startedAt ?? Date())
                    if row.state == .skipped { break outer }
                    if stopFirst, row.isFailure { wasStopped = true; break outer }

                    // pm.execution.setNextRequest: pula para outro pedido ou encerra a iteração.
                    if ex.next == .stop { break }
                    if case .named(let name)? = ex.next {
                        i = list.firstIndex { $0.name == name } ?? (i + 1)
                    } else {
                        i += 1
                    }
                    if delay > 0, i < list.count { try? await Task.sleep(for: .milliseconds(delay)) }
                }
            }
            // O que não chegou a rodar nas iterações já começadas fica “pulado”; as seguintes, “na fila” não rodada.
            for it in results.indices where it <= currentIteration {
                for j in results[it].indices where results[it][j].state == .queued || results[it][j].state == .sending {
                    results[it][j].state = .skipped
                }
            }
            if !keepVars {
                app.environments = savedEnvironments
                app.globals = savedGlobals
                if let i = app.collections.firstIndex(where: { $0.id == collectionID }) {
                    app.collections[i].variables = savedCollectionVars
                    app.save(app.collections[i])
                }
                app.saveEnvironments()
                app.saveGlobals()
            }
            elapsed = Date().timeIntervalSince(startedAt ?? Date())
            isRunning = false
            task = nil
        }
    }
}

extension AppModel {
    func run(for collectionID: UUID) -> CollectionRun? {
        if let r = runs[collectionID] { return r }
        guard let c = collection(collectionID) else { return nil }
        let r = CollectionRun(collection: c)
        runs[collectionID] = r
        return r
    }

    /// ⇧⌘R / “Executar coleção…”: abre a janela do Runner (Figma 05, spec 1).
    func openRunner(_ collectionID: UUID?) {
        guard let id = collectionID ?? selectedTab?.collectionID ?? collections.first?.id else {
            showToast("Crie ou importe uma coleção para executar", error: true)
            return
        }
        runnerCollectionID = id
        runnerOpenRequest += 1
    }

    /// Ordem e desmarcados ficam na coleção (Figma 05, spec 3).
    func saveRunSelection(_ run: CollectionRun) {
        guard let i = collections.firstIndex(where: { $0.id == run.collectionID }) else { return }
        collections[i].runOrder = run.order
        collections[i].runSkipped = run.skipped.isEmpty ? nil : Array(run.skipped)
        save(collections[i])
    }
}
