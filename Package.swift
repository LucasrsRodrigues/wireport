// swift-tools-version: 6.0
import PackageDescription

// Camadas (dependência só para baixo):
//   App/ (projeto Xcode, @main) → AppUI (SwiftUI) → Model → HTTPCore
//                                                → Importers → Model
//                                                → Scripting → HTTPCore
//   AppUI → DesignSystem (tokens, componentes e marca do Figma)
let package = Package(
    name: "wireport",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "HTTPCore", targets: ["HTTPCore"]),
        .library(name: "Model", targets: ["Model"]),
        .library(name: "Importers", targets: ["Importers"]),
        .library(name: "Scripting", targets: ["Scripting"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "AppUI", targets: ["AppUI"]),
    ],
    targets: [
        .target(name: "HTTPCore"),
        .target(name: "Model", dependencies: ["HTTPCore"]),
        .target(name: "Importers", dependencies: ["Model"]),
        .target(name: "DesignSystem"),
        // Scripts pm.* do Postman em JavaScriptCore (Figma 04).
        .target(name: "Scripting", dependencies: ["HTTPCore"]),
        .target(name: "AppUI", dependencies: ["HTTPCore", "Model", "Importers", "Scripting", "DesignSystem"]),
        // Linha de comando da Onda 0: envia pedidos e importa coleções sem abrir o app.
        .executableTarget(name: "wire", dependencies: ["HTTPCore", "Model", "Importers"]),
        // Ferramenta de desenvolvimento: ícone do app, banner do README e fundo do .dmg (Figma, página 03).
        .executableTarget(name: "Brand", dependencies: ["DesignSystem"]),
        // Ferramenta de desenvolvimento: renderiza telas em PNG (claro/escuro) para comparar com o Figma.
        .executableTarget(name: "Snapshots", dependencies: ["AppUI"]),
        .testTarget(name: "HTTPCoreTests", dependencies: ["HTTPCore"]),
        .testTarget(name: "ModelTests", dependencies: ["Model", "HTTPCore"]),
        .testTarget(name: "ImportersTests", dependencies: ["Importers", "Model"]),
        .testTarget(name: "ScriptingTests", dependencies: ["Scripting", "HTTPCore"]),
        .testTarget(name: "AppUITests", dependencies: ["AppUI", "Model", "HTTPCore"]),
    ]
)
