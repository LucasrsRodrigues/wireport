import AppKit
import DesignSystem
import SwiftUI

/// Cenas do app. O alvo do app (App/) só faz `MainScene()` no @main.
public struct MainScene: Scene {
    @State private var app: AppModel
    @AppStorage(Pref.appearance) private var appearance = "auto"

    @MainActor
    public init() {
        _app = State(initialValue: AppModel.shared)
    }

    public var body: some Scene {
        Window("Wireport", id: "main") {
            RootView()
                .frame(minWidth: 980, minHeight: 600)
                .environment(app)
                .preferredColorScheme(scheme)
                .task { if app.collections.isEmpty && app.tabs.isEmpty { app.load() } }
        }
        .defaultSize(width: 1440, height: 900)
        .windowStyle(.hiddenTitleBar)
        .commands { WireportCommands(app: app) }

        // Runner (Figma 05): janela própria, não bloqueia a principal.
        Window("Executar coleção", id: "runner") {
            RunnerWindow()
                .frame(minWidth: 900, minHeight: 520)
                .environment(app)
                .preferredColorScheme(scheme)
        }
        .defaultSize(width: 1180, height: 720)
        .windowStyle(.hiddenTitleBar)

        Settings {
            SettingsView()
                .environment(app)
                .preferredColorScheme(scheme)
        }
    }

    private var scheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }
}

/// Menus e atalhos (Figma 04 — Sitemap & UX, “Atalhos”).
struct WireportCommands: Commands {
    let app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nova aba") { app.newTab() }.keyboardShortcut("t", modifiers: .command)
            Button("Novo pedido a partir do cURL copiado") {
                let text = NSPasteboard.general.string(forType: .string) ?? ""
                app.newTab()
                if let tab = app.selectedTab { app.applyCurl(text, to: tab) }
            }
            .keyboardShortcut("n", modifiers: [.shift, .command])
            Button("Nova coleção") { app.newCollection() }
            Divider()
            Button("Importar…") { app.importFiles() }.keyboardShortcut("i", modifiers: [.shift, .command])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Salvar pedido") { if let t = app.selectedTab { app.save(t) } }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(app.selectedTab == nil)
            Button("Fechar aba") { if let t = app.selectedTab { app.close(t) } }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(app.selectedTab == nil)
        }
        CommandMenu("Pedido") {
            Button("Busca rápida…") { app.showQuickSearch.toggle() }
                .keyboardShortcut("k", modifiers: .command)
            Divider()
            Button("Enviar") { if let t = app.selectedTab { app.send(t) } }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(app.selectedTab == nil)
            Button("Cancelar envio") { if let t = app.selectedTab { app.cancel(t) } }
                .disabled(app.selectedTab?.isSending != true)
            Button("Executar coleção…") { app.openRunner(nil) }
                .keyboardShortcut("r", modifiers: [.shift, .command])
                .disabled(app.collections.isEmpty)
            Divider()
            Button("Gerar código…") { app.showCode = true }
                .keyboardShortcut("c", modifiers: [.option, .command])
                .disabled(app.selectedTab == nil)
            Divider()
            Button("Aba seguinte") { app.selectTab(offset: 1) }.keyboardShortcut("]", modifiers: [.shift, .command])
            Button("Aba anterior") { app.selectTab(offset: -1) }.keyboardShortcut("[", modifiers: [.shift, .command])
        }
        CommandMenu("Ambiente") {
            ForEach(Array(app.environments.prefix(9).enumerated()), id: \.element.id) { i, env in
                Button(env.name + (env.isProduction ? " (Produção)" : "")) { app.activeEnvironmentID = env.id }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.control])
            }
            Button("Sem ambiente") { app.activeEnvironmentID = nil }.keyboardShortcut("0", modifiers: [.control])
            Divider()
            Button("Editar ambiente ativo…") { app.editingEnvironment = app.activeEnvironmentID }
                .keyboardShortcut("e", modifiers: [.shift, .command])
                .disabled(app.activeEnvironmentID == nil)
            Button("Variáveis globais…") { app.editingGlobals = true }
        }
    }
}
