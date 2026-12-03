import AppKit
import DesignSystem
import Model
import SwiftUI

// MARK: - JSON: formatar sem perder a ordem das chaves e colorir

enum JSONText {
    /// Reindenta com 2 espaços lendo o texto como está (JSONSerialization embaralharia as chaves).
    /// Devolve `nil` se não parece JSON.
    static func pretty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "{" || first == "[" else { return nil }
        guard (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])) != nil else { return nil }
        var out = ""
        out.reserveCapacity(trimmed.utf8.count * 2)
        var indent = 0
        var inString = false
        var escaped = false
        let chars = Array(trimmed)
        var i = 0
        func newline() { out.append("\n"); out.append(String(repeating: "  ", count: indent)) }
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1
                continue
            }
            switch c {
            case "\"": inString = true; out.append(c)
            case "{", "[":
                // Vazio fica `{}` / `[]`.
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j] == (c == "{" ? "}" : "]") {
                    out.append(c); out.append(chars[j]); i = j + 1; continue
                }
                out.append(c); indent += 1; newline()
            case "}", "]": indent = max(0, indent - 1); newline(); out.append(c)
            case ",": out.append(c); newline()
            case ":": out.append(": ")
            case " ", "\n", "\t", "\r": break
            default: out.append(c)
            }
            i += 1
        }
        return out
    }

    /// Compacta (para o botão Formatar ↔ e para o corpo enviado não mudar de sentido).
    static func isJSON(_ text: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) != nil
    }
}

/// Pinta JSON e `{{variáveis}}` num NSAttributedString (editor do corpo, visualizador da resposta).
enum Highlighter {
    /// Acima disso só pinta variáveis (colorir JSON gigante trava a interface).
    static let colorLimit = 400_000

    static func attributed(_ text: String, json: Bool, resolver: VariableResolver?, font: NSFont = DS.Font.nsCode) -> NSAttributedString {
        let s = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        if json && text.utf16.count <= colorLimit { colorJSON(s) }
        if let resolver { colorVariables(s, resolver: resolver) }
        return s
    }

    static func colorJSON(_ s: NSMutableAttributedString) {
        let ns = s.string as NSString
        let length = ns.length
        var i = 0
        func set(_ color: DSColor, _ range: NSRange) { s.addAttribute(.foregroundColor, value: color.nsColor, range: range) }
        while i < length {
            let c = ns.character(at: i)
            switch c {
            case 0x22: // "
                var j = i + 1
                while j < length {
                    let d = ns.character(at: j)
                    if d == 0x5C { j += 2; continue }
                    if d == 0x22 { break }
                    j += 1
                }
                let end = min(j + 1, length)
                // Chave se o próximo não-espaço é `:`.
                var k = end
                while k < length, [0x20, 0x09, 0x0A, 0x0D].contains(ns.character(at: k)) { k += 1 }
                let isKey = k < length && ns.character(at: k) == 0x3A
                set(isKey ? DS.Code.key : DS.Code.string, NSRange(location: i, length: end - i))
                i = end
            case 0x2D, 0x30...0x39: // - e dígitos
                var j = i + 1
                while j < length, let u = UnicodeScalar(ns.character(at: j)), "0123456789.eE+-".unicodeScalars.contains(u) { j += 1 }
                set(DS.Code.number, NSRange(location: i, length: j - i))
                i = j
            case 0x74, 0x66, 0x6E: // t f n
                var j = i
                while j < length, let u = UnicodeScalar(ns.character(at: j)), CharacterSet.letters.contains(u) { j += 1 }
                let word = ns.substring(with: NSRange(location: i, length: j - i))
                if ["true", "false", "null"].contains(word) { set(DS.Code.literal, NSRange(location: i, length: j - i)) }
                i = max(j, i + 1)
            case 0x7B, 0x7D, 0x5B, 0x5D, 0x2C, 0x3A: // { } [ ] , :
                set(DS.Code.punct, NSRange(location: i, length: 1))
                i += 1
            default:
                i += 1
            }
        }
    }

    static func colorVariables(_ s: NSMutableAttributedString, resolver: VariableResolver) {
        let text = s.string
        for token in resolver.tokens(in: text) {
            let range = NSRange(token.range, in: text)
            s.addAttributes([
                .foregroundColor: (token.isResolved ? DS.Code.variable : DS.Code.variableMissing).nsColor,
                .backgroundColor: (token.isResolved ? DS.Code.variableSoft : DS.Code.variableMissingSoft).nsColor,
            ], range: range)
            if let value = token.value {
                s.addAttribute(.toolTip, value: "\(token.scope?.label ?? ""): \(value)", range: range)
            } else {
                s.addAttribute(.toolTip, value: "Sem valor em nenhum escopo", range: range)
            }
        }
    }
}

// MARK: - Campo de uma linha com variáveis destacadas (barra de URL, valores das tabelas)

/// NSTextView de uma linha: destaca `{{variáveis}}`, ↩ envia, colar `curl …` vira pedido.
struct CodeField: NSViewRepresentable {
    @Binding var text: String
    var resolver: VariableResolver
    var placeholder = ""
    var font: NSFont = DS.Font.nsCode
    var onSubmit: (() -> Void)?
    var onPasteCurl: ((String) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = SingleLineTextView(usingTextLayoutManager: false)
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = font
        tv.textContainerInset = NSSize(width: 0, height: 0)
        tv.textContainer?.lineFragmentPadding = 0
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = false
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: font.boundingRectForFont.height + 4)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.placeholder = placeholder
        tv.placeholderFont = font
        let scroll = CenteringScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.documentView = tv
        context.coordinator.textView = tv
        context.coordinator.apply(text)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }
        if tv.string != text { context.coordinator.apply(text) } else { context.coordinator.restyle() }
        tv.placeholder = placeholder
        scroll.needsLayout = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: proposal.height ?? (font.boundingRectForFont.height + 8))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeField
        weak var textView: SingleLineTextView?
        private var lastStyled: (String, Int)?

        init(_ parent: CodeField) { self.parent = parent }

        func apply(_ text: String) {
            guard let tv = textView else { return }
            let selection = tv.selectedRanges
            tv.textStorage?.setAttributedString(Highlighter.attributed(text, json: false, resolver: parent.resolver, font: parent.font))
            tv.typingAttributes = [.font: parent.font, .foregroundColor: NSColor.labelColor]
            if selection.allSatisfy({ NSMaxRange($0.rangeValue) <= (text as NSString).length }) { tv.selectedRanges = selection }
            tv.needsDisplay = true
        }

        /// Reaplica as cores se as variáveis mudaram (troca de ambiente).
        func restyle() {
            guard let tv = textView else { return }
            let key = (tv.string, parent.resolver.layers.map { $0.values.count }.reduce(0, +) &+ parent.resolver.layers.count)
            if let lastStyled, lastStyled == key { return }
            lastStyled = key
            guard let storage = tv.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes([.font: parent.font, .foregroundColor: NSColor.labelColor], range: full)
            Highlighter.colorVariables(storage, resolver: parent.resolver)
            storage.endEditing()
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            let clean = tv.string.replacingOccurrences(of: "\n", with: "")
            if clean != tv.string { tv.string = clean }
            parent.text = clean
            lastStyled = nil
            restyle()
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            if let s = replacementString, s.count > 5, let onPasteCurl = parent.onPasteCurl, s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("curl ") {
                onPasteCurl(s)
                return false
            }
            return true
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit?()
                return true
            }
            if selector == #selector(NSResponder.insertTab(_:)) {
                textView.window?.selectNextKeyView(nil); return true
            }
            if selector == #selector(NSResponder.insertBacktab(_:)) {
                textView.window?.selectPreviousKeyView(nil); return true
            }
            return false
        }
    }
}

/// Centraliza a linha na altura do campo sempre que o tamanho muda.
final class CenteringScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let tv = documentView as? NSTextView, let font = tv.font else { return }
        let lineHeight = tv.layoutManager?.defaultLineHeight(for: font) ?? 16
        let top = max(0, ((bounds.height - lineHeight) / 2).rounded())
        if tv.textContainerInset.height != top { tv.textContainerInset = NSSize(width: 0, height: top) }
        tv.minSize = NSSize(width: contentSize.width, height: contentSize.height)
        if tv.frame.height != contentSize.height || tv.frame.width < contentSize.width {
            tv.setFrameSize(NSSize(width: max(tv.frame.width, contentSize.width), height: contentSize.height))
        }
    }
}

/// NSTextView com texto de placeholder.
final class SingleLineTextView: NSTextView {
    var placeholder = "" { didSet { if oldValue != placeholder { needsDisplay = true } } }
    var placeholderFont: NSFont?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: placeholderFont ?? font ?? .systemFont(ofSize: 12), .foregroundColor: NSColor.placeholderTextColor]
        (placeholder as NSString).draw(at: NSPoint(x: textContainerInset.width, y: textContainerInset.height), withAttributes: attrs)
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }
}

// MARK: - Editor e visualizador de várias linhas, com números de linha

/// Corpo do pedido (editável) e corpo da resposta (só leitura). JSON colorido, variáveis destacadas.
struct CodeView: NSViewRepresentable {
    @Binding var text: String
    var editable: Bool
    var json: Bool
    var resolver: VariableResolver?
    var wrap = false
    var lineNumbers = true
    /// Busca na resposta: destaca as ocorrências.
    var search = ""
    /// Clique direito num valor JSON (Figma 11): recebe o valor e onde ele está (coordenadas desta view, para popover).
    var valueMenu: ((JSONLocator.Hit, CGRect) -> [ValueMenuItem])?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = MenuTextView(usingTextLayoutManager: false)
        tv.delegate = context.coordinator
        let coordinator = context.coordinator
        tv.menuProvider = { [weak tv] event in
            guard let tv else { return nil }
            return coordinator.valueMenu(for: event, in: tv)
        }
        tv.isEditable = editable
        tv.isSelectable = true
        tv.isRichText = false
        tv.allowsUndo = editable
        tv.drawsBackground = false
        tv.font = DS.Font.nsCode
        tv.textContainerInset = NSSize(width: 8, height: 10)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = 18
        para.maximumLineHeight = 18
        tv.defaultParagraphStyle = para
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]

        let scroll = NSScrollView()
        // O ruler desenha fora do próprio quadro se a camada não cortar.
        scroll.wantsLayer = true
        scroll.layer?.masksToBounds = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tv
        context.coordinator.textView = tv
        context.coordinator.setWrap(wrap, scroll: scroll)
        if lineNumbers {
            let ruler = LineNumberRuler(textView: tv, scrollView: scroll)
            scroll.verticalRulerView = ruler
            scroll.hasVerticalRuler = true
            scroll.rulersVisible = true
        }
        context.coordinator.apply(text)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        let changedLook = c.parent.json != json || c.parent.search != search || c.parent.wrap != wrap
        c.parent = self
        guard let tv = c.textView else { return }
        tv.isEditable = editable
        c.setWrap(wrap, scroll: scroll)
        if tv.string != text || changedLook { c.apply(text) }
        else { c.restyleVariablesIfNeeded() }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeView
        weak var textView: NSTextView?
        private var wrapped: Bool?
        private var lastVarsKey = 0

        init(_ parent: CodeView) { self.parent = parent }

        func setWrap(_ wrap: Bool, scroll: NSScrollView) {
            guard wrapped != wrap, let tv = textView, let container = tv.textContainer else { return }
            wrapped = wrap
            scroll.hasHorizontalScroller = !wrap
            tv.isHorizontallyResizable = !wrap
            container.widthTracksTextView = wrap
            if wrap {
                container.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
                tv.frame.size.width = scroll.contentSize.width
            } else {
                container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            }
            tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }

        private func varsKey() -> Int {
            var h = Hasher()
            for l in parent.resolver?.layers ?? [] { h.combine(l.scope); h.combine(l.values) }
            return h.finalize()
        }

        func apply(_ text: String) {
            guard let tv = textView, let storage = tv.textStorage else { return }
            let selection = tv.selectedRanges
            let styled = NSMutableAttributedString(attributedString: Highlighter.attributed(text, json: parent.json, resolver: parent.resolver))
            styled.addAttribute(.paragraphStyle, value: tv.defaultParagraphStyle ?? .default, range: NSRange(location: 0, length: styled.length))
            if !parent.search.isEmpty {
                let ns = text as NSString
                var range = NSRange(location: 0, length: ns.length)
                while true {
                    let found = ns.range(of: parent.search, options: .caseInsensitive, range: range)
                    if found.location == NSNotFound { break }
                    styled.addAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.6), range: found)
                    range = NSRange(location: NSMaxRange(found), length: ns.length - NSMaxRange(found))
                }
            }
            storage.setAttributedString(styled)
            tv.typingAttributes = [.font: DS.Font.nsCode, .foregroundColor: NSColor.labelColor, .paragraphStyle: tv.defaultParagraphStyle ?? .default]
            if tv.isEditable, selection.allSatisfy({ NSMaxRange($0.rangeValue) <= styled.length }) { tv.selectedRanges = selection }
            lastVarsKey = varsKey()
            tv.enclosingScrollView?.verticalRulerView?.needsDisplay = true
        }

        func valueMenu(for event: NSEvent, in tv: NSTextView) -> NSMenu? {
            guard parent.json, let provider = parent.valueMenu, let scroll = tv.enclosingScrollView,
                  let lm = tv.layoutManager, let container = tv.textContainer else { return nil }
            let point = tv.convert(event.locationInWindow, from: nil)
            let index = tv.characterIndexForInsertion(at: point)
            // characterIndexForInsertion arredonda para a borda mais próxima; tenta o caractere à esquerda também.
            guard let hit = JSONLocator.locate(in: tv.string, at: index) ?? JSONLocator.locate(in: tv.string, at: index - 1) else { return nil }
            tv.setSelectedRange(hit.range)
            var rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: hit.range, actualCharacterRange: nil), in: container)
            rect.origin.x += tv.textContainerOrigin.x
            rect.origin.y += tv.textContainerOrigin.y
            // Valores longos (objetos) ocupam várias linhas: ancora na primeira.
            rect.size.height = min(rect.height, 18)
            var local = scroll.convert(rect, from: tv)
            if !scroll.isFlipped { local.origin.y = scroll.bounds.height - local.maxY }
            let items = provider(hit, local)
            guard !items.isEmpty else { return nil }
            let menu = NSMenu()
            for item in items {
                if item.separatorBefore { menu.addItem(.separator()) }
                menu.addItem(ClosureMenuItem(item))
            }
            return menu
        }

        func restyleVariablesIfNeeded() {
            let key = varsKey()
            guard key != lastVarsKey, let tv = textView else { return }
            apply(tv.string)
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
            // Recolore no lugar, sem mexer no cursor.
            guard let storage = tv.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes([.font: DS.Font.nsCode, .foregroundColor: NSColor.labelColor, .paragraphStyle: tv.defaultParagraphStyle ?? .default], range: full)
            if parent.json, storage.length <= Highlighter.colorLimit { Highlighter.colorJSON(storage) }
            if let r = parent.resolver { Highlighter.colorVariables(storage, resolver: r) }
            storage.endEditing()
            tv.enclosingScrollView?.verticalRulerView?.needsDisplay = true
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // Tab insere 2 espaços; ↩ mantém a indentação da linha.
            if selector == #selector(NSResponder.insertTab(_:)) {
                textView.insertText("  ", replacementRange: textView.selectedRange()); return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                let ns = textView.string as NSString
                let lineStart = ns.lineRange(for: NSRange(location: textView.selectedRange().location, length: 0)).location
                var indent = ""
                var i = lineStart
                while i < ns.length, ns.character(at: i) == 0x20 { indent += " "; i += 1 }
                let before = textView.selectedRange().location > 0 ? ns.character(at: textView.selectedRange().location - 1) : 0
                if before == 0x7B || before == 0x5B { indent += "  " }
                textView.insertText("\n" + indent, replacementRange: textView.selectedRange())
                return true
            }
            return false
        }
    }
}

/// Item do menu de clique direito no corpo da resposta.
struct ValueMenuItem {
    var title: String
    var key: String = ""
    var separatorBefore = false
    var action: @MainActor () -> Void
}

final class ClosureMenuItem: NSMenuItem {
    private var handler: (@MainActor () -> Void)?

    @MainActor convenience init(_ item: ValueMenuItem) {
        self.init(title: item.title, action: #selector(fire), keyEquivalent: item.key)
        handler = item.action
        target = self
    }

    @MainActor @objc private func fire() { handler?() }
}

/// NSTextView que troca o menu de contexto quando o clique cai num valor JSON.
final class MenuTextView: NSTextView {
    var menuProvider: ((NSEvent) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?(event) ?? super.menu(for: event) }
}

/// Números de linha à esquerda (Figma 01, corpo da resposta).
final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 36
        NotificationCenter.default.addObserver(self, selector: #selector(redraw), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(redraw), name: NSText.didChangeNotification, object: textView)
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func redraw() { needsDisplay = true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let text = tv.string as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        let visible = tv.visibleRect
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)

        // Número da primeira linha visível.
        var line = 1
        if chars.location > 0 {
            text.enumerateSubstrings(in: NSRange(location: 0, length: chars.location), options: [.byLines, .substringNotRequired]) { _, _, _, _ in line += 1 }
            // enumerateSubstrings conta a linha parcial; ajusta se o início não é começo de linha.
            if text.lineRange(for: NSRange(location: chars.location, length: 0)).location != chars.location { line -= 1 }
        }

        var index = text.lineRange(for: NSRange(location: chars.location, length: 0)).location
        let end = NSMaxRange(chars)
        let inset = tv.textContainerInset.height
        let drawLabel = { (number: Int, y: CGFloat) in
            let label = "\(number)" as NSString
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: self.ruleThickness - size.width - 8, y: y), withAttributes: attrs)
        }
        if text.length == 0 {
            drawLabel(1, convert(NSPoint(x: 0, y: inset), from: tv).y + 2)
            return
        }
        while index <= end && index < text.length {
            let lineRange = text.lineRange(for: NSRange(location: index, length: 0))
            let glyph = lm.glyphIndexForCharacter(at: lineRange.location)
            let frag = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let y = convert(NSPoint(x: 0, y: frag.minY + inset), from: tv).y
            drawLabel(line, y + 2)
            line += 1
            index = NSMaxRange(lineRange)
            if lineRange.length == 0 { break }
        }
    }
}
