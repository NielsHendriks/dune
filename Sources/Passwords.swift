// Apple Wachtwoorden. Dune krijgt je wachtwoorden zelf nooit te zien: macOS toont ze, vraagt om Touch ID en vult in.
import AppKit
import WebKit

enum Passwords {
    static let appID = "com.apple.Passwords"

    private static let shared = #"""
    const seen = (e) => { const r = e.getBoundingClientRect(); return r.width > 1 && r.height > 1 && !e.disabled && !e.readOnly && (!e.checkVisibility || e.checkVisibility({ visibilityProperty: true })); };
    const isPass = (e) => e.type === 'password' || /current-password/i.test(e.autocomplete || '');
    // Een e-mailveld telt alleen mee als de pagina of het formulier over inloggen gaat, dus niet bij een nieuwsbrief.
    const login = /(log|sign)[-_ ]?(in|on)\b|\binlog|aanmeld|\baccounts?\b|\bo?auth2?\b|identity|\bsso\b|\bidp?\b|wachtwoord|password/i;
    const never = (e) => /new-password|one-time-code|(^|\s)cc-/i.test(e.autocomplete || '') || /(^|[^a-z])(cvc|cvv|otp|totp|2fa)([^a-z]|$)/i.test((e.name || '') + ' ' + (e.id || ''));
    // Twee wachtwoordvelden bij elkaar: een account maken of een wachtwoord wijzigen.
    const signUp = (e) => { const p = [...(e.form || document).querySelectorAll('input[type=password]')].filter(seen); return p.length > 1 || p.some((x) => /new-password/i.test(x.autocomplete || '')); };
    // Eén wachtwoordveld met een tekstveld erboven: dat bovenste is de gebruikersnaam, hoe het ook heet.
    const above = (e) => { if (!e.form || !/^(text|email|tel)$/.test(e.type)) return false; const all = [...e.form.querySelectorAll('input')].filter((x) => seen(x) && /^(text|email|tel|password)$/.test(x.type)); const i = all.findIndex((x) => x.type === 'password'); return i > 0 && all[i - 1] === e; };
    const labels = (e) => e.labels ? [...e.labels].map((l) => l.innerText).join(' ') : '';
    const isUser = (e) => above(e) || isNamedUser(e);
    const isNamedUser = (e) => /^(text|email|tel|)$/.test(e.type) && (/username|webauthn/i.test(e.autocomplete || '')
      || (e.type === 'email' || /(^|[^a-z])(user(name)?|login|e?-?mail(adres|address)?|gebruiker(snaam)?|identifier|account)([^a-z]|$)/i.test([e.name, e.id, e.placeholder, labels(e)].join(' ').replace(/([a-z])([A-Z])/g, '$1 $2')))
        && (!!e.form?.querySelector('input[type=password]') || login.test([location.host, location.pathname, document.title].join(' '))
          || !!e.form && login.test([e.form.getAttribute('action'), e.form.id, e.form.className].join(' '))) && !/news|nieuwsbrief|subscribe|zoek|search/i.test([e.form?.getAttribute('action'), e.form?.id, e.form?.className, e.name].join(' ')));
    const fields = () => [...document.querySelectorAll('input')].filter((e) => (isPass(e) || isUser(e)) && !never(e) && !signUp(e) && seen(e));
    """#

    /// Passkeys mogen van Apple alleen in browsers met een speciale toestemming, en die heeft Dune niet.
    /// Door dat eerlijk aan sites te vertellen, tonen ze het wachtwoordveld in plaats van een knop die niets doet.
    static let noPasskeys = #"""
    (() => {
      try { delete window.PublicKeyCredential; } catch {}
      const box = window.CredentialsContainer && CredentialsContainer.prototype;
      if (!box) return;
      for (const name of ['get', 'create']) {
        const old = box[name];
        if (!old) continue;
        const own = { [name](options) {
          return options && options.publicKey ? Promise.reject(new DOMException('Passkeys are not available in this browser.', 'NotSupportedError')) : old.apply(this, arguments);
        } }[name];
        Object.defineProperty(box, name, { value: own, writable: true, configurable: true, enumerable: true });
      }
    })();
    """#

    /// Meldt aan Dune dat er een inlogveld op de pagina staat.
    static let watch = "(() => {\n" + shared + #"""

    let last = null;
    const tell = () => { const now = fields().length > 0; if (now !== last) { last = now; webkit.messageHandlers.duneLogin.postMessage(now); } };
    tell(); addEventListener('load', tell); addEventListener('focusin', () => setTimeout(tell, 50)); setTimeout(tell, 1500); setTimeout(tell, 4000);

    // Bij elke echte klik in een leeg inlogveld vraagt Dune macOS om Wachtwoorden te openen, ook na een
    // mislukte login. Sluit je het venster, dan kun je gewoon typen. Klikken door scripts tellen niet mee.
    const asked = new WeakMap(), before = new WeakMap();
    let latest = -9999;
    const ask = (e, next) => {
      const now = performance.now();
      if (e.value || (!next && now - latest < 800)) return; // Een dubbelklik telt als één klik.
      latest = now; asked.set(e, now); webkit.messageHandlers.duneLogin.postMessage('open');
    };
    const wanted = (e) => e instanceof HTMLInputElement && (isPass(e) || isUser(e)) && !never(e) && !signUp(e);
    addEventListener('click', (ev) => {
      if (!ev.isTrusted) return;
      const e = ev.composedPath()[0], field = e?.closest?.('label')?.control || e;
      if (wanted(field)) ask(field);
    }, true);
    // Vult macOS de gebruikersnaam in één keer in, dan is het lege wachtwoordveld aan de beurt.
    addEventListener('input', (ev) => {
      const e = ev.composedPath()[0];
      if (!ev.isTrusted || !(e instanceof HTMLInputElement)) return;
      const grew = e.value.length - (before.get(e) || 0); before.set(e, e.value.length);
      if (grew < 4 || performance.now() - (asked.get(e) ?? -1e9) > 180000 || !isUser(e)) return;
      setTimeout(() => {
        const next = fields().find((f) => isPass(f) && !f.value && (!e.form || f.form === e.form));
        if (next) { next.focus(); ask(next, true); }
      }, 500);
    }, true);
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

    static var opensOnClick: Bool {
        get { UserDefaults.standard.object(forKey: "wachtwoorden-bij-klik") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "wachtwoorden-bij-klik") }
    }

    /// Opent het Wachtwoorden-venster van macOS bij het veld met de cursor. Dit is de opdracht achter
    /// Wijzig > AutoFill > Passwords. Apple documenteert hem niet, dus geef false als hij ontbreekt.
    @MainActor static func openPanel() -> Bool {
        let command = Selector(("_handleInsertFromPasswordsCommand:"))
        guard NSApp.responds(to: command) else { return false }
        return NSApp.sendAction(command, to: nil, from: nil)
    }

    // MARK: Sitenaam klaarzetten

    private struct Borrowed {
        var items: [NSPasteboardItem]
        var count: Int
    }
    @MainActor private static var borrowed: Borrowed?

    /// Het venster van Apple toont altijd alle logins, want alleen door Apple goedgekeurde browsers mogen filteren.
    /// Daarom staat de sitenaam even op het klembord: plakken in het zoekveld toont meteen de juiste.
    @MainActor static func lendSiteName(_ name: String) {
        giveBack()
        let board = NSPasteboard.general
        let old: [NSPasteboardItem] = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(name, forType: .string)
        // Afgesproken merkteken: klembordprogramma's slaan dit over.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.writeObjects([item])
        let count = board.changeCount
        borrowed = Borrowed(items: old, count: count)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if borrowed?.count == count { giveBack() } }
    }

    /// Zet terug wat je zelf had gekopieerd, behalve als er intussen iets nieuws op het klembord staat.
    @MainActor static func giveBack() {
        guard let old = borrowed else { return }
        borrowed = nil
        let board = NSPasteboard.general
        guard board.changeCount == old.count else { return }
        board.clearContents()
        if !old.items.isEmpty { board.writeObjects(old.items) }
    }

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
        guard message.frameInfo.isMainFrame else { return }
        if message.body as? String == "open" { tab?.loginFieldClicked() }
        else if let found = message.body as? Bool { tab?.loginFieldFound(found) }
    }
}
