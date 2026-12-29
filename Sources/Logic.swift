// Logica zonder schermonderdelen: adressen herkennen, aanvullen en HTML-pagina's maken.
import Foundation

struct SavedPage: Codable, Equatable {
    var title: String
    var url: String
    var date: Date
    /// Pad van de map, alleen bij bladwijzers.
    var folder: String?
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

        // Een pad naar een bestand op je Mac.
        if text.hasPrefix("~/") { return URL(fileURLWithPath: NSHomeDirectory() + text.dropFirst()) }
        if text.hasPrefix("/Users/") || text.hasPrefix("/Volumes/") { return URL(fileURLWithPath: text) }

        for scheme in ["http://", "https://", "file://"] where lower.hasPrefix(scheme) {
            // "http://nu.nl is stuk" is een vraag, geen adres.
            let host = text.dropFirst(scheme.count).prefix { !"/?#".contains($0) }
            if host.contains(where: { $0.isWhitespace }) { return engine.url(for: text) }
            return URL(string: text.replacingOccurrences(of: " ", with: "%20")) ?? engine.url(for: text)
        }
        if lower == "about:blank" { return URL(string: text) }
        let hostAndPort = lower.prefix { !"/?#".contains($0) }
        if text.contains(where: { $0.isWhitespace }) {
            // Alleen een spatie achter het vraagteken hoort nog bij een adres: "nu.nl/zoek?q=een twee".
            guard let mark = text.firstIndex(of: "?"), !text[..<mark].contains(where: { $0.isWhitespace }), text[..<mark].contains("/"), looksLikeHost(String(hostAndPort)) else { return engine.url(for: text) }
            return resolve(text.replacingOccurrences(of: " ", with: "%20"), engine: engine)
        }
        if hostAndPort.hasPrefix("["), let url = URL(string: "http://" + text), url.host?.contains(":") == true { return url }
        let parts = hostAndPort.split(separator: ":", omittingEmptySubsequences: false)
        var host = String(parts.first ?? "")
        if host.hasSuffix(".") { host.removeLast() }
        if parts.count == 1, !text.contains("/"), let ending = host.split(separator: ".").last, fileEndings.contains(String(ending)) { return engine.url(for: text) }
        let portOK = parts.count == 1 || (parts.count == 2 && Int(parts[1]) != nil)

        if portOK, looksLikeHost(host) {
            let scheme = isLocal(host) ? "http://" : "https://"
            if let url = URL(string: scheme + text) { return url }
        }
        return engine.url(for: text)
    }

    /// Eindigt iets hierop, dan bedoel je bijna altijd een bestand of programma en geen site.
    private static let fileEndings: Set<String> = ["js", "ts", "jsx", "tsx", "css", "html", "json", "pdf", "docx", "xlsx", "pptx", "csv", "txt", "png", "jpg", "jpeg", "gif", "svg", "php", "yml", "yaml", "xml", "log", "exe", "dmg", "md"]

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

    /// De sitenaam voor in de zoekbalk, met de poort erbij als die afwijkt.
    static func shown(_ url: String) -> String {
        guard let parts = URL(string: url), parts.host != nil else { return url }
        let usual = parts.scheme == "https" ? 443 : 80
        guard let port = parts.port, port != usual else { return shortHost(url) }
        return shortHost(url) + ":\(port)"
    }

    /// Vult een half getypt adres aan met een site die je kent, bijvoorbeeld "pom" wordt "pom-amsterdam.nl".
    static func complete(_ typed: String, from pages: [SavedPage]) -> String? {
        let t = typed.lowercased()
        guard t.count >= 2, !t.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        for page in pages where !page.url.hasPrefix("file:") {
            let short = shown(page.url)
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
    :root{color-scheme:light dark;--bg:#faf9f5;--fg:#141413;--soft:#6b6a64;--card:#fff;--line:#dedbd0;--accent:#b5532f}
    @media(prefers-color-scheme:dark){:root{--bg:#262624;--fg:#faf9f5;--soft:#a6a39a;--card:#30302e;--line:#3d3d3a;--accent:#d97757}}
    *{box-sizing:border-box}body{margin:0;min-height:100vh;background:var(--bg);color:var(--fg);font:16px/1.5 -apple-system,system-ui,sans-serif}
    main{max-width:720px;margin:0 auto;padding:16vh 24px 48px}
    h1{font-size:30px;font-weight:600;letter-spacing:-.02em;margin:0 0 20px}
    h2{font-size:14px;font-weight:600;color:var(--soft);margin:40px 0 10px}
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

    /// Reservepagina voor als de Vandaag-app niet antwoordt, en de startpagina van een privévenster.
    enum TodayState { case starting, missing }

    static func start(bookmarks: [SavedPage], recent: [SavedPage], isPrivate: Bool, today: TodayState = .missing) -> String {
        if isPrivate {
            return shell("Privévenster", "<h1>Privévenster</h1><p>Dune bewaart geen geschiedenis en cookies van dit venster. Je provider en de sites zelf kunnen je bezoek nog wel zien.</p>")
        }
        let heading = today == .starting ? "<h1>Vandaag start op</h1><p>Dit duurt een paar seconden.</p>"
            : "<h1>Vandaag reageert niet</h1><p>Je agenda en taken komen uit de app Vandaag. Open die app en druk daarna op ⌘R.</p>"
        return shell("Nieuw tabblad", heading
            + list("Bladwijzers", bookmarks) + list("Laatst bezocht", recent))
    }

    /// Tussenpagina die eerst om een keuze vraagt. De knoppen werken alleen op pagina's die Dune zelf toont.
    static func warning(title: String, text: String, address: String, buttons: [(label: String, action: String)], code: String = "") -> String {
        let links = buttons.enumerated().map { "<a class=\"\($0.offset == 0 ? "main" : "")\" href=\"dune://\($0.element.action)/\(code)\">\(escape($0.element.label))</a>" }
        let look = "<style>.b{display:flex;flex-wrap:wrap;gap:10px;margin-top:28px}.b .main{background:var(--accent);border-color:var(--accent);color:var(--bg);font-weight:600}</style>"
        return shell(title, look + "<h1>\(escape(title))</h1><p>\(escape(text))</p><p>\(escape(address))</p><div class=\"b\">\(links.joined())</div>")
    }
}

// MARK: Favicons

/// Een icoon zoals een pagina het in zijn <link>-regels noemt.
struct IconLink: Equatable {
    var href: String
    var rel: String
    var sizes: String
    var type: String
}

enum Favicon {
    /// Zet de adressen waar een icoon kan staan in volgorde van beste naar minste.
    static func candidates(links: [IconLink], page: URL) -> [URL] {
        func score(_ link: IconLink) -> Int {
            let rel = link.rel.lowercased(), href = link.href.lowercased()
            if rel.contains("mask-icon") { return -1 } // Eénkleurig silhouet, geen echt icoon.
            guard rel.contains("icon") else { return -1 }
            if link.type.contains("svg") || href.hasSuffix(".svg") || href.hasPrefix("data:image/svg") { return 900 }
            var size = 0
            for part in link.sizes.lowercased().split(separator: " ") {
                guard let first = part.split(separator: "x").first, let number = Int(first) else { continue }
                size = max(size, number)
            }
            if size >= 32 { return 800 - min(abs(size - 64), 400) } // Rond de 64 pixels is het scherpst.
            if rel.contains("apple-touch-icon") { return 500 }
            return size == 0 ? 300 : 100 + size
        }
        var urls: [URL] = []
        var ranked: [(index: Int, score: Int, href: String)] = []
        for (index, link) in links.enumerated() {
            let points: Int = score(link)
            if points >= 0 { ranked.append((index: index, score: points, href: link.href)) }
        }
        ranked.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.index < b.index
        }
        for item in ranked {
            if let url = URL(string: item.href, relativeTo: page)?.absoluteURL, !urls.contains(url) { urls.append(url) }
        }
        for path in ["/favicon.ico", "/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/favicon.svg", "/favicon.png"] {
            if let url = URL(string: path, relativeTo: page)?.absoluteURL, !urls.contains(url) { urls.append(url) }
        }
        return urls
    }

    /// Veel sites geven een gewone foutpagina terug op /favicon.ico; die is geen plaatje.
    static func looksLikeImage(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(512))
        guard b.count >= 8 else { return false }
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) || b.starts(with: [0xFF, 0xD8, 0xFF]) || b.starts(with: [0x47, 0x49, 0x46, 0x38])
            || b.starts(with: [0, 0, 1, 0]) || b.starts(with: [0x42, 0x4D]) { return true }
        if b.count >= 12, b.starts(with: [0x52, 0x49, 0x46, 0x46]), Array(b[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return true }
        if b.count >= 12, Array(b[4..<12]) == Array("ftypavif".utf8) { return true }
        let text = String(decoding: b, as: UTF8.self).lowercased()
        return text.contains("<svg") && !text.contains("<html")
    }
}

// MARK: Extensies

enum ExtensionPackage {
    /// Haalt de 32 letters (a t/m p) uit een Chrome Web Store-link of los ID.
    static func chromeID(_ text: String) -> String? {
        for part in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where part.count == 32 {
            if part.utf8.allSatisfy({ $0 >= 97 && $0 <= 112 }) { return String(part) }
        }
        return nil
    }

    static func downloadURL(id: String) -> URL? {
        URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0.0.0"
            + "&acceptformat=crx2,crx3&x=id%3D\(id)%26installsource%3Dondemand%26uc")
    }

    /// Een .crx is een zip met een handtekening ervoor. Geeft alleen het zipgedeelte, of nil als het geen zip is.
    static func zip(from data: Data) -> Data? {
        let b = [UInt8](data)
        func number(_ i: Int) -> Int {
            var value: Int = 0
            for k in [3, 2, 1, 0] { value = value * 256 + Int(b[i + k]) }
            return value
        }
        func isZip(_ i: Int) -> Bool { b.count > i + 4 && b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 3 && b[i + 3] == 4 }
        if isZip(0) { return data }
        guard b.count > 16, Array(b[0..<4]) == Array("Cr24".utf8) else { return nil }
        let start = number(4) == 2 ? 16 + number(8) + number(12) : 12 + number(8)
        return isZip(start) ? Data(b[start...]) : nil
    }
}
