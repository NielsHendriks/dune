// De lijst onder de zoekbalk.
import AppKit

final class SuggestionView: NSView {
    private(set) var items: [Suggestion] = []
    private(set) var selected: Int?
    private var rows: [SuggestionRow] = []
    var onPick: ((Suggestion) -> Void)?
    var height: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Look.page.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        Look.line.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10).stroke()
    }

    func show(_ new: [Suggestion]) {
        let keep = selected.flatMap { items.indices.contains($0) ? items[$0] : nil }
        items = new
        selected = keep.flatMap { old in new.firstIndex(of: old) }
        rows.forEach { $0.removeFromSuperview() }
        rows = new.enumerated().map { index, item in
            let row = SuggestionRow(item)
            row.isSelected = index == selected
            row.onClick = { [weak self] in self?.onPick?(item) }
            addSubview(row)
            return row
        }
        isHidden = new.isEmpty
        height?.constant = CGFloat(new.count) * 36 + 12
        needsLayout = true
        needsDisplay = true
    }

    func hide() { if !isHidden { show([]) }; selected = nil }

    /// Omhoog of omlaag; voorbij de rand staat er niets meer gekozen.
    func move(_ step: Int) -> Suggestion? {
        guard !items.isEmpty else { return nil }
        let next = (selected ?? (step > 0 ? -1 : items.count)) + step
        selected = items.indices.contains(next) ? next : nil
        for (i, row) in rows.enumerated() { row.isSelected = i == selected }
        return selected.map { items[$0] }
    }

    var current: Suggestion? { selected.flatMap { items.indices.contains($0) ? items[$0] : nil } }

    override func layout() {
        super.layout()
        for (i, row) in rows.enumerated() { row.frame = NSRect(x: 6, y: 6 + CGFloat(i) * 36, width: bounds.width - 12, height: 36) }
    }
}

final class SuggestionRow: HoverView {
    private let item: Suggestion
    var onClick: (() -> Void)?
    var isSelected = false { didSet { needsDisplay = true } }

    init(_ item: Suggestion) {
        self.item = item
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    private var hint: String {
        switch item.kind {
        case .tab: return "Ga naar tabblad"
        case .bookmark: return "Bladwijzer"
        case .history: return Address.shortHost(item.value)
        case .query: return ""
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected || isHovered {
            (isSelected ? Look.side : Look.hover).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 7, yRadius: 7).fill()
        }
        let iconBox = NSRect(x: 10, y: 9, width: 18, height: 18)
        if item.kind == .query {
            Self.drawSymbol("magnifyingglass", in: iconBox, color: Look.soft, size: 12)
        } else if let icon = IconStore.shared.cached(for: URL(string: item.value)) {
            icon.draw(in: iconBox, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            Self.drawSymbol("globe", in: iconBox, color: Look.soft, size: 13)
        }
        let side: CGFloat = item.kind == .query ? 0 : 190
        let title = item.title.isEmpty ? Address.shortHost(item.value) : item.title
        Self.drawText(title, in: NSRect(x: 40, y: 10, width: max(60, bounds.width - 56 - side), height: 18), color: Look.text)
        if side > 0 { Self.drawText(hint, in: NSRect(x: bounds.width - side - 6, y: 10, width: side, height: 18), color: Look.soft) }
    }

    // Al bij het indrukken, anders is de lijst weg voordat de klik binnenkomt.
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { item.title + (hint.isEmpty ? "" : ", " + hint) }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}
