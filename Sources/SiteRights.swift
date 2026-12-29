// Rechten per site, en het venstertje achter het slotje.
import AppKit
import WebKit

@MainActor
enum SiteRights {
    enum Kind: String, CaseIterable {
        case camera, microphone
        var name: String { self == .camera ? "Camera" : "Microfoon" }
    }
    enum Choice: String { case ask = "vraag", allow = "ja", deny = "nee" }

    private static var stored: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "site-rechten") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "site-rechten") }
    }

    static func choice(_ kind: Kind, _ site: String) -> Choice { stored["\(kind.rawValue) \(site)"].flatMap(Choice.init) ?? .ask }

    static func set(_ choice: Choice, _ kind: Kind, _ site: String) {
        stored["\(kind.rawValue) \(site)"] = choice == .ask ? nil : choice.rawValue
    }

    /// Alle sites waar je iets voor hebt ingesteld, met een korte uitleg.
    static func overview() -> [(site: String, text: String)] {
        var out: [String: [String]] = [:]
        for (key, value) in stored {
            let parts = key.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let kind = Kind(rawValue: parts[0]) else { continue }
            out[parts[1], default: []].append("\(kind.name.lowercased()) \(value == Choice.allow.rawValue ? "aan" : "uit")")
        }
        for site in AdBlocker.shared.allowedHosts { out[site, default: []].append("adblocker uit") }
        for site in ClaudeControl.shared.trustedSites { out[site, default: []].append("Claude mag altijd") }
        return out.map { (site: $0.key, text: $0.value.sorted().joined(separator: ", ")) }.sorted { $0.site < $1.site }
    }

    static func reset(_ site: String) {
        Kind.allCases.forEach { set(.ask, $0, site) }
        AdBlocker.shared.removeException(site)
        ClaudeControl.shared.forget(site)
    }
}

@MainActor
final class SitePanelController: NSViewController {
    private unowned let tab: Tab
    private let url: URL
    private var site: String { url.host?.lowercased() ?? "" }
    private let stack = NSStackView()
    private var popups: [SiteRights.Kind: NSPopUpButton] = [:]

    init(tab: Tab, url: URL) {
        self.tab = tab
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    private func text(_ string: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.isSelectable = false
        field.preferredMaxLayoutWidth = 270
        return field
    }

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        view = stack
        fill()
    }

    private func fill() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.addArrangedSubview(text(site, size: 14, weight: .semibold))
        stack.addArrangedSubview(text(tab.isSecure ? "De verbinding is versleuteld." : "Deze verbinding is niet versleuteld. Vul hier geen wachtwoorden in.",
                                      size: 12, color: tab.isSecure ? .secondaryLabelColor : Look.accent))
        if tab.isPrivate {
            stack.addArrangedSubview(text("In een privévenster vraagt Dune elke keer opnieuw om camera en microfoon.", size: 12, color: .secondaryLabelColor))
        } else {
            for (i, kind) in SiteRights.Kind.allCases.enumerated() {
                let menu = NSPopUpButton(frame: .zero, pullsDown: false)
                menu.addItems(withTitles: ["Vraag het", "Sta toe", "Blokkeer"])
                menu.selectItem(at: [.ask, .allow, .deny].firstIndex(of: SiteRights.choice(kind, site)) ?? 0)
                menu.tag = i
                menu.target = self
                menu.action = #selector(choose(_:))
                popups[kind] = menu
                let name = text(kind.name)
                name.widthAnchor.constraint(equalToConstant: 100).isActive = true
                stack.addArrangedSubview(NSStackView(views: [name, menu]))
            }
        }
        let blocker = NSButton(checkboxWithTitle: "Blokkeer advertenties op deze site", target: self, action: #selector(toggleBlocker(_:)))
        blocker.state = AdBlocker.shared.blocks(on: site) ? .on : .off
        blocker.isEnabled = AdBlocker.shared.isEnabled
        stack.addArrangedSubview(blocker)
        if ClaudeControl.shared.trustedSites.contains(ControlPolicy.site(url) ?? site) {
            stack.addArrangedSubview(NSButton(title: "Trek toegang voor Claude in", target: self, action: #selector(revokeClaude(_:))))
        }
        if !tab.isPrivate { stack.addArrangedSubview(NSButton(title: "Wis cookies en gegevens van deze site…", target: self, action: #selector(clearSite(_:)))) }
    }

    @objc private func choose(_ sender: NSPopUpButton) {
        SiteRights.set([SiteRights.Choice.ask, .allow, .deny][max(0, sender.indexOfSelectedItem)], SiteRights.Kind.allCases[sender.tag], site)
    }

    @objc private func toggleBlocker(_ sender: Any?) {
        AdBlocker.shared.toggle(host: site, isPrivate: tab.isPrivate)
        tab.window.showStatus("Laad de pagina opnieuw om het verschil te zien")
    }

    @objc private func revokeClaude(_ sender: Any?) {
        ClaudeControl.shared.forget(ControlPolicy.site(url) ?? site)
        fill()
    }

    @objc private func clearSite(_ sender: Any?) {
        let alert = NSAlert(), name = Safety.domain(site), tab = tab
        alert.messageText = "Gegevens van \(name) wissen?"
        alert.informativeText = "Cookies en opgeslagen gegevens van deze site verdwijnen. Je wordt er uitgelogd."
        alert.addButton(withTitle: "Annuleer")
        alert.addButton(withTitle: "Wis gegevens")
        guard let host = tab.window.window else { return }
        tab.window.closePopover()
        Task {
            guard await alert.beginSheetModal(for: host) == .alertSecondButtonReturn else { return }
            let store = WKWebsiteDataStore.default(), types = WKWebsiteDataStore.allWebsiteDataTypes()
            let records = await store.dataRecords(ofTypes: types).filter { $0.displayName == name }
            await store.removeData(ofTypes: types, for: records)
            tab.reload()
            tab.window.showStatus("Gegevens van \(name) zijn gewist")
        }
    }
}
