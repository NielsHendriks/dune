// Het tabblad waarin je ziet en regelt wat Claude in Dune mag.
import AppKit
import WebKit

/// Beantwoordt de vragen van het tabblad. Zit alleen in de weergave van dat tabblad, dus websites kunnen er niet bij.
@MainActor
final class ClaudeAccessHandler: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let m = message.body as? [String: Any] else { return (nil, "Niet toegestaan") }
        let control = ClaudeControl.shared, site = m["site"] as? String ?? ""
        var note: String?
        switch m["kind"] as? String {
        case "load": break
        case "power": if m["on"] as? Bool == true { note = control.turnOn() } else { control.disable() }
        case "connect": note = control.connectClaudeApp()
        case "level":
            guard let level = ClaudeControl.Level(rawValue: m["level"] as? String ?? "") else { return (nil, "Onbekende keuze") }
            control.setLevel(level, site)
        case "add":
            guard let url = BookmarkLibrary.clean(site).flatMap({ URL(string: $0) }), let name = ControlPolicy.site(url) else {
                note = "Dit is geen geldig webadres."
                break
            }
            if ControlPolicy.isForbidden(name) { note = "\(name) bedient Claude nooit. Dat kun je niet aanzetten." } else { control.setLevel(.always, name) }
        case "clear": control.forgetSites()
        default: return (nil, "Onbekende opdracht")
        }
        var state = control.overview()
        if let note { state["note"] = note }
        return (state, nil)
    }
}

enum ClaudeAccessPage {
    static let html = #"""
<!doctype html><html lang="nl"><meta charset="utf-8"><title>Toegang van Claude</title>
<style>
:root{color-scheme:light dark;--bg:#faf9f5;--card:#fff;--text:#141413;--soft:#6b6a64;--line:#dedbd0;--hover:#f3f1ea;--accent:#b5532f;--on:#fff;--off:#c9c5b8}
@media(prefers-color-scheme:dark){:root{--bg:#262624;--card:#30302e;--text:#faf9f5;--soft:#a6a39a;--line:#45443f;--hover:#383734;--accent:#d97757;--on:#1f1e1d;--off:#5a5852}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:14px/1.5 -apple-system,system-ui,sans-serif;-webkit-user-select:none;user-select:none;cursor:default}
main{max-width:680px;margin:0 auto;padding:48px 24px 80px}h1{font-size:26px;line-height:1.2;margin:0 0 8px}h2{font-size:15px;margin:36px 0 10px;display:flex;align-items:center;justify-content:space-between}p{margin:0;color:var(--soft)}
.card{background:var(--card);border:1px solid var(--line);border-radius:12px}.row{display:flex;align-items:center;gap:14px;padding:14px 16px}.row+.row{border-top:1px solid var(--line)}.row>div{flex:1;min-width:0}.row b{display:block;font-weight:600;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.row small{color:var(--soft);font-size:13px;display:block}
button,select,input{font:inherit;color:inherit;border:1px solid var(--line);background:var(--card);border-radius:8px;padding:6px 12px;min-height:32px}button:hover{background:var(--hover)}:focus-visible{outline:2px solid var(--accent);outline-offset:2px}.plain{border:0;background:none;color:var(--soft);padding:4px 8px;font-size:13px;font-weight:400}
.sw{appearance:none;-webkit-appearance:none;width:44px;height:26px;min-height:0;padding:0;border:0;border-radius:13px;background:var(--off);position:relative;flex:none;transition:background .15s}.sw:after{content:"";position:absolute;left:3px;top:3px;width:20px;height:20px;border-radius:50%;background:#fff;transition:left .15s}.sw:checked{background:var(--accent)}.sw:checked:after{left:21px}
form{display:flex;gap:8px;margin-top:12px}form input{flex:1;min-width:0}.main{background:var(--accent);border-color:var(--accent);color:var(--on);font-weight:600}.main:hover{background:var(--accent);filter:brightness(1.06)}
ul{margin:10px 0 0;padding-left:18px;color:var(--soft)}li{margin:3px 0}.log .row{padding:9px 16px}.log time{color:var(--soft);font-variant-numeric:tabular-nums;font-size:13px}.none{padding:20px 16px;color:var(--soft)}
#note{margin-top:16px;padding:10px 14px;border-radius:10px;border:1px solid var(--accent);display:none}@media(prefers-reduced-motion:reduce){*{transition:none!important}}
</style>
<main><h1>Toegang van Claude</h1><p>Claude kan vanuit de Claude-app tabbladen openen, lezen, klikken en typen, met jouw aanmeldingen.</p>
<div id="note" role="status"></div>
<h2>Bediening</h2><div class="card"><div class="row"><div><b id="pl">Claude mag Dune bedienen</b><small id="pt"></small></div><input class="sw" id="power" type="checkbox" role="switch" aria-labelledby="pl"></div>
<div class="row"><div><b>Claude-app</b><small id="ct"></small></div><button id="connect">Koppel</button></div></div>
<h2>Sites <button class="plain" id="clear">Wis alle keuzes</button></h2><div class="card" id="sites"></div>
<form id="add"><input id="site" placeholder="Bijvoorbeeld admin.shopify.com" aria-label="Site toestaan" autocomplete="off" spellcheck="false"><button class="main">Sta toe</button></form>
<h2>Laatste stappen</h2><div class="card log" id="log"></div>
<h2>Wat altijd geldt</h2><ul><li>Voor een nieuwe site vraagt Claude eerst toestemming.</li><li>Bij knoppen die Dune herkent als kopen, versturen of verwijderen kijk je mee. Niet elke knop is te herkennen.</li><li>Wachtwoorden, banken, DigiD en privévensters doen nooit mee.</li></ul></main>
<script>
const $ = (id) => document.getElementById(id), el = (t, p = {}, ...k) => { const e = Object.assign(document.createElement(t), p); e.append(...k); return e; };
let undoing = 0;
async function ask(m) { draw(await webkit.messageHandlers.access.postMessage(m)); }
function draw(s) {
  const n = $('note'); if (s.note) { n.textContent = s.note; n.style.display = 'block'; clearTimeout(undoing); undoing = setTimeout(() => n.style.display = 'none', 12000); }
  $('power').checked = s.enabled; $('pt').textContent = s.enabled ? 'Aan. Tijdens een stap zie je bovenin een balk met Stop.' : 'Uit. Claude kan niets zien of doen.';
  $('ct').textContent = s.connected ? 'Gekoppeld. Ziet Claude Dune niet, sluit de Claude-app dan af met ⌘Q en open hem opnieuw.' : 'Nog niet gekoppeld.'; $('connect').textContent = s.connected ? 'Koppel opnieuw' : 'Koppel'; $('connect').className = s.connected ? '' : 'main';
  $('clear').hidden = !s.sites.length;
  if (!$('sites').contains(document.activeElement) || document.activeElement.tagName !== 'SELECT' || s.sites.length !== $('sites').querySelectorAll('select').length) $('sites').replaceChildren(...(s.sites.length ? s.sites.map((x) => {
    const pick = el('select', {}, ...[['always', 'Altijd toegestaan'], ['session', 'Tot ik Dune sluit'], ['never', 'Geblokkeerd'], ['ask', 'Vraag het opnieuw']].map(([value, textContent]) => el('option', { value, textContent })));
    pick.value = x.level; pick.setAttribute('aria-label', 'Toegang tot ' + x.site); pick.onchange = () => { pick.blur(); ask({ kind: 'level', site: x.site, level: pick.value }); };
    return el('div', { className: 'row' }, el('div', {}, el('b', { textContent: x.site, title: x.site })), pick);
  }) : [el('div', { className: 'none', textContent: 'Nog geen sites. Claude vraagt het zodra hij ergens bij wil.' })]));
  $('log').replaceChildren(...(s.log.length ? s.log.map((x) => el('div', { className: 'row' }, el('time', { textContent: new Date(x.time).toLocaleTimeString('nl-NL', { hour: '2-digit', minute: '2-digit' }) }), el('div', { textContent: x.text }), el('small', { textContent: x.site }))) : [el('div', { className: 'none', textContent: 'Claude heeft sinds het openen van Dune nog niets gedaan.' })]));
}
$('power').onchange = (e) => ask({ kind: 'power', on: e.target.checked }); $('connect').onclick = () => ask({ kind: 'connect' }); $('clear').onclick = () => ask({ kind: 'clear' });
$('add').onsubmit = (e) => { e.preventDefault(); const v = $('site').value.trim(); if (v) { $('site').value = ''; ask({ kind: 'add', site: v }); } };
window.refresh = () => ask({ kind: 'load' }); refresh();
</script></html>
"""#
}
