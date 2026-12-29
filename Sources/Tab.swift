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
    /// Het adres dat echt in beeld staat. WebKit noemt tijdens het laden al het volgende adres, en dat mag de zoekbalk niet geloven.
    private var committed: URL?
    private var hasCommitted = false
    private var isMovingOn = false
    private var wasSecure = false
    /// Adres dat je zelf hebt gevraagd en dat nog laadt.
    private(set) var requested: URL?

    /// Een pagina van Dune zelf: startpagina, foutmelding of waarschuwing.
    private struct OwnPage {
        enum Kind { case start, access, error, insecure, fake(real: String) }
        var kind: Kind
        var url: URL?
        /// Alleen knoppen met dit eenmalige getal werken.
        var code = UUID().uuidString.lowercased()
    }
    private var own: OwnPage?
    private var nextOwn: (page: OwnPage, navigation: WKNavigation?)?
    private var lastSite: URL?
    private var showsOwnPage: Bool { own != nil }
    private var failedURL: URL? { own?.url }

    /// Het tabblad waarin je de toegang van Claude regelt. Heeft een eigen weergave waar geen website in kan laden.
    private(set) var isAccessPage: Bool
    weak var opener: Tab?
    var lastActive = Date()
    private var sleepState: Any?
    private(set) var isPlaying = false
    private(set) var isMuted = false
    /// Tijdens een stap van Claude: mag de tab naar dit adres?
    var mayVisit: ((URL) -> Bool)?
    private var isExtensionPage = false
    private var watchers: Set<AnyCancellable> = []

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

    init(window: BrowserWindow, url: URL?, title: String = "", isPanel: Bool = false, isAccessPage: Bool = false) {
        self.isAccessPage = isAccessPage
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
        if showsOwnPage { return failedURL }
        guard let url = hasCommitted ? committed : savedURL, url.scheme != "about", !Today.isToday(url) else { return nil }
        return url
    }

    /// Wat de zoekbalk toont: wat je net hebt gevraagd, anders wat er staat.
    var barURL: URL? { requested ?? pageURL }

    /// Alleen waar als de pagina die je ziet versleuteld is.
    var isSecure: Bool { requested == nil && !showsOwnPage && committed?.scheme == "https" && wasSecure }

    /// Een lege pagina die een andere site heeft geopend en zelf kan vullen.
    private var isForeignBlank: Bool { hasCommitted && !showsOwnPage && committed == nil && opener != nil }

    var title: String {
        if isAccessPage { return "Toegang van Claude" }
        if isForeignBlank || (!hasCommitted && savedURL == nil && opener != nil) { return "Lege pagina" }
        if pageURL == nil { return isPrivate ? "Privé" : "Vandaag" }
        if showsOwnPage { return pageURL?.host ?? "Pagina niet geladen" }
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
        if let state = sleepState, let savedURL {
            // Terug uit de slaapstand, met de vorige en volgende pagina's erbij.
            sleepState = nil
            view.interactionState = state
            if view.url == nil && !view.isLoading { load(savedURL) }
        } else if let savedURL { load(savedURL) } else { showStartPage() }
        if isMuted { _ = PageAudio.setMuted(true, view) }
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
        if isAccessPage {
            controller.addScriptMessageHandler(ClaudeAccessHandler(), contentWorld: .page, name: "access")
            return controller
        }
        // In elk frame, want inlogvensters staan vaak in een ingesloten pagina.
        controller.addUserScript(WKUserScript(source: Passwords.noPasskeys, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        controller.addUserScript(WKUserScript(source: Passwords.watch, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.add(LoginWatcher(tab: self), contentWorld: .defaultClient, name: "duneLogin")
        // Onthoudt dat je iets typte, zodat een tabblad met een half bericht niet gaat slapen.
        controller.addUserScript(WKUserScript(source: "addEventListener('input', (e) => { if (e.isTrusted && !(e.composedPath()[0].type === 'search')) window.__duneTyped = true; }, true);",
                                              injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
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
        } else if !isPanel, !isAccessPage {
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
        // Een site mag zijn adres aanpassen zonder te laden, maar alleen binnen dezelfde site.
        if let url = webView?.url, let committed, !isMovingOn, !showsOwnPage, Safety.sameOrigin(url, committed) { self.committed = url }
        if !isMovingOn, let webView { wasSecure = webView.hasOnlySecureContent }
        window.tabChanged(self)
        if !isPrivate, !isPanel { ExtensionManager.shared.controller.didChangeTabProperties([.title, .URL, .loading], for: self) }
    }

    /// Gooit de weergave weg maar houdt het tabblad, bijvoorbeeld bij een vastgezette tab die je sluit.
    func close(keep: Bool = false) {
        if keep { savedURL = pageURL; savedTitle = title }
        if !keep { sleepState = nil }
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
        own = nil
        nextOwn = nil
        committed = nil
        hasCommitted = false
        isMovingOn = false
        requested = nil
        isPlaying = false
        hasLogin = false
    }

    func loginFieldClicked() {
        // Op een onbeveiligde of verdachte site opent Wachtwoorden niet vanzelf.
        guard Passwords.opensOnClick, let url = pageURL, let host = url.host?.lowercased(), !Self.fakeAllowed.contains(host),
              url.scheme == "https" || Safety.isPrivate(host) else { return }
        window.openPasswords(for: self)
    }

    // MARK: Geluid en slapen

    func updateSound() {
        let now = webView.map(PageAudio.isPlaying) ?? false
        guard now != isPlaying else { return }
        isPlaying = now
        window.tabChanged(self)
    }

    func toggleMute() {
        isMuted.toggle()
        if let webView, !PageAudio.setMuted(isMuted, webView) { isMuted = false }
        window.tabChanged(self)
    }

    var isAsleep: Bool { webView == nil && pageURL != nil }

    /// Geeft het geheugen van dit tabblad vrij, tenzij er iets loopt of je iets hebt ingevuld.
    func sleep() async -> Bool {
        guard let view = webView, window.active !== self, !isPinned, !isExtensionPage, !isPanel, !isMobile, !view.isLoading, let url = pageURL,
              ["http", "https"].contains(url.scheme ?? ""), !showsOwnPage, !window.isOpener(self), !isPlaying, !Inspector.isOpen(view),
              view.cameraCaptureState == .none, view.microphoneCaptureState == .none else { return false }
        guard await view.requestMediaPlaybackState() != .playing else { return false }
        let script = """
        if (document.fullscreenElement || window.__duneTyped) return true;
        for (const e of document.querySelectorAll('input,textarea')) {
          if (/^(hidden|submit|button|image|reset|search)$/.test(e.type)) continue;
          if (/^(checkbox|radio)$/.test(e.type) ? e.checked !== e.defaultChecked : e.value !== e.defaultValue) return true;
        }
        return false;
        """
        let busy = (try? await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)) as? Bool ?? true
        // Tijdens het wachten kan er iets zijn veranderd.
        guard !busy, webView === view, window.active !== self, !view.isLoading else { return false }
        let state = view.interactionState
        close(keep: true)
        sleepState = state
        window.tabChanged(self)
        return true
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

    /// Voor een adres zonder "https://" dat je zelf typte: lukt https niet, dan vraagt Dune of het zonder mag.
    func loadTyped(_ url: URL, _ text: String) {
        load(url)
        rememberTyped(url, text)
    }

    func rememberTyped(_ url: URL, _ text: String) {
        guard webView != nil, url.scheme == "https", !text.lowercased().contains("://"), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        parts.scheme = "http"
        upgradedFrom = parts.url
    }

    func load(_ url: URL) {
        upgradedFrom = nil
        if isExtensionPage || isAccessPage, webView != nil, ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") {
            // Een pagina van een extensie heeft een eigen weergave, die geen gewone sites kan openen.
            close(keep: true)
            isExtensionPage = false
            isAccessPage = false
            savedURL = url
            if window.active === self { window.select(self) }
            return
        }
        savedURL = url
        sleepState = nil
        guard let webView else { return }
        requested = url
        icon = IconStore.shared.cached(for: url)
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            requested = nil
        } else {
            webView.load(URLRequest(url: url))
        }
        window.tabChanged(self)
    }

    func showStartPage() {
        requested = nil
        savedURL = nil
        icon = nil
        guard let webView else { return }
        if isAccessPage {
            showOwn(OwnPage(kind: .access), ClaudeAccessPage.html)
        } else if isPrivate {
            showOwn(OwnPage(kind: .start), Pages.start(bookmarks: [], recent: [], isPrivate: true))
        } else {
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
        let failing = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? requested ?? pageURL
        if Today.isToday(failing) { return todayUnavailable() }
        if let original = upgradedFrom, failing?.host == original.host {
            upgradedFrom = nil
            // Alleen als https zelf niet lukt. Geen internet of een onbekende site is een ander probleem.
            let elsewhere = [NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost]
            if error.domain != NSURLErrorDomain || !elsewhere.contains(error.code) { return showInsecure(original) }
        }
        let blocked = error.domain == "WebKitErrorDomain" && error.code == 104
        showMessage(failing, blocked ? "De adblocker houdt deze pagina tegen." : error.localizedDescription, blocked: blocked)
    }

    private func showMessage(_ url: URL?, _ message: String, blocked: Bool = false) {
        let page = OwnPage(kind: .error, url: url)
        let first = blocked ? ("Zet de adblocker uit voor deze site", "deblokkeer") : ("Probeer opnieuw", "opnieuw")
        showOwn(page, Pages.warning(title: "Deze pagina laadt niet", text: message, address: url?.absoluteString ?? "",
                                    buttons: [first, (backLabel, "terug")], code: page.code))
    }

    /// Toont een pagina van Dune. Die telt pas als zodanig wanneer precies deze pagina in beeld komt.
    private func showOwn(_ page: OwnPage, _ html: String) {
        requested = nil
        nextOwn = (page, webView?.loadHTMLString(html, baseURL: nil))
        window.tabChanged(self)
    }

    private var backLabel: String { lastSite != nil ? "Ga terug" : (opener != nil ? "Sluit tabblad" : "Naar startpagina") }

    private func goBackFromOwnPage() {
        if let lastSite { load(lastSite) } else if opener != nil { window.close(self) } else { showStartPage() }
    }

    // MARK: Waarschuwingen

    /// Kijkt of een adres veilig genoeg is. Geeft terug wat er in plaats van het laden moet gebeuren.
    private func objection(to url: URL, method: String?) -> (() -> Void)? {
        guard !isExtensionPage, !isPanel, let host = url.host?.lowercased(), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        if !Self.fakeAllowed.contains(host),
           let real = Safety.imitates(host, bookmarks: Store.shared.bookmarkHosts) {
            return { [weak self] in self?.showFake(url, real: real) }
        }
        guard url.scheme?.lowercased() == "http", method ?? "GET" == "GET", !Safety.isPrivate(host), !Self.insecureAllowed.contains(host) else { return nil }
        // Stuurt de site ons net na https weer terug naar http, dan heeft opnieuw proberen geen zin.
        let justTried = upgradedAt[host].map { Date().timeIntervalSince($0) < 15 } ?? false
        guard !justTried, let secure = Safety.secure(url) else { return { [weak self] in self?.showInsecure(url) } }
        upgradedAt[host] = Date()
        return { [weak self] in
            guard let self else { return }
            self.upgradedFrom = url
            self.savedURL = secure
            if self.requested != nil || !self.hasCommitted { self.requested = secure }
            self.webView?.load(URLRequest(url: secure, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 10))
        }
    }

    private func showInsecure(_ url: URL) {
        let page = OwnPage(kind: .insecure, url: url)
        showOwn(page, Pages.warning(title: "Deze verbinding is niet beveiligd",
                                    text: "Deze site werkt niet met https. Anderen op je netwerk kunnen meelezen of de pagina aanpassen. Vul hier geen wachtwoorden of betaalgegevens in.",
                                    address: url.absoluteString, buttons: [(backLabel, "terug"), ("Toch openen", "doorgaan")], code: page.code))
    }

    private func showFake(_ url: URL, real: String) {
        let page = OwnPage(kind: .fake(real: real), url: url)
        var shown = ""
        if let host = url.host {
            let seen = host.split(separator: ".").map { Safety.unicode(String($0)) }.joined(separator: ".")
            shown = seen == host ? host : "\(seen) (\(host))"
        }
        showOwn(page, Pages.warning(title: "Dit is waarschijnlijk niet \(real)",
                                    text: "Het adres lijkt op dat van \(real), maar is van een andere site. Oplichters doen dit om wachtwoorden en geld te stelen.",
                                    address: shown, buttons: [("Ga naar \(real)", "echt"), (backLabel, "terug"), ("Ik vertrouw deze site", "doorgaan")], code: page.code))
    }

    private func answer(_ choice: String, _ code: String) {
        guard let own, own.code == code else { return }
        let host = own.url?.host?.lowercased()
        switch (own.kind, choice) {
        case (.insecure, "doorgaan"):
            if let host { Self.insecureAllowed.insert(host) }
            if let url = own.url { load(url) }
        case (.fake, "doorgaan"):
            if let host { Self.fakeAllowed.insert(host) }
            if let url = own.url { load(url) }
        case (.fake(let real), "echt"): if let url = URL(string: "https://www.\(real)/") { load(url) }
        case (.error, "opnieuw"): if let url = own.url { load(url) } else { goBackFromOwnPage() }
        case (.error, "deblokkeer"):
            if let host, AdBlocker.shared.blocks(on: host) { AdBlocker.shared.toggle(host: host, isPrivate: isPrivate) }
            if let url = own.url { load(url) }
        default: goBackFromOwnPage()
        }
    }

    private func todayUnavailable() {
        let store = Store.shared
        func show(_ state: Pages.TodayState) {
            showOwn(OwnPage(kind: .start), Pages.start(bookmarks: store.bookmarks, recent: Array(store.history.prefix(9)), isPrivate: false, today: state))
        }
        show(.starting)
        Task { [weak self] in
            let awake = await Today.shared.wake()
            // Intussen kan er iets anders in dit tabblad staan.
            guard let self, self.requested == nil, self.pageURL == nil, case .start? = self.own?.kind else { return }
            if awake { self.showStartPage() } else { show(.missing) }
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
            // Alleen onze eigen pagina kent het eenmalige getal in deze knoppen.
            if showsOwnPage, navigationAction.navigationType == .linkActivated {
                let choice = url.host ?? "", code = url.lastPathComponent
                DispatchQueue.main.async { [weak self] in self?.answer(choice, code) }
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
        if isAccessPage, scheme != "about" { return .cancel }
        if isPanel, navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame != false, !ClaudePanel.isOwn(url) {
            // In het paneel staat geen adres, dus andere sites openen in een gewoon tabblad.
            window.addTab(url, select: true)
            return .cancel
        }
        if navigationAction.targetFrame?.isMainFrame == true {
            if let mayVisit, scheme == "http" || scheme == "https", !mayVisit(url) { return .cancel }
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

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { start(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { start(download) }

    private func start(_ download: WKDownload) {
        Downloads.shared.take(download, isPrivate: isPrivate)
        requested = nil
        isMovingOn = false
        window.tabChanged(self)
        // Een tabblad dat alleen voor de download openging, blijft anders leeg staan.
        if !hasCommitted, opener != nil { DispatchQueue.main.async { [weak self] in if let self { self.window.close(self) } } }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isMovingOn = true }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hasLogin = false
        isMovingOn = false
        hasCommitted = true
        requested = nil
        if let next = nextOwn, let mine = next.navigation, mine === navigation {
            own = next.page
            nextOwn = nil
            committed = nil
        } else {
            own = nil
            nextOwn = nil
            upgradedFrom = nil
            let url = webView.url
            committed = url?.scheme == "about" ? nil : url
            if let host = url?.host?.lowercased(), url?.scheme == "https" { upgradedAt[host] = nil }
            wasSecure = webView.hasOnlySecureContent
            if let url = committed {
                let today = Today.isToday(url)
                icon = today ? nil : IconStore.shared.cached(for: url)
                if !today, ["http", "https"].contains(url.scheme ?? "") { lastSite = url }
            } else { icon = nil }
        }
        window.tabChanged(self)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        window.tabChanged(self)
        guard !showsOwnPage, let url = webView.url, ["http", "https"].contains(url.scheme ?? ""), !Today.isToday(url), !isPanel else { return }
        if !isPrivate { Store.shared.recordVisit(title: webView.title ?? "", url: url.absoluteString) }
        Task { [weak self] in
            guard let isPrivate = self?.isPrivate, let image = await IconStore.shared.fetch(from: webView, isPrivate: isPrivate),
                  // Is het tabblad intussen gesloten, dan bestaat het venster misschien ook niet meer.
                  let self, self.webView === webView, webView.url?.host == url.host else { return }
            self.icon = image
            self.window.tabChanged(self)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isMovingOn = false
        let code = (error as NSError).code
        // Een nieuwe opdracht die de vorige afbreekt, houdt haar eigen adres in de balk.
        if code != NSURLErrorCancelled { requested = nil }
        showError(error)
        window.tabChanged(self)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { window.tabChanged(self) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        showMessage(pageURL, "De pagina is onverwacht gestopt.")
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

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision {
        let kinds: [SiteRights.Kind] = type == .camera ? [.camera] : type == .microphone ? [.microphone] : [.camera, .microphone]
        let site = origin.host.lowercased()
        guard !site.isEmpty, window.active === self || isPanel, let host = window.window else { return .deny }
        let known = isPrivate ? [] : kinds.map { SiteRights.choice($0, site) }
        if known.contains(.deny) { return .deny }
        if !known.isEmpty, known.allSatisfy({ $0 == .allow }) { return .grant }

        let alert = NSAlert()
        alert.messageText = "Mag \(site) je \(kinds.map { $0.name.lowercased() }.joined(separator: " en ")) gebruiken?"
        alert.informativeText = "Je kunt dit later wijzigen via het slotje in de zoekbalk."
        alert.addButton(withTitle: "Weiger")
        alert.addButton(withTitle: "Sta één keer toe")
        if !isPrivate { alert.addButton(withTitle: "Altijd op deze site") }
        switch await alert.beginSheetModal(for: host) {
        case .alertSecondButtonReturn: return .grant
        case .alertThirdButtonReturn:
            kinds.forEach { SiteRights.set(.allow, $0, site) }
            return .grant
        default: return .deny
        }
    }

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
    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") || ExtensionManager.shared.controller.extensionContext(for: url) != nil else {
            throw URLError(.unsupportedURL)
        }
        load(url)
    }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws { reload(fromOrigin: fromOrigin) }
}
