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
@MainActor
final class Downloads: NSObject, WKDownloadDelegate {
    static let shared = Downloads()
    var onStatus: ((String) -> Void)?
    private var active: [ObjectIdentifier: (download: WKDownload, file: URL, source: URL?)] = [:]

    static var folder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let clean = Safety.cleanName(suggestedFilename)
        let source = response.url
        if let risk = Safety.downloadRisk(clean) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "\(clean) bewaren?"
            alert.informativeText = risk + "\n\nVan: \(source?.host ?? "onbekende site")" + (source?.scheme == "http" ? " (niet beveiligd)" : "")
            // Enter kiest de veilige knop.
            alert.addButton(withTitle: "Annuleer")
            alert.addButton(withTitle: "Bewaar")
            guard alert.runModal() == .alertSecondButtonReturn else {
                onStatus?("Download geannuleerd")
                return nil
            }
        }
        let name = clean as NSString
        var target = Downloads.folder.appendingPathComponent(clean)
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) || active.values.contains(where: { $0.file == target }) {
            let ext = name.pathExtension.isEmpty ? "" : "." + name.pathExtension
            target = Downloads.folder.appendingPathComponent("\(name.deletingPathExtension) \(number)\(ext)")
            number += 1
        }
        active[ObjectIdentifier(download)] = (download, target, source)
        onStatus?("Downloaden: \(target.lastPathComponent)")
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // Zonder dit merkteken controleert macOS een programma niet voordat je het opent.
        if !Quarantine.mark(item.file, from: item.source), Safety.downloadRisk(item.file.lastPathComponent) != nil {
            try? FileManager.default.trashItem(at: item.file, resultingItemURL: nil)
            onStatus?("Naar de prullenmand: kon het bestand niet laten controleren")
            return
        }
        onStatus?("Gedownload: \(item.file.lastPathComponent)")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        active.removeValue(forKey: ObjectIdentifier(download))
        onStatus?("Download mislukt: \(error.localizedDescription)")
    }
}
