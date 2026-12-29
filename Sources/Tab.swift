// Eén tabblad. De WebKit-weergave wordt pas gemaakt als je het tabblad opent.
import AppKit
import Combine
import WebKit

@MainActor
final class Tab: NSObject {
    private static var count = 0
    /// Vast nummer waarmee Claude een tabblad aanwijst.
    let number: Int
    unowned let window: BrowserWindow
    let isPrivate: Bool
    /// Het Claude-paneel gebruikt dezelfde code als een tabblad, maar staat niet in de lijst.
    let isPanel: Bool
    var isPinned = false
    private(set) var webView: WKWebView?
    /// Eigen vak per tabblad. WebKit zet hier ook de webinspecteur in, die zo met het tabblad meegaat.
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
    private(set) var icon: NSImage?

    private var savedURL: URL?
    private var savedTitle: String
    private var failedURL: URL?
    private var showsOwnPage = false
    private var isExtensionPage = false
    private var watchers: Set<AnyCancellable> = []

    private enum Warning { case insecure(URL), fake(URL, real: String) }
    private var warning: Warning?
    private var upgradedFrom: URL?
    private var upgradedAt: [String: Date] = [:]
    /// Keuzes gelden tot je Dune sluit.
    private static var insecureAllowed: Set<String> = []
    private static var fakeAllowed: Set<String> = []
    private var blocksAds: Bool?
    private var appliedLists: [WKContentRuleList] = []
    var isBlocking: Bool { blocksAds ?? false }
    private(set) var isMobile = false
    private(set) var hasLogin = false

    init(window: BrowserWindow, url: URL?, title: String = "", isPanel: Bool = false) {
        self.window = window
        Self.count += 1
        number = Self.count
        isPrivate = window.isPrivate
        self.isPanel = isPanel
        savedURL = url
        savedTitle = title
        super.init()
        icon = IconStore.shared.cached(for: url)
    }

    // MARK: Gegevens

    /// Het adres van de site, of nil op de startpagina.
    var pageURL: URL? {
        if let failedURL { return failedURL }
        guard let url = webView?.url ?? savedURL, url.scheme != "about", !Today.isToday(url) else { return nil }
        return url
    }

    var title: String {
        if showsOwnPage && failedURL == nil || pageURL == nil { return isPrivate ? "Privé" : "Vandaag" }
        let live = webView?.title ?? ""
        if !live.isEmpty { return live }
        return savedTitle.isEmpty ? (pageURL?.host ?? "Nieuw tabblad") : savedTitle
    }

    var isLoading: Bool { (webView?.isLoading ?? false) && !showsOwnPage }

    // MARK: Weergave

    @discardableResult
    func open() -> WKWebView {
        if let webView { return webView }
        let view = attach(makeConfiguration())
        if let savedURL { load(savedURL) } else { showStartPage() }
        return view
    }

    func adopt(_ configuration: WKWebViewConfiguration, loading url: URL? = nil, isExtensionPage: Bool = false) -> WKWebView {
        self.isExtensionPage = isExtensionPage
        if !isExtensionPage { configuration.userContentController = makeContentController() }
        let view = attach(configuration)
        if let url { view.load(URLRequest(url: url)) }
        return view
    }

    private func makeContentController() -> WKUserContentController {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Passwords.watch, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.add(LoginWatcher(tab: self), contentWorld: .defaultClient, name: "duneLogin")
        if !isPanel {
            controller.addUserScript(WKUserScript(source: AdGaps.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            controller.addScriptMessageHandler(AdGapHandler(tab: self), contentWorld: .defaultClient, name: "duneAds")
        }
        if !isPrivate {
            controller.addUserScript(Today.script)
            controller.addScriptMessageHandler(Today.shared, contentWorld: .page, name: "dune")
        }
        return controller
    }

    private func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = makeContentController()
        if let store = window.privateStore {
            configuration.websiteDataStore = store
        } else if !isPanel {
            configuration.webExtensionController = ExtensionManager.shared.controller
        }
        configuration.applicationNameForUserAgent = "Version/18.6 Safari/605.1.15"
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        return configuration
    }

    private func attach(_ configuration: WKWebViewConfiguration) -> WKWebView {
        Inspector.allow(in: configuration)
        let view = WKWebView(frame: host.bounds, configuration: configuration)
        view.autoresizingMask = [.width, .height]
        host.addSubview(view)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        view.isInspectable = true
        webView = view
        if isMobile { layoutWidth() }
        updateBlocking(for: savedURL?.host)

        Publishers.MergeMany([
            view.publisher(for: \.title).map { _ in () }.eraseToAnyPublisher(),
            view.publisher(for: \.url).map { _ in () }.eraseToAnyPublisher(),
            view.publisher(for: \.isLoading).map { _ in () }.eraseToAnyPublisher(),
            view.publisher(for: \.estimatedProgress).map { _ in () }.eraseToAnyPublisher(),
            view.publisher(for: \.canGoBack).map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.changed() }
        .store(in: &watchers)
        return view
    }

    private func changed() {
        window.tabChanged(self)
        if !isPrivate, !isPanel { ExtensionManager.shared.controller.didChangeTabProperties([.title, .URL, .loading], for: self) }
    }

    /// Gooit de weergave weg maar houdt het tabblad, bijvoorbeeld bij een vastgezette tab die je sluit.
    func close(keep: Bool = false) {
        if keep { savedURL = pageURL; savedTitle = title }
        watchers.removeAll()
        guard let view = webView else { return }
        Inspector.close(view)
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        if !isExtensionPage { view.configuration.userContentController.removeAllScriptMessageHandlers() }
        view.removeFromSuperview()
        host.removeFromSuperview()
        webView = nil
        blocksAds = nil
        appliedLists = []
        showsOwnPage = false
        failedURL = nil
    }

    func loginFieldClicked() {
        if Passwords.opensOnClick { window.openPasswords(for: self) }
    }

    func loginFieldFound(_ found: Bool) {
        hasLogin = found
        window.tabChanged(self)
    }

    /// Zet de adblocker aan of uit voor de site die gaat laden.
    func updateBlocking(for host: String?) {
        guard let webView, !isExtensionPage else { return }
        let wanted = AdBlocker.shared.blocks(on: host)
        guard blocksAds != wanted else { return }
        blocksAds = wanted
        let controller = webView.configuration.userContentController
        // Alleen onze eigen lijsten weghalen: extensies kunnen hier ook regels hebben staan.
        appliedLists.forEach { controller.remove($0) }
        appliedLists = wanted ? AdBlocker.shared.lists : []
        appliedLists.forEach { controller.add($0) }
    }

    func blockingChanged() {
        blocksAds = nil
        updateBlocking(for: pageURL?.host)
    }

    // MARK: Laden

    func load(_ url: URL) {
        failedURL = nil
        showsOwnPage = false
        savedURL = url
        guard let webView else { return }
        icon = IconStore.shared.cached(for: url)
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
        window.tabChanged(self)
    }

    func showStartPage() {
        failedURL = nil
        savedURL = nil
        icon = nil
        guard let webView else { return }
        if isPrivate {
            showsOwnPage = true
            webView.loadHTMLString(Pages.start(bookmarks: [], recent: [], isPrivate: true), baseURL: nil)
        } else {
            showsOwnPage = false
            webView.load(URLRequest(url: Today.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5))
        }
    }

    func reload(fromOrigin: Bool = false) {
        guard let webView else { open(); return }
        if let failedURL { load(failedURL) } else if pageURL == nil { showStartPage() }
        else if fromOrigin { _ = webView.reloadFromOrigin() } else { _ = webView.reload() }
    }

    private func showError(_ error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        // 102 en 204: omgezet in een download of ander programma, geen echte fout.
        if error.domain == "WebKitErrorDomain" && (error.code == 102 || error.code == 204) { return }
        let failing = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView?.url
        if Today.isToday(failing) { return todayUnavailable() }
        if let original = upgradedFrom, failing?.host == original.host {
            upgradedFrom = nil
            return show(.insecure(original))
        }
        let blocked = error.domain == "WebKitErrorDomain" && error.code == 104
        showMessage(failing, blocked ? "De adblocker houdt deze pagina tegen. Met het schild in de zoekbalk zet je hem uit voor deze site."
                                     : error.localizedDescription)
    }

    private func showMessage(_ url: URL?, _ message: String) {
        failedURL = url
        showsOwnPage = true
        webView?.loadHTMLString(Pages.error(address: url?.absoluteString ?? "", message: message), baseURL: nil)
    }

    // MARK: Waarschuwingen

    /// Kijkt of een adres veilig genoeg is. Geeft terug wat er in plaats van het laden moet gebeuren.
    private func objection(to url: URL, method: String?) -> (() -> Void)? {
        guard !isExtensionPage, !isPanel, let host = url.host?.lowercased(), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        if !Self.fakeAllowed.contains(host),
           let real = Safety.imitates(host, bookmarks: Store.shared.bookmarks.compactMap { URL(string: $0.url)?.host }) {
            return { [weak self] in self?.show(.fake(url, real: real)) }
        }
        guard url.scheme?.lowercased() == "http", method ?? "GET" == "GET", !Safety.isPrivate(host), !Self.insecureAllowed.contains(host) else { return nil }
        // Stuurt de site ons net na https weer terug naar http, dan heeft opnieuw proberen geen zin.
        let justTried = upgradedAt[host].map { Date().timeIntervalSince($0) < 15 } ?? false
        guard !justTried, let secure = Safety.secure(url) else { return { [weak self] in self?.show(.insecure(url)) } }
        upgradedAt[host] = Date()
        return { [weak self] in
            guard let self else { return }
            self.upgradedFrom = url
            self.savedURL = secure
            self.webView?.load(URLRequest(url: secure, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 10))
        }
    }

    private func show(_ warning: Warning) {
        self.warning = warning
        showsOwnPage = true
        let html: String
        switch warning {
        case .insecure(let url):
            failedURL = url
            html = Pages.warning(title: "Deze verbinding is niet beveiligd",
                                 text: "Deze site werkt niet met https. Anderen op je netwerk kunnen meelezen of de pagina aanpassen. Vul hier geen wachtwoorden of betaalgegevens in.",
                                 address: url.absoluteString, buttons: [("Ga terug", "terug"), ("Toch openen", "doorgaan")])
        case .fake(let url, let real):
            failedURL = url
            html = Pages.warning(title: "Dit is waarschijnlijk niet \(real)",
                                 text: "Het adres lijkt op dat van \(real), maar is van een andere site. Oplichters doen dit om wachtwoorden en geld te stelen.",
                                 address: url.host.map { host in
                                     let seen = host.split(separator: ".").map { Safety.unicode(String($0)) }.joined(separator: ".")
                                     return seen == host ? host : "\(seen) (\(host))"
                                 } ?? "",
                                 buttons: [("Ga naar \(real)", "echt"), ("Ga terug", "terug"), ("Ik vertrouw deze site", "doorgaan")])
        }
        webView?.loadHTMLString(html, baseURL: nil)
        window.tabChanged(self)
    }

    private func answer(_ choice: String) {
        guard let warning else { return }
        self.warning = nil
        switch (warning, choice) {
        case (.insecure(let url), "doorgaan"):
            if let host = url.host?.lowercased() { Self.insecureAllowed.insert(host) }
            load(url)
        case (.fake(let url, _), "doorgaan"):
            if let host = url.host?.lowercased() { Self.fakeAllowed.insert(host) }
            load(url)
        case (.fake(_, let real), "echt"):
            if let url = URL(string: "https://www.\(real)/") { load(url) }
        default: showStartPage()
        }
    }

    private func todayUnavailable() {
        showsOwnPage = true
        let store = Store.shared
        webView?.loadHTMLString(Pages.start(bookmarks: store.bookmarks, recent: Array(store.history.prefix(9)), isPrivate: false), baseURL: nil)
        Task { [weak self] in
            guard await Today.shared.wake(), let self, self.showsOwnPage, self.pageURL == nil else { return }
            self.showStartPage()
        }
    }

    private func layoutWidth() {
        guard let webView else { return }
        let bounds = host.bounds
        if isMobile {
            webView.frame = NSRect(x: ((bounds.width - 390) / 2).rounded(), y: 0, width: 390, height: bounds.height)
            webView.autoresizingMask = [.height, .minXMargin, .maxXMargin]
        } else {
            webView.frame = bounds
            webView.autoresizingMask = [.width, .height]
        }
    }

    /// Toont de site op telefoonbreedte en meldt zich als iPhone.
    func toggleMobile() {
        isMobile.toggle()
        if let webView { Inspector.close(webView) } // Die bepaalt anders zelf de breedte.
        layoutWidth()
        webView?.customUserAgent = isMobile
            ? "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"
            : nil
        if pageURL != nil { reload() }
    }
}

// MARK: Navigatie

extension Tab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "dune" {
            // Alleen onze eigen waarschuwingspagina mag deze knoppen gebruiken.
            if showsOwnPage, warning != nil, navigationAction.navigationType == .linkActivated {
                let choice = url.host ?? ""
                DispatchQueue.main.async { [weak self] in self?.answer(choice) }
            }
            return .cancel
        }
        let known = ["http", "https", "about", "blob", "data", "file", "javascript"]
        if !known.contains(scheme) && ExtensionManager.shared.controller.extensionContext(for: url) == nil {
            await openExternally(url)
            return .cancel
        }
        if navigationAction.shouldPerformDownload { return .download }
        if navigationAction.navigationType == .linkActivated, navigationAction.modifierFlags.contains(.command) {
            window.addTab(url, select: navigationAction.modifierFlags.contains(.shift), after: self)
            return .cancel
        }
        if navigationAction.targetFrame?.isMainFrame == true {
            if let instead = objection(to: url, method: navigationAction.request.httpMethod) {
                DispatchQueue.main.async(execute: instead)
                return .cancel
            }
            updateBlocking(for: url.host)
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = Downloads.shared
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = Downloads.shared
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hasLogin = false
        if let url = webView.url, url.scheme != "about" {
            failedURL = nil
            showsOwnPage = false
            warning = nil
            upgradedFrom = nil
            icon = Today.isToday(url) ? nil : IconStore.shared.cached(for: url)
        }
        window.tabChanged(self)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        window.tabChanged(self)
        guard !showsOwnPage, let url = webView.url, ["http", "https"].contains(url.scheme ?? ""), !Today.isToday(url), !isPanel else { return }
        if !isPrivate { Store.shared.recordVisit(title: webView.title ?? "", url: url.absoluteString) }
        Task { [weak self] in
            guard let self, let image = await IconStore.shared.fetch(from: webView, isPrivate: self.isPrivate),
                  webView.url?.host == url.host else { return }
            self.icon = image
            self.window.tabChanged(self)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { showError(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { window.tabChanged(self) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        showMessage(webView.url, "De pagina is onverwacht gestopt.")
    }

    /// Inlogvenster voor sites met een wachtwoord op de server, zoals testomgevingen.
    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        let methods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest]
        guard methods.contains(space.authenticationMethod), let host = window.window else { return (.performDefaultHandling, nil) }

        let user = NSTextField(frame: NSRect(x: 0, y: 32, width: 260, height: 24))
        user.placeholderString = "Gebruikersnaam"
        let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        password.placeholderString = "Wachtwoord"
        user.nextKeyView = password
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        box.addSubview(user)
        box.addSubview(password)

        let alert = NSAlert()
        alert.messageText = "Log in bij \(space.host)"
        alert.informativeText = challenge.previousFailureCount > 0 ? "De gegevens klopten niet. Probeer het opnieuw."
            : (space.receivesCredentialSecurely ? "Deze site vraagt om een wachtwoord." : "Let op: deze verbinding is niet versleuteld.")
        alert.accessoryView = box
        alert.addButton(withTitle: "Log in")
        alert.addButton(withTitle: "Annuleer")
        alert.window.initialFirstResponder = user
        guard await alert.beginSheetModal(for: host) == .alertFirstButtonReturn else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(user: user.stringValue, password: password.stringValue, persistence: .forSession))
    }

    private func openExternally(_ url: URL) async {
        guard let host = window.window, NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Een ander programma openen?"
        alert.informativeText = "Deze pagina wil een link openen buiten Dune: \(url.absoluteString.prefix(200))"
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Annuleer")
        if await alert.beginSheetModal(for: host) == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
    }
}

// MARK: Vensters en meldingen van sites

extension Tab: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        window.addPopup(configuration, from: self)
    }

    func webViewDidClose(_ webView: WKWebView) { window.close(self) }

    private func siteAlert(_ message: String, _ frame: WKFrameInfo) -> NSAlert {
        let alert = NSAlert()
        let host = frame.securityOrigin.host
        alert.messageText = host.isEmpty ? "Melding van deze pagina" : "Melding van \(host)"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        return alert
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        guard let host = window.window else { return }
        _ = await siteAlert(message, frame).beginSheetModal(for: host)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard let host = window.window else { return false }
        let alert = siteAlert(message, frame)
        alert.addButton(withTitle: "Annuleer")
        return await alert.beginSheetModal(for: host) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard let host = window.window else { return nil }
        let alert = siteAlert(prompt, frame)
        alert.addButton(withTitle: "Annuleer")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return await alert.beginSheetModal(for: host) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        guard let host = window.window else { return nil }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        return await panel.beginSheetModal(for: host) == .OK ? panel.urls : nil
    }
}

// MARK: Wat extensies van een tabblad mogen weten

extension Tab: WKWebExtensionTab {
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { window.tabs.firstIndex { $0 === self } ?? 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func title(for context: WKWebExtensionContext) -> String? { title }
    func url(for context: WKWebExtensionContext) -> URL? { pageURL }
    func isPinned(for context: WKWebExtensionContext) -> Bool { isPinned }
    func isSelected(for context: WKWebExtensionContext) -> Bool { window.active === self }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !isLoading }
    func activate(for context: WKWebExtensionContext) async throws { window.select(self) }
    func close(for context: WKWebExtensionContext) async throws { window.close(self) }
    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws { load(url) }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws { reload(fromOrigin: fromOrigin) }
}
