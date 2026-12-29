// Apple Wachtwoorden. Dune krijgt je wachtwoorden zelf nooit te zien: macOS toont ze, vraagt om Touch ID en vult in.
import AppKit
import WebKit

enum Passwords {
    static let appID = "com.apple.Passwords"

    private static let shared = #"""
    const seen = (e) => { const r = e.getBoundingClientRect(); return r.width > 1 && r.height > 1 && !e.disabled && !e.readOnly && (!e.checkVisibility || e.checkVisibility({ visibilityProperty: true })); };
    const isPass = (e) => e.type === 'password' || /current-password/i.test(e.autocomplete || '');
    const isUser = (e) => /^(text|email|tel|)$/.test(e.type) && (/username|webauthn/i.test(e.autocomplete || '')
      || /(^|[^a-z])(user(name)?|login|email|e-mail|gebruiker(snaam)?|account)([^a-z]|$)/i.test([e.name, e.id].join(' ')) && !!(e.form && (e.form.querySelector('input[type=password]') || /login|log.?in|sign.?in|inlog|aanmeld|auth/i.test([e.form.action, e.form.id, e.form.className, location.pathname].join(' ')))));
    const fields = () => [...document.querySelectorAll('input')].filter((e) => (isPass(e) || isUser(e)) && seen(e));
    """#

    /// Meldt aan Dune dat er een inlogveld op de pagina staat.
    static let watch = "(() => {\n" + shared + #"""

    let last = null;
    const tell = () => { const now = fields().length > 0; if (now !== last) { last = now; webkit.messageHandlers.duneLogin.postMessage(now); } };
    tell(); addEventListener('load', tell); addEventListener('focusin', () => setTimeout(tell, 50)); setTimeout(tell, 1500); setTimeout(tell, 4000);
    })();
    """#

    /// Kiest het veld om in te vullen, zet de cursor erin en geeft de plek terug.
    static let locate = shared + #"""

    const all = fields(), now = document.activeElement;
    const e = all.includes(now) ? now : all.find((f) => !f.value) || all.find(isPass) || all[0];
    if (!e) return null;
    e.scrollIntoView({ block: 'center' }); e.focus();
    const r = e.getBoundingClientRect(), v = window.visualViewport;
    return [r.left + Math.min(24, r.width / 2) - (v ? v.offsetLeft : 0), r.top + r.height / 2 - (v ? v.offsetTop : 0)];
    """#

    @MainActor static func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Geeft de melding door zonder het tabblad vast te houden.
@MainActor
final class LoginWatcher: NSObject, WKScriptMessageHandler {
    private weak var tab: Tab?
    init(tab: Tab) { self.tab = tab }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let found = message.body as? Bool else { return }
        tab?.loginFieldFound(found)
    }
}
