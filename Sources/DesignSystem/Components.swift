import SwiftUI

/// Método colorido em mono (Figma 07 “Method Badge”). DELETE/OPTIONS viram DEL/OPT nas listas.
public struct MethodBadge: View {
    let method: String
    let short: Bool
    public init(_ method: String, short: Bool = true) { self.method = method; self.short = short }

    public var body: some View {
        Text(label)
            .font(DS.Font.codeMethod)
            .foregroundStyle(DS.Method.color(method))
            .lineLimit(1)
            .fixedSize()
    }

    private var label: String {
        guard short else { return method.uppercased() }
        switch method.uppercased() {
        case "DELETE": return "DEL"
        case "OPTIONS": return "OPT"
        default: return method.uppercased()
        }
    }
}

/// Status da resposta (Figma 07 “Status Pill”): bolinha + código + frase, fundo suave da classe.
public struct StatusPill: View {
    public enum Tone: Sendable { case success, info, warning, danger }
    let text: String
    let tone: Tone
    public init(_ text: String, tone: Tone) { self.text = text; self.tone = tone }

    public static func tone(forStatus code: Int) -> Tone {
        switch code / 100 {
        case 2: .success
        case 1, 3: .info
        case 4: .warning
        default: .danger
        }
    }

    public var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(DS.Font.codeStatus).foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(soft, in: RoundedRectangle(cornerRadius: DS.Radius.s))
        .fixedSize()
    }

    private var color: DSColor {
        switch tone {
        case .success: DS.Status.success
        case .info: DS.Status.info
        case .warning: DS.Status.warning
        case .danger: DS.Status.danger
        }
    }
    private var soft: DSColor {
        switch tone {
        case .success: DS.Status.successSoft
        case .info: DS.Status.infoSoft
        case .warning: DS.Status.warningSoft
        case .danger: DS.Status.dangerSoft
        }
    }
}

/// Abas de seção sublinhadas (Figma 07 “Section Tab”): “Params 2”, “Auth herdada”.
public struct SectionTabs<ID: Hashable>: View {
    public struct Tab: Identifiable {
        public var id: ID
        public var title: String
        public var badge: String?
        public var badgeTint: Color?
        public init(_ id: ID, _ title: String, badge: String? = nil, badgeTint: Color? = nil) {
            self.id = id; self.title = title; self.badge = badge; self.badgeTint = badgeTint
        }
    }

    let tabs: [Tab]
    @Binding var selection: ID
    @Namespace private var underline

    public init(_ tabs: [Tab], selection: Binding<ID>) {
        self.tabs = tabs
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: DS.Space.l + 2) {
            ForEach(tabs) { tab in
                let selected = tab.id == selection
                Button {
                    withAnimation(DS.Motion.base) { selection = tab.id }
                } label: {
                    HStack(spacing: 4) {
                        Text(tab.title)
                            .font(selected ? DS.Font.bodyEmphasized : DS.Font.body)
                            .foregroundStyle(selected ? DS.Label.primary : DS.Label.secondary)
                        if let badge = tab.badge {
                            Text(badge).font(DS.Font.subheadline).foregroundStyle(tab.badgeTint ?? DS.Label.tertiary)
                        }
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) {
                        if selected {
                            Rectangle().fill(DS.accent).frame(height: 2)
                                .matchedGeometryEffect(id: "underline", in: underline)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Selo pequeno cinza (“JSON”, “herdada”).
public struct Tag: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(DS.Font.caption)
            .foregroundStyle(DS.Label.secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(DS.Fill.secondary, in: RoundedRectangle(cornerRadius: DS.Radius.s))
    }
}

/// `{{token}}` como ficha (Figma 07 “Variable Token”).
public struct VariableChip: View {
    let name: String
    let resolved: Bool
    public init(_ name: String, resolved: Bool = true) { self.name = name; self.resolved = resolved }
    public var body: some View {
        Text("{{\(name)}}")
            .font(DS.Font.codeSmall)
            .foregroundStyle(resolved ? DS.Code.variable : DS.Code.variableMissing)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(resolved ? DS.Code.variableSoft : DS.Code.variableMissingSoft, in: RoundedRectangle(cornerRadius: DS.Radius.s))
    }
}

/// Círculo com ícone para estados vazios e de erro (Figma 07).
public struct IconBubble: View {
    let systemName: String
    let tint: DSColor
    let soft: DSColor
    public init(_ systemName: String, tint: DSColor, soft: DSColor) { self.systemName = systemName; self.tint = tint; self.soft = soft }
    public var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 56, height: 56)
            .background(soft, in: Circle())
    }
}

/// Botão quadrado de ícone da barra (Figma 07 “Toolbar Button”).
public struct IconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    public init(_ systemName: String, help: String, action: @escaping () -> Void) {
        self.systemName = systemName; self.help = help; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(DS.Label.secondary)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Fundo cinza ao passar o mouse (botões de barra e linhas de lista).
public struct HoverButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration)
    }

    private struct HoverBody: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(configuration.isPressed ? DS.Fill.primary : (hovering ? DS.Fill.secondary : DS.Fill.quaternary.opacity(0)),
                            in: RoundedRectangle(cornerRadius: DS.Radius.m))
                .onHover { hovering = $0 }
                .animation(DS.Motion.fast, value: hovering)
        }
    }
}
