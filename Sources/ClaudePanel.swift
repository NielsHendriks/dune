// Claude, vast ingebouwd als zijpaneel. Het paneel toont claude.ai met je eigen account.
import AppKit
import WebKit

enum ClaudePanel {
    static let home = URL(string: "https://claude.ai/new")!
    static let maxText = 8000

    static func isOwn(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        return ["claude.ai", "claude.com", "anthropic.com", "accounts.google.com", "appleid.apple.com", "login.microsoftonline.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Pakt de geselecteerde tekst, of anders de tekst van de hele pagina.
    static let readPage = """
    const chosen = String(getSelection() || '').trim();
    const text = chosen || (document.querySelector('article, main') || document.body).innerText || '';
    return [chosen ? 'selectie' : 'pagina', text.trim().slice(0, limit)];
    """

    /// Zet tekst in het berichtveld, maar verstuurt niets.
    static let fillMessage = """
    for (let i = 0; i < 40; i++) {
      const box = document.querySelector('div[contenteditable="true"], textarea');
      if (box) {
        box.focus();
        document.execCommand('insertText', false, text);
        await new Promise((r) => setTimeout(r, 100));
        return ((box.value || box.innerText || '').trim().length > 0);
      }
      await new Promise((r) => setTimeout(r, 250));
    }
    return false;
    """

    static func message(kind: String, title: String, url: String, text: String) -> String {
        let intro = kind == "selectie" ? "Dit is een stuk van de pagina" : "Dit is de tekst van de pagina"
        return "\(intro) \"\(title)\" (\(url)):\n\n\(text)\n\nMijn vraag: "
    }
}

/// Smalle strook waarmee je het paneel breder of smaller sleept.
final class ResizeHandle: NSView {
    var onDrag: ((CGFloat) -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) { onDrag?(event.deltaX) }
}
