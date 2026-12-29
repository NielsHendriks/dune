// Downloads: opslaan in de map Downloads, met voortgang, annuleren en een lijst.
import AppKit
import Combine
import WebKit

@MainActor
final class DownloadItem {
    enum State: Equatable { case busy, done, cancelled, failed(String) }
    let name: String
    let file: URL
    let source: URL?
    fileprivate let download: WKDownload
    fileprivate(set) var state = State.busy
    fileprivate(set) var progress = 0.0
    fileprivate(set) var bytes: Int64 = 0
    fileprivate var watcher: Set<AnyCancellable> = []

    fileprivate init(_ download: WKDownload, name: String, file: URL, source: URL?) {
        self.download = download
        self.name = name
        self.file = file
        self.source = source
    }
}

@MainActor
final class Downloads: NSObject, WKDownloadDelegate {
    static let shared = Downloads()
    var onStatus: ((String) -> Void)?
    var onChange: (() -> Void)?
    private(set) var items: [DownloadItem] = []

    static var folder: URL { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] }
    var isBusy: Bool { items.contains { $0.state == .busy } }

    private var privateOnes = Set<ObjectIdentifier>()

    func take(_ download: WKDownload, isPrivate: Bool) {
        download.delegate = self
        if isPrivate { privateOnes.insert(ObjectIdentifier(download)) }
    }

    private func item(_ download: WKDownload) -> DownloadItem? { items.first { $0.download === download } }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let clean = Safety.cleanName(suggestedFilename), source = response.url
        if let risk = Safety.downloadRisk(clean) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "\(clean) bewaren?"
            alert.informativeText = risk + "\n\nVan: \(source?.host ?? "onbekende site")" + (source?.scheme == "http" ? " (niet beveiligd)" : "")
            // Enter kiest de veilige knop.
            alert.addButton(withTitle: "Annuleer")
            alert.addButton(withTitle: "Bewaar")
            let answer: NSApplication.ModalResponse
            if let host = NSApp.keyWindow ?? NSApp.mainWindow { answer = await alert.beginSheetModal(for: host) } else { answer = alert.runModal() }
            guard answer == .alertSecondButtonReturn else {
                onStatus?("Download geannuleerd")
                return nil
            }
        }
        let name = NSString(string: clean), ext = name.pathExtension.isEmpty ? "" : "." + name.pathExtension
        var target = Downloads.folder.appendingPathComponent(clean), number = 2
        while FileManager.default.fileExists(atPath: target.path) || items.contains(where: { $0.file == target && $0.state == .busy }) {
            target = Downloads.folder.appendingPathComponent("\(name.deletingPathExtension) \(number)\(ext)")
            number += 1
        }
        let hidesSource = privateOnes.remove(ObjectIdentifier(download)) != nil
        let item = DownloadItem(download, name: target.lastPathComponent, file: target, source: hidesSource ? nil : source)
        items.insert(item, at: 0)
        if items.count > 50 { items.removeLast(items.count - 50) }
        download.progress.publisher(for: \.fractionCompleted).receive(on: DispatchQueue.main).sink { [weak self, weak item] value in
            guard let self, let item, item.state == .busy else { return }
            // Alleen bijwerken als je het kunt zien.
            guard value >= 1 || value - item.progress > 0.01 else { return }
            item.progress = value
            item.bytes = download.progress.completedUnitCount
            self.onChange?()
        }.store(in: &item.watcher)
        onStatus?("Downloaden: \(item.name)")
        onChange?()
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(download) else { return }
        // Zonder dit merkteken controleert macOS een programma niet voordat je het opent.
        if !Quarantine.mark(item.file, from: item.source), Safety.downloadRisk(item.name) != nil {
            try? FileManager.default.trashItem(at: item.file, resultingItemURL: nil)
            finish(item, .failed("Naar de prullenmand: macOS kon het niet controleren"))
            return
        }
        item.progress = 1
        finish(item, .done)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(download), item.state == .busy else { return }
        finish(item, .failed(error.localizedDescription))
    }

    private func finish(_ item: DownloadItem, _ state: DownloadItem.State) {
        item.state = state
        item.watcher.removeAll()
        switch state {
        case .done: onStatus?("Gedownload: \(item.name)")
        case .cancelled: onStatus?("Download geannuleerd")
        case .failed: onStatus?("Download mislukt: \(item.name)")
        case .busy: break
        }
        onChange?()
    }

    func cancel(_ item: DownloadItem) {
        guard item.state == .busy else { return }
        finish(item, .cancelled)
        item.download.cancel { _ in }
    }

    func open(_ item: DownloadItem) {
        guard FileManager.default.fileExists(atPath: item.file.path) else { onStatus?("Dit bestand staat er niet meer"); return }
        // Programma's open je bewust zelf in de Finder, niet met één klik in de browser.
        if Safety.downloadRisk(item.name) != nil { reveal(item) } else { NSWorkspace.shared.open(item.file) }
    }

    func reveal(_ item: DownloadItem) { NSWorkspace.shared.activateFileViewerSelecting([item.file]) }

    /// Haalt afgeronde downloads uit de lijst. De bestanden blijven staan.
    func clearList() {
        items.removeAll { $0.state != .busy }
        onChange?()
    }
}

/// Het venstertje achter de downloadknop.
@MainActor
final class DownloadListController: NSViewController {
    private let stack = NSStackView()
    private var shown: [DownloadItem] = []
    private var bars: [ObjectIdentifier: (bar: NSProgressIndicator, label: NSTextField)] = [:]

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        view = stack
        refresh()
    }

    private func label(_ text: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingMiddle
        field.toolTip = text
        return field
    }

    private func note(_ item: DownloadItem) -> String {
        switch item.state {
        case .busy: return "\(Int(item.progress * 100))%" + (item.bytes > 0 ? ", " + ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) : "")
        case .done: return item.source?.host ?? "Klaar"
        case .cancelled: return "Geannuleerd"
        case .failed(let text): return text
        }
    }

    /// Alleen de balkjes verversen als de lijst zelf niet is veranderd.
    func refresh() {
        let items = Array(Downloads.shared.items.prefix(8))
        if items.elementsEqual(shown, by: { $0 === $1 }), items.allSatisfy({ ($0.state == .busy) == (bars[ObjectIdentifier($0)] != nil) }), !items.isEmpty {
            for item in items { if let row = bars[ObjectIdentifier(item)] { row.bar.doubleValue = item.progress; row.label.stringValue = note(item) } }
            return
        }
        shown = items
        bars = [:]
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.addArrangedSubview(label("Downloads", size: 14, color: .labelColor, weight: .semibold))
        if items.isEmpty { stack.addArrangedSubview(label("Nog niets gedownload.", size: 12, color: .secondaryLabelColor)) }
        for (i, item) in items.enumerated() { stack.addArrangedSubview(row(item, i)) }
        let folder = NSButton(title: "Open map Downloads", target: self, action: #selector(openFolder(_:)))
        let clear = NSButton(title: "Wis lijst", target: self, action: #selector(clear(_:)))
        clear.isEnabled = items.contains { $0.state != .busy }
        stack.addArrangedSubview(NSStackView(views: [folder, clear]))
    }

    private func row(_ item: DownloadItem, _ index: Int) -> NSView {
        let icon = NSImageView()
        icon.image = NSWorkspace.shared.icon(forFile: item.file.path)
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let info = label(note(item), size: 11, color: .secondaryLabelColor)
        let texts = NSStackView(views: [label(item.name, size: 13, color: .labelColor), info])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        texts.widthAnchor.constraint(equalToConstant: 220).isActive = true
        if item.state == .busy {
            let bar = NSProgressIndicator()
            bar.style = .bar
            bar.isIndeterminate = false
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = item.progress
            bar.controlSize = .small
            bar.widthAnchor.constraint(equalToConstant: 220).isActive = true
            texts.insertArrangedSubview(bar, at: 1)
            bars[ObjectIdentifier(item)] = (bar, info)
        }
        let line = NSStackView(views: [icon, texts])
        line.spacing = 10
        func add(_ title: String, _ action: Selector) {
            let button = NSButton(title: title, target: self, action: action)
            button.controlSize = .small
            button.tag = index
            line.addArrangedSubview(button)
        }
        switch item.state {
        case .busy: add("Stop", #selector(cancel(_:)))
        case .done: add("Open", #selector(open(_:))); add("Toon", #selector(reveal(_:)))
        default: break
        }
        return line
    }

    private func item(_ sender: NSButton) -> DownloadItem? { shown.indices.contains(sender.tag) ? shown[sender.tag] : nil }
    @objc private func cancel(_ sender: NSButton) { if let item = item(sender) { Downloads.shared.cancel(item) } }
    @objc private func open(_ sender: NSButton) { if let item = item(sender) { Downloads.shared.open(item) } }
    @objc private func reveal(_ sender: NSButton) { if let item = item(sender) { Downloads.shared.reveal(item) } }
    @objc private func openFolder(_ sender: Any?) { NSWorkspace.shared.open(Downloads.folder) }
    @objc private func clear(_ sender: Any?) { Downloads.shared.clearList() }
}
