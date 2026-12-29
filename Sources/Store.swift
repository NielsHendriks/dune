// Bewaart bladwijzers, geschiedenis en instellingen op deze Mac.
import AppKit
import WebKit

@MainActor
final class Store {
    static let shared = Store()

    private(set) var bookmarks: [SavedPage] = []
    private(set) var history: [SavedPage] = []
    private let folder: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = support.appendingPathComponent("Duin", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        bookmarks = read("bladwijzers.json")
        history = read("geschiedenis.json")
    }

    private func read(_ name: String) -> [SavedPage] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return [] }
        return (try? JSONDecoder().decode([SavedPage].self, from: data)) ?? []
    }

    private func write(_ pages: [SavedPage], _ name: String) {
        guard let data = try? JSONEncoder().encode(pages) else { return }
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    var engine: SearchEngine {
        get { SearchEngine(rawValue: UserDefaults.standard.string(forKey: "zoekmachine") ?? "") ?? .google }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "zoekmachine") }
    }

    var session: [String] {
        get { UserDefaults.standard.stringArray(forKey: "sessie") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "sessie") }
    }

    func isBookmarked(_ url: String) -> Bool { bookmarks.contains { $0.url == url } }

    func toggleBookmark(title: String, url: String) {
        if isBookmarked(url) {
            bookmarks.removeAll { $0.url == url }
        } else {
            bookmarks.append(SavedPage(title: title, url: url, date: Date()))
        }
        write(bookmarks, "bladwijzers.json")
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
    private var active: [ObjectIdentifier: (download: WKDownload, file: URL)] = [:]

    static var folder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let clean = suggestedFilename.replacingOccurrences(of: "/", with: "-")
        let name = clean as NSString
        var target = Downloads.folder.appendingPathComponent(clean)
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) || active.values.contains(where: { $0.file == target }) {
            let ext = name.pathExtension.isEmpty ? "" : "." + name.pathExtension
            target = Downloads.folder.appendingPathComponent("\(name.deletingPathExtension) \(number)\(ext)")
            number += 1
        }
        active[ObjectIdentifier(download)] = (download, target)
        onStatus?("Downloaden: \(target.lastPathComponent)")
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = active.removeValue(forKey: ObjectIdentifier(download))?.file else { return }
        onStatus?("Gedownload: \(file.lastPathComponent)")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        active.removeValue(forKey: ObjectIdentifier(download))
        onStatus?("Download mislukt: \(error.localizedDescription)")
    }
}
