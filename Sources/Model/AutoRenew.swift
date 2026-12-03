import Foundation

/// “Renovar sozinho” (Figma 11): um 401 num pedido da coleção roda o pedido de login
/// (cujas regras Capturar atualizam o token) e repete o pedido original uma vez.
public enum AutoRenew {
    /// Devolve o pedido de login a rodar, ou `nil` se não é caso de renovar.
    public static func loginToRun(status: Int, requestID: UUID, collection: Collection?, alreadyRetried: Bool) -> Request? {
        guard status == 401, !alreadyRetried, let c = collection, let loginID = c.renewRequestID,
              loginID != requestID, let login = c.request(loginID) else { return nil }
        return login
    }
}

/// Busca rápida (⌘K, Figma 09): nota de quanto um texto combina com a consulta.
/// Maior = melhor; `nil` = não combina. Sem acento e sem maiúsculas.
public enum FuzzyMatch {
    public static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }

    public static func score(_ query: String, in text: String) -> Int? {
        let q = normalize(query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return 0 }
        let t = normalize(text)
        // Cada palavra da consulta precisa aparecer; a nota soma o quão bem cada uma aparece.
        var total = 0
        for word in q.split(separator: " ").map(String.init) {
            if t.hasPrefix(word) { total += 100 }
            else if let r = t.range(of: word) {
                let before = r.lowerBound == t.startIndex ? " " : t[t.index(before: r.lowerBound)]
                total += before.isLetter || before.isNumber ? 40 : 70
            } else if isSubsequence(word, of: t) { total += 10 }
            else { return nil }
        }
        // Textos curtos ganham um pouco (mais específicos).
        return total * 10 - min(t.count, 200) / 10
    }

    private static func isSubsequence(_ q: String, of t: String) -> Bool {
        var it = t.makeIterator()
        for c in q {
            var found = false
            while let x = it.next() { if x == c { found = true; break } }
            if !found { return false }
        }
        return true
    }
}
