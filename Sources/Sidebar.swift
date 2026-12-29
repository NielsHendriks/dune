// De verticale tabs, met vastgezette tabs als tegels of als gewone regels.
import AppKit

@MainActor
final class SidebarView: NSView {
    unowned let owner: BrowserWindow
    private var items: [TabItem] = []
    private let newTab = NewTabItem()

    init(owner: BrowserWindow) {
        self.owner = owner
        super.init(frame: .zero)
        newTab.onClick = { [weak owner] in owner?.newTab() }
        addSubview(newTab)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }
    override var isFlipped: Bool { true }

    /// Opnieuw opbouwen als er tabs bij komen, weggaan of van plek wisselen.
    func rebuild() {
        let old = items
        items = owner.tabs.map { tab in old.first { $0.tab === tab } ?? TabItem(tab: tab, sidebar: self) }
        for item in old where !items.contains(where: { $0 === item }) { item.removeFromSuperview() }
        for item in items where item.superview == nil { addSubview(item) }
        needsLayout = true
        items.forEach { $0.refresh() }
    }

    func refresh(_ tab: Tab) { items.first { $0.tab === tab }?.refresh() }

    /// Schuift zo nodig tot het tabblad te zien is.
    func reveal(_ tab: Tab) {
        layoutSubtreeIfNeeded()
        guard let item = items.first(where: { $0.tab === tab }) else { return }
        // Het onderste tabblad: laat ook de knop Nieuw tabblad zien.
        item.scrollToVisible(item.bounds.insetBy(dx: 0, dy: -44))
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let pinned = items.filter { $0.tab.isPinned }, normal = items.filter { !$0.tab.isPinned }
        var y: CGFloat = 4

        if Store.shared.pinsAsTiles, !pinned.isEmpty {
            let gap: CGFloat = 6
            let columns = max(3, min(6, Int((width + gap) / 62)))
            let side = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            for (i, item) in pinned.enumerated() {
                item.isTile = true
                item.frame = NSRect(x: CGFloat(i % columns) * (side + gap), y: y + CGFloat(i / columns) * (48 + gap), width: side, height: 48)
            }
            y += CGFloat((pinned.count + columns - 1) / columns) * (48 + gap) + 8
        } else {
            for item in pinned {
                item.isTile = false
                item.frame = NSRect(x: 0, y: y, width: width, height: 34)
                y += 36
            }
            if !pinned.isEmpty { y += 12 }
        }
        for item in normal {
            item.isTile = false
            item.frame = NSRect(x: 0, y: y, width: width, height: 34)
            y += 36
        }
        newTab.frame = NSRect(x: 0, y: y, width: width, height: 34)
        let height = max(y + 44, superview?.bounds.height ?? 0)
        if frame.height != height { setFrameSize(NSSize(width: frame.width, height: height)) }
    }

    /// Slepen: de tab schuift mee naar de plek onder de muis, binnen zijn eigen groep.
    func drag(_ item: TabItem, to point: NSPoint) {
        guard let target = items.first(where: { $0 !== item && $0.tab.isPinned == item.tab.isPinned && $0.frame.contains(point) }) else { return }
        owner.move(item.tab, to: target.tab)
    }
}

@MainActor
class HoverView: NSView {
    private(set) var isHovered = false
    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; needsDisplay = true }

    static func drawText(_ text: String, in rect: NSRect, color: NSColor, weight: NSFont.Weight = .regular) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: weight), .foregroundColor: color, .paragraphStyle: style])
    }

    static func drawSymbol(_ name: String, in rect: NSRect, color: NSColor, size: CGFloat) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        let s = image.size
        image.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

final class NewTabItem: HoverView {
    var onClick: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            Look.hover.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        Self.drawSymbol("plus", in: NSRect(x: 9, y: 8, width: 18, height: 18), color: Look.soft, size: 12)
        Self.drawText("Nieuw tabblad", in: NSRect(x: 37, y: 9, width: bounds.width - 45, height: 18), color: Look.soft)
    }

    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() } }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Nieuw tabblad" }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

final class TabItem: HoverView {
    let tab: Tab
    private unowned let sidebar: SidebarView
    var isTile = false { didSet { if oldValue != isTile { needsDisplay = true } } }

    init(tab: Tab, sidebar: SidebarView) {
        self.tab = tab
        self.sidebar = sidebar
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    private var isActive: Bool { sidebar.owner.active === tab }
    private var closeRect: NSRect { NSRect(x: bounds.width - 28, y: 7, width: 20, height: 20) }
    private var showsSound: Bool { tab.isPlaying || tab.isMuted }
    private var soundRect: NSRect { NSRect(x: bounds.width - (isHovered || isActive ? 52 : 28), y: 7, width: 20, height: 20) }
    private enum Part { case close, sound, tab }
    private var pressed: Part?

    private func part(at event: NSEvent) -> Part {
        let point = convert(event.locationInWindow, from: nil)
        if isTile { return .tab }
        if showsSound, soundRect.contains(point) { return .sound }
        return (isHovered || isActive) && closeRect.contains(point) ? .close : .tab
    }

    func refresh() {
        toolTip = tab.title
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        if isActive { Look.page.setFill(); shape.fill() }
        else if isHovered { Look.hover.setFill(); shape.fill() }
        else if isTile { Look.tile.setFill(); shape.fill() }

        if isTile {
            if isActive { Look.accent.setStroke(); shape.lineWidth = 2; shape.stroke() }
            drawIcon(in: NSRect(x: bounds.midX - 11, y: bounds.midY - 11, width: 22, height: 22))
            if showsSound {
                Self.drawSymbol(tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", in: NSRect(x: bounds.width - 18, y: 3, width: 14, height: 14), color: Look.soft, size: 8)
            }
            return
        }
        if isActive {
            Look.line.setStroke()
            shape.stroke()
            Look.accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 9, width: 3, height: bounds.height - 18), xRadius: 1.5, yRadius: 1.5).fill()
        }
        drawIcon(in: NSRect(x: 9, y: 8.5, width: 17, height: 17))
        let showsClose = isHovered || isActive
        let taken: CGFloat = 47 + (showsClose ? 22 : 0) + (showsSound ? 22 : 0)
        Self.drawText(tab.title, in: NSRect(x: 37, y: 9, width: bounds.width - taken, height: 18),
                      color: tab.isAsleep ? Look.soft : Look.text, weight: isActive ? .medium : .regular)
        if showsSound { Self.drawSymbol(tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", in: soundRect, color: Look.soft, size: 10) }
        if showsClose { Self.drawSymbol("xmark", in: closeRect, color: Look.soft, size: 9) }
    }

    /// Tijdens het laden draait er een boog om het icoon, zo ver als de pagina is.
    private func drawIcon(in rect: NSRect) {
        guard tab.isLoading, let done = tab.webView?.estimatedProgress else { return Look.drawIcon(of: tab, in: rect) }
        Look.drawIcon(of: tab, in: rect.insetBy(dx: 3, dy: 3))
        let ring = NSBezierPath()
        ring.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, startAngle: -90, endAngle: -90 + 360 * CGFloat(max(0.08, done)))
        ring.lineWidth = 2
        Look.accent.setStroke()
        ring.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        pressed = part(at: event)
        if pressed == .tab { sidebar.owner.select(tab) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressed == .tab else { return }
        autoscroll(with: event)
        sidebar.drag(self, to: sidebar.convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        // Alleen als je ook op dit knopje begon; anders sluit een gesleept tabblad.
        let start = pressed
        pressed = nil
        guard start == part(at: event) else { return }
        if start == .close { sidebar.owner.close(tab) }
        if start == .sound { tab.toggleMute() }
    }

    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { sidebar.owner.close(tab) } }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add(tab.isPinned ? "Maak los" : "Zet vast", #selector(togglePin))
        add("Dupliceer", #selector(duplicate))
        if tab.webView != nil { add(tab.isMuted ? "Geluid aan" : "Demp", #selector(toggleMute)) }
        if tab.webView != nil, !isActive, !tab.isPinned { add("Laat slapen", #selector(sleepNow)) }
        menu.addItem(.separator())
        add("Sluit", #selector(closeTab))
        add("Sluit andere tabbladen", #selector(closeOthers))
        return menu
    }

    @objc private func togglePin() { sidebar.owner.setPinned(!tab.isPinned, tab) }
    @objc private func toggleMute() { tab.toggleMute() }
    @objc private func sleepNow() {
        let tab = tab
        Task { if !(await tab.sleep()) { tab.window.showStatus("Dit tabblad is nog ergens mee bezig") } }
    }
    @objc private func duplicate() { sidebar.owner.addTab(tab.pageURL, select: true, after: tab) }
    @objc private func closeTab() { sidebar.owner.close(tab) }
    @objc private func closeOthers() { sidebar.owner.closeOthers(than: tab) }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { (tab.isPinned ? "Vastgezet: " : "") + tab.title + (tab.isPlaying ? ", speelt geluid" : "") }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: "Sluit tabblad") { [weak self] in
            guard let self else { return false }
            self.sidebar.owner.close(self.tab)
            return true
        }]
    }
    override func accessibilityValue() -> Any? { isActive ? 1 : 0 }
    override func accessibilityPerformPress() -> Bool { sidebar.owner.select(tab); return true }
}
