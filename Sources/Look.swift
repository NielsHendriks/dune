// Kleuren en kleine bouwstenen van het venster.
import AppKit

enum Look {
    private static func color(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return rgb(hex)
        }
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    static let privateSide = color(0x3A2A24, 0x3A2A24)
    static let side = color(0xF0EEE6, 0x1F1E1D)
    static let page = color(0xFFFFFF, 0x30302E)
    static let tile = color(0xFAF9F5, 0x2C2B29)
    static let hover = color(0xE4E1D5, 0x3A3936)
    static let text = color(0x141413, 0xFAF9F5)
    static let soft = color(0x6B6A64, 0xA6A39A)
    static let line = color(0xDEDBD0, 0x3D3D3A)
    static let accent = color(0xB5532F, 0xD97757)

    /// Vaste kleur per site voor het lettertegeltje, als een site echt geen icoon heeft.
    static func letterColor(_ name: String) -> NSColor {
        let colors: [UInt32] = [0xB5532F, 0x96690F, 0x3D6A9E, 0xA33D50, 0x7D5A94, 0x6B6A64]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return rgb(colors[sum % colors.count])
    }

    @MainActor static func drawIcon(of tab: Tab, in rect: NSRect) {
        if tab.isAccessPage {
            HoverView.drawSymbol("bubble.left.and.bubble.right.fill", in: rect, color: accent, size: rect.height * 0.75)
            return
        }
        if let icon = tab.icon {
            let scale = min(rect.width / icon.size.width, rect.height / icon.size.height)
            let size = NSSize(width: icon.size.width * scale, height: icon.size.height * scale)
            let target = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
            NSGraphicsContext.current?.imageInterpolation = .high
            icon.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        var name = tab.pageURL?.host ?? tab.title
        if name.hasPrefix("www.") { name = String(name.dropFirst(4)) }
        letterColor(name).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.28, yRadius: rect.width * 0.28).fill()
        let letter = String(name.prefix(1)).uppercased() as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: rect.height * 0.62, weight: .semibold), .foregroundColor: NSColor.white,
        ]
        let size = letter.size(withAttributes: attributes)
        letter.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
    }
}

/// Zet de inhoud van een venstertje in een vak met rondom dezelfde kantlijn. De eigen marge van een stapel
/// (edgeInsets) wijkt voor brede tekst, deze niet.
extension NSStackView {
    func padded(_ space: CGFloat = 16) -> NSView {
        let box = NSView()
        translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(self)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: box.topAnchor, constant: space),
            bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -space),
            leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: space),
            trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -space),
        ])
        return box
    }
}

/// Vlak met een kleur die meegaat met licht en donker.
final class ColorView: NSView {
    var color: NSColor { didSet { needsDisplay = true } }
    var radius: CGFloat
    var onClick: (() -> Void)?

    init(_ color: NSColor, radius: CGFloat = 0) {
        self.color = color
        self.radius = radius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    override var mouseDownCanMoveWindow: Bool { onClick == nil && super.mouseDownCanMoveWindow }
    override func mouseDown(with event: NSEvent) { if let onClick { onClick() } else { super.mouseDown(with: event) } }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

/// De achtergrond van het venster. In de bovenste balk kun je het venster slepen en dubbelklikken.
final class WindowBackground: NSView {
    private let color: NSColor
    var barHeight: CGFloat = 0

    init(_ color: NSColor) {
        self.color = color
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        dirtyRect.fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard convert(event.locationInWindow, from: nil).y > bounds.height - barHeight else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            // Volgt de keuze in Systeeminstellingen.
            if UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") == "Minimize" { window?.performMiniaturize(nil) } else { window?.performZoom(nil) }
        } else { window?.performDrag(with: event) }
    }
}

/// In rust gecentreerd en alleen de sitenaam; tijdens het typen het volledige adres.
final class AddressField: NSTextField {
    var fullAddress = "" { didSet { if currentEditor() == nil { showResting() } } }

    func showResting() {
        alignment = .center
        stringValue = fullAddress.isEmpty ? "" : Address.shown(fullAddress)
    }

    func beginEditingAddress() {
        guard currentEditor() == nil else { currentEditor()?.selectAll(nil); return }
        alignment = .left
        stringValue = fullAddress
        selectText(nil)
        // Nog een keer zodra de klik is afgehandeld, want die kan de selectie weer opheffen.
        DispatchQueue.main.async { [weak self] in self?.currentEditor()?.selectAll(nil) }
    }

    override func mouseDown(with event: NSEvent) {
        guard currentEditor() == nil else { return super.mouseDown(with: event) }
        // Slepen verplaatst het venster, gewoon klikken selecteert het adres.
        let start = event.locationInWindow
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp { break }
            if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 4 { window?.performDrag(with: event); return }
        }
        beginEditingAddress()
    }
}
