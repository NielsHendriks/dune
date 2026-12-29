// Het venstertje achter het puzzelstukje.
import AppKit
import UniformTypeIdentifiers
import WebKit

@MainActor
final class ExtensionListController: NSViewController {
    private unowned let browser: BrowserWindow
    private let stack = NSStackView()
    private var shown: [InstalledExtension] = []

    init(window: BrowserWindow) {
        browser = window
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        view = stack
        fill()
    }

    private func label(_ text: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.isSelectable = false
        return field
    }

    private func fill() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.addArrangedSubview(label("Extensies", size: 14, color: .labelColor, weight: .semibold))
        if browser.isPrivate {
            stack.addArrangedSubview(label("In een privévenster staan extensies uit.", size: 12, color: .secondaryLabelColor))
            return
        }
        shown = ExtensionManager.shared.installed
        if shown.isEmpty {
            let text = label("Voeg er een toe uit de Chrome Web Store, uit een Safari-app of uit een map.", size: 12, color: .secondaryLabelColor)
            text.widthAnchor.constraint(equalToConstant: 290).isActive = true
            stack.addArrangedSubview(text)
        }
        for (i, item) in shown.enumerated() { stack.addArrangedSubview(row(item, i)) }
        let add = NSButton(title: "Extensie toevoegen", target: self, action: #selector(showAddMenu(_:)))
        stack.addArrangedSubview(add)
    }

    private func row(_ item: InstalledExtension, _ index: Int) -> NSView {
        let manager = ExtensionManager.shared
        let context = manager.context(for: item)
        let icon = NSButton()
        let size = CGSize(width: 28, height: 28)
        icon.image = context?.action(for: browser.active)?.icon(for: size) ?? context?.webExtension.icon(for: size)
            ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.isBordered = false
        icon.imagePosition = .imageOnly
        icon.toolTip = "Open \(item.name)"
        icon.tag = index
        icon.target = self
        icon.action = #selector(run(_:))
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let name = NSButton(title: item.name, target: self, action: #selector(run(_:)))
        name.isBordered = false
        name.alignment = .left
        name.tag = index
        name.lineBreakMode = .byTruncatingTail
        let problem = manager.problem(for: item)
        let gaps = manager.missing(at: item.path).essential
        var note = item.source
        if let problem { note = "Start niet: \(problem)" }
        else if let first = gaps.first { note = "Werkt niet in Dune: kan niet \(first)" }
        let detail = label(note, size: 11, color: problem == nil && gaps.isEmpty ? .secondaryLabelColor : .systemRed)
        let texts = NSStackView(views: [name, detail])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        texts.widthAnchor.constraint(equalToConstant: 180).isActive = true

        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.state = item.isEnabled ? .on : .off
        toggle.tag = index
        toggle.target = self
        toggle.action = #selector(toggle(_:))
        toggle.setAccessibilityLabel(item.name)

        let remove = NSButton()
        remove.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Verwijder \(item.name)")
        remove.isBordered = false
        remove.toolTip = "Verwijder"
        remove.tag = index
        remove.target = self
        remove.action = #selector(remove(_:))

        let line = NSStackView(views: [icon, texts, toggle, remove])
        line.orientation = .horizontal
        line.spacing = 10
        return line
    }

    @objc private func run(_ sender: NSButton) {
        guard shown.indices.contains(sender.tag), let context = ExtensionManager.shared.context(for: shown[sender.tag]) else { return }
        browser.closeExtensions()
        // De actie opent haar eigen venstertje, dat pas kan als dit dicht is.
        DispatchQueue.main.async { context.performAction(for: self.browser.active) }
    }

    @objc private func toggle(_ sender: NSSwitch) {
        guard shown.indices.contains(sender.tag) else { return }
        let item = shown[sender.tag], on = sender.state == .on
        Task { await ExtensionManager.shared.setEnabled(on, item); self.fill() }
    }

    @objc private func remove(_ sender: NSButton) {
        guard shown.indices.contains(sender.tag) else { return }
        let item = shown[sender.tag]
        browser.closeExtensions()
        let alert = NSAlert()
        alert.messageText = "\(item.name) verwijderen?"
        alert.informativeText = "De extensie verdwijnt uit Dune. In Chrome of Safari verandert er niets."
        alert.addButton(withTitle: "Verwijder")
        alert.addButton(withTitle: "Annuleer")
        if alert.runModal() == .alertFirstButtonReturn { Task { await ExtensionManager.shared.remove(item) } }
    }

    @objc private func showAddMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for (title, action) in [("Uit de Chrome Web Store…", #selector(addFromChrome)), ("Uit een Safari-app…", #selector(addFromSafari)),
                                ("Uit een map of bestand…", #selector(addFromFile))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func addFromChrome() {
        browser.closeExtensions()
        let alert = NSAlert()
        alert.messageText = "Extensie uit de Chrome Web Store"
        alert.informativeText = "Plak de link van de extensiepagina."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "https://chromewebstore.google.com/detail/…"
        // Sta je al op de pagina van een extensie, dan is de link al ingevuld.
        if let page = browser.active?.pageURL?.absoluteString, ExtensionPackage.chromeID(page) != nil { field.stringValue = page }
        alert.accessoryView = field
        alert.addButton(withTitle: "Ga door")
        alert.addButton(withTitle: "Annuleer")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = field.stringValue
        install { try await ExtensionManager.shared.installFromChrome(text) }
    }

    @objc private func addFromSafari() {
        browser.closeExtensions()
        let panel = NSOpenPanel()
        panel.message = "Kies de app waar de Safari-extensie bij hoort."
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        install { try await ExtensionManager.shared.install(file: url) }
    }

    @objc private func addFromFile() {
        browser.closeExtensions()
        let panel = NSOpenPanel()
        panel.message = "Kies een uitgepakte extensie, een .zip of een .crx."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        install { try await ExtensionManager.shared.install(file: url) }
    }

    private func install(_ work: @escaping @MainActor () async throws -> Void) {
        let browser = self.browser
        browser.showStatus("Extensie ophalen…")
        Task { @MainActor in
            do {
                try await work()
                browser.showStatus("Extensie toegevoegd")
            } catch is CancellationError {
                browser.showStatus("Niet toegevoegd")
            } catch {
                let alert = NSAlert()
                alert.messageText = "De extensie werkt niet"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
}
