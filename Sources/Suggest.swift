// Suggesties onder de zoekbalk: welke tabs, bladwijzers en bezochte pagina's passen bij wat je typt.
import Foundation

struct Suggestion: Equatable {
    enum Kind: Equatable { case tab(Int), bookmark, history, query }
    var kind: Kind
    var title: String
    /// Adres, of de zoektekst bij een zoeksuggestie.
    var value: String
}

enum Suggest {
    static func rank(_ typed: String, tabs: [(number: Int, title: String, url: String)], bookmarks: [SavedPage], history: [SavedPage],
                     now: Date = Date(), limit: Int = 6) -> [Suggestion] {
        let words = typed.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return [] }

        func score(_ title: String, _ url: String) -> Double? {
            let name = title.lowercased(), address = url.lowercased()
            guard words.allSatisfy({ name.contains($0) || address.contains($0) }) else { return nil }
            let site = Address.shortHost(url)
            var total = 0.0
            for word in words {
                if site.hasPrefix(word) { total += 100 }
                else if name.hasPrefix(word) || name.contains(" " + word) { total += 45 }
                else if site.contains(word) { total += 40 }
                else if name.contains(word) { total += 20 }
                else if address.contains(word) { total += 10 }
                else { return nil }
            }
            return total / Double(words.count)
        }

        var best: [String: (points: Double, item: Suggestion)] = [:]
        func offer(_ item: Suggestion, _ url: String, _ points: Double) {
            let key = url.hasSuffix("/") ? String(url.dropLast()) : url
            if let old = best[key], old.points >= points { return }
            best[key] = (points, item)
        }
        for page in history.prefix(4000) {
            guard let points = score(page.title, page.url) else { continue }
            let days = max(0, now.timeIntervalSince(page.date) / 86400)
            let home = (URL(string: page.url)?.path ?? "").count <= 1 ? 8.0 : 0 // De voorpagina is meestal wat je zoekt.
            offer(Suggestion(kind: .history, title: page.title, value: page.url), page.url, points + 20 / (1 + days / 7) + home)
        }
        for page in bookmarks { if let points = score(page.title, page.url) { offer(Suggestion(kind: .bookmark, title: page.title, value: page.url), page.url, points + 30) } }
        for tab in tabs { if let points = score(tab.title, tab.url) { offer(Suggestion(kind: .tab(tab.number), title: tab.title, value: tab.url), tab.url, points + 35) } }
        return best.sorted { $0.value.points != $1.value.points ? $0.value.points > $1.value.points : $0.key < $1.key }.prefix(limit).map { $0.value.item }
    }

    /// Of het zinvol en netjes is om dit naar de zoekmachine te sturen. Adressen en mogelijke wachtwoorden blijven op je Mac.
    static func mayAskEngine(_ typed: String) -> Bool {
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, text.count <= 60, !text.contains("://"), !text.contains("@"), !text.contains("/") else { return false }
        if text.contains(" ") { return true }
        if Address.looksLikeHost(text.lowercased()) { return false }
        let hasDigit = text.contains { $0.isNumber }, hasLetter = text.contains { $0.isLetter }, hasOther = text.contains { !$0.isLetter && !$0.isNumber && $0 != "-" }
        return !(hasDigit && hasLetter && (hasOther || text.count >= 10)) && !(hasDigit && !hasLetter && text.count >= 6)
    }

    /// Antwoord van de zoekmachines: ["getypt", ["een", "twee", ...]].
    static func parse(_ data: Data) -> [String] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [Any], list.count > 1, let words = list[1] as? [Any] else { return [] }
        return words.compactMap { $0 as? String }.filter { !$0.isEmpty && $0.count < 120 }
    }
}

extension SearchEngine {
    func suggestURL(for text: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let q = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        switch self {
        case .google: return URL(string: "https://suggestqueries.google.com/complete/search?client=firefox&hl=nl&q=" + q)
        case .duckduckgo: return URL(string: "https://duckduckgo.com/ac/?type=list&q=" + q)
        case .ecosia: return URL(string: "https://ac.ecosia.org/autocomplete?type=list&q=" + q)
        case .startpage: return nil // Geen openbare suggesties.
        }
    }
}
