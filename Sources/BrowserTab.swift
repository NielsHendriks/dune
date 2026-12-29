// Eén tabblad: knoppenbalk, adresbalk, zoekbalk en de WebKit-weergave.
// macOS voegt de vensters zelf samen tot tabbladen.
import AppKit
import Combine
import WebKit

final class AddressField: NSTextField {
    override func mouseDown(with event: NSEvent) {
        let wasEditing = currentEditor() != nil
        super.mouseDown(with: event)
        if !wasEditing { currentEditor()?.selectAll(nil) }
    }
}

@MainActor
final class BrowserTab: NSWindowController {
    let webView: WKWebView
    let isPrivate: Bool
    private unowned let app: AppDelegate

    private let addressField = AddressField()
    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let reloadButton = NSButton()
    private let starButton = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let findBar = NSStackView()
    private let findField = NSSearchField()
    private let findResult = NSTextField(labelWithString: "")
    private let webContainer = NSView()

    private var watchers: Set<AnyCancellable> = []
    private var failedURL: URL?
    private var showsOwnPage = false
    private var isMobile = false
    private var previousTyped = ""
    private var statusCounter = 0

    init(app: AppDelegate, configuration: WKWebViewConfiguration, isPrivate: Bool) {
        self.app = app
        self.isPrivate = isPrivate
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 760), configuration: configuration)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)

        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: 520, height: 360)
        window.tabbingMode = .preferred
        window.tabbingIdentifier = isPrivate ? "duin-prive" : "duin"
        window.title = isPrivate ? "Privé" : "Nieuw tabblad"
        if isPrivate { window.appearance = NSAppearance(named: .darkAqua) }
        window.delegate = self

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        if #available(macOS 13.3, *) { webView.isInspectable = true }

        buildInterface(in: window)
        watchWebView()
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    // MARK: Opbouw

    private func setUp(_ button: NSButton, _ symbol: String, _ label: String, _ action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.toolTip = label
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    private func buildInterface(in window: NSWindow) {
        setUp(backButton, "chevron.left", "Vorige pagina", #selector(goBackPage(_:)))
        setUp(forwardButton, "chevron.right", "Volgende pagina", #selector(goForwardPage(_:)))
        setUp(reloadButton, "arrow.clockwise", "Opnieuw laden", #selector(reloadOrStop(_:)))
        setUp(starButton, "star", "Bladwijzer", #selector(toggleBookmark(_:)))
        let newTabButton = NSButton()
        setUp(newTabButton, "plus", "Nieuw tabblad", #selector(newWindowForTab(_:)))

        addressField.placeholderString = "Zoek of typ een adres"
        addressField.bezelStyle = .roundedBezel
        addressField.font = .systemFont(ofSize: 14)
        addressField.usesSingleLineMode = true
        addressField.cell?.isScrollable = true
        addressField.cell?.sendsActionOnEndEditing = false
        addressField.target = self
        addressField.action = #selector(openAddress(_:))
        addressField.delegate = self
        addressField.setContentHuggingPriority(.init(1), for: .horizontal)
        addressField.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.isHidden = true
        statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true

        let bar = NSStackView(views: [backButton, forwardButton, reloadButton, addressField, statusLabel, starButton, newTabButton])
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)

        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.controlSize = .small
        progress.isHidden = true

        findField.placeholderString = "Zoek op deze pagina"
        findField.target = self
        findField.action = #selector(findNext(_:))
        findField.sendsWholeSearchString = true
        findField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        findResult.textColor = .secondaryLabelColor
        let previous = NSButton(title: "Vorige", target: self, action: #selector(findPrevious(_:)))
        let next = NSButton(title: "Volgende", target: self, action: #selector(findNext(_:)))
        let done = NSButton(title: "Gereed", target: self, action: #selector(hideFind(_:)))
        for view in [findField, previous, next, findResult, done] as [NSView] { findBar.addArrangedSubview(view) }
        findBar.orientation = .horizontal
        findBar.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 6, right: 10)
        findBar.isHidden = true

        // WebKit verplaatst de weergave zelf bij volledig scherm en de webinspecteur,
        // daarom staat hij in een eigen vak met automatische afmetingen.
        webView.frame = webContainer.bounds
        webView.autoresizingMask = [.width, .height]
        webContainer.addSubview(webView)
        webContainer.setContentHuggingPriority(.init(1), for: .vertical)

        let root = NSStackView(views: [bar, findBar, progress, webContainer])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 0
        root.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 820))
        content.addSubview(root)
        window.contentView = content
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.widthAnchor.constraint(equalTo: root.widthAnchor),
            progress.widthAnchor.constraint(equalTo: root.widthAnchor),
            webContainer.widthAnchor.constraint(equalTo: root.widthAnchor),
        ])
    }

    private func watchWebView() {
        Publishers.MergeMany([
            webView.publisher(for: \.title).map { _ in () }.eraseToAnyPublisher(),
            webView.publisher(for: \.url).map { _ in () }.eraseToAnyPublisher(),
            webView.publisher(for: \.isLoading).map { _ in () }.eraseToAnyPublisher(),
            webView.publisher(for: \.estimatedProgress).map { _ in () }.eraseToAnyPublisher(),
            webView.publisher(for: \.canGoBack).map { _ in () }.eraseToAnyPublisher(),
            webView.publisher(for: \.canGoForward).map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.refresh() }
        .store(in: &watchers)
    }

    // MARK: Toestand

    /// Het adres van de site, of nil op de startpagina.
    var pageURL: URL? {
        if let failedURL { return failedURL }
        guard let url = webView.url, url.scheme != "about" else { return nil }
        return url
    }

    func refresh() {
        backButton.isEnabled = webView.canGoBack
        forwardButton.isEnabled = webView.canGoForward

        let loading = webView.isLoading && !showsOwnPage
        reloadButton.image = NSImage(systemSymbolName: loading ? "xmark" : "arrow.clockwise",
                                     accessibilityDescription: loading ? "Stop met laden" : "Opnieuw laden")
        reloadButton.toolTip = loading ? "Stop met laden" : "Opnieuw laden"
        progress.isHidden = !loading
        progress.doubleValue = webView.estimatedProgress

        let address = pageURL?.absoluteString ?? ""
        if addressField.currentEditor() == nil { addressField.stringValue = address }

        let marked = Store.shared.isBookmarked(address)
        starButton.isEnabled = !address.isEmpty
        starButton.image = NSImage(systemSymbolName: marked ? "star.fill" : "star",
                                   accessibilityDescription: marked ? "Verwijder bladwijzer" : "Voeg bladwijzer toe")
        starButton.toolTip = marked ? "Verwijder bladwijzer" : "Voeg bladwijzer toe"

        let title = webView.title ?? ""
        let name = title.isEmpty ? (pageURL?.host ?? "Nieuw tabblad") : title
        window?.title = isPrivate ? "Privé: \(name)" : name
    }

    func showStatus(_ text: String) {
        statusCounter += 1
        let mine = statusCounter
        statusLabel.stringValue = text
        statusLabel.toolTip = text
        statusLabel.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.statusCounter == mine else { return }
            self.statusLabel.isHidden = true
        }
    }

    // MARK: Laden

    func load(_ url: URL) {
        failedURL = nil
        showsOwnPage = false
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    func showStartPage() {
        failedURL = nil
        showsOwnPage = true
        let store = Store.shared
        webView.loadHTMLString(Pages.start(bookmarks: store.bookmarks, recent: Array(store.history.prefix(9)),
                                           engine: store.engine, isPrivate: isPrivate), baseURL: nil)
    }

    private func showError(_ error: Error) {
        let error = error as NSError
        // Geannuleerd, of omgezet in een download: geen echte fout.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && (error.code == 102 || error.code == 204) { return }
        let failing = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        failedURL = failing
        showsOwnPage = true
        webView.loadHTMLString(Pages.error(address: failing?.absoluteString ?? "", message: error.localizedDescription),
                               baseURL: nil)
    }

    func focusAddress() { addressField.selectText(nil) }

    // MARK: Opdrachten

    @objc func openAddress(_ sender: Any?) {
        guard let url = Address.resolve(addressField.stringValue, engine: Store.shared.engine) else { return }
        window?.makeFirstResponder(webView)
        load(url)
        addressField.stringValue = url.absoluteString
    }

    @objc func goBackPage(_ sender: Any?) { _ = webView.goBack() }
    @objc func goForwardPage(_ sender: Any?) { _ = webView.goForward() }

    @objc func reloadOrStop(_ sender: Any?) {
        if webView.isLoading && !showsOwnPage { webView.stopLoading() } else { reloadPage(sender) }
    }

    @objc func reloadPage(_ sender: Any?) {
        if let failedURL { load(failedURL) } else if pageURL == nil { showStartPage() } else { _ = webView.reload() }
    }

    @objc func reloadWithoutCache(_ sender: Any?) {
        if failedURL != nil || pageURL == nil { reloadPage(sender) } else { _ = webView.reloadFromOrigin() }
    }

    @objc func editAddress(_ sender: Any?) { focusAddress() }

    @objc func toggleBookmark(_ sender: Any?) {
        guard let url = pageURL?.absoluteString else { return }
        Store.shared.toggleBookmark(title: webView.title ?? "", url: url)
        app.refreshAll()
    }

    @objc override func newWindowForTab(_ sender: Any?) {
        app.openTab(nil, isPrivate: isPrivate, beside: self)
    }

    @objc func zoomInPage(_ sender: Any?) { webView.pageZoom = min(webView.pageZoom * 1.1, 4) }
    @objc func zoomOutPage(_ sender: Any?) { webView.pageZoom = max(webView.pageZoom / 1.1, 0.4) }
    @objc func zoomResetPage(_ sender: Any?) { webView.pageZoom = 1 }

    /// Toont de site op telefoonbreedte en meldt zich als iPhone.
    @objc func toggleMobile(_ sender: Any?) {
        isMobile.toggle()
        let bounds = webContainer.bounds
        if isMobile {
            webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1"
            webView.frame = NSRect(x: ((bounds.width - 390) / 2).rounded(), y: 0, width: 390, height: bounds.height)
            webView.autoresizingMask = [.height, .minXMargin, .maxXMargin]
        } else {
            webView.customUserAgent = nil
            webView.frame = bounds
            webView.autoresizingMask = [.width, .height]
        }
        if pageURL != nil { reloadPage(sender) }
    }

    @objc func printPageNow(_ sender: Any?) {
        guard let window else { return }
        let operation = webView.printOperation(with: NSPrintInfo.shared)
        operation.view?.frame = webView.bounds
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    @objc func showFind(_ sender: Any?) {
        findBar.isHidden = false
        findField.selectText(nil)
    }

    @objc func hideFind(_ sender: Any?) {
        findBar.isHidden = true
        findResult.stringValue = ""
        window?.makeFirstResponder(webView)
    }

    @objc func findNext(_ sender: Any?) { find(backwards: false) }
    @objc func findPrevious(_ sender: Any?) { find(backwards: true) }

    private func find(backwards: Bool) {
        let text = findField.stringValue
        guard !text.isEmpty else { findResult.stringValue = ""; return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        webView.find(text, configuration: configuration) { [weak self] result in
            self?.findResult.stringValue = result.matchFound ? "" : "Niet gevonden"
        }
    }
}

extension BrowserTab: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBackPage(_:)): return webView.canGoBack
        case #selector(goForwardPage(_:)): return webView.canGoForward
        case #selector(toggleBookmark(_:)):
            let marked = Store.shared.isBookmarked(pageURL?.absoluteString ?? "")
            item.title = marked ? "Verwijder bladwijzer" : "Voeg bladwijzer toe"
            return pageURL != nil
        case #selector(toggleMobile(_:)):
            item.state = isMobile ? .on : .off
            return true
        case #selector(findNext(_:)), #selector(findPrevious(_:)): return !findBar.isHidden
        default: return true
        }
    }
}

extension BrowserTab: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        watchers.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        app.tabClosed(self)
    }
}

// MARK: Adresbalk aanvullen

extension BrowserTab: NSTextFieldDelegate {
    func controlTextDidBeginEditing(_ notification: Notification) { previousTyped = addressField.stringValue }

    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextField) === addressField,
              let editor = addressField.currentEditor() as? NSTextView else { return }
        let typed = addressField.stringValue
        let wasDeleting = typed.count < previousTyped.count && previousTyped.hasPrefix(typed)
        previousTyped = typed
        let length = (typed as NSString).length
        // Niet aanvullen tijdens wissen, bij samengestelde letters of midden in de tekst.
        guard !wasDeleting, !editor.hasMarkedText(), editor.selectedRange().location == length else { return }
        let store = Store.shared
        guard let full = Address.complete(typed, from: store.bookmarks + store.history) else { return }
        let rest = String(full.dropFirst(typed.count))
        editor.string = typed + rest
        editor.setSelectedRange(NSRange(location: length, length: (rest as NSString).length))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === addressField, selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        window?.makeFirstResponder(webView)
        refresh()
        return true
    }
}

// MARK: Navigatie

extension BrowserTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        let known = ["http", "https", "about", "blob", "data", "file", "javascript"]
        if !known.contains(url.scheme?.lowercased() ?? "") {
            await openExternally(url)
            return .cancel
        }
        if navigationAction.shouldPerformDownload { return .download }
        if navigationAction.navigationType == .linkActivated, navigationAction.modifierFlags.contains(.command) {
            app.openTab(url, isPrivate: isPrivate, beside: self,
                        inBackground: !navigationAction.modifierFlags.contains(.shift))
            return .cancel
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
        if let scheme = webView.url?.scheme, scheme != "about" {
            failedURL = nil
            showsOwnPage = false
        }
        refresh()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refresh()
        guard !isPrivate, !showsOwnPage, let url = webView.url, ["http", "https"].contains(url.scheme ?? "") else { return }
        Store.shared.recordVisit(title: webView.title ?? "", url: url.absoluteString)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        refresh()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failedURL = webView.url
        showsOwnPage = true
        webView.loadHTMLString(Pages.error(address: failedURL?.absoluteString ?? "", message: "De pagina is onverwacht gestopt."), baseURL: nil)
    }

    /// Inlogvenster voor sites met een wachtwoord op de server, zoals testomgevingen.
    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        let methods = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest]
        guard methods.contains(space.authenticationMethod), let window else { return (.performDefaultHandling, nil) }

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
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else {
            return (.cancelAuthenticationChallenge, nil)
        }
        return (.useCredential, URLCredential(user: user.stringValue, password: password.stringValue, persistence: .forSession))
    }

    private func openExternally(_ url: URL) async {
        guard let window, NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return }
        let alert = NSAlert()
        alert.messageText = "Een ander programma openen?"
        alert.informativeText = "Deze pagina wil een link openen buiten Duin: \(url.absoluteString.prefix(200))"
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Annuleer")
        if await alert.beginSheetModal(for: window) == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
    }
}

// MARK: Vensters en meldingen van sites

extension BrowserTab: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        app.addTab(configuration: configuration, isPrivate: isPrivate, beside: self, inBackground: false).webView
    }

    func webViewDidClose(_ webView: WKWebView) { window?.close() }

    private func siteAlert(_ message: String, _ frame: WKFrameInfo) -> NSAlert {
        let alert = NSAlert()
        let host = frame.securityOrigin.host
        alert.messageText = host.isEmpty ? "Melding van deze pagina" : "Melding van \(host)"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        return alert
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        guard let window else { return }
        _ = await siteAlert(message, frame).beginSheetModal(for: window)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard let window else { return false }
        let alert = siteAlert(message, frame)
        alert.addButton(withTitle: "Annuleer")
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard let window else { return nil }
        let alert = siteAlert(prompt, frame)
        alert.addButton(withTitle: "Annuleer")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        guard let window else { return nil }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }
}
