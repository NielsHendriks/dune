// Extensies uit Chrome en Safari, via het extensie-onderdeel van WebKit (macOS 15.4 of nieuwer).
import AppKit
import WebKit

struct InstalledExtension: Codable, Equatable {
    var id: String
    var name: String
    var source: String
    var path: String
    var isEnabled: Bool
    var chromeID: String?
    /// Een update die je hebt geweigerd omdat hij meer rechten vroeg.
    var refusedVersion: String?
    /// Rechten en sites die je hebt goedgekeurd.
    var rights: [String]?
}

enum ExtensionError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text } else { return nil } }
}

@MainActor
final class ExtensionManager: NSObject {
    static let shared = ExtensionManager(shared: ())

    let controller: WKWebExtensionController
    private(set) var installed: [InstalledExtension] = []
    private var contexts: [String: WKWebExtensionContext] = [:]
    private var problems: [String: String] = [:]
    private var isUpdating = false
    private let folder: URL
    weak var app: AppDelegate?

    private init(shared: Void) {
        // Een vaste sleutel, zodat extensies hun gegevens na een herstart terugvinden.
        let id = UUID(uuidString: "6E0F3B52-54C5-4B8F-9D0B-0A7B7D5E2C11")!
        controller = WKWebExtensionController(configuration: .init(identifier: id))
        folder = Store.shared.folder.appendingPathComponent("Extensies", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        super.init()
        controller.delegate = self
        if let data = try? Data(contentsOf: indexFile), let list = try? JSONDecoder().decode([InstalledExtension].self, from: data) {
            installed = list
        }
    }

    private var indexFile: URL { folder.appendingPathComponent("extensies.json") }

    private func save() {
        if let data = try? JSONEncoder().encode(installed) { try? data.write(to: indexFile, options: .atomic) }
    }

    func context(for item: InstalledExtension) -> WKWebExtensionContext? { contexts[item.id] }
    func problem(for item: InstalledExtension) -> String? { problems[item.id] }

    func loadAll() async {
        for item in installed where item.isEnabled { await load(item) }
    }

    private func read(_ path: String) async throws -> WKWebExtension {
        let url = URL(fileURLWithPath: path)
        if url.pathExtension == "appex" {
            guard let bundle = Bundle(url: url) else { throw ExtensionError.message("De Safari-app van deze extensie is niet meer te vinden.") }
            return try await WKWebExtension(appExtensionBundle: bundle)
        }
        return try await WKWebExtension(resourceBaseURL: url)
    }

    private func load(_ item: InstalledExtension) async {
        guard contexts[item.id] == nil else { return }
        do {
            let found = try await read(item.path)
            // Tijdens het lezen kan de extensie zijn uitgezet of verwijderd.
            guard let index = installed.firstIndex(where: { $0.id == item.id }), installed[index].isEnabled, contexts[item.id] == nil else { return }
            let context = WKWebExtensionContext(for: found)
            context.uniqueIdentifier = item.id
            context.isInspectable = true
            // Alleen wat je bij het toevoegen hebt goedgekeurd. Een Safari-extensie kan buiten Dune om zijn vernieuwd.
            let approved = Set(installed[index].rights ?? Self.rights(of: found))
            if installed[index].rights == nil { installed[index].rights = approved.sorted(); save() }
            for permission in found.requestedPermissions where approved.contains(permission.rawValue) { context.setPermissionStatus(.grantedExplicitly, for: permission) }
            for pattern in found.allRequestedMatchPatterns where approved.contains(pattern.string) { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
            // Je startpagina met agenda en taken is voor geen enkele extensie.
            if let today = try? WKWebExtension.MatchPattern(string: "http://127.0.0.1/*") { context.setPermissionStatus(.deniedExplicitly, for: today) }
            try controller.load(context)
            contexts[item.id] = context
            problems[item.id] = nil
        } catch {
            problems[item.id] = error.localizedDescription
        }
    }

    private static func rights(of webExtension: WKWebExtension) -> [String] {
        (webExtension.requestedPermissions.map { $0.rawValue } + webExtension.allRequestedMatchPatterns.map { $0.string }).sorted()
    }

    func setEnabled(_ enabled: Bool, _ item: InstalledExtension) async {
        guard let index = installed.firstIndex(where: { $0.id == item.id }) else { return }
        installed[index].isEnabled = enabled
        save()
        if enabled {
            await load(installed[index])
        } else if let context = contexts.removeValue(forKey: item.id) {
            try? controller.unload(context)
        }
    }

    func remove(_ item: InstalledExtension) async {
        await setEnabled(false, item)
        installed.removeAll { $0.id == item.id }
        save()
        // Alleen onze eigen kopie weggooien, nooit de app van een Safari-extensie.
        if item.path.hasPrefix(folder.path + "/") { try? FileManager.default.removeItem(atPath: item.path) }
    }

    // MARK: Toevoegen

    func installFromChrome(_ text: String) async throws {
        guard let id = ExtensionPackage.chromeID(text), let url = ExtensionPackage.downloadURL(id: id) else {
            throw ExtensionError.message("Dit is geen link uit de Chrome Web Store.")
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard Self.isFromGoogle(response), let zip = ExtensionPackage.zip(from: data) else {
            throw ExtensionError.message("De Chrome Web Store gaf geen extensie terug.")
        }
        try await install(folder: unpack(zip), source: "Uit de Chrome Web Store", chromeID: id)
    }

    /// Een map, .zip, .crx, of een app met een Safari-extensie erin.
    func install(file url: URL) async throws {
        if url.pathExtension == "app" { return try await installFromApp(url) }
        var isFolder: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        if isFolder.boolValue {
            let copy = try temporaryFolder()
            let target = copy.appendingPathComponent("extensie", isDirectory: true)
            try FileManager.default.copyItem(at: url, to: target)
            try await install(folder: target, source: "Uit een map", chromeID: nil)
        } else {
            guard let zip = ExtensionPackage.zip(from: try Data(contentsOf: url)) else {
                throw ExtensionError.message("Dit bestand is geen .zip of .crx.")
            }
            try await install(folder: unpack(zip), source: "Uit een bestand", chromeID: nil)
        }
    }

    private func installFromApp(_ app: URL) async throws {
        let plugins = app.appendingPathComponent("Contents/PlugIns", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? []
        let webExtensions = files.filter { file in
            guard file.pathExtension == "appex", let info = Bundle(url: file)?.infoDictionary?["NSExtension"] as? [String: Any] else { return false }
            return info["NSExtensionPointIdentifier"] as? String == "com.apple.Safari.web-extension"
        }
        guard let found = webExtensions.first else {
            throw ExtensionError.message("In deze app zit geen Safari-webextensie die Dune kan laden. Oudere Safari-extensies en losse contentblokkers werken alleen in Safari zelf.")
        }
        try await confirmAndAdd(path: found.path, source: "Uit Safari (\(app.deletingPathExtension().lastPathComponent))", chromeID: nil)
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dune-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func isFromGoogle(_ response: URLResponse) -> Bool {
        guard (response as? HTTPURLResponse)?.statusCode == 200, let url = response.url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host.hasSuffix(".google.com") || host.hasSuffix(".googleusercontent.com")
    }

    private func unpack(_ zip: Data) throws -> URL {
        let work = try temporaryFolder()
        let file = work.appendingPathComponent("extensie.zip")
        let target = work.appendingPathComponent("extensie", isDirectory: true)
        try zip.write(to: file)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", file.path, target.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ExtensionError.message("Het uitpakken is mislukt.") }
        try refuseLinks(in: target)
        return target
    }

    /// Een verwijzing in het pakket kan naar je eigen bestanden wijzen.
    private func refuseLinks(in root: URL) throws {
        for case let file as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) ?? FileManager.DirectoryEnumerator() {
            if try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true { throw ExtensionError.message("In dit pakket zitten verwijzingen naar andere bestanden. Dat is niet veilig.") }
        }
    }

    private func install(folder source: URL, source label: String, chromeID: String?) async throws {
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        // Soms zit de extensie een map dieper in de zip.
        var root = source
        let manager = FileManager.default
        if !manager.fileExists(atPath: root.appendingPathComponent("manifest.json").path) {
            let inner = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            guard let match = inner.first(where: { manager.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }) else {
                throw ExtensionError.message("Er zit geen manifest.json in, dus dit is geen browserextensie.")
            }
            root = match
        }
        let target = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.copyItem(at: root, to: target)
        do {
            try await confirmAndAdd(path: target.path, source: label, chromeID: chromeID)
        } catch {
            try? manager.removeItem(at: target)
            throw error
        }
    }

    /// Functies die de extensie vraagt, maar die WebKit niet heeft.
    func missing(at path: String) -> (essential: [String], optional: [String]) {
        let root = URL(fileURLWithPath: path)
        let file = root.appendingPathComponent(root.pathExtension == "appex" ? "Contents/Resources/manifest.json" : "manifest.json")
        guard let data = try? Data(contentsOf: file) else { return ([], []) }
        return Safety.missingFeatures(data)
    }

    private func confirmAndAdd(path: String, source: String, chromeID: String?) async throws {
        let webExtension = try await read(path)
        let name = webExtension.displayName ?? "Naamloze extensie"
        let sites = webExtension.allRequestedMatchPatterns.map { $0.string }.sorted()
        let permissions = webExtension.requestedPermissions.map { $0.rawValue }.sorted()
        let everywhere = sites.contains { $0 == "<all_urls>" || $0.hasPrefix("*://*/") || $0.hasPrefix("https://*/") }

        var text: String
        if everywhere {
            text = "De extensie kan alles lezen en aanpassen op elke site die je bezoekt."
        } else if sites.isEmpty {
            text = "De extensie vraagt geen toegang tot sites."
        } else {
            text = "De extensie krijgt toegang tot: " + sites.prefix(6).joined(separator: ", ")
            text += sites.count > 6 ? " en \(sites.count - 6) andere." : "."
        }
        let plain = Safety.explain(permissions)
        if !plain.isEmpty { text += "\n\nVerder kan ze: " + plain.joined(separator: ", ") + "." }

        let gaps = missing(at: path)
        if !gaps.essential.isEmpty {
            text = "Deze extensie werkt waarschijnlijk niet in Dune. Ze wil \(gaps.essential.joined(separator: " en ")), en dat kan WebKit niet.\n\n" + text
        } else if !gaps.optional.isEmpty {
            text += "\n\nDit deel werkt niet in Dune: \(gaps.optional.joined(separator: ", "))."
        }

        let alert = NSAlert()
        alert.messageText = gaps.essential.isEmpty ? "\(name) toevoegen?" : "\(name) toch toevoegen?"
        alert.informativeText = text
        alert.addButton(withTitle: "Voeg toe")
        alert.addButton(withTitle: "Annuleer")
        guard await show(alert) == .alertFirstButtonReturn else { throw CancellationError() }

        // Dezelfde extensie opnieuw toevoegen vervangt de oude en houdt haar gegevens.
        let old = installed.first { ($0.chromeID != nil && $0.chromeID == chromeID) || $0.path == path }
        if let old { await remove(old) }
        let item = InstalledExtension(id: old?.id ?? UUID().uuidString, name: name, source: source, path: path, isEnabled: true, chromeID: chromeID, rights: Self.rights(of: webExtension))
        installed.append(item)
        save()
        await load(item)
        if let problem = problems[item.id] { throw ExtensionError.message("\(name) is toegevoegd, maar start niet: \(problem)") }
    }

    // MARK: Bijwerken

    /// Werkt extensies uit de Chrome Web Store bij, hooguit één keer per dag. Geeft de bijgewerkte namen terug.
    @discardableResult
    func updateAll(force: Bool = false) async -> [String] {
        let last = UserDefaults.standard.double(forKey: "extensies-gecontroleerd")
        guard !isUpdating, force || Date().timeIntervalSince1970 - last > 20 * 3600 else { return [] }
        isUpdating = true
        defer { isUpdating = false }
        var done: [String] = [], reached = false
        for item in installed where item.chromeID != nil {
            do {
                if try await update(item, force: force) { done.append(item.name) }
                reached = true
            } catch {
                NSLog("Extensie %@ niet bijgewerkt: %@", item.name, error.localizedDescription)
            }
        }
        if reached || installed.allSatisfy({ $0.chromeID == nil }) { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "extensies-gecontroleerd") }
        return done
    }

    private func update(_ item: InstalledExtension, force: Bool) async throws -> Bool {
        let current = try await read(item.path)
        guard let id = item.chromeID, let version = current.version, let check = Safety.updateCheckURL(id: id, version: version) else { return false }
        let (answer, _) = try await URLSession.shared.data(from: check)
        guard let offered = Safety.offeredVersion(String(decoding: answer, as: UTF8.self)), Safety.isNewer(offered, than: version),
              force || item.refusedVersion != offered, let url = ExtensionPackage.downloadURL(id: id) else { return false }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard Self.isFromGoogle(response), let zip = ExtensionPackage.zip(from: data) else {
            throw ExtensionError.message("De Chrome Web Store gaf geen extensie terug.")
        }
        let source = try unpack(zip)
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let target = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.copyItem(at: source, to: target)
        var keepsNew = false
        defer { if !keepsNew { try? FileManager.default.removeItem(at: target) } }

        let fresh = try await read(target.path)
        guard let freshVersion = fresh.version, Safety.isNewer(freshVersion, than: version) else { return false }
        let extraRights = Set(fresh.requestedPermissions.map { $0.rawValue }).subtracting(current.requestedPermissions.map { $0.rawValue })
        let extraSites = Set(fresh.allRequestedMatchPatterns.map { $0.string }).subtracting(current.allRequestedMatchPatterns.map { $0.string })
        let extra = extraRights.sorted() + extraSites.sorted()
        // Op de achtergrond nooit een venster over je werk heen; dat komt pas als je zelf op bijwerken klikt.
        if !extra.isEmpty, !force { return false }
        if !extra.isEmpty {
            let list = Safety.explain(extraRights.sorted()) + extraSites.sorted().prefix(6)
            let ok = await ask("\(item.name) vraagt meer rechten", "Voor de nieuwe versie wil de extensie er dit bij: \(list.joined(separator: ", ")). Weiger je, dan blijft de oude versie staan.")
            if !ok, let index = installed.firstIndex(where: { $0.id == item.id }) { installed[index].refusedVersion = offered; save() }
            if !ok { return false }
        }

        // Tijdens het ophalen kan de extensie zijn uitgezet of verwijderd.
        guard let index = installed.firstIndex(where: { $0.id == item.id }) else { return false }
        if let context = contexts.removeValue(forKey: item.id) { try? controller.unload(context) }
        installed[index].path = target.path
        let oldRights = installed[index].rights
        installed[index].rights = Self.rights(of: fresh)
        if installed[index].isEnabled { await load(installed[index]) }
        guard let now = installed.firstIndex(where: { $0.id == item.id }) else { return false }
        if problems[item.id] != nil, installed[now].isEnabled {
            // De nieuwe versie start niet: terug naar de oude.
            installed[now].path = item.path
            installed[now].rights = oldRights
            await load(installed[now])
            throw ExtensionError.message("De nieuwe versie start niet.")
        }
        installed[now].refusedVersion = nil
        save()
        keepsNew = true
        if item.path.hasPrefix(folder.path + "/") { try? FileManager.default.removeItem(atPath: item.path) }
        return true
    }

    /// Sneltoetsen van extensies.
    func handle(_ event: NSEvent) -> Bool {
        contexts.values.contains { $0.performCommand(for: event) }
    }

    private func show(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        guard let host = app?.normalWindow?.window ?? NSApp.keyWindow else { return alert.runModal() }
        return await alert.beginSheetModal(for: host)
    }

    private func ask(_ title: String, _ text: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Weiger")
        alert.addButton(withTitle: "Sta toe")
        return await show(alert) == .alertSecondButtonReturn
    }
}

extension ExtensionManager: WKWebExtensionControllerDelegate {
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        app?.normalWindows ?? []
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        app?.normalWindow
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        let window = app?.normalWindow ?? app?.openWindow()
        guard let window else { return nil }
        if let url = configuration.url, let own = extensionContext.webViewConfiguration, controller.extensionContext(for: url) != nil {
            return window.addExtensionPage(url, configuration: own, select: configuration.shouldBeActive)
        }
        return window.addTab(configuration.url, select: configuration.shouldBeActive)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext) async throws {
        guard let url = extensionContext.optionsPageURL, let own = extensionContext.webViewConfiguration,
              let window = app?.normalWindow ?? app?.openWindow() else { return }
        window.addExtensionPage(url, configuration: own, select: true)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        let name = extensionContext.webExtension.displayName ?? "Een extensie"
        let ok = await ask("\(name) vraagt extra rechten", "De extensie wil: " + Safety.explain(permissions.map { $0.rawValue }.sorted()).joined(separator: ", ") + ".")
        return (ok ? permissions : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        let name = extensionContext.webExtension.displayName ?? "Een extensie"
        let ok = await ask("\(name) vraagt toegang tot een site", Set(urls.compactMap { $0.host }).sorted().joined(separator: ", "))
        return (ok ? urls : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        let name = extensionContext.webExtension.displayName ?? "Een extensie"
        let ok = await ask("\(name) vraagt toegang tot sites", matchPatterns.map { $0.string }.sorted().joined(separator: ", "))
        return (ok ? matchPatterns : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext) async throws {
        app?.normalWindow?.show(action)
    }
}
