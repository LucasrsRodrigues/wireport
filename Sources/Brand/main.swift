import AppKit
import DesignSystem
import SwiftUI

// Ferramenta de desenvolvimento: gera o ícone do app (todos os tamanhos do macOS) e o banner
// do README a partir das views da marca (iguais ao Figma, página 03 — Brand).
//   swift run Brand [pasta-do-appiconset] [pasta-de-imagens]

@MainActor
func png(_ view: some View, scale: CGFloat) -> Data? {
    let r = ImageRenderer(content: view)
    r.scale = scale
    r.isOpaque = false
    guard let cg = r.cgImage else { return nil }
    return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
}

let args = CommandLine.arguments.dropFirst()
let iconDir = URL(fileURLWithPath: args.first ?? "App/Assets.xcassets/AppIcon.appiconset")
let imagesDir = URL(fileURLWithPath: args.dropFirst().first ?? "docs/images")

MainActor.assumeIsolated {
    let fm = FileManager.default
    try? fm.createDirectory(at: iconDir, withIntermediateDirectories: true)
    try? fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
    var images: [[String: String]] = []
    for pt in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
            try? png(WireportIcon(size: CGFloat(pt)), scale: CGFloat(scale))?.write(to: iconDir.appendingPathComponent(name))
            images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(scale)x", "filename": name])
            print("✓ \(name)")
        }
    }
    let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
    let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    try? json.write(to: iconDir.appendingPathComponent("Contents.json"))
    let catalog = iconDir.deletingLastPathComponent().appendingPathComponent("Contents.json")
    if !fm.fileExists(atPath: catalog.path) {
        try? Data(#"{"info":{"author":"xcode","version":1}}"#.utf8).write(to: catalog)
    }

    try? png(WireportIcon(size: 1024), scale: 1)?.write(to: imagesDir.appendingPathComponent("icon.png"))
    try? png(WireportBanner(), scale: 1)?.write(to: imagesDir.appendingPathComponent("banner.png"))

    // Fundo do .dmg em 1x e 2x (o release.sh junta os dois num TIFF para telas Retina).
    let dmgDir = URL(fileURLWithPath: "scripts/dmg")
    try? fm.createDirectory(at: dmgDir, withIntermediateDirectories: true)
    try? png(WireportDMGBackground(), scale: 1)?.write(to: dmgDir.appendingPathComponent("background.png"))
    try? png(WireportDMGBackground(), scale: 2)?.write(to: dmgDir.appendingPathComponent("background@2x.png"))
    print("✓ fundo do .dmg em \(dmgDir.path)")
}
