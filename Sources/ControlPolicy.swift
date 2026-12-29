// De regels voor bediening door Claude, en de scripts die daarbij in de pagina draaien.
import Foundation

enum ControlPolicy {
    /// Sites die Claude nooit bedient: zijn eigen omgeving, waar hij anders zijn eigen instellingen kan wijzigen, en banken en DigiD.
    static func isForbidden(_ site: String) -> Bool {
        var host = site.split(separator: ":").first.map(String.init) ?? site
        while host.hasSuffix(".") { host.removeLast() }
        let banks = ["ing.nl", "rabobank.nl", "abnamro.nl", "snsbank.nl", "asnbank.nl", "regiobank.nl", "knab.nl", "bunq.com", "triodos.nl", "revolut.com", "digid.nl", "mijnoverheid.nl"]
        return (banks + ["claude.ai", "claude.com", "anthropic.com"]).contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Sitenaam met poort, gelijk aan location.host in de pagina. Nil voor alles behalve http en https.
    static func site(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        guard let port = url.port, port != (scheme == "http" ? 80 : 443) else { return host }
        return "\(host):\(port)"
    }

    private static let riskyWords: Set<String> = [
        "koop", "kopen", "bestel", "bestellen", "betaal", "betalen", "betaling", "afrekenen", "reserveer", "reserveren", "boek", "boeken",
        "verstuur", "versturen", "verzend", "verzenden", "stuur", "plaats", "plaatsen", "publiceer", "publiceren", "deel", "delen", "reageer", "beantwoord",
        "verwijder", "verwijderen", "wis", "wissen", "opzeggen", "annuleer", "bevestig", "bevestigen", "akkoord", "accepteer", "accepteren", "overmaken", "overboeken",
        "installeer", "autoriseer", "goedkeuren", "ondertekenen", "uitnodigen", "inschrijven", "aanmelden", "registreren",
        "buy", "order", "pay", "purchase", "checkout", "reserve", "book", "subscribe", "send", "submit", "post", "publish", "share", "reply", "tweet",
        "delete", "remove", "erase", "discard", "confirm", "accept", "agree", "approve", "authorize", "withdraw", "install", "sign", "invite", "register",
        "ja", "yes", "ok", "oke", "doorgaan", "continue", "proceed", "toestaan", "allow", "grant", "opslaan", "bewaar", "bewaren", "save", "archiveer", "archive",
        "deactiveer", "deactiveren", "deactivate", "disable", "merge", "leegmaken", "uitschrijven", "unsubscribe", "subscription", "abonnement", "apply", "toepassen", "doneer", "donate",
        "bestelling", "afronden", "abonnee", "abonneer", "stopzetten", "beëindig", "beëindigen", "meld", "terugbetalen", "terugbetaling", "refund", "indienen", "doorsturen", "forward", "legen", "transfer", "cancel",
        "bestätigen", "kaufen", "bezahlen", "löschen", "senden", "absenden", "acheter", "payer", "envoyer", "supprimer", "confirmer",
    ]

    /// Of Dune de gebruiker eerst om een akkoord vraagt.
    static func needsApproval(name: String, isButton: Bool, submitsForm: Bool, isSearch: Bool) -> Bool {
        let words = name.lowercased().split { !$0.isLetter }.map(String.init)
        if words.contains(where: riskyWords.contains) { return true }
        if submitsForm && !isSearch { return true }
        return isButton && words.isEmpty && !isSearch // Een knop zonder naam kan alles zijn.
    }

    // MARK: Scripts. Ze draaien afgeschermd, zodat de pagina zelf er niet bij kan.

    private static let shared = #"""
    if (location.host.toLowerCase() !== site) return { error: 'moved' };
    const D = window.__dune || (window.__dune = { map: new Map(), ids: new WeakMap(), next: 1 });
    const clean = (s) => String(s || '').replace(/\s+/g, ' ').trim();
    const secret = (e) => e.matches('input') && (e.type === 'password' || D.ids.get(e)?.secret || /(^|\s)(cc-|one-time-code|current-password|new-password)/i.test(e.autocomplete || ''))
      || /(card.?number|cardnum|cvc|cvv|iban|passw|wachtwoord|pincode|credit.?card|kaartnummer|security.?code|one.?time)|(^|[^a-z])(otp|totp|mfa|2fa|bsn|pwd|ssn)([^a-z]|$)/i.test((e.name || '') + ' ' + (e.id || ''));
    const nameOf = (e) => {
      const by = (e.getAttribute('aria-labelledby') || '').split(/\s+/).map((i) => i && e.getRootNode().getElementById?.(i)?.textContent).filter(Boolean).join(' ');
      const own = e.matches('input,select,textarea') ? '' : e.innerText || e.textContent;
      const button = e.matches('input[type=submit],input[type=button],input[type=reset]') ? e.value : '';
      return clean(e.getAttribute('aria-label') || by || (e.labels && [...e.labels].map((l) => l.innerText).join(' ')) || button || own
        || e.placeholder || e.title || e.querySelector?.('img[alt]')?.alt || e.querySelector?.('svg title')?.textContent || e.name).slice(0, 120);
    };
    const roleOf = (e) => e.getAttribute('role') || (e.matches('a') ? 'link' : e.matches('button,summary,input[type=submit],input[type=button],input[type=reset],input[type=image]') ? 'button'
      : e.matches('select') ? 'select' : e.matches('input[type=checkbox]') ? 'checkbox' : e.matches('input[type=radio]') ? 'radio' : e.matches('input,textarea') || e.isContentEditable ? 'field' : 'button');
    const visible = (e) => { const r = e.getBoundingClientRect(); return r.width > 1 && r.height > 1 && (!e.checkVisibility || e.checkVisibility({ opacityProperty: true, visibilityProperty: true })); };
    const find = (r) => { const e = D.map.get(r)?.deref(); return e && e.isConnected ? e : null; };
    const searchy = (e) => e.matches('input[type=search],[role=searchbox]') || !!e.closest('form[role=search],[role=search],search') || /^(q|s|search|query|zoek|zoeken|zoekterm)$/i.test(e.name || '')
      || !!(e.form && e.form.method === 'get' && e.form.querySelector('input[type=search],input[name=q],input[name=s]'));
    const submits = (e) => { const b = e.closest('button,input[type=submit],input[type=image]'); return !!(b && b.form && (b.type === 'submit' || b.type === 'image')); };
    // Waar een klik heen gaat: de link of het formulier.
    const targetOf = (e) => {
      const a = e.closest('a[href]'); if (a) return a.href;
      if (submits(e)) { const b = e.closest('button,input'); return b.hasAttribute('formaction') ? b.formAction : (b.form.getAttribute('action') ? new URL(b.form.getAttribute('action'), location.href).href : location.href); }
      if (e.matches('input,select,textarea') && e.form?.getAttribute('action')) return new URL(e.form.getAttribute('action'), location.href).href;
      return '';
    };
    """#

    /// Bedekt tijdens een schermafbeelding wat Claude niet mag lezen.
    static let cover = shared + #"""
    if (!on) { for (const [e, old] of D.covered || []) e.style.setProperty('visibility', old[0], old[1]); D.covered = []; return { ok: true }; }
    D.covered = [];
    const other = (f) => { try { return !f.contentDocument; } catch { return true; } };
    for (const e of document.querySelectorAll('input,iframe,frame,embed,object')) {
      if (e.matches('input') ? !secret(e) : !other(e)) continue;
      D.covered.push([e, [e.style.getPropertyValue('visibility'), e.style.getPropertyPriority('visibility')]]);
      e.style.setProperty('visibility', 'hidden', 'important');
    }
    await new Promise((r) => setTimeout(r, 60));
    return { ok: true };
    """#

    static let read = shared + #"""
    D.map.clear();
    const lines = [], wanted = 'a[href],button,input:not([type=hidden]),select,textarea,summary,[contenteditable=""],[contenteditable=true],[onclick],[role=button],[role=link],[role=checkbox],[role=radio],[role=switch],[role=tab],[role=menuitem],[role=option],[role=combobox],[role=textbox]';
    const walk = (root) => {
      for (const e of root.querySelectorAll('*')) {
        if (lines.length >= 400) return;
        if (e.shadowRoot) walk(e.shadowRoot);
        if (!e.matches(wanted) || !visible(e)) continue;
        // Onthoud wachtwoordvelden, ook als de pagina ze later zichtbaar maakt.
        let info = D.ids.get(e);
        if (!info) { info = { ref: 'e' + D.next++, secret: false }; D.ids.set(e, info); }
        if (e.type === 'password') info.secret = true;
        D.map.set(info.ref, new WeakRef(e));
        const role = roleOf(e);
        let line = `[${info.ref}] ${role} "${nameOf(e)}"`;
        if (secret(e)) line += ' (afgeschermd)';
        else if (role === 'select') line += ` = "${clean(e.selectedOptions?.[0]?.text)}" opties: ${[...(e.options || [])].slice(0, 25).map((o) => clean(o.text)).join(' | ')}`;
        else if (role === 'checkbox' || role === 'radio' || role === 'switch') line += (e.checked ?? e.getAttribute('aria-checked') === 'true') ? ' (aan)' : ' (uit)';
        else if (e.matches('input,textarea') && role !== 'button' && e.value) line += ` = "${clean(e.value).slice(0, 100)}"`;
        else if (role === 'link') { try { const u = new URL(e.href); if (u.host !== location.host) line += ' -> ' + u.host; } catch {} }
        if (e.disabled || e.getAttribute('aria-disabled') === 'true') line += ' (uitgeschakeld)';
        lines.push(line);
      }
    };
    walk(document);
    const text = (document.body?.innerText || '').replace(/\n{3,}/g, '\n\n').trim();
    if (lines.length >= 400) lines.push('(Er zijn meer onderdelen; alleen de eerste 400 staan hier.)');
    return { title: document.title, text: text.slice(offset, offset + 20000), length: text.length, items: lines.join('\n') };
    """#

    static let describe = shared + #"""
    const e = find(ref);
    if (!e) return { error: 'gone' };
    return { name: nameOf(e), role: roleOf(e), secret: !!secret(e), submits: submits(e), search: !!searchy(e), target: targetOf(e), acts: e.matches('select') && (!!e.onchange || e.hasAttribute('onchange')) };
    """#

    static let click = shared + #"""
    const e = find(ref);
    if (!e || nameOf(e) !== name || targetOf(e) !== target) return { error: 'gone' };
    if (e.disabled) return { error: 'disabled' };
    e.scrollIntoView({ block: 'center', inline: 'center' });
    const r = e.getBoundingClientRect(), o = { bubbles: true, cancelable: true, composed: true, view: window, clientX: r.x + r.width / 2, clientY: r.y + r.height / 2, button: 0 };
    e.dispatchEvent(new PointerEvent('pointerdown', { ...o, pointerType: 'mouse', isPrimary: true })); e.dispatchEvent(new MouseEvent('mousedown', o));
    e.focus?.({ preventScroll: true });
    e.dispatchEvent(new PointerEvent('pointerup', { ...o, pointerType: 'mouse', isPrimary: true })); e.dispatchEvent(new MouseEvent('mouseup', o));
    e.click();
    return { ok: true };
    """#

    static let type = shared + #"""
    const e = find(ref);
    if (!e) return { error: 'gone' };
    if (secret(e)) return { error: 'secret' };
    if (e.disabled || e.readOnly) return { error: 'disabled' };
    e.scrollIntoView({ block: 'center' }); e.focus();
    if (e.matches('input,textarea')) {
      if (/^(checkbox|radio|file|submit|button|image|reset)$/.test(e.type)) return { error: 'nofield' };
      const proto = e.matches('textarea') ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(proto, 'value').set.call(e, text);
      e.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true, inputType: 'insertText', data: text })); e.dispatchEvent(new Event('change', { bubbles: true }));
    } else if (e.isContentEditable) {
      getSelection().selectAllChildren(e); document.execCommand('insertText', false, text);
    } else return { error: 'nofield' };
    if (submit) {
      const k = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true };
      const go = e.dispatchEvent(new KeyboardEvent('keydown', k)); e.dispatchEvent(new KeyboardEvent('keypress', k)); e.dispatchEvent(new KeyboardEvent('keyup', k));
      if (go && e.form && !e.matches('textarea')) e.form.requestSubmit();
    }
    return { ok: true };
    """#

    static let choose = shared + #"""
    const e = find(ref);
    if (!e) return { error: 'gone' };
    if (!e.matches('select')) return { error: 'nofield' };
    const hit = [...e.options].find((o) => clean(o.text) === clean(option)) || [...e.options].find((o) => o.value === option);
    if (!hit) return { error: 'nooption' };
    e.value = hit.value; e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true }));
    return { ok: true };
    """#

    static let scroll = shared + #"""
    const mid = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
    let box = mid;
    while (box && !(box.scrollHeight > box.clientHeight + 4 && /auto|scroll/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
    box = box || document.scrollingElement;
    const h = box.clientHeight * 0.85;
    if (direction === 'top') box.scrollTop = 0; else if (direction === 'bottom') box.scrollTop = box.scrollHeight; else box.scrollTop += direction === 'up' ? -h : h;
    return { ok: true, at: Math.round(100 * (box.scrollTop + box.clientHeight) / box.scrollHeight) };
    """#
}
