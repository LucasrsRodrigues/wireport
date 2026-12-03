import AppKit
import DesignSystem
import HTTPCore
import Model
import SwiftUI

/// Janela principal (Figma 01): barra lateral | abas + editor do pedido | resposta.
/// A barra de título é escondida: a faixa de abas ocupa o lugar dela, como no Figma.
public struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(AppModel.self) private var app
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var renameText = ""

    public init() {}

    public var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(toggleSidebar: toggleSidebar)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            VStack(spacing: 0) {
                TopBar(sidebarHidden: columns == .detailOnly, toggleSidebar: toggleSidebar)
                Divider()
                if let tab = app.selectedTab {
                    RequestWorkspace(tab: tab).id(tab.id)
                } else {
                    NoTabView()
                }
            }
            .background(DS.Background.window)
            .ignoresSafeArea(.container, edges: .top)
            .overlay(alignment: .bottom) {
                if let t = app.toast {
                    ToastView(toast: t).padding(.bottom, DS.Space.xl)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .id(t.id)
                }
            }
            .animation(DS.Motion.arrive, value: app.toast)
        }
        .overlay(alignment: .top) {
            if app.showQuickSearch {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                        .onTapGesture { app.showQuickSearch = false; app.quickSearchQuery = "" }
                    QuickSearch().padding(.top, 140)
                }
                .transition(.opacity)
            }
        }
        .animation(DS.Motion.fast, value: app.showQuickSearch)
        .alert("Enviar para \(app.confirm?.environment ?? "Produção")?", isPresented: Binding(get: { app.confirm != nil }, set: { if !$0 { app.confirm = nil } })) {
            Button("Enviar", role: .destructive) {
                if let c = app.confirm { app.send(c.tab, confirmed: true) }
                app.confirm = nil
            }
            Button("Cancelar", role: .cancel) { app.confirm = nil }
        } message: {
            if let tab = app.confirm?.tab {
                Text("\(tab.request.method.rawValue) altera dados no ambiente de Produção. Confira a URL antes de seguir.")
            }
        }
        .alert("Renomear", isPresented: Binding(get: { app.renaming != nil }, set: { if !$0 { app.renaming = nil } })) {
            TextField("Nome", text: $renameText)
            Button("Renomear") {
                if let t = app.renaming { app.rename(t, to: renameText) }
                app.renaming = nil
            }
            Button("Cancelar", role: .cancel) { app.renaming = nil }
        }
        .onChange(of: app.renaming) { _, t in renameText = t?.currentName ?? "" }
        .onChange(of: app.runnerOpenRequest) { openWindow(id: "runner") }
        .sheet(item: Binding(get: { app.editingEnvironment.map(EnvID.init) }, set: { app.editingEnvironment = $0?.id })) { env in
            EnvironmentEditor(environmentID: env.id)
        }
        .sheet(isPresented: $app.editingGlobals) { GlobalsEditor() }
        .sheet(isPresented: Binding(get: { app.importDraft != nil }, set: { if !$0 { app.importDraft = nil } })) { ImportSheet() }
        .sheet(isPresented: $app.showCode) {
            if let tab = app.selectedTab { CodeSheet(tab: tab) }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            let model = app
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.beginImport([url]) } }
                }
            }
            return true
        }
    }

    private func toggleSidebar() {
        withAnimation(DS.Motion.slow) { columns = columns == .detailOnly ? .all : .detailOnly }
    }
}

struct EnvID: Identifiable { let id: UUID }

/// Faixa do topo (Figma 01): abas de pedido, +, seletor de ambiente, Gerar código.
struct TopBar: View {
    @Environment(AppModel.self) private var app
    let sidebarHidden: Bool
    let toggleSidebar: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.s) {
            if sidebarHidden {
                // Espaço para os botões da janela quando a barra lateral some.
                Color.clear.frame(width: 64)
                IconButton("sidebar.left", help: "Mostrar barra lateral", action: toggleSidebar)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(app.tabs) { tab in TabChip(tab: tab) }
                    IconButton("plus", help: "Nova aba (⌘T)") { app.newTab() }
                }
                .padding(.vertical, 2)
            }
            Spacer(minLength: DS.Space.s)
            EnvironmentPicker()
            IconButton("chevron.left.forwardslash.chevron.right", help: "Gerar código (⌥⌘C)") { app.showCode = true }
                .disabled(app.selectedTab == nil)
        }
        .padding(.leading, DS.Space.m)
        .padding(.trailing, DS.Space.l)
        .frame(height: 52)
        .background(DS.Background.toolbar)
        .gesture(WindowDragGesture())
    }
}

/// Uma aba (Figma 07 “Request Tab”): método colorido, nome, ponto de não salvo, ×.
struct TabChip: View {
    @Environment(AppModel.self) private var app
    let tab: RequestTab
    @State private var hovering = false

    var body: some View {
        let active = tab.id == app.selectedTabID
        HStack(spacing: 6) {
            MethodBadge(tab.request.method.rawValue)
            Text(tab.title)
                .font(DS.Font.callout)
                .foregroundStyle(active ? DS.Label.primary : DS.Label.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 150, alignment: .leading)
            ZStack {
                if tab.isSending {
                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                } else if tab.isDirty && !hovering {
                    Circle().fill(DS.Label.secondary).frame(width: 6, height: 6).help("Não salvo")
                } else {
                    Button { app.close(tab) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.Label.secondary)
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(HoverButtonStyle())
                    .opacity(hovering || active ? 1 : 0)
                    .help("Fechar aba (⌘W)")
                }
            }
            .frame(width: 16, height: 16)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 30)
        .background {
            RoundedRectangle(cornerRadius: DS.Radius.m)
                .fill(active ? AnyShapeStyle(DS.Background.window) : AnyShapeStyle(hovering ? DS.Fill.secondary : DS.Fill.quaternary.opacity(0)))
                .shadow(color: .black.opacity(active ? 0.08 : 0), radius: 1, y: 0.5)
        }
        .contentShape(Rectangle())
        .onTapGesture { app.selectedTabID = tab.id }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Fechar aba") { app.close(tab) }
            Button("Fechar outras abas") { for t in app.tabs where t.id != tab.id { app.close(t) } }
            Divider()
            Button("Duplicar aba") {
                var r = tab.request
                r.id = UUID()
                r.name = tab.title + " (cópia)"
                app.newTab(r)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
    }
}

/// Seletor do ambiente ativo (Figma 07 “Environment Picker”): bolinha verde, vermelha em Produção.
struct EnvironmentPicker: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Menu {
            Button { app.activeEnvironmentID = nil } label: {
                if app.activeEnvironmentID == nil { Label("Sem ambiente", systemImage: "checkmark") } else { Text("Sem ambiente") }
            }
            Divider()
            ForEach(app.environments) { env in
                Button { app.activeEnvironmentID = env.id } label: {
                    if env.id == app.activeEnvironmentID {
                        Label(env.name + (env.isProduction ? " · Produção" : ""), systemImage: "checkmark")
                    } else {
                        Text(env.name + (env.isProduction ? " · Produção" : ""))
                    }
                }
            }
            Divider()
            if let id = app.activeEnvironmentID {
                Button("Editar “\(app.activeEnvironment?.name ?? "")”…") { app.editingEnvironment = id }
            }
            Button("Novo ambiente") { app.newEnvironment() }
            Button("Variáveis globais…") { app.editingGlobals = true }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(app.activeEnvironment == nil ? AnyShapeStyle(DS.Label.tertiary)
                          : app.activeEnvironment!.isProduction ? AnyShapeStyle(DS.Status.danger) : AnyShapeStyle(DS.Status.success))
                    .frame(width: 7, height: 7)
                Text(app.activeEnvironment?.name ?? "Sem ambiente").font(DS.Font.bodyEmphasized)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.Label.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(DS.Fill.secondary, in: RoundedRectangle(cornerRadius: DS.Radius.m))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Ambiente ativo: as {{variáveis}} vêm daqui")
    }
}

struct NoTabView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(spacing: DS.Space.l) {
            IconBubble("paperplane", tint: DSColor(0x007AFF, dark: 0x0A84FF), soft: DSColor(0x007AFF, 0.12, dark: 0x0A84FF, 0.22))
            Text("Nenhum pedido aberto").font(DS.Font.title3)
            Text("Escolha um pedido na barra lateral, abra uma aba nova ou cole um comando curl.")
                .font(DS.Font.body).foregroundStyle(DS.Label.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
            HStack {
                Button("Nova aba") { app.newTab() }.keyboardShortcut("t", modifiers: .command)
                Button("Importar…") { app.importFiles() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ToastView: View {
    let toast: Toast
    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? DS.Status.warning : DS.Status.success)
            Text(toast.text).font(DS.Font.callout).lineLimit(2)
        }
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
}
