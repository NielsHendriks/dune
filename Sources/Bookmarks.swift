// Bladwijzers en mappen, zonder schermonderdelen. Een map is een pad zoals "Werk/POM"; de bovenste laag heeft een leeg pad.
import Foundation

struct BookmarkLibrary: Codable, Equatable {
    var pages: [SavedPage] = []
    var folders: [String] = []

    // MARK: Hulp

    /// Alleen gewone webadressen; code in een bladwijzer ("javascript:") neemt Dune niet over.
    static func clean(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.contains(where: { $0.isWhitespace }) { return nil }
        let full: String
        if t.contains("://") {
            full = t
        } else {
            let host = String(t.prefix { !"/?#:".contains($0) }).lowercased()
            guard Address.looksLikeHost(host) else { return nil }
            full = (Address.isLocal(host) ? "http://" : "https://") + t
        }
        guard let url = URL(string: full), ["http", "https", "file"].contains(url.scheme?.lowercased() ?? ""), url.isFileURL || url.host?.isEmpty == false else { return nil }
        return url.absoluteString
    }

    static func cleanName(_ name: String) -> String {
        let t = name.replacingOccurrences(of: "/", with: "∕").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Naamloos" : String(t.prefix(80))
    }

    static func parent(_ path: String) -> String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }
    static func name(_ path: String) -> String { path.lastIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path }
    private static func inside(_ path: String, _ folder: String) -> Bool { path == folder || path.hasPrefix(folder + "/") }

    func pages(in folder: String) -> [SavedPage] { pages.filter { ($0.folder ?? "") == folder } }
    func subfolders(of folder: String) -> [String] { folders.filter { $0 != folder && Self.parent($0) == folder } }
    func contains(_ url: String) -> Bool { pages.contains { $0.url == url } }

    /// Maakt een map met alle mappen erboven.
    mutating func ensureFolder(_ path: String) {
        guard !path.isEmpty, !folders.contains(path) else { return }
        ensureFolder(Self.parent(path))
        folders.append(path)
    }

    private func freeName(_ path: String) -> String {
        var candidate = path, number = 2
        while folders.contains(candidate) { candidate = "\(path) \(number)"; number += 1 }
        return candidate
    }

    // MARK: Bewerken

    @discardableResult
    mutating func add(title: String, url: String, folder: String = "", date: Date = Date()) -> Bool {
        guard let url = Self.clean(url), !contains(url) else { return false }
        ensureFolder(folder)
        pages.append(SavedPage(title: title, url: url, date: date, folder: folder.isEmpty ? nil : folder))
        return true
    }

    /// Geeft een uitleg terug als het niet kan.
    mutating func edit(url: String, title: String, newURL: String, folder: String) -> String? {
        guard let index = pages.firstIndex(where: { $0.url == url }) else { return "Deze bladwijzer bestaat niet meer." }
        guard let clean = Self.clean(newURL) else { return "Dit is geen geldig webadres." }
        if clean != url && contains(clean) { return "Dit adres staat al in je bladwijzers." }
        ensureFolder(folder)
        pages[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        pages[index].url = clean
        pages[index].folder = folder.isEmpty ? nil : folder
        return nil
    }

    mutating func remove(_ urls: [String]) {
        let gone = Set(urls)
        pages.removeAll { gone.contains($0.url) }
    }

    /// Verplaatst naar een map, vóór een andere bladwijzer of achteraan.
    mutating func move(_ urls: [String], to folder: String, before: String? = nil) {
        let set = Set(urls)
        if let before, set.contains(before) { return }
        ensureFolder(folder)
        var moving = pages.filter { set.contains($0.url) }
        for i in moving.indices { moving[i].folder = folder.isEmpty ? nil : folder }
        pages.removeAll { set.contains($0.url) }
        let place = before.flatMap { target in pages.firstIndex { $0.url == target } } ?? pages.count
        pages.insert(contentsOf: moving, at: place)
    }

    mutating func createFolder(_ name: String, in parent: String) -> String {
        let clean = Self.cleanName(name)
        let path = freeName(parent.isEmpty ? clean : parent + "/" + clean)
        ensureFolder(path)
        return path
    }

    /// Hernoemt of verplaatst een map met alles erin. Geeft het nieuwe pad, of nil als het niet kan.
    mutating func relocate(_ path: String, to wanted: String) -> String? {
        guard folders.contains(path), !wanted.isEmpty, path == wanted || !Self.inside(wanted, path) else { return nil }
        if wanted == path { return path }
        let target = freeName(wanted)
        ensureFolder(Self.parent(target))
        func moved(_ p: String) -> String { target + p.dropFirst(path.count) }
        for i in folders.indices where Self.inside(folders[i], path) { folders[i] = moved(folders[i]) }
        for i in pages.indices { if let f = pages[i].folder, Self.inside(f, path) { pages[i].folder = moved(f) } }
        return target
    }

    mutating func deleteFolder(_ path: String) {
        guard !path.isEmpty else { return }
        folders.removeAll { Self.inside($0, path) }
        pages.removeAll { page in page.folder.map { Self.inside($0, path) } ?? false }
    }

    mutating func sortByName(in folder: String) {
        let sorted = pages(in: folder).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        pages.removeAll { ($0.folder ?? "") == folder }
        pages.append(contentsOf: sorted)
    }

    // MARK: Importeren

    struct Imported { var title: String; var url: String; var folder: String; var date: Date? }

    /// Voegt toe wat er nog niet in staat. Dubbele en ongeldige adressen slaat hij over.
    mutating func merge(_ items: [Imported], into root: String) -> (added: Int, double: Int, skipped: Int) {
        var known = Set(pages.map { $0.url }), added = 0, double = 0, skipped = 0
        for item in items {
            guard let url = Self.clean(item.url) else { skipped += 1; continue }
            guard known.insert(url).inserted else { double += 1; continue }
            let folder = [root, item.folder].filter { !$0.isEmpty }.joined(separator: "/")
            ensureFolder(folder)
            pages.append(SavedPage(title: item.title, url: url, date: item.date ?? Date(), folder: folder.isEmpty ? nil : folder))
            added += 1
        }
        return (added, double, skipped)
    }

    /// Het bestand "Bookmarks" van Chrome, Brave, Edge en andere Chromium-browsers.
    static func parseChrome(_ data: Data) -> [Imported]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let roots = root["roots"] as? [String: Any] else { return nil }
        var out: [Imported] = []
        func walk(_ node: [String: Any], _ path: String) {
            for child in node["children"] as? [[String: Any]] ?? [] {
                let title = child["name"] as? String ?? ""
                if child["type"] as? String == "folder" {
                    walk(child, path.isEmpty ? cleanName(title) : path + "/" + cleanName(title))
                } else if let url = child["url"] as? String {
                    // Chrome telt in microseconden vanaf 1601.
                    let stamp = Double(child["date_added"] as? String ?? "").map { Date(timeIntervalSince1970: $0 / 1_000_000 - 11_644_473_600) }
                    out.append(Imported(title: title, url: url, folder: path, date: stamp))
                }
            }
        }
        for (key, prefix) in [("bookmark_bar", ""), ("other", "Overige"), ("synced", "Mobiel")] {
            if let node = roots[key] as? [String: Any] { walk(node, prefix) }
        }
        return out
    }

    /// Het HTML-bestand dat vrijwel elke browser kan exporteren, ook Safari.
    static func parseHTML(_ html: String) -> [Imported]? {
        guard html.range(of: "<DT>", options: .caseInsensitive) != nil || html.range(of: "NETSCAPE-Bookmark", options: .caseInsensitive) != nil else { return nil }
        var out: [Imported] = [], path: [String] = [], pending: String?
        var depth: [Bool] = [] // Of deze <DL> bij een map hoort.
        var rest = html[...]
        func text(until tag: String) -> String {
            guard let end = rest.range(of: tag, options: .caseInsensitive) else { return "" }
            let raw = String(rest[..<end.lowerBound])
            rest = rest[end.upperBound...]
            return unescape(raw.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while let open = rest.firstIndex(of: "<") {
            rest = rest[rest.index(after: open)...]
            guard let close = rest.firstIndex(of: ">") else { break }
            let tag = String(rest[..<close]), lower = tag.lowercased()
            rest = rest[rest.index(after: close)...]
            if lower.hasPrefix("h3") {
                pending = cleanName(text(until: "</h3>"))
            } else if lower == "dl" || lower.hasPrefix("dl ") {
                if let name = pending { path.append(name); depth.append(true); pending = nil } else { depth.append(false) }
            } else if lower.hasPrefix("/dl") {
                if depth.popLast() == true { path.removeLast() }
            } else if lower.hasPrefix("a "), let url = attribute("href", tag) {
                let added = attribute("add_date", tag).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
                out.append(Imported(title: text(until: "</a>"), url: unescape(url), folder: path.joined(separator: "/"), date: added))
            }
        }
        return out
    }

    private static func attribute(_ name: String, _ tag: String) -> String? {
        guard let start = tag.range(of: name + "=\"", options: .caseInsensitive), let end = tag[start.upperBound...].firstIndex(of: "\"") else { return nil }
        return String(tag[start.upperBound..<end])
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: Exporteren

    func html() -> String {
        var out = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>Bladwijzers</TITLE>\n<H1>Bladwijzers</H1>\n"
        func write(_ folder: String, _ indent: String) {
            out += indent + "<DL><p>\n"
            for sub in subfolders(of: folder) {
                out += indent + "    <DT><H3>" + Pages.escape(Self.name(sub)) + "</H3>\n"
                write(sub, indent + "    ")
            }
            for page in pages(in: folder) {
                out += indent + "    <DT><A HREF=\"" + Pages.escape(page.url) + "\" ADD_DATE=\"\(Int(page.date.timeIntervalSince1970))\">" + Pages.escape(page.name) + "</A>\n"
            }
            out += indent + "</DL><p>\n"
        }
        write("", "")
        return out
    }

    /// Boomvorm voor de Vandaag-pagina.
    func tree(_ folder: String = "") -> [[String: Any]] {
        let maps = subfolders(of: folder).map { ["id": "dune:" + $0, "title": Self.name($0), "children": tree($0)] as [String: Any] }
        return maps + pages(in: folder).map { ["id": "dune:" + $0.url, "title": $0.name, "url": $0.url] as [String: Any] }
    }
}

extension SavedPage {
    /// Titel, of de sitenaam als er geen titel is.
    var name: String { title.isEmpty ? Address.shortHost(url) : title }
}
