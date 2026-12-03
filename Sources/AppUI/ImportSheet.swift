import DesignSystem
import Importers
import Model
import SwiftUI
import UniformTypeIdentifiers

/// Sheet Importar (Figma 06): solte, cole ou escolha; vê o que entra e o que muda antes de confirmar.
struct ImportSheet: View {
    @Environment(AppModel.self) private var app
    @State private var dropping = false

    var body: some View {
        let draft = app.importDraft ?? ImportDraft()
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("Importar").font(DS.Font.title3)

            dropZone

            FlowLayout(spacing: 6) {
                ForEach(ImportFormat.allCases, id: \.self) { f in
                    FormatChip(format: f, detected: draft.detected.contains(f))
                }
            }

            if !draft.candidates.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(draft.candidates.enumerated()), id: \.element.id) { i, c in
                        if i > 0 { Divider() }
                        CandidateRow(candidate: c) { on in app.importDraft?.candidates[i].selected = on } remove: {
                            app.importDraft?.candidates.remove(at: i)
                        }
                    }
                }
                .background(DS.Background.window, in: RoundedRectangle(cornerRadius: DS.Radius.l))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))
            }

            let notes = ImportPreview.notes(for: draft.candidates)
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("O que muda ao trazer").font(DS.Font.subheadline.weight(.semibold)).foregroundStyle(DS.Label.secondary)
                    ForEach(notes, id: \.self) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: n.tone == .ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(n.tone == .ok ? DS.Status.success : DS.Status.warning)
                            Text(n.text).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(DS.Font.callout)
                    }
                }
            }

            HStack {
                Text(destination(draft)).font(DS.Font.callout).foregroundStyle(DS.Label.tertiary)
                Spacer()
                Button("Cancelar") { app.importDraft = nil }.keyboardShortcut(.cancelAction)
                Button(draft.chosen.count == 1 ? "Importar 1 item" : "Importar \(draft.chosen.count) itens") { app.commitImport() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.chosen.isEmpty)
            }
            .padding(.top, DS.Space.xs)
            // ⌘V cola arquivos do Finder ou um cURL (Figma 06, spec 2).
            Button("") { app.pasteIntoImport() }.keyboardShortcut("v", modifiers: .command).hidden().frame(width: 0, height: 0)
        }
        .padding(DS.Space.l + 4)
        .frame(width: 580)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            let model = app
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.addToImport([url]) } }
                }
            }
            return true
        }
    }

    private var dropZone: some View {
        VStack(spacing: 4) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 18)).foregroundStyle(DS.Label.secondary)
            Text("Solte arquivos ou uma pasta aqui").font(DS.Font.bodyEmphasized)
            HStack(spacing: 3) {
                Text("ou cole um comando cURL com ⌘V ·")
                Button("Escolher…") { app.chooseImportFiles() }.buttonStyle(.link)
            }
            .font(DS.Font.callout).foregroundStyle(DS.Label.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Space.l)
        .background(dropping ? AnyShapeStyle(DS.accentSoft) : AnyShapeStyle(DS.Fill.quaternary), in: RoundedRectangle(cornerRadius: DS.Radius.xl))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.xl)
            .strokeBorder(dropping ? DS.accent : DS.separator, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .animation(DS.Motion.fast, value: dropping)
    }

    private func destination(_ d: ImportDraft) -> String {
        var parts: [String] = []
        let chosen = d.chosen
        let cols = chosen.filter { if case .collection = $0.payload { true } else { false } }.count
        let envs = chosen.filter { if case .environment = $0.payload { true } else { false } }.count
        let reqs = chosen.filter { if case .request = $0.payload { true } else { false } }.count
        if cols > 0 { parts.append(cols == 1 ? "nova coleção" : "\(cols) coleções novas") }
        if envs > 0 { parts.append(envs == 1 ? "novo ambiente" : "\(envs) ambientes novos") }
        if reqs > 0 { parts.append(reqs == 1 ? "nova aba" : "\(reqs) abas novas") }
        return parts.isEmpty ? "Nada escolhido ainda" : "Destino: " + parts.joined(separator: " + ")
    }
}

struct FormatChip: View {
    let format: ImportFormat
    let detected: Bool

    var body: some View {
        HStack(spacing: 3) {
            if detected { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)) }
            Text(format.label)
        }
        .font(DS.Font.subheadline)
        .foregroundStyle(detected ? (format.supported ? DS.accent : Color(nsColor: DS.Status.warning.nsColor)) : DS.Label.secondary)
        .padding(.horizontal, 7).frame(height: 20)
        .background(detected ? (format.supported ? DS.accentSoft : Color(nsColor: DS.Status.warningSoft.nsColor)) : Color(nsColor: DS.Fill.secondary.nsColor),
                    in: RoundedRectangle(cornerRadius: DS.Radius.s))
        .help(format.supported ? "Importa" : "Reconhecido, mas ainda não importa")
        .opacity(format.supported || detected ? 1 : 0.6)
    }
}

struct CandidateRow: View {
    let candidate: ImportCandidate
    let toggle: (Bool) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Toggle("", isOn: Binding(get: { candidate.selected && candidate.importable }, set: toggle))
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(!candidate.importable)
            Image(systemName: icon).foregroundStyle(candidate.importable ? DS.Label.secondary : Color(nsColor: DS.Status.warning.nsColor))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.name).font(DS.Font.bodyEmphasized).lineLimit(1).truncationMode(.middle)
                Text(candidate.problem ?? candidate.summary).font(DS.Font.subheadline)
                    .foregroundStyle(candidate.problem == nil ? DS.Label.secondary : Color(nsColor: DS.Status.warning.nsColor))
                    .lineLimit(2)
            }
            Spacer()
            IconButton("xmark", help: "Tirar da lista") { remove() }
        }
        .padding(.horizontal, DS.Space.m).padding(.vertical, 7)
    }

    private var icon: String {
        switch candidate.payload {
        case .collection: "square.stack.3d.up"
        case .environment: "globe"
        case .request: "terminal"
        case .none: "exclamationmark.triangle"
        }
    }
}

/// Quebra de linha para os chips de formato.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
