// Start van de app, vensterbeheer en menu's.
import AppKit
import WebKit

@main
enum DuneApp {
    @MainActor static let delegate = AppDelegate()

    @MainActor static func main() {
        if CommandLine.arguments.contains("--mcp") { MCPServer.runBridge(socketPath: ClaudeControl.socketPath) }
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var windows: [BrowserWindow] = []
    var closedURLs: [URL] = []
    private lazy var folderFiller = FolderFiller(app: self)
    private var isQuitting = false
    private var isRestoring = false
    private var hasLaunched = false
    private var saveWaits = false
    private var waitingURLs: [URL] = []
    private var historyWindow: HistoryWindow?
    private let sitesMenu = NSMenu(title: "Sites met eigen instellingen")
    private var bookmarkWindow: BookmarkWindow?
    private let bookmarkMenu = NSMenu(title: "Bladwijzers")
    private let historyMenu = NSMenu(title: "Geschiedenis")
    private let claudeMenu = NSMenu(title: "Claude")
    private let engineMenu = NSMenu(title: "Zoekmachine")

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        ExtensionManager.shared.app = self
        ClaudeControl.shared.app = self
        ClaudeControl.shared.start()
        Downloads.shared.onChange = { [weak self] in self?.windows.forEach { $0.downloadsChanged() } }
        Store.shared.onProblem = { [weak self] text in (self?.currentWindow ?? self?.windows.last)?.showStatus(text) }
        Updater.shared.obstacle = { Downloads.shared.isBusy ? "Er loopt nog een download. Probeer het opnieuw als die klaar is." : nil }
        Downloads.shared.onStatus = { [weak self] text in (self?.currentWindow ?? self?.windows.last)?.showStatus(text) }
        Updater.shared.onStatus = Downloads.shared.onStatus
        Updater.shared.openPage = { [weak self] url in self?.mainWindow().addTab(url, select: true) }
        AdBlocker.shared.onChange = { [weak self] in self?.windows.forEach { $0.blockingChanged() } }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let special = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            return special && MainActor.assumeIsolated { ExtensionManager.shared.handle(event) } ? nil : event
        }
        Task {
            // Eerst de bewaarde adblockregels en extensies, zodat ze ook op de eerste pagina werken. Nooit langer dan een seconde.
            let ready = Task { await AdBlocker.shared.loadCompiled(); await ExtensionManager.shared.loadAll() }
            await Self.wait(for: ready, seconds: 1)
            if normalWindows.isEmpty { restore() }
            hasLaunched = true
            waitingURLs.forEach { mainWindow().addTab($0, select: true) }
            waitingURLs = []
            await ready.value
            await AdBlocker.shared.refreshIfNeeded()
            await ExtensionManager.shared.updateAll()
        }
        NSApp.activate(ignoringOtherApps: true)
        Updater.shared.reportLastFailure()
        Task { await Updater.shared.checkQuietly() }
        // Geluid heeft geen eigen seintje in WebKit, dus kijken we elke twee seconden naar de geladen tabbladen.
        let sound = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.windows.forEach { window in window.tabs.forEach { $0.updateSound() } } }
        }
        sound.tolerance = 0.5
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in await self?.sleepIdleTabs() } }
        // Dune kan dagen openstaan, dus ook tussendoor kijken.
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in
                await ExtensionManager.shared.updateAll()
                await AdBlocker.shared.refreshIfNeeded()
                await Updater.shared.checkQuietly()
            }
        }
    }

    private static func wait(for work: Task<Void, Never>, seconds: Double) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var isDone = false
            func finish() { if !isDone { isDone = true; continuation.resume() } }
            Task { @MainActor in await work.value; finish() }
            Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); finish() }
        }
    }

    /// Tabbladen die je een uur niet hebt bekeken, geven hun geheugen vrij.
    private func sleepIdleTabs() async {
        guard Store.shared.sleepsTabs else { return }
        for window in windows {
            for tab in window.tabs where tab.webView != nil && Date().timeIntervalSince(tab.lastActive) > 3600 { _ = await tab.sleep() }
        }
    }

    /// Zet de tabbladen van de vorige keer terug. Alleen het tabblad in beeld laadt meteen.
    private func restore() {
        isRestoring = true
        defer { isRestoring = false }
        for saved in Store.shared.session.windows where !saved.isEmpty {
            let window = openWindow(empty: true)
            var selected: Tab?
            for item in saved {
                guard let url = URL(string: item.url), ["http", "https", "file"].contains(url.scheme ?? "") else { continue }
                let tab = window.addTab(url, title: item.title, pinned: item.isPinned, select: false)
                if item.isActive { selected = tab }
            }
            if let selected { window.select(selected) } else { window.newTab() }
        }
        if normalWindows.isEmpty { openWindow() }
        if Store.shared.showsClaude { normalWindows.last?.setClaude(true) }
    }

    /// Het venster om in te werken; zet eerst je tabbladen terug als er geen venster meer open is.
    func mainWindow() -> BrowserWindow {
        if normalWindows.isEmpty { restore() }
        return normalWindow ?? openWindow(empty: true)
    }

    private func saveSession() {
        // Zonder gewoon venster blijft de laatste stand staan.
        guard !normalWindows.isEmpty else { return }
        Store.shared.session = SavedSession(windows: normalWindows.map { window in
            window.tabs.compactMap { tab in
                guard let url = tab.pageURL, ["http", "https", "file"].contains(url.scheme ?? "") else { return nil }
                return SavedTab(url: url.absoluteString, title: tab.title, isPinned: tab.isPinned, isActive: window.active === tab)
            }
        })
    }

    /// Kort na elke wijziging bewaren, zodat ook na een crash alles terugkomt.
    func sessionChanged() {
        guard !isRestoring, !isQuitting, hasLaunched, !saveWaits else { return }
        saveWaits = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.saveWaits = false
            if !self.isQuitting { self.saveSession() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Downloads.shared.isBusy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Er loopt nog een download"
        alert.informativeText = "Als je Dune nu stopt, wordt die afgebroken."
        alert.addButton(withTitle: "Blijf open")
        alert.addButton(withTitle: "Stop toch")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveSession()
        isQuitting = true
        ClaudeControl.shared.shutDown()
        Store.shared.flush()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if windows.isEmpty, hasLaunched { restore() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Bij het opstarten komt de link eerder binnen dan je oude tabbladen.
        guard hasLaunched else { waitingURLs += urls; return }
        let window = mainWindow()
        urls.forEach { window.addTab($0, select: true) }
        window.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Vensters

    var normalWindows: [BrowserWindow] { windows.filter { !$0.isPrivate } }

    private var currentWindow: BrowserWindow? {
        (NSApp.keyWindow?.windowController as? BrowserWindow) ?? (NSApp.mainWindow?.windowController as? BrowserWindow)
    }

    var normalWindow: BrowserWindow? {
        if let current = currentWindow, !current.isPrivate { return current }
        return normalWindows.last
    }

    @discardableResult
    func openWindow(isPrivate: Bool = false, empty: Bool = false) -> BrowserWindow {
        let window = BrowserWindow(app: self, isPrivate: isPrivate)
        windows.append(window)
        if !isPrivate { ExtensionManager.shared.controller.didOpenWindow(window) }
        window.showWindow(nil)
        if !empty { window.newTab() }
        return window
    }

    func windowWillClose(_ window: BrowserWindow) {
        guard !isQuitting, !window.isPrivate else { return }
        // Het laatste venster komt de volgende keer terug; van een ander venster kun je de tabbladen heropenen.
        if normalWindows.count == 1 { saveSession() } else { closedURLs += window.tabs.compactMap { $0.pageURL } }
    }

    func windowClosed(_ window: BrowserWindow) {
        windows.removeAll { $0 === window }
        sessionChanged()
    }

    // MARK: Menuopdrachten

    @objc func newTab(_ sender: Any?) {
        let window = currentWindow ?? mainWindow()
        window.window?.makeKeyAndOrderFront(nil)
        window.newTab()
    }
    @objc func newBrowserWindow(_ sender: Any?) { if normalWindows.isEmpty { restore() } else { openWindow() } }
    @objc func newPrivateWindow(_ sender: Any?) { openWindow(isPrivate: true) }

    @objc func reopenTab(_ sender: Any?) {
        guard let url = closedURLs.popLast() else { return }
        mainWindow().addTab(url, select: true)
    }

    @objc func openFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url { mainWindow().addTab(url, select: true) }
    }

    @objc func openSavedPage(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String, let url = URL(string: text) else { return }
        let window = currentWindow ?? mainWindow()
        window.window?.makeKeyAndOrderFront(nil)
        window.go(to: url)
    }

    @objc func showBookmarks(_ sender: Any?) {
        let window = bookmarkWindow ?? BookmarkWindow(app: self)
        bookmarkWindow = window
        window.present()
    }

    func bookmarksChanged() { bookmarkWindow?.changedElsewhere() }

    @objc func showHistory(_ sender: Any?) {
        let window = historyWindow ?? HistoryWindow(app: self)
        historyWindow = window
        window.present()
    }

    @objc func toggleSuggestions(_ sender: Any?) { Store.shared.asksEngine.toggle() }
    @objc func toggleSafariBookmarks(_ sender: Any?) {
        Store.shared.showsSafariBookmarks.toggle()
        windows.forEach { window in window.tabs.forEach { if $0.pageURL == nil, $0.webView != nil, !$0.isPrivate { $0.showStartPage() } } }
    }
    @objc func toggleSleep(_ sender: Any?) { Store.shared.sleepsTabs.toggle() }

    @objc func resetSite(_ sender: NSMenuItem) {
        guard let site = sender.representedObject as? String else { return }
        SiteRights.reset(site)
        currentWindow?.showStatus("Instellingen voor \(site) zijn gewist")
    }

    @objc func chooseEngine(_ sender: NSMenuItem) {
        if let engine = SearchEngine(rawValue: sender.title) { Store.shared.engine = engine }
    }

    @objc func toggleTiles(_ sender: Any?) {
        Store.shared.pinsAsTiles.toggle()
        windows.forEach { $0.tilesChanged() }
    }

    @objc func togglePasswordClick(_ sender: Any?) { Passwords.opensOnClick.toggle() }
    @objc func openPasswords(_ sender: Any?) { Passwords.openApp() }

    /// Aanzetten gebeurt in het tabblad zelf, waar staat wat het betekent.
    @objc func toggleControl(_ sender: Any?) {
        if ClaudeControl.shared.isEnabled { ClaudeControl.shared.disable() } else { showClaudeAccess(sender) }
    }

    private var accessTabs: [Tab] { normalWindows.flatMap { $0.tabs }.filter { $0.isAccessPage } }

    @objc func showClaudeAccess(_ sender: Any?) {
        let window: BrowserWindow
        if let tab = accessTabs.first {
            window = tab.window
            window.select(tab)
        } else {
            window = mainWindow()
            window.addAccessPage()
        }
        window.window?.makeKeyAndOrderFront(nil)
    }

    func claudeAccessChanged() {
        accessTabs.forEach { $0.webView?.evaluateJavaScript("window.refresh && window.refresh()", completionHandler: nil) }
    }

    @objc func toggleAdBlocker(_ sender: Any?) { AdBlocker.shared.isEnabled.toggle() }

    @objc func updateAdBlocker(_ sender: Any?) {
        currentWindow?.showStatus("Adblocker bijwerken…")
        Task {
            let ok = await AdBlocker.shared.update()
            currentWindow?.showStatus(ok ? "Adblocker is bijgewerkt" : "Bijwerken is niet gelukt")
        }
    }

    private var isDefaultBrowser: Bool {
        guard let link = URL(string: "https://example.com"), let app = NSWorkspace.shared.urlForApplication(toOpen: link) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS vraagt daarna zelf nog om je akkoord.
    @objc func makeDefaultBrowser(_ sender: Any?) {
        Task {
            var problem: Error?
            for scheme in ["http", "https"] where problem == nil && !isDefaultBrowser {
                do { try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme) } catch { problem = error }
            }
            if isDefaultBrowser {
                currentWindow?.showStatus("Dune is nu je standaardbrowser")
            } else if problem != nil {
                currentWindow?.showStatus("Niet gewijzigd. Het kan ook in Systeeminstellingen > Bureaublad en Dock")
            }
        }
    }

    @objc func updateDune(_ sender: Any?) { Task { await Updater.shared.update() } }

    @objc func updateExtensions(_ sender: Any?) {
        currentWindow?.showStatus("Extensies controleren…")
        Task {
            let names = await ExtensionManager.shared.updateAll(force: true)
            currentWindow?.showStatus(names.isEmpty ? "Geen nieuwe versies geplaatst" : "Bijgewerkt: \(names.joined(separator: ", "))")
        }
    }

    @objc func selectTabNumber(_ sender: NSMenuItem) { currentWindow?.selectNumber(sender.tag) }

    @objc func clearData(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Geschiedenis en sitegegevens wissen?"
        alert.informativeText = "Je geschiedenis, cookies, cache en bewaarde sitepictogrammen in Dune verdwijnen. Je wordt op sites uitgelogd. Bladwijzers, open tabbladen en extensies blijven staan. Dit kun je niet ongedaan maken."
        alert.addButton(withTitle: "Annuleer")
        alert.addButton(withTitle: "Wis gegevens")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Store.shared.clearHistory()
        IconStore.shared.clear()
        closedURLs = []
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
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

        let appMenu = NSMenu(title: "Dune")
        add(appMenu, "Over Dune", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        add(appMenu, "Werk Dune bij…", #selector(updateDune(_:)), target: self)
        add(appMenu, "Maak Dune je standaardbrowser…", #selector(makeDefaultBrowser(_:)), target: self)
        appMenu.addItem(.separator())
        add(claudeMenu, "Beheer toegang", #selector(showClaudeAccess(_:)), ",", [.command, .shift], target: self)
        add(claudeMenu, "Claude mag Dune bedienen", #selector(toggleControl(_:)), target: self)
        submenu(appMenu, claudeMenu)
        submenu(appMenu, engineMenu)
        submenu(appMenu, sitesMenu)
        add(appMenu, "Suggesties van de zoekmachine", #selector(toggleSuggestions(_:)), target: self)
        add(appMenu, "Laat ongebruikte tabbladen slapen", #selector(toggleSleep(_:)), target: self)
        add(appMenu, "Adblocker", #selector(toggleAdBlocker(_:)), target: self)
        add(appMenu, "Werk adblocker bij", #selector(updateAdBlocker(_:)), target: self)
        add(appMenu, "Werk extensies bij", #selector(updateExtensions(_:)), target: self)
        add(appMenu, "Wis geschiedenis en sitegegevens…", #selector(clearData(_:)), target: self)
        appMenu.addItem(.separator())
        add(appMenu, "Verberg Dune", #selector(NSApplication.hide(_:)), "h")
        add(appMenu, "Verberg andere", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        appMenu.addItem(.separator())
        add(appMenu, "Stop Dune", #selector(NSApplication.terminate(_:)), "q")
        submenu(main, appMenu)

        let file = NSMenu(title: "Archief")
        add(file, "Nieuw tabblad", #selector(newTab(_:)), "t", target: self)
        add(file, "Nieuw venster", #selector(newBrowserWindow(_:)), "n", target: self)
        add(file, "Nieuw privévenster", #selector(newPrivateWindow(_:)), "n", [.command, .shift], target: self)
        add(file, "Heropen gesloten tabblad", #selector(reopenTab(_:)), "t", [.command, .shift], target: self)
        file.addItem(.separator())
        add(file, "Open bestand…", #selector(openFile(_:)), "o", target: self)
        add(file, "Ga naar adres", #selector(BrowserWindow.editAddress(_:)), "l")
        file.addItem(.separator())
        add(file, "Sluit tabblad", #selector(BrowserWindow.closeActiveTab(_:)), "w")
        add(file, "Sluit venster", #selector(NSWindow.performClose(_:)), "w", [.command, .shift])
        add(file, "Druk af…", #selector(BrowserWindow.printPageNow(_:)), "p")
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
        add(edit, "Vul in met Wachtwoorden…", #selector(BrowserWindow.fillPassword(_:)), "p", [.command, .option])
        add(edit, "Open Wachtwoorden bij klik in inlogveld", #selector(togglePasswordClick(_:)), target: self)
        add(edit, "Open de Wachtwoorden-app", #selector(openPasswords(_:)), target: self)
        edit.addItem(.separator())
        add(edit, "Zoek op pagina…", #selector(BrowserWindow.showFind(_:)), "f")
        add(edit, "Zoek volgende", #selector(BrowserWindow.findNext(_:)), "g")
        add(edit, "Zoek vorige", #selector(BrowserWindow.findPrevious(_:)), "g", [.command, .shift])
        submenu(main, edit)

        let view = NSMenu(title: "Weergave")
        add(view, "Laad opnieuw", #selector(BrowserWindow.reloadPage(_:)), "r")
        add(view, "Laad opnieuw zonder cache", #selector(BrowserWindow.reloadWithoutCache(_:)), "r", [.command, .shift])
        view.addItem(.separator())
        add(view, "Verberg tabbladen", #selector(BrowserWindow.toggleSidebar(_:)), "s", [.command, .control])
        add(view, "Vastgezette tabbladen als tegels", #selector(toggleTiles(_:)), target: self)
        view.addItem(.separator())
        add(view, "Toon Claude", #selector(BrowserWindow.toggleClaude(_:)), "j")
        add(view, "Vraag Claude over deze pagina", #selector(BrowserWindow.askClaude(_:)), "j", [.command, .shift])
        view.addItem(.separator())
        add(view, "Agenda", #selector(BrowserWindow.showAgenda(_:)), "k", [.command, .option])
        add(view, "Downloads", #selector(BrowserWindow.showDownloads(_:)), "l", [.command, .option])
        add(view, "Extensies", #selector(BrowserWindow.showExtensions(_:)), "e", [.command, .shift])
        view.addItem(.separator())
        add(view, "Zoom in", #selector(BrowserWindow.zoomInPage(_:)), "+")
        // Ook zonder Shift, zoals in andere browsers.
        let plain = add(view, "Zoom in", #selector(BrowserWindow.zoomInPage(_:)), "=")
        plain.isHidden = true
        plain.allowsKeyEquivalentWhenHidden = true
        add(view, "Zoom uit", #selector(BrowserWindow.zoomOutPage(_:)), "-")
        add(view, "Ware grootte", #selector(BrowserWindow.zoomResetPage(_:)), "0")
        view.addItem(.separator())
        add(view, "Mobiele weergave", #selector(BrowserWindow.toggleMobile(_:)), "m", [.command, .shift])
        view.addItem(.separator())
        add(view, "Toon webinspecteur", #selector(BrowserWindow.toggleInspector(_:)), "i", [.command, .option])
        add(view, "Toon JavaScript-console", #selector(BrowserWindow.showConsole(_:)), "c", [.command, .option])
        view.addItem(.separator())
        add(view, "Volledig scherm", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        submenu(main, view)

        historyMenu.delegate = self
        submenu(main, historyMenu)
        bookmarkMenu.delegate = self
        submenu(main, bookmarkMenu)
        engineMenu.delegate = self
        sitesMenu.delegate = self
        // Vooraf vullen, zodat de sneltoetsen meteen werken.
        [historyMenu, bookmarkMenu, engineMenu].forEach { menuNeedsUpdate($0) }

        let tabMenu = NSMenu(title: "Tabblad")
        add(tabMenu, "Zet tabblad vast", #selector(BrowserWindow.togglePin(_:)), "d", [.command, .shift])
        add(tabMenu, "Volgend tabblad", #selector(BrowserWindow.nextTab(_:)), "\t", .control)
        add(tabMenu, "Vorig tabblad", #selector(BrowserWindow.previousTab(_:)), "\u{19}", [.control, .shift])
        for (key, action) in [("]", #selector(BrowserWindow.nextTab(_:))), ("[", #selector(BrowserWindow.previousTab(_:)))] {
            let item = add(tabMenu, "Wissel van tabblad", action, key, [.command, .shift])
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        add(tabMenu, "Demp tabblad", #selector(BrowserWindow.toggleMute(_:)), "m", [.command, .control])
        tabMenu.addItem(.separator())
        for number in 1...9 {
            let title = number == 9 ? "Laatste tabblad" : "Tabblad \(number)"
            add(tabMenu, title, #selector(selectTabNumber(_:)), String(number), target: self).tag = number
        }
        submenu(main, tabMenu)

        let windowMenu = NSMenu(title: "Venster")
        add(windowMenu, "Minimaliseer", #selector(NSWindow.performMiniaturize(_:)), "m")
        submenu(main, windowMenu)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleTiles(_:)): item.state = Store.shared.pinsAsTiles ? .on : .off
        case #selector(toggleAdBlocker(_:)): item.state = AdBlocker.shared.isEnabled ? .on : .off
        case #selector(togglePasswordClick(_:)): item.state = Passwords.opensOnClick ? .on : .off
        case #selector(toggleControl(_:)): item.state = ClaudeControl.shared.isEnabled ? .on : .off
        case #selector(makeDefaultBrowser(_:)):
            let isDefault = isDefaultBrowser
            item.title = isDefault ? "Dune is je standaardbrowser" : "Maak Dune je standaardbrowser…"
            item.state = isDefault ? .on : .off
            return !isDefault
        case #selector(toggleSuggestions(_:)): item.state = Store.shared.asksEngine ? .on : .off
        case #selector(toggleSafariBookmarks(_:)): item.state = Store.shared.showsSafariBookmarks ? .on : .off
        case #selector(toggleSleep(_:)): item.state = Store.shared.sleepsTabs ? .on : .off
        case #selector(reopenTab(_:)): return !closedURLs.isEmpty
        default: break
        }
        return true
    }
}

extension AppDelegate: NSMenuDelegate {
    private func addPages(_ pages: [SavedPage], to menu: NSMenu) {
        for page in pages {
            let name = page.title.isEmpty ? page.url : page.title
            let item = add(menu, name.count > 60 ? String(name.prefix(59)) + "…" : name, #selector(openSavedPage(_:)), target: self)
            item.representedObject = page.url
            item.toolTip = page.url
            if let icon = IconStore.shared.cached(for: URL(string: page.url))?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
        }
    }

    /// Submappen vult Dune pas als je ze opent, zodat duizenden bladwijzers het menu niet traag maken.
    private func fill(_ menu: NSMenu, folder: String) {
        let library = Store.shared.library
        for path in library.subfolders(of: folder) {
            let sub = FolderMenu(title: BookmarkLibrary.name(path))
            sub.path = path
            sub.delegate = folderFiller
            submenu(menu, sub)
        }
        let pages = library.pages(in: folder)
        addPages(Array(pages.prefix(200)), to: menu)
        if pages.count > 200 { add(menu, "Nog \(pages.count - 200) in Beheer bladwijzers", #selector(showBookmarks(_:)), target: self) }
    }

    fileprivate func fillFolder(_ menu: FolderMenu) {
        menu.removeAllItems()
        fill(menu, folder: menu.path)
        if menu.items.isEmpty { add(menu, "Leeg", nil) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === engineMenu {
            for engine in SearchEngine.allCases {
                add(menu, engine.rawValue, #selector(chooseEngine(_:)), target: self).state = engine == Store.shared.engine ? .on : .off
            }
        } else if menu === bookmarkMenu {
            add(menu, "Voeg bladwijzer toe", #selector(BrowserWindow.toggleBookmark(_:)), "d")
            add(menu, "Beheer bladwijzers", #selector(showBookmarks(_:)), "b", [.command, .option], target: self)
            add(menu, "Toon Safari-bladwijzers op de startpagina", #selector(toggleSafariBookmarks(_:)), target: self)
            menu.addItem(.separator())
            fill(menu, folder: "")
        } else if menu === historyMenu {
            add(menu, "Vorige pagina", #selector(BrowserWindow.goBackPage(_:)), "[")
            add(menu, "Volgende pagina", #selector(BrowserWindow.goForwardPage(_:)), "]")
            add(menu, "Toon alle geschiedenis", #selector(showHistory(_:)), "y", target: self)
            menu.addItem(.separator())
            addPages(Array(Store.shared.history.prefix(30)), to: menu)
        } else if menu === sitesMenu {
            let list = SiteRights.overview()
            if list.isEmpty { add(menu, "Nog geen", nil) }
            for item in list.prefix(60) {
                let entry = add(menu, "Wis \(item.site): \(item.text)", #selector(resetSite(_:)), target: self)
                entry.representedObject = item.site
            }
        }
    }
}

final class FolderMenu: NSMenu { var path = "" }

@MainActor
private final class FolderFiller: NSObject, NSMenuDelegate {
    private unowned let app: AppDelegate
    init(app: AppDelegate) { self.app = app }

    func menuNeedsUpdate(_ menu: NSMenu) { if let menu = menu as? FolderMenu { app.fillFolder(menu) } }

    /// In deze submenu's staan geen sneltoetsen, dus macOS hoeft ze daar niet voor op te bouwen.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                              action: UnsafeMutablePointer<Selector?>) -> Bool { false }
}
