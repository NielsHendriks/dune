// Het venster: zoekbalk over de hele breedte, links de tabs, rechts de pagina.
import AppKit
import WebKit

@MainActor
final class BrowserWindow: NSWindowController {
    unowned let app: AppDelegate
    let privateStore: WKWebsiteDataStore?
    var isPrivate: Bool { privateStore != nil }

    private(set) var tabs: [Tab] = []
    private(set) var active: Tab?

    private static let barHeight: CGFloat = 52
    private let sidebarButton = NSButton(), backButton = NSButton(), forwardButton = NSButton(), reloadButton = NSButton()
    private let shieldButton = NSButton(), starButton = NSButton(), extensionButton = NSButton(), claudeButton = NSButton(), keyButton = NSButton()
    private let lockIcon = NSImageView()
    private let addressBox = ColorView(Look.page, radius: 9)
    private let addressField = AddressField()
    private let progress = ColorView(Look.accent, radius: 1)
    private var progressWidth: NSLayoutConstraint!
    private let statusLabel = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private var sidebar: SidebarView!
    private var sidebarWidth: NSLayoutConstraint!
    private let pageBox = NSView()
    private let findBar = NSStackView()
    private let controlBar = NSStackView()
    private let controlLabel = NSTextField(labelWithString: "")
    private let findField = NSSearchField()
    private let findResult = NSTextField(labelWithString: "")
    private let claudeBox = NSStackView()
    private let claudePage = NSView()
    private let claudeHandle = ResizeHandle()
    private var claudeWidth: NSLayoutConstraint!
    private var claude: Tab?
    private var popover: NSPopover?
    private var previousTyped = ""
    private var statusCounter = 0
    private var isClosing = false
    private var becameKeyAt = Date.distantPast

    init(app: AppDelegate, isPrivate: Bool) {
        self.app = app
        privateStore = isPrivate ? .nonPersistent() : nil
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 860),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: 640, height: 400)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.tabbingMode = .disallowed
        window.backgroundColor = Look.side
        window.title = isPrivate ? "Privévenster" : "Dune"
        if isPrivate { window.appearance = NSAppearance(named: .darkAqua) }
        sidebar = SidebarView(owner: self)
        build(in: window)
        window.delegate = self
        window.center()
        if !isPrivate { window.setFrameAutosaveName("Dune") }
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    // MARK: Opbouw

    private func setUp(_ button: NSButton, _ symbol: String, _ label: String, _ action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.toolTip = label
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = Look.soft
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    private func build(in window: NSWindow) {
        setUp(sidebarButton, "sidebar.left", "Toon of verberg tabs", #selector(toggleSidebar(_:)))
        setUp(backButton, "chevron.left", "Vorige pagina", #selector(goBackPage(_:)))
        setUp(forwardButton, "chevron.right", "Volgende pagina", #selector(goForwardPage(_:)))
        setUp(reloadButton, "arrow.clockwise", "Laad opnieuw", #selector(reloadOrStop(_:)))
        setUp(starButton, "star", "Bladwijzer", #selector(toggleBookmark(_:)))
        setUp(extensionButton, "puzzlepiece.extension", "Extensies", #selector(showExtensions(_:)))
        setUp(shieldButton, "shield.lefthalf.filled", "Adblocker", #selector(toggleShield(_:)))

        setUp(keyButton, "key.fill", "Vul in met Wachtwoorden (⌥⌘P)", #selector(fillPassword(_:)))
        keyButton.isHidden = true
        setUp(claudeButton, "bubble.left.and.bubble.right", "Claude (⌘J)", #selector(toggleClaude(_:)))

        addressField.isBordered = false
        addressField.drawsBackground = false
        addressField.focusRingType = .none
        addressField.placeholderAttributedString = {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            return NSAttributedString(string: "Zoek of typ een adres", attributes: [
                .foregroundColor: Look.soft, .font: NSFont.systemFont(ofSize: 14), .paragraphStyle: style,
            ])
        }()
        addressField.font = .systemFont(ofSize: 14)
        addressField.textColor = Look.text
        addressField.usesSingleLineMode = true
        addressField.cell?.isScrollable = true
        addressField.cell?.sendsActionOnEndEditing = false
        addressField.target = self
        addressField.action = #selector(openAddress(_:))
        addressField.delegate = self
        addressBox.onClick = { [weak self] in self?.focusAddress() }
        lockIcon.contentTintColor = Look.soft
        lockIcon.symbolConfiguration = .init(pointSize: 11, weight: .medium)

        statusLabel.textColor = Look.soft
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.isHidden = true
        statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true

        for view in [lockIcon, addressField, keyButton, shieldButton, progress] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addressBox.addSubview(view)
        }
        addressBox.setContentHuggingPriority(.init(1), for: .horizontal)
        progressWidth = progress.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            addressBox.heightAnchor.constraint(equalToConstant: 36),
            addressBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            lockIcon.leadingAnchor.constraint(equalTo: addressBox.leadingAnchor, constant: 12),
            lockIcon.centerYAnchor.constraint(equalTo: addressBox.centerYAnchor),
            lockIcon.widthAnchor.constraint(equalToConstant: 16),
            addressField.leadingAnchor.constraint(equalTo: lockIcon.trailingAnchor, constant: 8),
            addressField.trailingAnchor.constraint(equalTo: keyButton.leadingAnchor, constant: -4),
            keyButton.trailingAnchor.constraint(equalTo: shieldButton.leadingAnchor),
            keyButton.centerYAnchor.constraint(equalTo: addressBox.centerYAnchor),
            addressField.centerYAnchor.constraint(equalTo: addressBox.centerYAnchor),
            shieldButton.trailingAnchor.constraint(equalTo: addressBox.trailingAnchor, constant: -4),
            shieldButton.centerYAnchor.constraint(equalTo: addressBox.centerYAnchor),
            progress.leadingAnchor.constraint(equalTo: addressBox.leadingAnchor, constant: 8),
            progress.bottomAnchor.constraint(equalTo: addressBox.bottomAnchor),
            progress.heightAnchor.constraint(equalToConstant: 2),
            progressWidth,
        ])

        let bar = NSStackView(views: [sidebarButton, backButton, forwardButton, reloadButton, addressBox, statusLabel, starButton, extensionButton, claudeButton])
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.setCustomSpacing(12, after: reloadButton)
        bar.setCustomSpacing(12, after: addressBox)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = sidebar
        sidebar.autoresizingMask = [.width]

        // WebKit verplaatst de weergave zelf bij volledig scherm en de webinspecteur,
        // daarom staat hij in een eigen vak met automatische afmetingen.
        pageBox.wantsLayer = true
        pageBox.layer?.cornerRadius = 9
        pageBox.layer?.masksToBounds = true

        findField.placeholderString = "Zoek op deze pagina"
        findField.target = self
        findField.action = #selector(findNext(_:))
        findField.sendsWholeSearchString = true
        findField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        findResult.textColor = Look.soft
        let previous = NSButton(title: "Vorige", target: self, action: #selector(findPrevious(_:)))
        let next = NSButton(title: "Volgende", target: self, action: #selector(findNext(_:)))
        let done = NSButton(title: "Gereed", target: self, action: #selector(hideFind(_:)))
        for view in [findField, previous, next, done, findResult] as [NSView] { findBar.addArrangedSubview(view) }
        findBar.orientation = .horizontal
        findBar.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
        findBar.isHidden = true

        let dot = ColorView(Look.accent, radius: 4)
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        controlLabel.textColor = Look.text
        controlLabel.font = .systemFont(ofSize: 13, weight: .medium)
        let stop = NSButton(title: "Stop", target: self, action: #selector(stopControl(_:)))
        for view in [dot, controlLabel, stop] as [NSView] { controlBar.addArrangedSubview(view) }
        controlBar.orientation = .horizontal
        controlBar.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 8, right: 0)
        controlBar.isHidden = true

        let right = NSStackView(views: [controlBar, findBar, pageBox])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 0
        pageBox.setContentHuggingPriority(.init(1), for: .vertical)
        pageBox.setContentHuggingPriority(.init(1), for: .horizontal)

        let ask = NSButton(title: "Vraag over deze pagina", target: self, action: #selector(askClaude(_:)))
        ask.toolTip = "Zet de pagina of je selectie klaar in het bericht. Je verstuurt hem zelf."
        let fresh = NSButton(), hide = NSButton()
        setUp(fresh, "square.and.pencil", "Nieuw gesprek", #selector(newClaudeChat(_:)))
        setUp(hide, "xmark", "Sluit Claude", #selector(toggleClaude(_:)))
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let claudeBar = NSStackView(views: [ask, space, fresh, hide])
        claudeBar.orientation = .horizontal
        claudeBar.spacing = 4
        claudeBar.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
        claudePage.wantsLayer = true
        claudePage.layer?.cornerRadius = 9
        claudePage.layer?.masksToBounds = true
        claudePage.setContentHuggingPriority(.init(1), for: .vertical)
        claudeBox.addArrangedSubview(claudeBar)
        claudeBox.addArrangedSubview(claudePage)
        claudeBox.orientation = .vertical
        claudeBox.alignment = .leading
        claudeBox.spacing = 0
        claudeBox.isHidden = true
        claudeHandle.onDrag = { [weak self] delta in self?.resizeClaude(by: delta) }

        let content = ColorView(Look.side)
        content.frame = NSRect(x: 0, y: 0, width: 1320, height: 860)
        for view in [bar, scroll, right, claudeHandle, claudeBox] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        window.contentView = content
        sidebarWidth = scroll.widthAnchor.constraint(equalToConstant: Store.shared.showsSidebar ? 236 : 0)
        claudeWidth = claudeBox.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: Self.barHeight),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 86),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            sidebarWidth,
            right.topAnchor.constraint(equalTo: bar.bottomAnchor),
            right.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            right.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 8),
            right.trailingAnchor.constraint(equalTo: claudeHandle.leadingAnchor),
            claudeHandle.widthAnchor.constraint(equalToConstant: 8),
            claudeHandle.topAnchor.constraint(equalTo: bar.bottomAnchor),
            claudeHandle.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            claudeHandle.trailingAnchor.constraint(equalTo: claudeBox.leadingAnchor),
            claudeBox.topAnchor.constraint(equalTo: bar.bottomAnchor),
            claudeBox.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            claudeBox.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            claudeWidth,
            claudeBar.widthAnchor.constraint(equalTo: claudeBox.widthAnchor, constant: -8),
            claudePage.widthAnchor.constraint(equalTo: claudeBox.widthAnchor, constant: -8),
            pageBox.widthAnchor.constraint(equalTo: right.widthAnchor),
        ])
    }

    /// Zet de drie vensterknoppen midden op de hoogte van de zoekbalk.
    private func placeWindowButtons() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        for (i, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let button = window.standardWindowButton(kind), let holder = button.superview else { continue }
            let top = (Self.barHeight - button.frame.height) / 2
            button.setFrameOrigin(NSPoint(x: 16 + CGFloat(i) * 20, y: holder.isFlipped ? top : holder.bounds.height - top - button.frame.height))
        }
    }

    // MARK: Tabs

    private var extensions: WKWebExtensionController? { isPrivate ? nil : ExtensionManager.shared.controller }

    func newTab() {
        addTab(nil, select: true)
        focusAddress()
    }

    @discardableResult
    func addTab(_ url: URL?, title: String = "", pinned: Bool = false, select shouldSelect: Bool, after other: Tab? = nil) -> Tab {
        let tab = Tab(window: self, url: url, title: title)
        tab.isPinned = pinned
        insert(tab, after: other)
        if shouldSelect { select(tab) }
        return tab
    }

    private func insert(_ tab: Tab, after other: Tab?) {
        let firstNormal = tabs.firstIndex { !$0.isPinned } ?? tabs.count
        var index = tab.isPinned ? firstNormal : tabs.count
        if let other, let place = tabs.firstIndex(where: { $0 === other }) { index = max(place + 1, tab.isPinned ? 0 : firstNormal) }
        tabs.insert(tab, at: min(index, tabs.count))
        extensions?.didOpenTab(tab)
        sidebar.rebuild()
    }

    func addPopup(_ configuration: WKWebViewConfiguration, from other: Tab) -> WKWebView {
        let tab = Tab(window: self, url: nil)
        let view = tab.adopt(configuration)
        insert(tab, after: other)
        select(tab)
        return view
    }

    @discardableResult
    func addExtensionPage(_ url: URL, configuration: WKWebViewConfiguration, select shouldSelect: Bool) -> Tab {
        let tab = Tab(window: self, url: url)
        _ = tab.adopt(configuration, loading: url, isExtensionPage: true)
        insert(tab, after: nil)
        if shouldSelect { select(tab) }
        return tab
    }

    func select(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        let previous = active
        let view = tab.open()
        if previous !== tab || tab.host.superview !== pageBox {
            active = tab
            if let previous, previous !== tab { previous.host.removeFromSuperview() }
            place(tab.host, in: pageBox)
            hideFindBar()
            window?.makeFirstResponder(view)
            extensions?.didActivateTab(tab, previousActiveTab: previous)
        }
        if let previous { sidebar.refresh(previous) }
        sidebar.refresh(tab)
        refreshBar()
    }

    private func place(_ host: NSView, in box: NSView) {
        host.frame = box.bounds
        host.autoresizingMask = [.width, .height]
        box.addSubview(host)
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        if tab.isPinned {
            // Een vastgezette tab blijft staan, maar gebruikt geen geheugen meer.
            guard tab.webView != nil else { return }
            let next = tabs.last { !$0.isPinned }
            if active === tab {
                if let next { select(next) } else { addTab(nil, select: true) }
            }
            tab.close(keep: true)
            sidebar.refresh(tab)
            return
        }
        if !isPrivate, let url = tab.pageURL { app.closedURLs.append(url) }
        let normal = tabs.filter { !$0.isPinned && $0 !== tab }
        if active === tab {
            if normal.isEmpty {
                if tabs.count == 1 { window?.performClose(nil); return }
                addTab(nil, select: true)
            } else {
                let after = tabs[(index + 1)...].first { !$0.isPinned }
                select(after ?? normal.last!)
            }
        }
        tabs.removeAll { $0 === tab }
        extensions?.didCloseTab(tab, windowIsClosing: false)
        tab.close()
        sidebar.rebuild()
    }

    func closeOthers(than tab: Tab) {
        select(tab)
        for other in tabs where other !== tab && !other.isPinned { close(other) }
    }

    func setPinned(_ pinned: Bool, _ tab: Tab) {
        guard tab.isPinned != pinned, tab.pageURL != nil || !pinned, let old = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: old)
        tab.isPinned = pinned
        tabs.insert(tab, at: tabs.firstIndex { !$0.isPinned } ?? tabs.count)
        extensions?.didMoveTab(tab, from: old, in: self)
        extensions?.didChangeTabProperties([.pinned], for: tab)
        sidebar.rebuild()
    }

    func move(_ tab: Tab, to target: Tab) {
        guard let from = tabs.firstIndex(where: { $0 === tab }), let to = tabs.firstIndex(where: { $0 === target }), from != to else { return }
        tabs.remove(at: from)
        tabs.insert(tab, at: to)
        extensions?.didMoveTab(tab, from: from, in: self)
        sidebar.rebuild()
    }

    func tabChanged(_ tab: Tab) {
        sidebar.refresh(tab)
        if tab === active { refreshBar() }
    }

    // MARK: Zoekbalk

    func refreshBar() {
        guard let active else { return }
        let view = active.webView
        backButton.isEnabled = view?.canGoBack ?? false
        forwardButton.isEnabled = view?.canGoForward ?? false

        let loading = active.isLoading
        reloadButton.image = NSImage(systemSymbolName: loading ? "xmark" : "arrow.clockwise",
                                     accessibilityDescription: loading ? "Stop met laden" : "Laad opnieuw")
        reloadButton.toolTip = loading ? "Stop met laden" : "Laad opnieuw"
        progress.isHidden = !loading
        progressWidth.constant = max(0, addressBox.bounds.width - 16) * CGFloat(view?.estimatedProgress ?? 0)

        let url = active.pageURL, address = url?.absoluteString ?? ""
        addressField.fullAddress = address
        lockIcon.isHidden = url == nil
        let secure = view?.hasOnlySecureContent ?? false
        lockIcon.image = NSImage(systemSymbolName: secure ? "lock.fill" : "lock.open", accessibilityDescription: secure ? "Versleuteld" : "Niet versleuteld")
        lockIcon.toolTip = secure ? "Versleutelde verbinding" : "Niet versleuteld"

        let blocks = AdBlocker.shared.blocks(on: url?.host)
        shieldButton.isHidden = url == nil
        shieldButton.image = NSImage(systemSymbolName: blocks ? "shield.lefthalf.filled" : "shield.slash", accessibilityDescription: "Adblocker")
        shieldButton.contentTintColor = blocks ? Look.accent : Look.soft
        shieldButton.toolTip = blocks ? "Adblocker staat aan. Klik om hem uit te zetten voor deze site." : "Adblocker staat uit voor deze site. Klik om hem aan te zetten."

        keyButton.isHidden = !(active.hasLogin && url != nil)

        let marked = Store.shared.isBookmarked(address)
        starButton.isEnabled = url != nil
        starButton.contentTintColor = marked ? Look.accent : Look.soft
        starButton.image = NSImage(systemSymbolName: marked ? "star.fill" : "star", accessibilityDescription: "Bladwijzer")
        starButton.toolTip = marked ? "Verwijder bladwijzer" : "Voeg bladwijzer toe"
        window?.title = active.title
    }

    func focusAddress() { addressField.beginEditingAddress() }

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

    // MARK: Opdrachten

    @objc func openAddress(_ sender: Any?) {
        guard let active, let url = Address.resolve(addressField.stringValue, engine: Store.shared.engine) else { return }
        window?.makeFirstResponder(active.webView)
        active.load(url)
    }

    @objc func goBackPage(_ sender: Any?) { _ = active?.webView?.goBack() }
    @objc func goForwardPage(_ sender: Any?) { _ = active?.webView?.goForward() }

    @objc func reloadOrStop(_ sender: Any?) {
        if active?.isLoading == true { active?.webView?.stopLoading() } else { active?.reload() }
    }

    @objc func reloadPage(_ sender: Any?) { active?.reload() }
    @objc func reloadWithoutCache(_ sender: Any?) { active?.reload(fromOrigin: true) }
    @objc func editAddress(_ sender: Any?) { focusAddress() }
    @objc func closeActiveTab(_ sender: Any?) { if let active { close(active) } }
    @objc func togglePin(_ sender: Any?) { if let active { setPinned(!active.isPinned, active) } }

    @objc func toggleBookmark(_ sender: Any?) {
        guard let active, let url = active.pageURL?.absoluteString else { return }
        Store.shared.toggleBookmark(title: active.title, url: url)
        app.windows.forEach { $0.refreshBar() }
        app.bookmarksChanged()
        showStatus(Store.shared.isBookmarked(url) ? "Bladwijzer bewaard" : "Bladwijzer verwijderd")
    }

    @objc func toggleShield(_ sender: Any?) {
        guard let active, let host = active.pageURL?.host else { return }
        if !AdBlocker.shared.isEnabled { AdBlocker.shared.isEnabled = true } else { AdBlocker.shared.toggle(host: host) }
        active.reload()
    }

    func blockingChanged() {
        tabs.forEach { $0.blockingChanged() }
        claude?.blockingChanged()
        refreshBar()
    }

    @objc func toggleSidebar(_ sender: Any?) {
        let show = sidebarWidth.constant == 0
        Store.shared.showsSidebar = show
        sidebarWidth.constant = show ? 236 : 0
    }

    func tilesChanged() { sidebar.needsLayout = true }

    func selectNumber(_ number: Int) {
        let index = number == 9 ? tabs.count - 1 : number - 1
        if tabs.indices.contains(index) { select(tabs[index]) }
    }

    @objc func nextTab(_ sender: Any?) { step(1) }
    @objc func previousTab(_ sender: Any?) { step(-1) }

    private func step(_ delta: Int) {
        guard let index = tabs.firstIndex(where: { $0 === active }) else { return }
        select(tabs[(index + delta + tabs.count) % tabs.count])
    }

    @objc func zoomInPage(_ sender: Any?) { zoom { min($0 * 1.1, 4) } }
    @objc func zoomOutPage(_ sender: Any?) { zoom { max($0 / 1.1, 0.4) } }
    @objc func zoomResetPage(_ sender: Any?) { zoom { _ in 1 } }

    private func zoom(_ change: (CGFloat) -> CGFloat) {
        guard let view = active?.webView else { return }
        view.pageZoom = change(view.pageZoom)
    }

    @objc func toggleMobile(_ sender: Any?) {
        active?.toggleMobile()
    }

    @objc func toggleInspector(_ sender: Any?) {
        guard let view = active?.webView else { return }
        if !Inspector.toggle(view) { showStatus("Klik met rechts en kies Inspecteer element") }
    }

    @objc func showConsole(_ sender: Any?) {
        guard let view = active?.webView else { return }
        if !Inspector.showConsole(view) { showStatus("Klik met rechts en kies Inspecteer element") }
    }

    @objc func printPageNow(_ sender: Any?) {
        guard let window, let view = active?.webView else { return }
        let operation = view.printOperation(with: NSPrintInfo.shared)
        operation.view?.frame = view.bounds
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    // MARK: Zoeken op de pagina

    @objc func showFind(_ sender: Any?) {
        findBar.isHidden = false
        findField.selectText(nil)
    }

    private func hideFindBar() {
        findBar.isHidden = true
        findResult.stringValue = ""
    }

    @objc func hideFind(_ sender: Any?) {
        hideFindBar()
        window?.makeFirstResponder(active?.webView)
    }

    @objc func findNext(_ sender: Any?) { find(backwards: false) }
    @objc func findPrevious(_ sender: Any?) { find(backwards: true) }

    private func find(backwards: Bool) {
        let text = findField.stringValue
        guard !text.isEmpty, let view = active?.webView else { findResult.stringValue = ""; return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        view.find(text, configuration: configuration) { [weak self] result in
            self?.findResult.stringValue = result.matchFound ? "" : "Niet gevonden"
        }
    }

    // MARK: Wachtwoorden

    /// Na een klik in een inlogveld: het Wachtwoorden-venster van macOS openen, met je logins en Touch ID.
    func openPasswords(for tab: Tab) {
        guard tab === active, let view = tab.webView, let window, window.isKeyWindow else { return }
        // Sluit je het Wachtwoorden-venster door in het veld te klikken, dan moet het dicht blijven.
        guard Date().timeIntervalSince(becameKeyAt) > 0.4 else { return }
        // macOS moet eerst weten dat de cursor in het veld staat.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.active === tab, window.isKeyWindow else { return }
            window.makeFirstResponder(view)
            _ = Passwords.openPanel()
        }
    }

    /// De sleutelknop. Kent deze macOS de opdracht niet, dan opent het rechtsklikmenu bij het veld.
    @objc func fillPassword(_ sender: Any?) {
        guard let view = active?.webView, let window else { return }
        Task {
            let raw = try? await view.callAsyncJavaScript(Passwords.locate, arguments: [:], in: nil, contentWorld: .defaultClient)
            guard let spot = raw as? [NSNumber], spot.count == 2 else {
                self.showStatus("Klik eerst in een inlogveld")
                return
            }
            window.makeFirstResponder(view)
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Passwords.openPanel() { return }
            let scale = view.pageZoom * view.magnification
            let x = CGFloat(spot[0].doubleValue) * scale, top = CGFloat(spot[1].doubleValue) * scale
            let point = view.convert(NSPoint(x: x, y: view.isFlipped ? top : view.bounds.height - top), to: nil)
            for kind in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                if kind == .rightMouseDown { view.rightMouseDown(with: event) } else { view.rightMouseUp(with: event) }
            }
        }
    }

    // MARK: Claude

    private var showsClaude: Bool { !claudeBox.isHidden }

    @objc func toggleClaude(_ sender: Any?) { setClaude(!showsClaude) }

    func setClaude(_ show: Bool) {
        guard show != showsClaude else { return }
        claudeBox.isHidden = !show
        claudeWidth.constant = show ? CGFloat(Store.shared.claudeWidth) : 0
        claudeButton.contentTintColor = show ? Look.accent : Look.soft
        if !isPrivate { Store.shared.showsClaude = show }
        if show {
            let tab = claudeTab()
            let view = tab.open()
            if tab.host.superview !== claudePage { place(tab.host, in: claudePage) }
            window?.makeFirstResponder(view)
        } else {
            window?.makeFirstResponder(active?.webView)
        }
    }

    /// Balk boven de pagina zolang Claude bezig is; nil verbergt hem.
    func showControl(_ text: String?) {
        controlBar.isHidden = text == nil
        if let text { controlLabel.stringValue = text }
    }

    @objc func stopControl(_ sender: Any?) {
        ClaudeControl.shared.disable()
        showStatus("Claude is gestopt")
    }

    private func claudeTab() -> Tab {
        if let claude { return claude }
        let tab = Tab(window: self, url: ClaudePanel.home, isPanel: true)
        claude = tab
        return tab
    }

    private func resizeClaude(by delta: CGFloat) {
        guard showsClaude, let window else { return }
        let width = min(max(claudeWidth.constant - delta, 300), max(300, window.frame.width * 0.6))
        claudeWidth.constant = width
        Store.shared.claudeWidth = Double(width)
    }

    @objc func newClaudeChat(_ sender: Any?) { claudeTab().load(ClaudePanel.home) }

    /// Zet de pagina of de selectie klaar in het bericht. Er wordt pas iets verstuurd als je zelf op Enter drukt.
    @objc func askClaude(_ sender: Any?) {
        guard let tab = active, let page = tab.webView, let url = tab.pageURL else {
            showStatus("Open eerst een pagina")
            return
        }
        Task {
            let raw = try? await page.callAsyncJavaScript(ClaudePanel.readPage, arguments: ["limit": ClaudePanel.maxText], in: nil, contentWorld: .defaultClient)
            guard let parts = raw as? [String], parts.count == 2, !parts[1].isEmpty else {
                self.showStatus("Op deze pagina staat geen tekst")
                return
            }
            let text = ClaudePanel.message(kind: parts[0], title: tab.title, url: url.absoluteString, text: parts[1])
            self.setClaude(true)
            let view = self.claudeTab().open()
            for _ in 0..<40 where view.isLoading || view.url == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
            var filled = false
            if view.url?.host == "claude.ai" {
                let result = try? await view.callAsyncJavaScript(ClaudePanel.fillMessage, arguments: ["text": text], in: nil, contentWorld: .defaultClient)
                filled = result as? Bool ?? false
            }
            if filled {
                self.window?.makeFirstResponder(view)
            } else {
                // Bijvoorbeeld als je nog moet inloggen.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self.showStatus("Tekst gekopieerd, plak hem met ⌘V")
            }
        }
    }

    // MARK: Extensies

    @objc func showExtensions(_ sender: Any?) {
        if let popover, popover.isShown { popover.close(); return }
        let list = ExtensionListController(window: self)
        let box = NSPopover()
        box.behavior = .transient
        box.contentViewController = list
        box.show(relativeTo: extensionButton.bounds, of: extensionButton, preferredEdge: .minY)
        popover = box
    }

    func closeExtensions() { popover?.close() }

    func show(_ action: WKWebExtension.Action) {
        closeExtensions()
        action.popupPopover?.show(relativeTo: extensionButton.bounds, of: extensionButton, preferredEdge: .minY)
    }
}

extension BrowserWindow: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBackPage(_:)): return active?.webView?.canGoBack ?? false
        case #selector(goForwardPage(_:)): return active?.webView?.canGoForward ?? false
        case #selector(toggleBookmark(_:)):
            item.title = Store.shared.isBookmarked(active?.pageURL?.absoluteString ?? "") ? "Verwijder bladwijzer" : "Voeg bladwijzer toe"
            return active?.pageURL != nil
        case #selector(togglePin(_:)):
            item.title = active?.isPinned == true ? "Maak tabblad los" : "Zet tabblad vast"
            return active?.pageURL != nil
        case #selector(toggleMobile(_:)):
            item.state = active?.isMobile == true ? .on : .off
            return true
        case #selector(toggleInspector(_:)):
            item.title = active?.webView.map(Inspector.isOpen) == true ? "Sluit webinspecteur" : "Toon webinspecteur"
            return active?.webView != nil
        case #selector(toggleSidebar(_:)):
            item.title = sidebarWidth.constant == 0 ? "Toon tabs" : "Verberg tabs"
            return true
        case #selector(toggleClaude(_:)):
            item.title = showsClaude ? "Verberg Claude" : "Toon Claude"
            return true
        case #selector(fillPassword(_:)): return active?.hasLogin ?? false
        case #selector(askClaude(_:)): return active?.pageURL != nil
        case #selector(findNext(_:)), #selector(findPrevious(_:)): return !findBar.isHidden
        default: return true
        }
    }
}

extension BrowserWindow: NSWindowDelegate {
    func windowDidResize(_ notification: Notification) { placeWindowButtons() }
    func windowDidExitFullScreen(_ notification: Notification) { placeWindowButtons() }
    func windowDidResignKey(_ notification: Notification) { placeWindowButtons() }

    func windowDidBecomeKey(_ notification: Notification) {
        becameKeyAt = Date()
        placeWindowButtons()
        extensions?.didFocusWindow(self)
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosing else { return }
        isClosing = true
        app.windowWillClose(self)
        for tab in tabs {
            extensions?.didCloseTab(tab, windowIsClosing: true)
            tab.close()
        }
        claude?.close()
        extensions?.didCloseWindow(self)
        // Pas loslaten nadat macOS klaar is met het sluiten van het venster.
        DispatchQueue.main.async { self.app.windowClosed(self) }
    }
}

// MARK: Adresbalk aanvullen

extension BrowserWindow: NSTextFieldDelegate {
    func controlTextDidBeginEditing(_ notification: Notification) { previousTyped = "" }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard (notification.object as? NSTextField) === addressField else { return }
        // Pas na dit moment is de bewerking echt afgelopen.
        DispatchQueue.main.async { if self.addressField.currentEditor() == nil { self.addressField.showResting() } }
    }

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
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        if control === findField { hideFind(nil); return true }
        guard control === addressField else { return false }
        window?.makeFirstResponder(active?.webView)
        return true
    }
}

// MARK: Wat extensies van een venster mogen weten

extension BrowserWindow: WKWebExtensionWindow {
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { active }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { isPrivate }
    func frame(for context: WKWebExtensionContext) -> CGRect { window?.frame ?? .zero }
    func focus(for context: WKWebExtensionContext) async throws { window?.makeKeyAndOrderFront(nil) }
}
