// Vertaalt filterlijsten in Adblock Plus-formaat (zoals EasyList) naar de JSON-regels van WebKit.
import Foundation

struct FilterCompiler {
    /// Drie aparte lijsten, omdat een uitzondering in WebKit alleen werkt binnen dezelfde lijst.
    private(set) var network: [String] = []
    private var networkExceptions: [String] = []
    private var generic: [(selector: String, except: [String])] = []
    private var specific: [(selector: String, domains: [String])] = []
    private var unhide: [String: [String]] = [:]
    private var noGeneric: Set<String> = []
    private var noSpecific: Set<String> = []
    private var noBlocking: Set<String> = []
    private(set) var skipped = 0

    static let maxRules = 100_000

    mutating func add(_ text: String) {
        for line in text.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }) { addLine(String(decoding: line, as: UTF8.self)) }
    }

    /// Elke uitkomst is één complete JSON-lijst.
    func lists() -> [(name: String, json: String)] {
        let everywhere = "{\"trigger\":{\"url-filter\":\".*\""
        func ignore(_ domains: Set<String>) -> [String] {
            let sorted = domains.sorted()
            return stride(from: 0, to: sorted.count, by: 500).map { i in
                everywhere + ",\"if-domain\":" + Self.domainList(Array(sorted[i..<min(i + 500, sorted.count)]))
                    + "},\"action\":{\"type\":\"ignore-previous-rules\"}}"
            }
        }
        func hide(_ selector: String, _ condition: String) -> String {
            everywhere + condition + "},\"action\":{\"type\":\"css-display-none\",\"selector\":" + Self.quote(selector) + "}}"
        }

        var out: [(String, String)] = []
        func emit(_ name: String, _ rules: [String], _ tail: [String]) {
            let size = max(1, Self.maxRules - tail.count)
            for (part, start) in stride(from: 0, to: rules.count, by: size).enumerated() {
                let chunk = Array(rules[start..<min(start + size, rules.count)]) + tail
                out.append(("\(name)-\(part)", Self.join(chunk)))
            }
        }

        emit("netwerk", network, networkExceptions + ignore(noBlocking))
        emit("algemeen", generic.map { rule in
            let except = rule.except + (unhide[rule.selector] ?? [])
            return hide(rule.selector, except.isEmpty ? "" : ",\"unless-domain\":" + Self.domainList(except))
        }, ignore(noGeneric.union(noBlocking)))
        emit("per-site", specific.compactMap { rule in
            let off = Set(unhide[rule.selector] ?? [])
            let domains = rule.domains.filter { !off.contains($0) }
            return domains.isEmpty ? nil : hide(rule.selector, ",\"if-domain\":" + Self.domainList(domains))
        }, ignore(noSpecific.union(noBlocking)))
        return out
    }

    // MARK: Regels lezen

    private mutating func addLine(_ raw: String) {
        let line = Self.trim(raw[...])
        if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") { return }
        if let hash = line.firstIndex(of: "#") {
            let rest = line[hash...]
            if rest.hasPrefix("##") { return addHiding(line[..<hash], rest.dropFirst(2), exception: false) }
            if rest.hasPrefix("#@#") { return addHiding(line[..<hash], rest.dropFirst(3), exception: true) }
            if rest.hasPrefix("#?#") || rest.hasPrefix("#$") || rest.hasPrefix("#%#") || rest.hasPrefix("#@") {
                skipped += 1
                return
            }
        }
        addNetwork(line)
    }

    private static let unsupportedSelectors = [":has-text(", ":-abp-", ":matches-", ":xpath(", ":upward(", "+js(",
                                               ":remove(", ":style(", ":contains(", ":min-text-length(", ":watch-attr(", ":others("]

    private mutating func addHiding(_ prefix: Substring, _ body: Substring, exception: Bool) {
        let selector = Self.trim(body)
        let special = selector.utf8.contains { $0 == 58 || $0 == 43 }
        if selector.isEmpty || selector.hasPrefix("^") || selector.utf8.contains(123)
            || special && Self.unsupportedSelectors.contains(where: { selector.contains($0) }) {
            skipped += 1
            return
        }
        guard let (include, exclude) = Self.domains(prefix.split(separator: ",")) else { skipped += 1; return }
        if exception {
            // Een uitzondering zonder domein zou de regel overal uitzetten; dat komt vrijwel niet voor.
            if include.isEmpty { skipped += 1 } else { unhide[selector, default: []] += include }
        } else if include.isEmpty {
            generic.append((selector, exclude))
        } else if exclude.isEmpty {
            specific.append((selector, include))
        } else {
            skipped += 1 // WebKit kan 'wel hier, niet daar' niet combineren.
        }
    }

    /// Nil als de regel alleen domeinen heeft die WebKit niet kent, zoals "google.*".
    private static func domains(_ parts: [Substring]) -> (include: [String], exclude: [String])? {
        var include: [String] = [], exclude: [String] = [], hadInclude = false
        for part in parts {
            let negative = part.hasPrefix("~")
            let name = (negative ? part.dropFirst() : part).lowercased()
            if !negative { hadInclude = true }
            if name.isEmpty || name.utf8.contains(where: { !isDomainByte($0) }) {
                if negative { return nil }
                continue
            }
            if negative { exclude.append(name) } else { include.append(name) }
        }
        return hadInclude && include.isEmpty ? nil : (include, exclude)
    }

    private static func trim(_ s: Substring) -> String {
        var s = s
        while let c = s.utf8.first, c == 32 || c == 9 { s = s.dropFirst() }
        while let c = s.utf8.last, c == 32 || c == 9 { s = s.dropLast() }
        return String(s)
    }

    private static func isDomainByte(_ c: UInt8) -> Bool {
        (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 46 || c == 95
    }

    private static let types: [String: String] = [
        "script": "script", "image": "image", "stylesheet": "style-sheet", "css": "style-sheet", "font": "font",
        "media": "media", "xmlhttprequest": "fetch", "xhr": "fetch", "websocket": "websocket", "ping": "ping", "other": "other",
    ]
    private static let allTypes = ["script", "image", "style-sheet", "font", "media", "fetch", "websocket", "ping", "other", "svg-document"]

    private mutating func addNetwork(_ line: String) {
        var text = Substring(line)
        let exception = text.hasPrefix("@@")
        if exception { text = text.dropFirst(2) }

        var options: [Substring] = []
        if let dollar = text.lastIndex(of: "$") {
            let tail = text[text.index(after: dollar)...]
            if let first = tail.first, first == "~" || first.isLetter, !tail.utf8.contains(47) || tail.utf8.contains(61) {
                options = tail.split(separator: ",")
                text = text[..<dollar]
            }
        }
        if text.count > 1, text.hasPrefix("/"), text.hasSuffix("/") { skipped += 1; return } // Losse reguliere expressie.

        var party: String?, include: [String] = [], exclude: [String] = []
        var wanted: Set<String> = [], unwanted: Set<String> = []
        var frame = false, popup = false, sitewide = false, hideOnly = false, caseSensitive = false

        for option in options {
            let negative = option.hasPrefix("~")
            let name = String(negative ? option.dropFirst() : option)
            if name.hasPrefix("domain=") || name.hasPrefix("from=") {
                let value = name[name.index(after: name.firstIndex(of: "=")!)...]
                guard let d = Self.domains(value.split(separator: "|")) else { skipped += 1; return }
                (include, exclude) = d
                continue
            }
            if let type = Self.types[name] {
                if negative { unwanted.insert(type) } else { wanted.insert(type) }
                if name == "image", !negative { wanted.insert("svg-document") }
                continue
            }
            switch name {
            case "third-party", "3p": party = negative ? "first-party" : "third-party"
            case "first-party", "1p": party = negative ? "third-party" : "first-party"
            case "subdocument", "frame": if !negative { frame = true }
            case "popup": if !negative { popup = true }
            case "document", "doc": if !negative { sitewide = true }
            case "generichide", "ghide", "elemhide", "ehide", "specifichide", "shide":
                guard exception, let host = Self.plainHost(text) else { skipped += 1; return }
                if !name.hasPrefix("s") { noGeneric.insert(host) }
                if !name.hasPrefix("g") { noSpecific.insert(host) }
                hideOnly = true
            case "object", "object-subrequest", "important": break
            case "match-case": caseSensitive = true
            default: skipped += 1; return
            }
        }
        if hideOnly && wanted.isEmpty && !sitewide { return }
        if sitewide && exception {
            if let host = Self.plainHost(text) { noBlocking.insert(host) } else { skipped += 1 }
            return
        }
        if !include.isEmpty && !exclude.isEmpty { skipped += 1; return }
        guard let pattern = Self.regex(text) else { skipped += 1; return }
        if pattern == ".*" && include.isEmpty && !exception { skipped += 1; return }

        var base = "{\"trigger\":{\"url-filter\":" + Self.quote(pattern)
        if caseSensitive { base += ",\"url-filter-is-case-sensitive\":true" }
        if !include.isEmpty { base += ",\"if-domain\":" + Self.domainList(include) }
        if !exclude.isEmpty { base += ",\"unless-domain\":" + Self.domainList(exclude) }
        let end = "},\"action\":{\"type\":\"" + (exception ? "ignore-previous-rules" : "block") + "\"}}"

        var made: [String] = []
        func emit(types: [String]?, party: String?, extra: String = "") {
            var rule = base
            if let party { rule += ",\"load-type\":[\"\(party)\"]" }
            if let types { rule += ",\"resource-type\":[" + types.map { "\"\($0)\"" }.joined(separator: ",") + "]" }
            made.append(rule + extra + end)
        }

        let hasType = !wanted.isEmpty || frame || popup || sitewide
        if !wanted.isEmpty { emit(types: wanted.sorted(), party: party) }
        if frame { emit(types: ["document"], party: party, extra: ",\"load-context\":[\"child-frame\"]") }
        if popup { emit(types: ["popup"], party: party) }
        if sitewide { emit(types: ["document"], party: nil, extra: ",\"load-context\":[\"top-frame\"]") }
        if !hasType {
            if exception && unwanted.isEmpty {
                emit(types: nil, party: party)
            } else if unwanted.isEmpty, party != "first-party", Self.plainHost(text) != nil {
                // Een heel advertentiedomein: blokkeer alles, behalve als je er zelf naartoe gaat.
                emit(types: nil, party: "third-party")
            } else {
                emit(types: Self.allTypes.filter { !unwanted.contains($0) }, party: party)
            }
        }
        if exception { networkExceptions += made } else { network += made }
    }

    /// "||voorbeeld.nl^" geeft "voorbeeld.nl"; alles met een pad geeft nil.
    static func plainHost(_ pattern: Substring) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        var host = pattern.dropFirst(2)
        if host.hasSuffix("^") { host = host.dropLast() } else if host.hasSuffix("/") { host = host.dropLast() }
        let name = host.lowercased()
        guard name.utf8.contains(46), name.utf8.allSatisfy(isDomainByte) else { return nil }
        return name
    }

    /// WebKit kent maar een deel van de reguliere expressies: geen "|", "\\d" of "{n}".
    static func regex(_ pattern: Substring) -> String? {
        var p = pattern
        var out = ""
        if p.hasPrefix("||") {
            out = "^[^:]+://+([^:/]+\\.)?"
            p = p.dropFirst(2)
        } else if p.hasPrefix("|") {
            out = "^"
            p = p.dropFirst()
        }
        var anchoredEnd = false
        if p.hasSuffix("|") { anchoredEnd = true; p = p.dropLast() }
        if out.isEmpty { while p.hasPrefix("*") { p = p.dropFirst() } }
        if !anchoredEnd { while p.hasSuffix("*") { p = p.dropLast() } }
        if p.isEmpty { return out.isEmpty && !anchoredEnd ? ".*" : nil }

        let bytes = Array(p.utf8)
        var body: [UInt8] = []
        body.reserveCapacity(bytes.count + 40)
        for (i, c) in bytes.enumerated() {
            guard c > 32, c < 127 else { return nil }
            switch c {
            case UInt8(ascii: "*"): body += Array(".*".utf8)
            case UInt8(ascii: "^"):
                if i == bytes.count - 1 && !anchoredEnd {
                    body += Array((plainHost(pattern) != nil ? "[/:]" : "([^a-zA-Z0-9_.%-].*)?$").utf8)
                } else {
                    body += Array("[^a-zA-Z0-9_.%-]".utf8)
                }
            case UInt8(ascii: "."), UInt8(ascii: "+"), UInt8(ascii: "?"), UInt8(ascii: "{"), UInt8(ascii: "}"),
                 UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "\\"),
                 UInt8(ascii: "$"), UInt8(ascii: "|"):
                body += [UInt8(ascii: "\\"), c]
            default: body.append(c)
            }
        }
        out += String(decoding: body, as: UTF8.self)
        return anchoredEnd ? out + "$" : out
    }

    // MARK: JSON

    private static func join(_ rules: [String]) -> String {
        var bytes: [UInt8] = [UInt8(ascii: "[")]
        for (i, rule) in rules.enumerated() {
            if i > 0 { bytes.append(UInt8(ascii: ",")) }
            bytes.append(contentsOf: rule.utf8)
        }
        bytes.append(UInt8(ascii: "]"))
        return String(decoding: bytes, as: UTF8.self)
    }

    static func domainList(_ domains: [String]) -> String {
        "[" + domains.map { "\"*\($0)\"" }.joined(separator: ",") + "]"
    }

    static func quote(_ s: String) -> String {
        if !s.utf8.contains(where: { $0 == 34 || $0 == 92 || $0 < 32 }) { return "\"" + s + "\"" }
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            default:
                if u.value < 32 { out += " " } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}
