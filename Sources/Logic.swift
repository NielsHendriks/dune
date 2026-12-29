// Logica zonder schermonderdelen: adressen herkennen, aanvullen en HTML-pagina's maken.
import Foundation

struct SavedPage: Codable, Equatable {
    var title: String
    var url: String
    var date: Date
}

enum SearchEngine: String, CaseIterable {
    case google = "Google"
    case duckduckgo = "DuckDuckGo"
    case ecosia = "Ecosia"
    case startpage = "Startpage"

    var base: String {
        switch self {
        case .google: return "https://www.google.com/search"
        case .duckduckgo: return "https://duckduckgo.com/"
        case .ecosia: return "https://www.ecosia.org/search"
        case .startpage: return "https://www.startpage.com/sp/search"
        }
    }

    func url(for query: String) -> URL? {
        // Alleen letters en cijfers ongemoeid laten, zodat ook & en + goed aankomen.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let name = self == .startpage ? "query" : "q"
        guard let q = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: base + "?" + name + "=" + q)
    }
}

enum Address {
    /// Zet wat er in de adresbalk is getypt om in een adres of een zoekopdracht.
    static func resolve(_ input: String, engine: SearchEngine) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let lower = text.lowercased()

        for scheme in ["http://", "https://", "file://"] where lower.hasPrefix(scheme) {
            return URL(string: text.replacingOccurrences(of: " ", with: "%20")) ?? engine.url(for: text)
        }
        if lower == "about:blank" { return URL(string: text) }
        if text.contains(where: { $0.isWhitespace }) { return engine.url(for: text) }

        let hostAndPort = lower.prefix { !"/?#".contains($0) }
        let parts = hostAndPort.split(separator: ":", omittingEmptySubsequences: false)
        let host = String(parts.first ?? "")
        let portOK = parts.count == 1 || (parts.count == 2 && Int(parts[1]) != nil)

        if portOK, looksLikeHost(host) {
            let scheme = isLocal(host) ? "http://" : "https://"
            if let url = URL(string: scheme + text) { return url }
        }
        return engine.url(for: text)
    }

    static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    static func isLocal(_ host: String) -> Bool {
        host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".test")
            || host.hasSuffix(".local") || isIPv4(host)
    }

    static func looksLikeHost(_ host: String) -> Bool {
        if host == "localhost" || isIPv4(host) { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2 else { return false }
        guard labels.allSatisfy({ label in
            !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }) else { return false }
        return tld.hasPrefix("xn--") || tld.allSatisfy { $0.isLetter }
    }

    static func shortHost(_ url: String) -> String {
        guard let host = URL(string: url)?.host?.lowercased() else { return url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Vult een half getypt adres aan met een site die je kent, bijvoorbeeld "pom" wordt "pom-amsterdam.nl".
    static func complete(_ typed: String, from pages: [SavedPage]) -> String? {
        let t = typed.lowercased()
        guard t.count >= 2, !t.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        for page in pages {
            let short = shortHost(page.url)
            if short.hasPrefix(t), short != t { return short }
            if t.hasPrefix("www"), ("www." + short).hasPrefix(t), "www." + short != t { return "www." + short }
        }
        return nil
    }
}

enum Pages {
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let style = """
    :root{color-scheme:light dark;--bg:#f6f4ef;--fg:#26302f;--soft:#66706c;--card:#fffdf8;--line:#ddd8cc;--accent:#2f6f73}
    @media(prefers-color-scheme:dark){:root{--bg:#1b2121;--fg:#ece8dd;--soft:#a0aaa5;--card:#252c2c;--line:#384140;--accent:#83c0c0}}
    *{box-sizing:border-box}body{margin:0;min-height:100vh;background:var(--bg);color:var(--fg);font:16px/1.5 -apple-system,system-ui,sans-serif}
    main{max-width:720px;margin:0 auto;padding:16vh 24px 48px}
    h1{font-size:30px;font-weight:600;letter-spacing:-.02em;margin:0 0 20px}
    h2{font-size:14px;font-weight:600;color:var(--soft);margin:40px 0 10px}
    input{width:100%;padding:14px 16px;font:inherit;color:inherit;background:var(--card);border:1px solid var(--line);border-radius:10px}
    input:focus{outline:2px solid var(--accent);outline-offset:1px}
    ul{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:10px}
    a{display:block;padding:12px 14px;background:var(--card);border:1px solid var(--line);border-radius:10px;color:inherit;text-decoration:none}
    a:hover,a:focus-visible{border-color:var(--accent);outline:none}
    b,small{display:block;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}b{font-weight:500}small,p{color:var(--soft)}
    """

    private static func shell(_ title: String, _ body: String) -> String {
        "<!doctype html><html lang=\"nl\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\">"
            + "<title>\(escape(title))</title><style>\(style)</style><main>\(body)</main></html>"
    }

    private static func list(_ heading: String, _ pages: [SavedPage]) -> String {
        if pages.isEmpty { return "" }
        let items = pages.map { page -> String in
            let name = page.title.isEmpty ? Address.shortHost(page.url) : page.title
            return "<li><a href=\"\(escape(page.url))\"><b>\(escape(name))</b><small>\(escape(Address.shortHost(page.url)))</small></a></li>"
        }
        return "<h2>\(heading)</h2><ul>\(items.joined())</ul>"
    }

    static func start(bookmarks: [SavedPage], recent: [SavedPage], engine: SearchEngine, isPrivate: Bool) -> String {
        let field = engine == .startpage ? "query" : "q"
        let heading = isPrivate ? "Privévenster" : "Waar wil je heen?"
        var body = "<h1>\(heading)</h1>"
        if isPrivate {
            body += "<p>Duin bewaart geen geschiedenis en cookies van dit venster. Je provider en de sites zelf kunnen je bezoek nog wel zien.</p>"
        }
        body += "<form action=\"\(engine.base)\" method=\"get\"><input name=\"\(field)\" aria-label=\"Zoeken\" placeholder=\"Zoeken met \(engine.rawValue)\" autocomplete=\"off\"></form>"
        body += list("Bladwijzers", bookmarks)
        if !isPrivate { body += list("Laatst bezocht", recent) }
        return shell("Nieuw tabblad", body)
    }

    static func error(address: String, message: String) -> String {
        shell("Pagina niet geladen",
              "<h1>Deze pagina laadt niet</h1><p>\(escape(message))</p><p>\(escape(address))</p><p>Druk op ⌘R om het opnieuw te proberen.</p>")
    }
}
