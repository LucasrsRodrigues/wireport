import AppKit
import SwiftUI

// Marca do Wireport (Figma, página 03, componente Brand/Wireport App Icon 21:2): a escotilha da
// família port com o glifo { pulso } em ciano sobre vidro âmbar. Medidas do Figma numa tela de 1024.

private let orange = Color(hex: 0xF97316)
private let ember = Color(hex: 0x9A3412)
private let abyss = Color(hex: 0x431407)
private let cyan = Color(hex: 0x67E8F9)
private let cream = Color(hex: 0xFFEDD5)

/// Ícone do app desenhado em vetor. `size` é o lado do quadro (1024 no Figma).
public struct WireportIcon: View {
    let size: CGFloat
    public init(size: CGFloat = 1024) { self.size = size }

    public var body: some View {
        let k = size / 1024
        ZStack(alignment: .topLeading) {
            // Squircle na grade de ícones do macOS (824 com margem de 100).
            RoundedRectangle(cornerRadius: 185 * k, style: .continuous)
                .fill(LinearGradient(colors: [orange, abyss], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 824 * k, height: 824 * k)
                .shadow(color: .black.opacity(0.3), radius: 14 * k, y: 12 * k)
                .offset(x: 100 * k, y: 100 * k)
            // Anel metálico.
            Circle()
                .fill(LinearGradient(colors: [Color(hex: 0xF8FAFC), Color(hex: 0x94A3B8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 600 * k, height: 600 * k)
                .offset(x: 212 * k, y: 212 * k)
            // Oito parafusos.
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4 - .pi / 2
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0xCBD5E1), Color(hex: 0x475569)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 34 * k, height: 34 * k)
                    .offset(x: (512 + 267.5 * cos(a) - 17) * k, y: (512 + 267.5 * sin(a) - 17) * k)
            }
            // Vidro escuro âmbar.
            Circle()
                .fill(LinearGradient(colors: [Color(hex: 0x7C2D12), Color(hex: 0x1C0A03)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(Color(hex: 0x0F172A), lineWidth: 6 * k))
                .frame(width: 470 * k, height: 470 * k)
                .offset(x: 277 * k, y: 277 * k)
            // Glifo { pulso } (traço 26).
            WireGlyph()
                .stroke(cyan, style: StrokeStyle(lineWidth: 26 * k, lineCap: .round, lineJoin: .round))
                .frame(width: size, height: size)
            // Reflexo no vidro.
            Ellipse()
                .fill(Color.white.opacity(0.06))
                .frame(width: 300 * k, height: 150 * k)
                .rotationEffect(.degrees(-25))
                .offset(x: 330 * k, y: 300 * k)
        }
        .frame(width: size, height: size, alignment: .topLeading)
    }
}

/// Glifo no quadro 1024 (mesmo SVG do Figma): chave esquerda, pulso, chave direita.
public struct WireGlyph: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        let s = rect.width / 1024
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        // {  M440 400 C400 400 400 420 400 450 L400 482 C400 500 390 512 372 512 C390 512 400 524 400 542 L400 574 C400 604 400 624 440 624
        path.move(to: p(440, 400))
        path.addCurve(to: p(400, 450), control1: p(400, 400), control2: p(400, 420))
        path.addLine(to: p(400, 482))
        path.addCurve(to: p(372, 512), control1: p(400, 500), control2: p(390, 512))
        path.addCurve(to: p(400, 542), control1: p(390, 512), control2: p(400, 524))
        path.addLine(to: p(400, 574))
        path.addCurve(to: p(440, 624), control1: p(400, 604), control2: p(400, 624))
        // }  espelhado em x = 512.
        path.move(to: p(584, 400))
        path.addCurve(to: p(624, 450), control1: p(624, 400), control2: p(624, 420))
        path.addLine(to: p(624, 482))
        path.addCurve(to: p(652, 512), control1: p(624, 500), control2: p(634, 512))
        path.addCurve(to: p(624, 542), control1: p(634, 512), control2: p(624, 524))
        path.addLine(to: p(624, 574))
        path.addCurve(to: p(584, 624), control1: p(624, 604), control2: p(624, 624))
        // Pulso  M452 512 L478 512 L496 466 L528 558 L546 512 L572 512
        path.move(to: p(452, 512))
        for (x, y) in [(478, 512), (496, 466), (528, 558), (546, 512), (572, 512)] as [(CGFloat, CGFloat)] {
            path.addLine(to: p(x, y))
        }
        return path
    }
}

/// Banner do README (1280×640, Figma “README Banner” 22:207).
public struct WireportBanner: View {
    public init() {}
    public var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [abyss, ember], startPoint: .leading, endPoint: .trailing)
            HStack(spacing: 0) {
                WireportIcon(size: 1024 * 0.4)
                    .padding(.leading, 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Wireport").font(.system(size: 88, weight: .bold)).tracking(-1.5).foregroundStyle(.white)
                    Text("Cliente HTTP nativo para Mac").font(.system(size: 34)).foregroundStyle(cream).padding(.top, 8)
                    Text("Coleções do Postman · Testes · Sem conta")
                        .font(.system(size: 22, weight: .medium)).foregroundStyle(cyan).padding(.top, 30)
                }
                .padding(.leading, 40)
            }
        }
        .frame(width: 1280, height: 640)
    }
}

/// Fundo da janela do .dmg (660×400, Figma 22:228). Ícones em (165,190) e (495,190), posicionados pelo release.sh.
public struct WireportDMGBackground: View {
    public init() {}
    public var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [abyss, ember], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text("Arraste o Wireport para Aplicativos")
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 660).offset(y: 44)
            Path { p in
                p.move(to: CGPoint(x: 269, y: 190)); p.addLine(to: CGPoint(x: 389, y: 190))
                p.move(to: CGPoint(x: 369, y: 172)); p.addLine(to: CGPoint(x: 391, y: 190)); p.addLine(to: CGPoint(x: 369, y: 208))
            }
            .stroke(cyan, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
            Text("Na primeira abertura: Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(cream)
                .frame(width: 660).offset(y: 336)
            LinearGradient(colors: [orange, cyan], startPoint: .leading, endPoint: .trailing)
                .frame(width: 660, height: 6).offset(y: 394)
        }
        .frame(width: 660, height: 400, alignment: .topLeading)
    }
}
