// Bewaart bladwijzers, geschiedenis en instellingen op deze Mac.
import AppKit
import WebKit

struct SavedTab: Codable {
    var url: String
    var title: String
    var isPinned: Bool
    var isActive: Bool
}

/// Alle gewone vensters met hun tabbladen.
struct SavedSession: Codable {
    var windows: [[SavedTab]]
}

@MainActor
final class Store {
    static let shared = Store()

    var onProblem: ((String) -> Void)?
    /// Hosts uit je bladwijzers, zodat de nepsite-controle niet bij elke pagina alles hoeft te lezen.
    private(set) var bookmarkHosts: [String] = []
    private var mayWriteLibrary = true
    var library = BookmarkLibrary() {
        didSet {
            guard library != oldValue else { return }
            updateHosts()
            saveLibrary()
        }
    }
    var bookmarks: [SavedPage] { library.pages }
    private(set) var history: [SavedPage] = []
    let folder: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = support.appendingPathComponent("Dune", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Alleen jij kunt bij je geschiedenis, tabs en extensies.
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        library = readLibrary()
        updateHosts()
        history = read("geschiedenis.json")
    }

    private func read(_ name: String) -> [SavedPage] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return [] }
        return (try? JSONDecoder().decode([SavedPage].self, from: data)) ?? []
    }

    private func readLibrary() -> BookmarkLibrary {
        let file = folder.appendingPathComponent("bladwijzers.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return BookmarkLibrary() }
        guard let data = try? Data(contentsOf: file) else {
            // Het bestand is er wel. Niet overschrijven met een lege lijst.
            mayWriteLibrary = false
            return BookmarkLibrary()
        }
        if let library = try? JSONDecoder().decode(BookmarkLibrary.self, from: data) { return library }
        // Tot en met versie 0.8 was het een gewone lijst zonder mappen.
        if let pages = try? JSONDecoder().decode([SavedPage].self, from: data) { return BookmarkLibrary(pages: pages, folders: []) }
        // Onleesbaar: apart zetten in plaats van overschrijven.
        try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("bladwijzers-onleesbaar-\(Int(Date().timeIntervalSince1970)).json"))
        return BookmarkLibrary()
    }

    private func updateHosts() { bookmarkHosts = Array(Set(library.pages.compactMap { URL(string: $0.url)?.host?.lowercased() })) }

    private func saveLibrary() {
        guard mayWriteLibrary else { onProblem?("Je bladwijzers zijn niet te lezen, dus deze wijziging is niet bewaard"); return }
        do { try JSONEncoder().encode(library).write(to: folder.appendingPathComponent("bladwijzers.json"), options: .atomic) }
        catch { onProblem?("Bladwijzers bewaren is niet gelukt: \(error.localizedDescription)") }
    }

    /// Bewaart de stand van voor een import, voor de zekerheid.
    func backUpLibrary() {
        guard let data = try? JSONEncoder().encode(library) else { return }
        try? data.write(to: folder.appendingPathComponent("bladwijzers.vorige.json"), options: .atomic)
    }

    // MARK: Wegschrijven op de achtergrond

    private let disk = DispatchQueue(label: "dune.opslag", qos: .utility)
    private var historyWaits = false

    private func write<T: Encodable>(_ value: T, _ name: String) {
        let file = folder.appendingPathComponent(name)
        nonisolated(unsafe) let value = value
        disk.async {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    private func historyChanged() {
        guard !historyWaits else { return }
        historyWaits = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.writeHistory() }
    }

    private func writeHistory() {
        guard historyWaits else { return }
        historyWaits = false
        write(history, "geschiedenis.json")
    }

    /// Bij het afsluiten: alles wat nog wacht nu wegschrijven.
    func flush() {
        writeHistory()
        disk.sync {}
    }

    var engine: SearchEngine {
        get { SearchEngine(rawValue: UserDefaults.standard.string(forKey: "zoekmachine") ?? "") ?? .google }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "zoekmachine") }
    }

    /// Tabs van de vorige keer. Ze laden pas als je ze aanklikt, zodat de browser snel start.
    var session: SavedSession {
        get {
            disk.sync {}
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("sessie.json")) else { return SavedSession(windows: []) }
            if let session = try? JSONDecoder().decode(SavedSession.self, from: data) { return session }
            // Tot en met versie 0.9 was het één lijst met tabs.
            return SavedSession(windows: (try? JSONDecoder().decode([SavedTab].self, from: data)).map { [$0] } ?? [])
        }
        set { write(newValue, "sessie.json") }
    }

    var asksEngine: Bool {
        get { UserDefaults.standard.object(forKey: "zoeksuggesties") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "zoeksuggesties") }
    }

    /// Bladwijzers uit Safari op de startpagina. Ze blijven in Safari zelf altijd staan.
    var showsSafariBookmarks: Bool {
        get { UserDefaults.standard.bool(forKey: "safari-bladwijzers") }
        set { UserDefaults.standard.set(newValue, forKey: "safari-bladwijzers") }
    }

    var sleepsTabs: Bool {
        get { UserDefaults.standard.object(forKey: "tabs-slapen") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "tabs-slapen") }
    }

    var pinsAsTiles: Bool {
        get { UserDefaults.standard.object(forKey: "tegels") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "tegels") }
    }

    var showsClaude: Bool {
        get { UserDefaults.standard.bool(forKey: "claude") }
        set { UserDefaults.standard.set(newValue, forKey: "claude") }
    }

    var claudeWidth: Double {
        get { UserDefaults.standard.object(forKey: "claude-breedte") as? Double ?? 400 }
        set { UserDefaults.standard.set(newValue, forKey: "claude-breedte") }
    }

    var showsSidebar: Bool {
        get { UserDefaults.standard.object(forKey: "zijbalk") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "zijbalk") }
    }

    func isBookmarked(_ url: String) -> Bool { library.contains(url) }

    func toggleBookmark(title: String, url: String) {
        if isBookmarked(url) {
            library.remove([url])
        } else {
            library.add(title: title, url: url)
        }
    }

    func recordVisit(title: String, url: String) {
        history.removeAll { $0.url == url }
        history.insert(SavedPage(title: title, url: url, date: Date()), at: 0)
        if history.count > 5000 { history.removeLast(history.count - 5000) }
        historyChanged()
    }

    func removeHistory(urls: Set<String>) { removeHistory { urls.contains($0.url) } }
    func removeHistory(since date: Date) { removeHistory { $0.date >= date } }
    func clearHistory() { removeHistory { _ in true } }

    /// Gewist is gewist, dus meteen ook van de schijf.
    private func removeHistory(where test: (SavedPage) -> Bool) {
        history.removeAll(where: test)
        historyWaits = true
        writeHistory()
    }
}

/// Zet downloads in de map Downloads, zonder bestaande bestanden te overschrijven.
