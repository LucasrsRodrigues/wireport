import DesignSystem
import Model
import SwiftUI

/// Tabela chave/valor/descrição (Figma 07 “KV Row”). Sempre há uma linha vazia no fim:
/// digitar nela cria a linha. Identidade por posição para o foco não pular enquanto digita
/// (os Params são relidos da URL a cada tecla).
struct KVTable: View {
    @Binding var rows: [KeyValue]
    let resolver: VariableResolver
    var keyPlaceholder = "Chave"
    var suggestions: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 32)
                header("Chave")
                header("Valor")
                header("Descrição")
                Color.clear.frame(width: 26)
            }
            .frame(height: 24)
            .background(DS.Fill.quaternary)
            ForEach(0...rows.count, id: \.self) { i in
                Divider()
                KVRow(row: binding(i), isPlaceholder: i == rows.count, resolver: resolver, keyPlaceholder: keyPlaceholder,
                      suggestions: suggestions) {
                    if i < rows.count { rows.remove(at: i) }
                }
            }
        }
        .background(DS.Background.window, in: RoundedRectangle(cornerRadius: DS.Radius.l))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.l).strokeBorder(DS.separator))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.l))
    }

    private func header(_ t: String) -> some View {
        Text(t).font(DS.Font.subheadline).foregroundStyle(DS.Label.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
    }

    private func binding(_ i: Int) -> Binding<KeyValue> {
        Binding(
            get: { i < rows.count ? rows[i] : KeyValue("", "") },
            set: { new in
                if i < rows.count { rows[i] = new }
                else if !(new.key.isEmpty && new.value.isEmpty && new.description.isEmpty) { rows.append(new) }
            })
    }
}

struct KVRow: View {
    @Binding var row: KeyValue
    let isPlaceholder: Bool
    let resolver: VariableResolver
    let keyPlaceholder: String
    let suggestions: [String]
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Toggle("", isOn: $row.enabled)
                .toggleStyle(.checkbox).labelsHidden()
                .frame(width: 32)
                .opacity(isPlaceholder ? 0 : 1)
                .disabled(isPlaceholder)
                .help(row.enabled ? "Desligar" : "Ligar")
            cell {
                HStack(spacing: 0) {
                    TextField(keyPlaceholder, text: $row.key)
                        .textFieldStyle(.plain)
                        .font(DS.Font.code)
                        .foregroundStyle(isPlaceholder ? DS.Label.tertiary : DS.Label.primary)
                    if !suggestions.isEmpty && hovering {
                        Menu {
                            ForEach(suggestions, id: \.self) { s in Button(s) { row.key = s } }
                        } label: { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .foregroundStyle(DS.Label.tertiary)
                    }
                }
            }
            cell {
                CodeField(text: $row.value, resolver: resolver, placeholder: isPlaceholder ? "Valor" : "").frame(height: 22)
            }
            cell {
                TextField(isPlaceholder ? "Descrição" : "", text: $row.description).textFieldStyle(.plain).font(DS.Font.callout)
                    .foregroundStyle(DS.Label.secondary)
            }
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.Label.tertiary)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering && !isPlaceholder ? 1 : 0)
            .disabled(isPlaceholder)
            .help("Remover linha")
        }
        .frame(height: 30)
        .opacity(row.enabled || isPlaceholder ? 1 : 0.5)
        .onHover { hovering = $0 }
    }

    private func cell<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .leading) { Rectangle().fill(DS.separator).frame(width: 1) }
    }
}
