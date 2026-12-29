// Beveiligingsregels zonder schermonderdelen: nepsites, riskante downloads, https en extensie-updates.
import Foundation

enum Safety {
    // MARK: Nepsites

    /// Sites die vaak worden nagemaakt. Je eigen bladwijzers tellen ook mee.
    static let brands = [
        "ing.nl", "rabobank.nl", "abnamro.nl", "snsbank.nl", "asnbank.nl", "regiobank.nl", "knab.nl", "bunq.com", "triodos.nl", "revolut.com", "wise.com",
        "digid.nl", "belastingdienst.nl", "mijnoverheid.nl", "rijksoverheid.nl", "duo.nl", "cjib.nl", "postnl.nl", "dhl.com", "ideal.nl", "bol.com", "coolblue.nl",
        "marktplaats.nl", "vinted.nl", "ziggo.nl", "kpn.com", "odido.nl", "vodafone.nl", "google.com", "apple.com", "icloud.com", "microsoft.com", "live.com",
        "outlook.com", "office.com", "microsoftonline.com", "paypal.com", "amazon.com", "amazon.nl", "facebook.com", "instagram.com", "linkedin.com",
        "netflix.com", "spotify.com", "whatsapp.com", "telegram.org", "shopify.com", "myshopify.com", "github.com", "dropbox.com", "klaviyo.com", "mollie.com",
        "adyen.com", "stripe.com", "klarna.com", "bitvavo.com", "coinbase.com", "binance.com", "claude.ai", "chatgpt.com",
    ]
    private static let baitBrands: Set<String> = ["ing", "rabobank", "rabo", "abnamro", "abn", "sns", "asn", "knab", "bunq", "digid", "belastingdienst", "mijnoverheid", "cjib", "postnl", "dhl", "ideal", "paypal", "icloud", "apple", "microsoft", "bitvavo", "klarna"]
    private static let baitWords = ["login", "inlog", "veilig", "beveilig", "secure", "security", "verific", "verify", "account", "bevestig", "betaal", "betaling", "betalen", "mijn", "inloggen", "track", "trace", "openstaand", "bevestigen", "herstel", "service", "klant", "factuur", "bankpas", "update", "support", "helpdesk", "toeslag", "terugbetal", "pakket", "bezorg", "activeer", "activat"]
    private static let doubleEndings: Set<String> = ["co.uk", "org.uk", "ac.uk", "gov.uk", "com.au", "net.au", "co.nz", "co.jp", "com.br", "com.tr", "co.za", "com.cn", "com.mx", "co.in", "co.kr"]

    static func domain(_ host: String) -> String {
        let labels = host.lowercased().split(separator: ".").map(String.init)
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let two = labels.suffix(2).joined(separator: ".")
        return labels.suffix(doubleEndings.contains(two) ? 3 : 2).joined(separator: ".")
    }

    private static func name(_ domain: String) -> String { String(domain.prefix { $0 != "." }) }

    /// Tekens die op elkaar lijken, teruggebracht tot één vorm.
    private static let twins: [Character: Character] = [
        "а": "a", "ɑ": "a", "α": "a", "à": "a", "á": "a", "â": "a", "ä": "a", "ã": "a", "å": "a", "ạ": "a", "ą": "a", "в": "b", "ь": "b", "с": "c", "ç": "c", "ć": "c", "č": "c", "ԁ": "d", "đ": "d",
        "е": "e", "є": "e", "è": "e", "é": "e", "ê": "e", "ë": "e", "ė": "e", "ę": "e", "ẹ": "e", "ε": "e", "ɡ": "g", "ġ": "g", "ğ": "g", "һ": "h", "ḥ": "h",
        "і": "l", "ї": "l", "ı": "l", "ì": "l", "í": "l", "î": "l", "ï": "l", "ι": "l", "ị": "l", "i": "l", "1": "l", "ӏ": "l", "ł": "l", "ḷ": "l", "|": "l", "ј": "j", "к": "k", "κ": "k", "ķ": "k", "м": "m", "ṃ": "m",
        "п": "n", "ո": "n", "ñ": "n", "ń": "n", "η": "n", "ṇ": "n", "о": "o", "ο": "o", "σ": "o", "0": "o", "ò": "o", "ó": "o", "ô": "o", "ö": "o", "õ": "o", "ø": "o", "ọ": "o", "ő": "o",
        "р": "p", "ρ": "p", "ԛ": "q", "г": "r", "ŕ": "r", "ѕ": "s", "ś": "s", "š": "s", "ş": "s", "ṣ": "s", "5": "s", "т": "t", "τ": "t", "ţ": "t", "ṭ": "t", "υ": "u", "ù": "u", "ú": "u", "û": "u", "ü": "u", "ս": "u",
        "ν": "v", "ѵ": "v", "ԝ": "w", "ω": "w", "ŵ": "w", "х": "x", "χ": "x", "у": "y", "ý": "y", "ÿ": "y", "γ": "y", "ż": "z", "ź": "z", "ž": "z",
    ]

    static func skeleton(_ text: String) -> String {
        String(text.lowercased().map { twins[$0] ?? $0 }).replacingOccurrences(of: "rn", with: "m").replacingOccurrences(of: "vv", with: "w").replacingOccurrences(of: "cl", with: "d")
    }

    /// Leest een internationale domeinnaam ("xn--...") terug naar de tekens die je ziet.
    static func unicode(_ label: String) -> String {
        guard label.lowercased().hasPrefix("xn--") else { return label }
        let input = Array(label.lowercased().dropFirst(4).utf8)
        var output: [UInt32] = [], rest = input[...]
        if let dash = input.lastIndex(of: 45) { output = input[..<dash].map { UInt32($0) }; rest = input[(dash + 1)...] }
        var n = 128, i = 0, bias = 72, first = true
        while !rest.isEmpty {
            let old = i
            var weight = 1, k = 36
            while true {
                guard let c = rest.popFirst() else { return label }
                let digit: Int
                if c >= 97 && c <= 122 { digit = Int(c) - 97 } else if c >= 48 && c <= 57 { digit = Int(c) - 22 } else { return label }
                guard digit <= (Int(Int32.max) - i) / weight else { return label }
                i += digit * weight
                let t = k <= bias ? 1 : min(26, k - bias)
                if digit < t { break }
                guard weight <= Int(Int32.max) / 36 else { return label }
                weight *= 36 - t
                k += 36
            }
            let count = output.count + 1
            var delta = first ? (i - old) / 700 : (i - old) / 2
            delta += delta / count
            first = false
            k = 0
            while delta > 455 { delta /= 35; k += 36 }
            bias = k + 36 * delta / (delta + 38)
            n += i / count
            i %= count
            guard n < 0x110000 else { return label }
            output.insert(UInt32(n), at: i)
            i += 1
        }
        var text = ""
        for value in output { guard let scalar = Unicode.Scalar(value) else { return label }; text.unicodeScalars.append(scalar) }
        return text
    }

    private static func oneEditApart(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        if abs(x.count - y.count) > 1 || x == y { return false }
        var i = 0
        while i < min(x.count, y.count) && x[i] == y[i] { i += 1 }
        if x.count == y.count {
            if Array(x[(i + 1)...]) == Array(y[(i + 1)...]) { return true }
            return i + 1 < x.count && x[i] == y[i + 1] && x[i + 1] == y[i] && Array(x[(i + 2)...]) == Array(y[(i + 2)...]) // Twee letters omgewisseld.
        }
        return x.count > y.count ? Array(x[(i + 1)...]) == Array(y[i...]) : Array(x[i...]) == Array(y[(i + 1)...])
    }

    /// De echte site waar dit adres op lijkt, of nil als er niets aan de hand is.
    static func imitates(_ host: String, bookmarks: [String] = []) -> String? {
        let host = host.lowercased(), own = domain(host)
        let trusted = Set(bookmarks.map(domain))
        if brands.contains(own) || trusted.contains(own) || Address.isIPv4(host) || !host.contains(".") { return nil }
        let label = name(own), shown = unicode(label), shape = skeleton(shown)

        for real in brands + trusted.sorted() where !real.isEmpty {
            let target = name(real)
            // "paypal.com.iets-anders.ru": de echte naam staat er alleen voor de show in.
            if host.hasPrefix(real + ".") || host.contains("." + real + ".") || host.hasPrefix(real + "-") || host.contains("." + real + "-") { return real }
            // "rabobank.com-login.nl": de naam met een nagemaakt einde erachter.
            if [".nl-", ".com-", ".net-", ".eu-", ".info-"].contains(where: { host.hasPrefix(target + $0) || host.contains("." + target + $0) }) { return real }
            if label == target || target.count < 3 { continue } // Zelfde naam, ander land: meestal van dezelfde eigenaar.
            let ascii = shown.utf8.count == shown.count
            if shape == skeleton(target), !ascii || target.count > 3 { return real }
        }
        for real in brands {
            let target = name(real)
            let sameEnding = own.hasSuffix(String(real.dropFirst(target.count)))
            if target.count >= 7, target.count >= 8 || sameEnding, oneEditApart(label, target) { return real }
        }
        // "mijnrabobank.nl" en "wwwpostnl.nl": aan elkaar geschreven.
        for start in ["mijn", "www"] where label.hasPrefix(start) {
            let rest = String(label.dropFirst(start.count).drop { $0 == "-" })
            if rest.count > 2, let real = brands.first(where: { name($0) == rest }) { return real }
        }
        let parts = label.split(separator: "-").map(String.init)
        if parts.count > 1, let bait = parts.first(where: { part in baitBrands.contains(part) || (part.count > 4 && brands.contains { name($0) == part }) }), parts.contains(where: { part in baitWords.contains { part.hasPrefix($0) } }) {
            return brands.first { name($0).hasPrefix(bait) }
        }
        return nil
    }

    // MARK: Https

    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && a.port == b.port
    }

    /// Adressen in je eigen netwerk, waar http normaal is.
    static func isPrivate(_ host: String) -> Bool {
        if host.contains(":") { return isPrivateIPv6(host) }
        if host == "localhost" || !host.contains(".") { return true }
        if [".localhost", ".test", ".local", ".internal", ".home.arpa"].contains(where: { host.hasSuffix($0) }) { return true }
        guard Address.isIPv4(host) else { return false }
        let n = host.split(separator: ".").compactMap { Int($0) }
        return n[0] == 127 || n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 169 && n[1] == 254)
    }

    private static func isPrivateIPv6(_ host: String) -> Bool {
        let text = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return text == "::1" || ["fc", "fd", "fe8", "fe9", "fea", "feb"].contains { text.hasPrefix($0) }
    }

    static func secure(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "http", url.port == nil || url.port == 80, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "https"
        parts.port = nil
        return parts.url
    }

    // MARK: Downloads

    private static let programs: Set<String> = [
        "dmg", "pkg", "mpkg", "app", "command", "sh", "bash", "zsh", "tool", "terminal", "workflow", "scpt", "applescript", "scptd", "action", "jar", "py", "rb", "pl", "php",
        "mobileconfig", "prefpane", "kext", "plugin", "inetloc", "fileloc", "webloc", "url", "exe", "msi", "bat", "cmd", "ps1", "vbs", "js", "scr", "lnk", "iso", "img", "xip", "crx", "docm", "xlsm", "pptm",
        "webarchive", "shortcut", "csh", "ksh", "sparseimage", "sparsebundle", "appex", "osax", "service",
    ]
    private static let papers: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "jpg", "jpeg", "png", "gif", "txt", "csv", "mp4", "mp3", "zip"]

    /// Haalt onzichtbare tekens weg waarmee "exe.pdf" iets anders kan lijken dan het is.
    static func cleanName(_ name: String) -> String {
        let scalars = name.unicodeScalars.filter { s in
            !(s.value < 32 || (0x202A...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value) || (0x200B...0x200F).contains(s.value) || s.value == 0xFEFF || s.value == 127)
        }
        var text = String(String.UnicodeScalarView(scalars)).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while text.hasPrefix(".") { text.removeFirst() }
        return text.isEmpty ? "download" : String(text.suffix(200))
    }

    /// Uitleg als het bestand een programma is of zich anders voordoet, anders nil.
    static func downloadRisk(_ name: String) -> String? {
        let parts = name.lowercased().split(separator: ".").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count > 1, let last = parts.last, programs.contains(last) else { return nil }
        if parts.count > 2, papers.contains(parts[parts.count - 2]) {
            return "Dit bestand doet zich voor als een \(parts[parts.count - 2])-bestand, maar is iets anders (.\(last)). Dat is een bekende truc van oplichters."
        }
        if ["docm", "xlsm", "pptm"].contains(last) { return "Dit document kan macro's bevatten: kleine programma's die iets op je computer kunnen doen." }
        return "Dit bestand kan iets op je Mac uitvoeren of instellingen wijzigen. Bewaar het alleen als je de maker vertrouwt."
    }

    // MARK: Wat extensies niet kunnen

    /// Functies van Chrome die WebKit niet heeft. Zonder de eerste groep doet een extensie haar werk niet.
    private static let essential = ["proxy": "je verkeer omleiden, zoals een VPN of proxy doet", "debugger": "de browser op afstand bedienen", "sidePanel": "een eigen zijpaneel tonen"]
    private static let optional = [
        "bookmarks": "bladwijzers", "history": "geschiedenis", "downloads": "downloads", "identity": "inloggen via Chrome", "notifications": "meldingen", "management": "andere extensies beheren",
        "privacy": "privacy-instellingen", "browsingData": "browsergegevens wissen", "topSites": "meest bezochte sites", "tabGroups": "tabgroepen", "sessions": "gesloten tabs", "idle": "zien of je actief bent", "search": "zoeken via de browser",
    ]

    /// Leest uit het manifest welke gevraagde functies ontbreken.
    static func missingFeatures(_ manifest: Data) -> (essential: [String], optional: [String]) {
        var text = String(decoding: manifest, as: UTF8.self)
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        // Chrome staat regels met // toe, gewone JSON niet.
        let lines = text.split(whereSeparator: { $0.isNewline }).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        guard let root = (try? JSONSerialization.jsonObject(with: Data(lines.joined(separator: "\n").utf8))) as? [String: Any] else { return ([], []) }
        let asked = ["permissions", "optional_permissions"].flatMap { (root[$0] as? [Any] ?? []).compactMap { $0 as? String } }
        var names = Set(asked)
        if root["side_panel"] != nil { names.insert("sidePanel") }
        return (names.sorted().compactMap { essential[$0] }, names.sorted().compactMap { optional[$0] })
    }

    private static let plainRights = [
        "tabs": "zien welke tabbladen openstaan", "activeTab": "de pagina lezen waarop je haar gebruikt", "cookies": "cookies lezen en aanpassen", "scripting": "pagina's aanpassen",
        "webRequest": "je netwerkverkeer meelezen", "webRequestBlocking": "je netwerkverkeer aanpassen", "webNavigation": "zien welke pagina's je opent",
        "declarativeNetRequest": "netwerkverkeer blokkeren", "declarativeNetRequestWithHostAccess": "netwerkverkeer blokkeren en aanpassen", "nativeMessaging": "praten met een programma op je Mac",
        "clipboardWrite": "je klembord vullen", "clipboardRead": "je klembord lezen", "geolocation": "je locatie opvragen", "contextMenus": "het rechtsklikmenu uitbreiden",
    ]

    /// Rechten van een extensie in gewone taal. Wat geen uitleg waard is, telt mee als overige technische rechten.
    static func explain(_ rights: [String]) -> [String] {
        let harmless: Set<String> = ["storage", "unlimitedStorage", "alarms", "menus"]
        let list = rights.filter { !harmless.contains($0) }
        let known = list.compactMap { plainRights[$0] }
        return known.count < list.count ? known + ["overige technische rechten"] : known
    }

    // MARK: Extensie-updates

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    static func updateCheckURL(id: String, version: String) -> URL? {
        guard version.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return URL(string: "https://clients2.google.com/service/update2/crx?response=updatecheck&prodversion=140.0.0.0&acceptformat=crx2,crx3&x=id%3D\(id)%26v%3D\(version)%26uc")
    }

    /// Haalt het nieuwste versienummer uit het antwoord van de Chrome Web Store.
    static func offeredVersion(_ xml: String) -> String? {
        guard let start = xml.range(of: "<updatecheck") else { return nil }
        let tag = xml[start.upperBound...].prefix { $0 != ">" }
        for piece in tag.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "/" }) where piece.hasPrefix("version=") {
            let value = piece.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return !value.isEmpty && value.allSatisfy { $0.isNumber || $0 == "." } ? value : nil
        }
        return nil
    }
}
