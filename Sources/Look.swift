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

    static let side = color(0xDBE5E4, 0x1D2A2D)
    static let page = color(0xFFFFFF, 0x141D1F)
    static let tile = color(0xEEF3F3, 0x2A383B)
    static let hover = color(0xE6EEED, 0x243235)
    static let text = color(0x1C2A2D, 0xE6EEED)
    static let soft = color(0x5B6B6E, 0x93A4A6)
    static let line = color(0xC8D3D2, 0x2D3C3F)
    static let accent = color(0x16606B, 0x7CC4CC)

    /// Vaste kleur per site voor het lettertegeltje, als een site echt geen icoon heeft.
    static func letterColor(_ name: String) -> NSColor {
        let colors: [UInt32] = [0x16606B, 0xA8730F, 0x2B64B8, 0x3C7A4A, 0xB3324A, 0x8A4FA3, 0xC2502E, 0x4A56B0]
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return rgb(colors[sum % colors.count])
    }

    @MainActor static func drawIcon(of tab: Tab, in rect: NSRect) {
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

/// Vlak met een kleur die meegaat met licht en donker.
final class ColorView: NSView {
    var color: NSColor { didSet { needsDisplay = true } }
    var radius: CGFloat

    init(_ color: NSColor, radius: CGFloat = 0) {
        self.color = color
        self.radius = radius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

/// In rust gecentreerd en alleen de sitenaam; tijdens het typen het volledige adres.
final class AddressField: NSTextField {
    var fullAddress = "" { didSet { if currentEditor() == nil { showResting() } } }

    func showResting() {
        alignment = .center
        stringValue = fullAddress.isEmpty ? "" : Address.shortHost(fullAddress)
    }

    func beginEditingAddress() {
        guard currentEditor() == nil else { currentEditor()?.selectAll(nil); return }
        alignment = .left
        stringValue = fullAddress
        selectText(nil)
    }

    override func mouseDown(with event: NSEvent) {
        if currentEditor() == nil { beginEditingAddress() } else { super.mouseDown(with: event) }
    }
}
