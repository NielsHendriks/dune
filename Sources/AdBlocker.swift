// Ingebouwde adblocker. WebKit houdt advertenties zelf tegen, nog voor ze laden.
import AppKit
import WebKit

@MainActor
final class AdBlocker {
    static let shared = AdBlocker()

    private static let sources = [
        "https://easylist.to/easylist/easylist.txt",
        "https://easylist.to/easylist/easyprivacy.txt",
        "https://raw.githubusercontent.com/EasyDutch-uBO/EasyDutchCDN/main/EasyDutch.all.txt",
    ]
    private static let refreshAfter: TimeInterval = 4 * 24 * 3600

    private(set) var lists: [WKContentRuleList] = []
    private var isUpdating = false
    var onChange: (() -> Void)?

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "adblocker") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "adblocker"); onChange?() }
    }

    private(set) var allowedHosts: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "adblocker-uit-op") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "adblocker-uit-op"); onChange?() }
    }

    func blocks(on host: String?) -> Bool {
        guard isEnabled else { return false }
        guard let host else { return true }
        let name = Self.short(host)
        return !allowedHosts.contains(name) && !privateHosts.contains(name)
    }

    /// Uitzonderingen uit privévensters blijven alleen in het geheugen.
    private var privateHosts: Set<String> = []

    func removeException(_ host: String) { if allowedHosts.contains(Self.short(host)) { allowedHosts.remove(Self.short(host)) } }

    func toggle(host: String, isPrivate: Bool = false) {
        let name = Self.short(host)
        if privateHosts.remove(name) != nil { onChange?(); return }
        if isPrivate, !allowedHosts.contains(name) { privateHosts.insert(name); onChange?(); return }
        if allowedHosts.contains(name) { allowedHosts.remove(name) } else { allowedHosts.insert(name) }
    }

    private static func short(_ host: String) -> String {
        let h = host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    func refreshIfNeeded() async {
        let last = UserDefaults.standard.double(forKey: "adblocker-bijgewerkt")
        if lists.isEmpty || Date().timeIntervalSince1970 - last > Self.refreshAfter { await update() }
    }

    /// Laadt de bewaarde regels, zonder internet.
    func loadCompiled() async {
        guard let store = WKContentRuleListStore.default() else { return }
        var found: [WKContentRuleList] = []
        for name in UserDefaults.standard.stringArray(forKey: "adblocker-lijsten") ?? [] {
            if let list = try? await store.contentRuleList(forIdentifier: name) { found.append(list) }
        }
        if !found.isEmpty { lists = found; onChange?() }
    }

    /// Geeft terug of het bijwerken gelukt is. Bij een fout blijven de oude regels gewoon staan.
    @discardableResult
    func update() async -> Bool {
        guard !isUpdating, let store = WKContentRuleListStore.default() else { return false }
        isUpdating = true
        defer { isUpdating = false }

        var texts: [String] = []
        for source in Self.sources {
            guard let url = URL(string: source), let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, data.count > 1000 else { continue }
            texts.append(String(decoding: data, as: UTF8.self))
        }
        // Zonder de hoofdlijst liever de oude regels houden dan een halve set.
        guard let first = texts.first, first.contains("EasyList") else { return false }

        let input = texts
        let compiled = await Task.detached(priority: .utility) { () -> [(name: String, json: String)] in
            var compiler = FilterCompiler()
            for text in input { compiler.add(text) }
            return compiler.lists()
        }.value

        var names: [String] = [], fresh: [WKContentRuleList] = []
        for item in compiled {
            do {
                if let list = try await store.compileContentRuleList(forIdentifier: item.name, encodedContentRuleList: item.json) {
                    names.append(item.name)
                    fresh.append(list)
                }
            } catch {
                NSLog("Adblocker: lijst %@ niet geladen: %@", item.name, error.localizedDescription)
            }
        }
        guard !fresh.isEmpty else { return false }
        lists = fresh
        UserDefaults.standard.set(names, forKey: "adblocker-lijsten")
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "adblocker-bijgewerkt")
        onChange?()
        return true
    }
}
