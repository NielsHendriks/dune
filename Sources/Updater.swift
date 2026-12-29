// Werkt Dune bij vanuit je eigen git-repo: ophalen, bouwen, vervangen en opnieuw openen.
import AppKit

@MainActor
final class Updater {
    static let shared = Updater()
    private var isBusy = false
    var onStatus: ((String) -> Void)?
    var openPage: ((URL) -> Void)?
    /// Reden om nu niet te herstarten, bijvoorbeeld een lopende download.
    var obstacle: (() -> String?)?

    /// Vaste plek voor de broncode; bouw.sh zet hem daar neer.
    private static var source: URL { Store.shared.folder.appendingPathComponent("Bron", isDirectory: true) }
    private static var failureNote: URL { Store.shared.folder.appendingPathComponent("bijwerken-mislukt.txt") }
    private static let git = ["-c", "credential.helper=osxkeychain"]

    private struct Failure: Error { let text: String }

    /// Draait een vast programma, zonder shell, en geeft de uitvoer terug.
    private func run(_ tool: String, _ arguments: [String], input: String? = nil) async -> (ok: Bool, text: String) {
        let folder = Self.source
        return await Task.detached(priority: .userInitiated) { () -> (ok: Bool, text: String) in
            let process = Process(), output = Pipe(), entry = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.currentDirectoryURL = folder
            var environment = ProcessInfo.processInfo.environment
            environment["GIT_TERMINAL_PROMPT"] = "0"
            environment["LC_ALL"] = "C"
            environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
            process.environment = environment
            process.standardOutput = output
            process.standardError = output
            process.standardInput = entry
            do { try process.run() } catch { return (false, error.localizedDescription) }
            if let input { try? entry.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
            try? entry.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus == 0, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }

    private func git(_ arguments: [String], input: String? = nil) async -> (ok: Bool, text: String) {
        await run("/usr/bin/git", Self.git + arguments, input: input)
    }

    /// Haalt de nieuwste code op. Geeft nil als GitHub eerst wil weten wie je bent.
    private func fetchNews() async throws -> [String]? {
        guard FileManager.default.fileExists(atPath: Self.source.appendingPathComponent(".git").path) else {
            throw Failure(text: "Dune kent zijn broncode nog niet. Bouw deze versie één keer met bouw.sh, daarna werkt deze knop.")
        }
        let fetch = await git(["fetch", "--quiet", "origin", "main"])
        if !fetch.ok {
            let answer = fetch.text.lowercased()
            if ["authentication", "could not read username", "not found", "403", "401"].contains(where: { answer.contains($0) }) { return nil }
            throw Failure(text: "GitHub is niet bereikbaar.\n\n\(fetch.text.suffix(300))")
        }
        // Vergelijken met de versie die nu draait, niet met wat er al is opgehaald.
        var current = Bundle.main.object(forInfoDictionaryKey: "DuneCommit") as? String ?? "HEAD"
        if !(await git(["cat-file", "-e", current + "^{commit}"])).ok { current = "HEAD" }
        let log = await git(["log", "--format=%s", current + "..FETCH_HEAD"])
        guard log.ok else { throw Failure(text: "De lijst met wijzigingen is niet te lezen.\n\n\(log.text.suffix(300))") }
        return log.text.split(separator: "\n").map(String.init)
    }

    /// Kijkt stil of er iets nieuws is; pas nadat het een keer met de hand is gelukt.
    func checkQuietly() async {
        guard !isBusy, UserDefaults.standard.bool(forKey: "updates-werken") else { return }
        guard Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "updates-gecontroleerd") > 20 * 3600 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "updates-gecontroleerd")
        if let list = try? await fetchNews(), !list.isEmpty { onStatus?("Nieuwe versie: Dune > Werk Dune bij") }
    }

    func update() async {
        guard !isBusy else { onStatus?("Dune is al bezig met bijwerken"); return }
        isBusy = true
        defer { isBusy = false }
        do {
            onStatus?("Zoeken naar een nieuwe versie…")
            var found = try await fetchNews()
            if found == nil {
                guard await signIn() else { return }
                found = try await fetchNews()
            }
            guard let list = found else { throw Failure(text: "GitHub accepteert de sleutel niet. Controleer of hij toegang heeft tot de repo dune, met Contents op Read-only.") }
            UserDefaults.standard.set(true, forKey: "updates-werken")
            guard !list.isEmpty else { return tell("Dune is helemaal bij", "Je hebt de nieuwste versie.") }

            let alert = NSAlert()
            alert.messageText = "Nieuwe versie installeren?"
            let more = list.count > 8 ? "\nen nog \(list.count - 8)" : ""
            alert.informativeText = list.prefix(8).map { "• " + $0 }.joined(separator: "\n") + more
                + "\n\nDune bouwt de nieuwe versie en opent daarna opnieuw. Je tabbladen komen terug."
            alert.addButton(withTitle: "Installeer")
            alert.addButton(withTitle: "Later")
            guard await show(alert) == .alertFirstButtonReturn else { return }

            onStatus?("Nieuwe versie bouwen, dit duurt een minuut…")
            let take = await git(["reset", "--hard", "FETCH_HEAD"])
            guard take.ok else { throw Failure(text: "De nieuwe code is niet klaar te zetten.\n\n\(take.text.suffix(300))") }
            let build = await run("/bin/bash", ["bouw.sh", "--alleen-bouwen"])
            guard build.ok else { throw Failure(text: "Het bouwen is mislukt. Je huidige versie blijft gewoon werken.\n\n\(build.text.suffix(600))") }
            if let reason = obstacle?() { throw Failure(text: reason) }
            try replace()
        } catch {
            tell("Bijwerken is niet gelukt", (error as? Failure)?.text ?? error.localizedDescription)
        }
    }

    /// Vraagt één keer om een GitHub-sleutel. Git bewaart hem in je sleutelhanger, Dune zelf niet.
    private func signIn() async -> Bool {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "github_pat_…"
        let alert = NSAlert()
        alert.messageText = "Dune wil bij je repo op GitHub"
        alert.informativeText = "Dit hoeft maar één keer. Maak een sleutel aan die alleen de repo dune mag lezen:\n\n1. Klik op Maak sleutel.\n2. Kies bij Repository access voor Only select repositories, en dan dune.\n3. Zet bij Permissions de optie Contents op Read-only.\n4. Maak de sleutel, kies hier opnieuw Werk Dune bij en plak hem."
        alert.accessoryView = field
        alert.addButton(withTitle: "Bewaar")
        alert.addButton(withTitle: "Maak sleutel")
        alert.addButton(withTitle: "Annuleer")
        alert.window.initialFirstResponder = field
        switch await show(alert) {
        case .alertFirstButtonReturn:
            let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
                tell("Dit is geen GitHub-sleutel", "Een sleutel begint meestal met github_pat_.")
                return false
            }
            return await git(["credential", "approve"], input: "protocol=https\nhost=github.com\nusername=NielsHendriks\npassword=\(key)\n\n").ok
        case .alertSecondButtonReturn:
            if let url = URL(string: "https://github.com/settings/personal-access-tokens/new") { openPage?(url) }
            return false
        default: return false
        }
    }

    /// Een los script wacht tot Dune dicht is en zet dan de nieuwe versie neer.
    private func replace() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [Self.source.appendingPathComponent("vervang.sh").path, String(ProcessInfo.processInfo.processIdentifier),
                             Self.source.appendingPathComponent("build/Dune.app").path, Bundle.main.bundlePath, Self.failureNote.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        NSApp.terminate(nil)
    }

    /// Meldt na het opstarten of de vorige keer bijwerken misging.
    func reportLastFailure() {
        guard let text = try? String(contentsOf: Self.failureNote, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: Self.failureNote)
        tell("Dune is niet bijgewerkt", text)
    }

    private func show(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        guard let host = NSApp.keyWindow ?? NSApp.mainWindow else { return alert.runModal() }
        return await alert.beginSheetModal(for: host)
    }

    private func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        Task { _ = await show(alert) }
    }
}
