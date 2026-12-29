// Het geschiedenisvenster: zoeken, per dag bekijken en wissen.
import AppKit
import WebKit

@MainActor
final class HistoryWindow: NSWindowController {
    private unowned let app: AppDelegate
    private let webView: WKWebView

    init(app: AppDelegate) {
        self.app = app
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 620), configuration: configuration)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Geschiedenis"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: 520, height: 360)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Look.side
        window.contentView = webView
        window.center()
        window.setFrameAutosaveName("Geschiedenis")
        configuration.userContentController.addScriptMessageHandler(HistoryHandler(owner: self), contentWorld: .page, name: "history")
        webView.navigationDelegate = self
        webView.loadHTMLString(HistoryPage.html, baseURL: nil)
    }

    required init?(coder: NSCoder) { fatalError("Niet in gebruik") }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(webView)
        webView.evaluateJavaScript("window.reload && window.reload()", completionHandler: nil)
    }

    @objc func closeActiveTab(_ sender: Any?) { window?.performClose(nil) }

    private func pages() -> [[String: Any]] {
        Store.shared.history.map { ["title": $0.title, "url": $0.url, "date": $0.date.timeIntervalSince1970 * 1000] }
    }

    fileprivate func handle(_ m: [String: Any]) -> Any? {
        switch m["kind"] as? String {
        case "load": return pages()
        case "open":
            guard let text = m["url"] as? String, let url = URL(string: text) else { return nil }
            let target = app.mainWindow()
            target.addTab(url, select: true)
            target.window?.makeKeyAndOrderFront(nil)
            return true
        case "remove":
            Store.shared.removeHistory(urls: Set(m["urls"] as? [String] ?? []))
            return pages()
        case "clear":
            // Aantal milliseconden terug, of 0 voor alles.
            let span = (m["span"] as? NSNumber)?.doubleValue ?? 0
            Store.shared.removeHistory(since: span == 0 ? .distantPast : Date(timeIntervalSinceNow: -span / 1000))
            return pages()
        case "icons":
            var out: [String: Any] = [:]
            for url in (m["urls"] as? [String] ?? []).prefix(300) {
                if let data = IconStore.shared.png(for: URL(string: url)) { out[url] = "data:image/png;base64," + data.base64EncodedString() }
            }
            return out
        default: return nil
        }
    }
}

extension HistoryWindow: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        navigationAction.request.url?.scheme == "about" ? .allow : .cancel
    }
}

@MainActor
private final class HistoryHandler: NSObject, WKScriptMessageHandlerWithReply {
    private weak var owner: HistoryWindow?
    init(owner: HistoryWindow) { self.owner = owner }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let answer = owner?.handle(body) else { return (nil, "Niet toegestaan") }
        return (answer, nil)
    }
}

enum HistoryPage {
    static let html = #"""
<!doctype html><html lang="nl"><meta charset="utf-8"><title>Geschiedenis</title>
<style>
:root{color-scheme:light dark;--side:#f0eee6;--page:#fff;--hover:#f3f1ea;--text:#141413;--soft:#6b6a64;--line:#dedbd0;--accent:#b5532f;--on:#fff}
@media(prefers-color-scheme:dark){:root{--side:#1f1e1d;--page:#30302e;--hover:#383734;--text:#faf9f5;--soft:#a6a39a;--line:#45443f;--accent:#d97757;--on:#1f1e1d}}
*{box-sizing:border-box}html,body{height:100%}body{margin:0;background:var(--side);color:var(--text);font:13px/1.4 -apple-system,system-ui,sans-serif;user-select:none;-webkit-user-select:none;cursor:default}
main{position:absolute;inset:8px;background:var(--page);border-radius:9px;display:flex;flex-direction:column;overflow:hidden}
button,input,select{font:inherit;color:inherit}button,select{border:1px solid var(--line);background:var(--page);border-radius:7px;padding:5px 12px}button:hover{background:var(--hover)}:focus-visible{outline:2px solid var(--accent);outline-offset:1px}
.bar{display:flex;gap:8px;padding:12px;border-bottom:1px solid var(--line)}.bar input{flex:1;min-width:80px;height:30px;padding:0 12px;border:1px solid var(--line);border-radius:7px;background:none}
#list{flex:1;overflow:auto;padding:0 12px 40px}h2{font-size:13px;font-weight:600;margin:20px 10px 6px}
.r{display:flex;align-items:center;gap:12px;height:40px;padding:0 10px;border-radius:8px;width:100%}.r:hover,.r:focus-within{background:var(--hover)}
.r time{color:var(--soft);width:38px;font-variant-numeric:tabular-nums}.r a{flex:1;min-width:0;display:flex;gap:10px;align-items:baseline;color:inherit;text-decoration:none}.r b{font-weight:500;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.r small{color:var(--soft);font-size:12px;flex:none;max-width:40%;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
.r button{opacity:0;padding:3px 9px}.r:hover button,.r button:focus-visible{opacity:1}.i{width:18px;height:18px;border-radius:4px;flex:none;object-fit:contain}
.none{padding:56px 24px;text-align:center;color:var(--soft);font-size:14px}
dialog{border:1px solid var(--line);border-radius:12px;background:var(--page);color:var(--text);padding:20px;width:360px}dialog::backdrop{background:#0005}dialog h2{margin:0 0 12px;font-size:15px}dialog select{width:100%;margin-bottom:16px;height:32px}.end{display:flex;justify-content:flex-end;gap:8px}.main{background:var(--accent);border-color:var(--accent);color:var(--on);font-weight:600}.main:hover{background:var(--accent)}
</style>
<main><div class="bar"><input id="q" type="search" placeholder="Zoek in geschiedenis" aria-label="Zoek in geschiedenis"><button id="clear">Wis…</button></div><div id="list"></div></main>
<dialog id="dlg"><form method="dialog"><h2>Geschiedenis wissen</h2><select id="span" aria-label="Periode"><option value="3600000">Het laatste uur</option><option value="86400000">De laatste 24 uur</option><option value="604800000">De laatste 7 dagen</option><option value="0">Alles</option></select><div class="end"><button value="no">Annuleer</button><button class="main" value="yes">Wis</button></div></form></dialog>
<script>
const $ = (id) => document.getElementById(id), ask = (m) => webkit.messageHandlers.history.postMessage(m);
const norm = (s) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
const el = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
const host = (u) => { try { return new URL(u).host.replace(/^www\./, '') || u; } catch { return u; } };
let pages = [], shown = [], limit = 150, icons = {}, asking = false;
const dayName = (d) => { const t = new Date(), y = new Date(); y.setDate(y.getDate() - 1); const k = d.toDateString(); return k === t.toDateString() ? 'Vandaag' : k === y.toDateString() ? 'Gisteren' : d.toLocaleDateString('nl-NL', { weekday: 'long', day: 'numeric', month: 'long', year: d.getFullYear() === t.getFullYear() ? undefined : 'numeric' }); };
function draw() {
  const words = norm($('q').value).split(/\s+/).filter(Boolean);
  shown = pages.filter((p) => { const t = norm(p.title + ' ' + p.url); return words.every((w) => t.includes(w)); });
  const out = []; let last = '';
  for (const p of shown.slice(0, limit)) {
    const d = new Date(p.date), day = dayName(d);
    if (day !== last) { last = day; out.push(el('h2', { textContent: day[0].toUpperCase() + day.slice(1) })); }
    const img = el('img', { className: 'i', alt: '' }), src = icons[host(p.url)]; if (src) img.src = src; else img.style.visibility = 'hidden';
    const a = el('a', { href: p.url, title: p.url }, el('b', { textContent: p.title || host(p.url) }), el('small', { textContent: host(p.url) }));
    a.onclick = (e) => { e.preventDefault(); ask({ kind: 'open', url: p.url }); };
    const x = el('button', { textContent: 'Verwijder' }); x.onclick = async () => { pages = await ask({ kind: 'remove', urls: [p.url] }); draw(); };
    out.push(el('div', { className: 'r' }, el('time', { textContent: d.toLocaleTimeString('nl-NL', { hour: '2-digit', minute: '2-digit' }) }), img, a, x));
  }
  const y = $('list').scrollTop;
  $('list').replaceChildren(...(out.length ? out : [el('div', { className: 'none', textContent: words.length ? 'Niets gevonden. Probeer een ander woord.' : 'Nog geen geschiedenis.' })])); $('list').scrollTop = y;
  loadIcons();
}
async function loadIcons() {
  if (asking) return; const want = new Map(); for (const p of shown.slice(0, limit)) { const h = host(p.url); if (!(h in icons) && !want.has(h)) want.set(h, p.url); } if (!want.size) return;
  asking = true; const got = await ask({ kind: 'icons', urls: [...want.values()] }); asking = false; for (const [h, u] of want) icons[h] = got[u] || null; if (Object.keys(got).length) draw();
}
$('q').oninput = () => { limit = 150; $('list').scrollTop = 0; draw(); };
$('list').onscroll = () => { const l = $('list'); if (limit < shown.length && l.scrollTop + l.clientHeight > l.scrollHeight - 400) { limit += 150; draw(); } };
$('clear').onclick = () => $('dlg').showModal();
$('dlg').onclose = async () => { if ($('dlg').returnValue === 'yes') { pages = await ask({ kind: 'clear', span: +$('span').value }); draw(); } $('dlg').returnValue = ''; };
addEventListener('keydown', (e) => { if (e.metaKey && e.key === 'f') { e.preventDefault(); $('q').select(); } else if (e.key === 'Escape' && $('q').value) { $('q').value = ''; draw(); } });
window.reload = async () => { pages = await ask({ kind: 'load' }); draw(); };
reload();
</script></html>
"""#
}
