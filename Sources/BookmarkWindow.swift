// Het bladwijzervenster. De inhoud is een eigen pagina die geen websites kan openen; links gaan naar een tabblad.
import AppKit
import UniformTypeIdentifiers
import WebKit

@MainActor
final class BookmarkWindow: NSWindowController {
    private unowned let app: AppDelegate
    private let webView: WKWebView
    private var history: [BookmarkLibrary] = []

    init(app: AppDelegate) {
        self.app = app
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 620), configuration: configuration)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Bladwijzers"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: 700, height: 400)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Look.side
        window.contentView = webView
        window.center()
        window.setFrameAutosaveName("Bladwijzers")
        configuration.userContentController.addScriptMessageHandler(BookmarkHandler(owner: self), contentWorld: .page, name: "bookmarks")
        webView.navigationDelegate = self
        webView.loadHTMLString(BookmarkPage.html, baseURL: nil)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(webView)
        reload()
    }

    /// Ververst als er elders in Dune iets is veranderd, bijvoorbeeld met de ster.
    func reload() { webView.evaluateJavaScript("window.reload && window.reload()", completionHandler: nil) }

    /// Een wijziging van buiten dit venster. Herstellen zou die ongedaan maken, dus dan begint de lijst opnieuw.
    func changedElsewhere() {
        history = []
        reload()
    }

    /// ⌘W sluit ook dit venster.
    @objc func closeActiveTab(_ sender: Any?) { window?.performClose(nil) }

    // MARK: Opdrachten van de pagina

    private func state(_ extra: [String: Any] = [:]) -> [String: Any] {
        let library = Store.shared.library
        var out: [String: Any] = ["folders": library.folders,
                                  "pages": library.pages.map { ["title": $0.title, "url": $0.url, "folder": $0.folder ?? ""] }]
        extra.forEach { out[$0.key] = $0.value }
        return out
    }

    /// Voert een wijziging uit en onthoudt de vorige stand om te kunnen herstellen.
    private func change(_ body: (inout BookmarkLibrary) -> [String: Any]) -> [String: Any] {
        let old = Store.shared.library
        var new = old
        let extra = body(&new)
        if extra["error"] != nil { return extra }
        if new != old {
            history.append(old)
            if history.count > 30 { history.removeFirst() }
            save(new)
        }
        return state(extra)
    }

    private func save(_ library: BookmarkLibrary) {
        Store.shared.library = library
        app.windows.forEach { $0.refreshBar() }
    }

    fileprivate func handle(_ m: [String: Any]) async -> [String: Any]? {
        func text(_ key: String) -> String { m[key] as? String ?? "" }
        let urls = m["urls"] as? [String] ?? []
        switch text("kind") {
        case "load": return state()
        case "add":
            return change { library in
                guard let url = BookmarkLibrary.clean(text("url")) else { return ["error": "Dit is geen geldig webadres."] }
                return library.add(title: text("title"), url: url, folder: text("folder")) ? [:] : ["error": "Dit adres staat al in je bladwijzers."]
            }
        case "edit":
            return change { library in
                library.edit(url: text("url"), title: text("title"), newURL: text("newURL"), folder: text("folder")).map { ["error": $0] } ?? [:]
            }
        case "remove": return change { $0.remove(urls); return [:] }
        case "removeAll":
            Store.shared.backUpLibrary()
            return change { $0 = BookmarkLibrary(); return [:] }
        case "move": return change { $0.move(urls, to: text("folder"), before: m["before"] as? String); return [:] }
        case "sort": return change { $0.sortByName(in: text("folder")); return [:] }
        case "newFolder":
            guard !text("name").trimmingCharacters(in: .whitespaces).isEmpty else { return ["error": "Geef de map een naam."] }
            return change { ["path": $0.createFolder(text("name"), in: text("parent"))] }
        case "rename":
            guard !text("name").trimmingCharacters(in: .whitespaces).isEmpty else { return ["error": "Geef de map een naam."] }
            let parent = BookmarkLibrary.parent(text("path")), name = BookmarkLibrary.cleanName(text("name"))
            return change { library in
                guard let path = library.relocate(text("path"), to: parent.isEmpty ? name : parent + "/" + name) else { return ["error": "Deze naam kan niet."] }
                return ["path": path]
            }
        case "relocate": return change { _ = $0.relocate(text("path"), to: text("to")); return [:] }
        case "deleteFolder": return change { $0.deleteFolder(text("path")); return [:] }
        case "undo":
            guard let old = history.popLast() else { return state() }
            save(old)
            return state(["undone": true])
        case "open":
            await open(urls)
            return [:]
        case "icons":
            var out: [String: Any] = [:]
            for url in urls.prefix(1000) {
                if let data = IconStore.shared.png(for: URL(string: url)) { out[url] = "data:image/png;base64," + data.base64EncodedString() }
            }
            return out
        case "export": return await export()
        case "import": return await importFrom(text("source"))
        default: return nil
        }
    }

    private func open(_ urls: [String]) async {
        if urls.count >= 15 {
            guard await confirm("\(urls.count) tabbladen openen?") else { return }
        }
        let target = app.mainWindow()
        for (i, url) in urls.compactMap({ URL(string: $0) }).enumerated() { target.addTab(url, select: i == 0) }
        target.window?.makeKeyAndOrderFront(nil)
    }

    private func confirm(_ title: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Annuleer")
        guard let window else { return false }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    // MARK: Importeren en exporteren

    /// Browsers op deze Mac waarvan Dune de bladwijzers kan lezen.
    func sources() -> [[String: Any]] { files().map { ["id": $0.file.path, "name": $0.name] } }

    private func files() -> [(name: String, file: URL)] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let browsers = [("Chrome", "Google/Chrome"), ("Brave", "BraveSoftware/Brave-Browser"), ("Edge", "Microsoft Edge"), ("Arc", "Arc/User Data"),
                        ("Vivaldi", "Vivaldi"), ("Opera", "com.operasoftware.Opera"), ("Chromium", "Chromium")]
        var out: [(name: String, file: URL)] = []
        for (name, path) in browsers {
            let root = support.appendingPathComponent(path, isDirectory: true)
            let inside = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted()
            let found = ([root] + inside.map { root.appendingPathComponent($0, isDirectory: true) }).map { $0.appendingPathComponent("Bookmarks") }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            for (i, file) in found.enumerated() { out.append((found.count > 1 ? "\(name), profiel \(i + 1)" : name, file)) }
        }
        return out
    }

    private func importFrom(_ source: String) async -> [String: Any] {
        let file: URL, label: String
        if source == "file" {
            let panel = NSOpenPanel()
            panel.message = "Kies het bestand met bladwijzers (.html of .json)."
            panel.allowedContentTypes = [.html, .json]
            guard let window, await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return ["cancelled": true] }
            (file, label) = (url, "Geïmporteerd")
        } else {
            // Alleen bestanden uit de lijst hierboven, nooit een willekeurig pad.
            guard let match = files().first(where: { $0.file.path == source }) else { return ["error": "Deze browser is niet meer gevonden."] }
            (file, label) = (match.file, match.name)
        }
        // Een groot bestand lezen we op de achtergrond, zodat Dune blijft reageren.
        guard let data = await Task.detached(operation: { try? Data(contentsOf: file) }).value else { return ["error": "Het bestand is niet te lezen."] }
        guard let items = await Task.detached(operation: { BookmarkLibrary.parseChrome(data) ?? BookmarkLibrary.parseHTML(String(decoding: data, as: UTF8.self)) }).value else {
            return ["error": "In dit bestand staan geen bladwijzers die Dune herkent."]
        }
        Store.shared.backUpLibrary()
        return change { library in
            // Heb je nog niets, dan komt alles op zijn gewone plek; anders in een eigen map.
            let result = library.merge(items, into: library.pages.isEmpty ? "" : label)
            return ["added": result.added, "double": result.double, "skipped": result.skipped]
        }
    }

    private func export() async -> [String: Any] {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Bladwijzers Dune.html"
        panel.allowedContentTypes = [.html]
        guard let window, await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return ["cancelled": true] }
        do { try Store.shared.library.html().write(to: url, atomically: true, encoding: .utf8) } catch { return ["error": error.localizedDescription] }
        return ["saved": true]
    }
}

extension BookmarkWindow: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.request.url?.scheme == "about" ? .allow : .cancel
    }
}

@MainActor
private final class BookmarkHandler: NSObject, WKScriptMessageHandlerWithReply {
    private weak var owner: BookmarkWindow?
    init(owner: BookmarkWindow) { self.owner = owner }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let owner, let body = message.body as? [String: Any] else { return (nil, "Niet toegestaan") }
        if body["kind"] as? String == "sources" { return (owner.sources(), nil) }
        guard let answer = await owner.handle(body) else { return (nil, "Onbekende opdracht") }
        return (answer, nil)
    }
}
