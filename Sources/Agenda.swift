// De agendaknop linksonder: je afspraken uit Apple Agenda, zonder Dune te verlaten.
import AppKit
import EventKit

@MainActor
final class Agenda {
    static let shared = Agenda()
    private let store = EKEventStore()

    enum Answer { case events([EKEvent]), refused }

    func load(days: Int = 7) async -> Answer {
        if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            guard (try? await store.requestFullAccessToEvents()) == true else { return .refused }
        }
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: days, to: start) else { return .events([]) }
        let list = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        return .events(list.filter { $0.status != .canceled }.sorted { $0.startDate < $1.startDate })
    }

    static func openApp() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
    }
}

@MainActor
final class AgendaController: NSViewController {
    private let stack = NSStackView()
    private static let width: CGFloat = 300

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.widthAnchor.constraint(equalToConstant: Self.width + 32).isActive = true
        view = stack
        fill([label("Agenda laden…", color: .secondaryLabelColor)])
        Task { [weak self] in
            let answer = await Agenda.shared.load()
            self?.show(answer)
        }
    }

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = text
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private func fill(_ views: [NSView]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        views.forEach { stack.addArrangedSubview($0) }
    }

    private func show(_ answer: Agenda.Answer) {
        let open = NSButton(title: "Open Agenda", target: self, action: #selector(openApp(_:)))
        guard case .events(let events) = answer else {
            let text = NSTextField(wrappingLabelWithString: "Dune mag je agenda nog niet lezen. Zet Dune aan bij Privacy en beveiliging > Agenda's.")
            text.preferredMaxLayoutWidth = Self.width
            fill([text, NSStackView(views: [NSButton(title: "Open instellingen", target: self, action: #selector(openSettings(_:))), open])])
            return
        }
        let calendar = Calendar.current, day = DateFormatter(), time = DateFormatter()
        day.locale = Locale(identifier: "nl_NL")
        day.dateFormat = "EEEE d MMMM"
        time.locale = day.locale
        time.dateFormat = "HH:mm"

        var views: [NSView] = [], last: Date?
        for event in events.prefix(14) {
            // Iets dat gisteren begon en nog loopt, hoort bij vandaag.
            let date = max(calendar.startOfDay(for: event.startDate), calendar.startOfDay(for: Date()))
            if date != last {
                last = date
                let name = calendar.isDateInToday(date) ? "Vandaag" : calendar.isDateInTomorrow(date) ? "Morgen" : day.string(from: date).capitalized(with: day.locale)
                let heading = label(name, size: 12, weight: .semibold, color: calendar.isDateInToday(date) ? Look.accent : .secondaryLabelColor)
                views.append(heading)
            }
            views.append(row(event, event.isAllDay ? "Hele dag" : time.string(from: event.startDate)))
        }
        if views.isEmpty { views.append(label("Geen afspraken in de komende week.", color: .secondaryLabelColor)) }
        views.append(open)
        fill(views)
    }

    private func row(_ event: EKEvent, _ time: String) -> NSView {
        let mark = ColorView(event.calendar?.color ?? Look.accent, radius: 2)
        mark.widthAnchor.constraint(equalToConstant: 4).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 18).isActive = true
        let when = label(time, size: 12, color: .secondaryLabelColor)
        when.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let place = (event.location ?? "").split(separator: "\n").first.map(String.init) ?? ""
        let title = label(event.title ?? "Zonder titel")
        if !place.isEmpty { title.toolTip = "\(event.title ?? "")\n\(place)" }
        let line = NSStackView(views: [mark, when, title])
        line.spacing = 8
        line.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        return line
    }

    @objc private func openApp(_ sender: Any?) { Agenda.openApp() }
    @objc private func openSettings(_ sender: Any?) { Agenda.openSettings() }
}
