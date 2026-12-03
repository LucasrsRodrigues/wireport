import AppKit
import SwiftUI

// Tokens do Figma (Wireport, página 07 — coleções Color e Dimension).
// Regra da família port: o que tem equivalente no sistema usa o sistema (texto, separador,
// destaque), para acompanhar acessibilidade e a cor de destaque do usuário. O resto vem do Figma.

/// Cor com variante clara e escura, resolvida pelo `colorScheme` do ambiente.
public struct DSColor: ShapeStyle, Sendable {
    public let light: Color
    public let dark: Color

    public init(_ light: UInt32, _ lightAlpha: Double = 1, dark: UInt32, _ darkAlpha: Double = 1) {
        self.light = Color(hex: light, alpha: lightAlpha)
        self.dark = Color(hex: dark, alpha: darkAlpha)
    }

    public func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.colorScheme == .dark ? dark : light).resolve(in: environment)
    }

    /// Para AppKit (NSTextView do editor de código).
    public var nsColor: NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(self.dark) : NSColor(self.light)
        }
    }

    public func opacity(_ value: Double) -> DSColor {
        DSColor(light: light.opacity(value), dark: dark.opacity(value))
    }

    init(light: Color, dark: Color) { self.light = light; self.dark = dark }
}

extension Color {
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

public enum DS {
    public enum Background {
        public static let window = DSColor(0xFFFFFF, dark: 0x1E1E1E)
        public static let sidebar = DSColor(0xF2F1F4, dark: 0x252427)
        public static let toolbar = DSColor(0xF6F6F8, dark: 0x2A2A2C)
        public static let elevated = DSColor(0xFFFFFF, dark: 0x2C2C2E)
        public static let code = DSColor(0xFAFAFA, dark: 0x19191A)
    }

    public enum Fill {
        public static let primary = DSColor(0x787880, 0.12, dark: 0x787880, 0.36)
        public static let secondary = DSColor(0x787880, 0.08, dark: 0x787880, 0.24)
        public static let quaternary = DSColor(0x787880, 0.05, dark: 0x787880, 0.16)
    }

    public enum Label {
        public static let primary = Color(nsColor: .labelColor)
        public static let secondary = Color(nsColor: .secondaryLabelColor)
        public static let tertiary = Color(nsColor: .tertiaryLabelColor)
        public static let onAccent = Color.white
    }

    public static let separator = Color(nsColor: .separatorColor)
    public static let accent = Color.accentColor
    public static let accentSoft = Color.accentColor.opacity(0.14)

    public enum Status {
        public static let success = DSColor(0x28A745, dark: 0x30D158)
        public static let warning = DSColor(0xC27C00, dark: 0xFFB340)
        public static let danger = DSColor(0xE0352B, dark: 0xFF6961)
        public static let info = DSColor(0x0071A4, dark: 0x64D2FF)
        public static let successSoft = DSColor(0x28A745, 0.12, dark: 0x30D158, 0.18)
        public static let warningSoft = DSColor(0xC27C00, 0.12, dark: 0xFFB340, 0.18)
        public static let dangerSoft = DSColor(0xE0352B, 0.10, dark: 0xFF6961, 0.18)
        public static let infoSoft = DSColor(0x0071A4, 0.10, dark: 0x64D2FF, 0.18)
    }

    /// Cor por método (Figma 07 “Method Badge”).
    public enum Method {
        public static let get = DSColor(0x1E8E3E, dark: 0x4ADE80)
        public static let post = DSColor(0xB26B00, dark: 0xFBBF24)
        public static let put = DSColor(0x1D6FD8, dark: 0x60A5FA)
        public static let patch = DSColor(0x7C3AED, dark: 0xC4B5FD)
        public static let delete = DSColor(0xD93025, dark: 0xF87171)
        public static let head = DSColor(0x0F766E, dark: 0x2DD4BF)
        public static let options = DSColor(0x6B7280, dark: 0xA1A1AA)

        public static func color(_ name: String) -> DSColor {
            switch name.uppercased() {
            case "GET": get
            case "POST": post
            case "PUT": put
            case "PATCH": patch
            case "DELETE", "DEL": delete
            case "HEAD": head
            default: options
            }
        }
    }

    /// Realce de sintaxe do JSON e das variáveis.
    public enum Code {
        public static let key = DSColor(0x9A3412, dark: 0xFDBA74)
        public static let string = DSColor(0x15803D, dark: 0x86EFAC)
        public static let number = DSColor(0x1D4ED8, dark: 0x93C5FD)
        public static let literal = DSColor(0x7E22CE, dark: 0xD8B4FE)
        public static let punct = DSColor(0x000000, 0.45, dark: 0xFFFFFF, 0.45)
        public static let variable = DSColor(0x0E7490, dark: 0x67E8F9)
        public static let variableSoft = DSColor(0x0E7490, 0.12, dark: 0x67E8F9, 0.16)
        public static let variableMissing = DSColor(0xDC2626, dark: 0xFCA5A5)
        public static let variableMissingSoft = DSColor(0xDC2626, 0.10, dark: 0xFCA5A5, 0.16)
    }

    public enum Space {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
    }

    public enum Radius {
        public static let s: CGFloat = 4
        public static let m: CGFloat = 6
        public static let l: CGFloat = 8
        public static let xl: CGFloat = 10
        public static let window: CGFloat = 12
    }

    /// Tipografia: SF Pro do sistema (o Figma usa Inter no lugar) e SF Mono para código.
    public enum Font {
        public static let title1 = SwiftUI.Font.system(size: 22, weight: .bold)
        public static let title2 = SwiftUI.Font.system(size: 17, weight: .bold)
        public static let title3 = SwiftUI.Font.system(size: 15, weight: .semibold)
        public static let headline = SwiftUI.Font.system(size: 13, weight: .semibold)
        public static let body = SwiftUI.Font.system(size: 13)
        public static let bodyEmphasized = SwiftUI.Font.system(size: 13, weight: .medium)
        public static let callout = SwiftUI.Font.system(size: 12)
        public static let subheadline = SwiftUI.Font.system(size: 11)
        public static let footnote = SwiftUI.Font.system(size: 10)
        public static let caption = SwiftUI.Font.system(size: 10, weight: .medium)

        public static let code = SwiftUI.Font.system(size: 12, design: .monospaced)
        public static let codeURL = SwiftUI.Font.system(size: 13, design: .monospaced)
        public static let codeMethod = SwiftUI.Font.system(size: 11, weight: .semibold, design: .monospaced)
        public static let codeSmall = SwiftUI.Font.system(size: 11, design: .monospaced)
        public static let codeStatus = SwiftUI.Font.system(size: 12, weight: .semibold, design: .monospaced)
        public static var nsCode: NSFont { NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) }
    }

    /// Movimento (Figma 08): fast 120 ms, base 180 ms, slow 250 ms, spring de chegada.
    public enum Motion {
        public static let fast = Animation.easeOut(duration: 0.12)
        public static let base = Animation.easeOut(duration: 0.18)
        public static let slow = Animation.easeInOut(duration: 0.25)
        public static let arrive = Animation.spring(response: 0.35, dampingFraction: 0.9)
    }
}
