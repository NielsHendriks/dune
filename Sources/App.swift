// Start van de app, vensterbeheer en menu's.
import AppKit
import WebKit

@main
enum DuinApp {
    @MainActor static let delegate = AppDelegate()

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var tabs: [BrowserTab] = []
    private var closedURLs: [URL] = []
    private var privateStore: WKWebsiteDataStore?
    private let bookmarkMenu = NSMenu(title: "Bladwijzers")
    private let historyMenu = NSMenu(title: "Geschiedenis")
    private let engineMenu = NSMenu(title: "Zoekmachine")

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        Downloads.shared.onStatus = { [weak self] text in
            guard let self else { return }
            (self.currentTab ?? self.tabs.last)?.showStatus(text)
        }
        if tabs.isEmpty {
            let urls = Store.shared.session.compactMap { URL(string: $0) }
            if urls.isEmpty {
                openTab(nil)
            } else {
                var previous: BrowserTab?
                for url in urls { previous = openTab(url, beside: previous) }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        Store.shared.session = tabs.filter { !$0.isPrivate }.compactMap { $0.pageURL?.absoluteString }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if tabs.isEmpty { openTab(nil) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { openTab(url, beside: normalTab) }
    }

    // MARK: Tabbladen

    private var currentTab: BrowserTab? {
        (NSApp.keyWindow?.windowController as? BrowserTab) ?? (NSApp.mainWindow?.windowController as? BrowserTab)
    }

    private var normalTab: BrowserTab? {
        if let current = currentTab, !current.isPrivate { return current }
        return tabs.last { !$0.isPrivate }
    }

    private func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        if isPrivate {
            // Privétabbladen delen cookies met elkaar, tot het laatste dichtgaat.
            let store = privateStore ?? WKWebsiteDataStore.nonPersistent()
            privateStore = store
            configuration.websiteDataStore = store
        }
        configuration.applicationNameForUserAgent = "Version/18.6 Safari/605.1.15"
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        return configuration
    }

    @discardableResult
    func openTab(_ url: URL?, isPrivate: Bool = false, beside other: BrowserTab? = nil,
                 inBackground: Bool = false) -> BrowserTab {
        let tab = addTab(configuration: makeConfiguration(isPrivate: isPrivate), isPrivate: isPrivate,
                         beside: other, inBackground: inBackground)
        if let url {
            tab.load(url)
        } else {
            tab.showStartPage()
            tab.focusAddress()
        }
        return tab
    }

    @discardableResult
    func addTab(configuration: WKWebViewConfiguration, isPrivate: Bool, beside other: BrowserTab?,
                inBackground: Bool) -> BrowserTab {
        let tab = BrowserTab(app: self, configuration: configuration, isPrivate: isPrivate)
        tabs.append(tab)
        guard let window = tab.window else { return tab }
        if let otherWindow = other?.window {
            window.setFrame(otherWindow.frame, display: false)
            otherWindow.addTabbedWindow(window, ordered: .above)
            if !inBackground { window.makeKeyAndOrderFront(nil) }
        } else {
            // Een nieuw los venster mag niet vanzelf aan een bestaand venster plakken.
            window.tabbingMode = .disallowed
            window.center()
            window.makeKeyAndOrderFront(nil)
            window.tabbingMode = .preferred
        }
        return tab
    }

    func tabClosed(_ tab: BrowserTab) {
        if !tab.isPrivate, let url = tab.pageURL { closedURLs.append(url) }
        // Pas loslaten nadat macOS klaar is met het sluiten van het venster.
        DispatchQueue.main.async {
            self.tabs.removeAll { $0 === tab }
            if !self.tabs.contains(where: { $0.isPrivate }) { self.privateStore = nil }
        }
    }

    func refreshAll() { tabs.forEach { $0.refresh() } }

    // MARK: Menuopdrachten

    @objc func newTab(_ sender: Any?) {
        openTab(nil, isPrivate: currentTab?.isPrivate ?? false, beside: currentTab)
    }

    @objc func newBrowserWindow(_ sender: Any?) { openTab(nil) }
    @objc func newPrivateWindow(_ sender: Any?) { openTab(nil, isPrivate: true) }

    @objc func reopenTab(_ sender: Any?) {
        if let url = closedURLs.popLast() { openTab(url, beside: normalTab) }
    }

    @objc func openFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url { openTab(url, beside: normalTab) }
    }

    @objc func openSavedPage(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String, let url = URL(string: text) else { return }
        if let tab = currentTab { tab.load(url) } else { openTab(url) }
    }

    @objc func chooseEngine(_ sender: NSMenuItem) {
        if let engine = SearchEngine(rawValue: sender.title) { Store.shared.engine = engine }
    }

    @objc func showDownloads(_ sender: Any?) { NSWorkspace.shared.open(Downloads.folder) }

    @objc func selectTabNumber(_ sender: NSMenuItem) {
        guard let window = NSApp.keyWindow else { return }
        let all = window.tabGroup?.windows ?? [window]
        let index = sender.tag == 9 ? all.count - 1 : sender.tag - 1
        if all.indices.contains(index) { all[index].makeKeyAndOrderFront(nil) }
    }

    @objc func clearData(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Geschiedenis en sitegegevens wissen?"
        alert.informativeText = "Je geschiedenis, cookies en cache in Duin verdwijnen. Je wordt op sites uitgelogd. Bladwijzers blijven staan. Dit kun je niet ongedaan maken."
        alert.addButton(withTitle: "Annuleer")
        alert.addButton(withTitle: "Wis gegevens")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Store.shared.clearHistory()
        closedURLs = []
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) {}
    }

    // MARK: Menu's

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                     _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        menu.addItem(item)
        return item
    }

    private func submenu(_ main: NSMenu, _ menu: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }

    private func buildMenus() {
        let main = NSMenu()

        let appMenu = NSMenu(title: "Duin")
        add(appMenu, "Over Duin", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        appMenu.addItem(.separator())
        submenu(appMenu, engineMenu)
        add(appMenu, "Wis geschiedenis en sitegegevens…", #selector(clearData(_:)), target: self)
        appMenu.addItem(.separator())
        add(appMenu, "Verberg Duin", #selector(NSApplication.hide(_:)), "h")
        add(appMenu, "Verberg andere", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        appMenu.addItem(.separator())
        add(appMenu, "Stop Duin", #selector(NSApplication.terminate(_:)), "q")
        submenu(main, appMenu)

        let file = NSMenu(title: "Archief")
        add(file, "Nieuw tabblad", #selector(newTab(_:)), "t", target: self)
        add(file, "Nieuw venster", #selector(newBrowserWindow(_:)), "n", target: self)
        add(file, "Nieuw privévenster", #selector(newPrivateWindow(_:)), "n", [.command, .shift], target: self)
        add(file, "Heropen gesloten tabblad", #selector(reopenTab(_:)), "t", [.command, .shift], target: self)
        file.addItem(.separator())
        add(file, "Open bestand…", #selector(openFile(_:)), "o", target: self)
        add(file, "Ga naar adres", #selector(BrowserTab.editAddress(_:)), "l")
        file.addItem(.separator())
        add(file, "Sluit tabblad", #selector(NSWindow.performClose(_:)), "w")
        add(file, "Druk af…", #selector(BrowserTab.printPageNow(_:)), "p")
        submenu(main, file)

        let edit = NSMenu(title: "Wijzig")
        add(edit, "Herstel", Selector(("undo:")), "z")
        add(edit, "Opnieuw", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Knip", #selector(NSText.cut(_:)), "x")
        add(edit, "Kopieer", #selector(NSText.copy(_:)), "c")
        add(edit, "Plak", #selector(NSText.paste(_:)), "v")
        add(edit, "Plak als platte tekst", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift])
        add(edit, "Selecteer alles", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Zoek op pagina…", #selector(BrowserTab.showFind(_:)), "f")
        add(edit, "Zoek volgende", #selector(BrowserTab.findNext(_:)), "g")
        add(edit, "Zoek vorige", #selector(BrowserTab.findPrevious(_:)), "g", [.command, .shift])
        submenu(main, edit)

        let view = NSMenu(title: "Weergave")
        add(view, "Laad opnieuw", #selector(BrowserTab.reloadPage(_:)), "r")
        add(view, "Laad opnieuw zonder cache", #selector(BrowserTab.reloadWithoutCache(_:)), "r", [.command, .shift])
        view.addItem(.separator())
        add(view, "Zoom in", #selector(BrowserTab.zoomInPage(_:)), "+")
        add(view, "Zoom uit", #selector(BrowserTab.zoomOutPage(_:)), "-")
        add(view, "Ware grootte", #selector(BrowserTab.zoomResetPage(_:)), "0")
        view.addItem(.separator())
        add(view, "Mobiele weergave", #selector(BrowserTab.toggleMobile(_:)), "m", [.command, .shift])
        add(view, "Volledig scherm", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        submenu(main, view)

        historyMenu.delegate = self
        submenu(main, historyMenu)
        bookmarkMenu.delegate = self
        submenu(main, bookmarkMenu)
        engineMenu.delegate = self
        // Vooraf vullen, zodat de sneltoetsen meteen werken.
        [historyMenu, bookmarkMenu, engineMenu].forEach { menuNeedsUpdate($0) }

        let windows = NSMenu(title: "Venster")
        add(windows, "Minimaliseer", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(windows, "Downloads", #selector(showDownloads(_:)), "l", [.command, .option], target: self)
        windows.addItem(.separator())
        for number in 1...9 {
            let title = number == 9 ? "Laatste tabblad" : "Tabblad \(number)"
            add(windows, title, #selector(selectTabNumber(_:)), String(number), target: self).tag = number
        }
        submenu(main, windows)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windows
    }
}

extension AppDelegate: NSMenuDelegate {
    private func addPages(_ pages: [SavedPage], to menu: NSMenu) {
        for page in pages {
            let name = page.title.isEmpty ? page.url : page.title
            let item = add(menu, name.count > 60 ? String(name.prefix(59)) + "…" : name, #selector(openSavedPage(_:)), target: self)
            item.representedObject = page.url
            item.toolTip = page.url
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === engineMenu {
            for engine in SearchEngine.allCases {
                add(menu, engine.rawValue, #selector(chooseEngine(_:)), target: self).state =
                    engine == Store.shared.engine ? .on : .off
            }
        } else if menu === bookmarkMenu {
            add(menu, "Voeg bladwijzer toe", #selector(BrowserTab.toggleBookmark(_:)), "d")
            menu.addItem(.separator())
            addPages(Store.shared.bookmarks, to: menu)
        } else if menu === historyMenu {
            add(menu, "Vorige pagina", #selector(BrowserTab.goBackPage(_:)), "[")
            add(menu, "Volgende pagina", #selector(BrowserTab.goForwardPage(_:)), "]")
            menu.addItem(.separator())
            addPages(Array(Store.shared.history.prefix(30)), to: menu)
        }
    }
}
