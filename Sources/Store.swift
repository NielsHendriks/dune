// Bewaart bladwijzers, geschiedenis en instellingen op deze Mac.
import AppKit
import WebKit

struct SavedTab: Codable {
    var url: String
    var title: String
    var isPinned: Bool
    var isActive: Bool
}

@MainActor
final class Store {
    static let shared = Store()

    var library = BookmarkLibrary() {
        didSet { if library != oldValue { saveLibrary() } }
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
        history = read("geschiedenis.json")
    }

    private func read(_ name: String) -> [SavedPage] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return [] }
        return (try? JSONDecoder().decode([SavedPage].self, from: data)) ?? []
    }

    private func readLibrary() -> BookmarkLibrary {
        let file = folder.appendingPathComponent("bladwijzers.json")
        guard let data = try? Data(contentsOf: file) else { return BookmarkLibrary() }
        if let library = try? JSONDecoder().decode(BookmarkLibrary.self, from: data) { return library }
        // Tot en met versie 0.8 was het een gewone lijst zonder mappen.
        if let pages = try? JSONDecoder().decode([SavedPage].self, from: data) { return BookmarkLibrary(pages: pages, folders: []) }
        // Onleesbaar: apart zetten in plaats van overschrijven.
        try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("bladwijzers-onleesbaar-\(Int(Date().timeIntervalSince1970)).json"))
        return BookmarkLibrary()
    }

    private func saveLibrary() {
        guard let data = try? JSONEncoder().encode(library) else { return }
        try? data.write(to: folder.appendingPathComponent("bladwijzers.json"), options: .atomic)
    }

    private func write(_ pages: [SavedPage], _ name: String) {
        guard let data = try? JSONEncoder().encode(pages) else { return }
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    var engine: SearchEngine {
        get { SearchEngine(rawValue: UserDefaults.standard.string(forKey: "zoekmachine") ?? "") ?? .google }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "zoekmachine") }
    }

    /// Tabs van de vorige keer. Ze laden pas als je ze aanklikt, zodat de browser snel start.
    var session: [SavedTab] {
        get {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("sessie.json")) else { return [] }
            return (try? JSONDecoder().decode([SavedTab].self, from: data)) ?? []
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            try? data.write(to: folder.appendingPathComponent("sessie.json"), options: .atomic)
        }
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
        if history.count > 2000 { history.removeLast(history.count - 2000) }
        write(history, "geschiedenis.json")
    }

    func clearHistory() {
        history = []
        write(history, "geschiedenis.json")
    }
}

/// Zet downloads in de map Downloads, zonder bestaande bestanden te overschrijven.
