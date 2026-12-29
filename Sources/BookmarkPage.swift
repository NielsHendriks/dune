// De inhoud van het bladwijzervenster.
import Foundation

enum BookmarkPage {
    static let html = #"""
<!doctype html><html lang="nl"><meta charset="utf-8"><title>Bladwijzers</title>
<style>
:root{color-scheme:light dark;--side:#f0eee6;--page:#fff;--hover:#f3f1ea;--pick:#f6e4db;--text:#141413;--soft:#6b6a64;--line:#dedbd0;--accent:#b5532f;--on:#fff}
@media(prefers-color-scheme:dark){:root{--side:#1f1e1d;--page:#30302e;--hover:#383734;--pick:#4d382e;--text:#faf9f5;--soft:#a6a39a;--line:#45443f;--accent:#d97757;--on:#1f1e1d}}
*{box-sizing:border-box}html,body{height:100%}body{margin:0;display:grid;grid-template-columns:232px 1fr;background:var(--side);color:var(--text);font:13px/1.4 -apple-system,system-ui,sans-serif;user-select:none;-webkit-user-select:none;cursor:default}
button,input,select{font:inherit;color:inherit}button{border:1px solid var(--line);background:var(--page);border-radius:7px;padding:5px 12px}button:hover{background:var(--hover)}button:focus-visible,input:focus-visible,select:focus-visible,[tabindex]:focus-visible{outline:2px solid var(--accent);outline-offset:1px}
.main{background:var(--accent);border-color:var(--accent);color:var(--on);font-weight:600}.main:hover{background:var(--accent);filter:brightness(1.06)}
aside{padding:14px 10px;overflow:auto;display:flex;flex-direction:column;gap:1px}
.f{display:flex;align-items:center;gap:8px;height:32px;padding:0 10px;border-radius:8px;border:0;background:none;text-align:left;width:100%}.f:hover{background:var(--hover)}.f.on{background:var(--page);font-weight:600}.f span{flex:1;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.f small{color:var(--soft);font-weight:400;font-variant-numeric:tabular-nums}.f.drop{outline:2px solid var(--accent);outline-offset:-2px}.f svg{flex:none;color:var(--soft)}.new{color:var(--soft);margin-top:6px}
section{display:flex;flex-direction:column;min-width:0;background:var(--page);margin:8px 8px 8px 0;border-radius:9px;overflow:hidden;position:relative}
.bar{display:flex;gap:8px;padding:12px;border-bottom:1px solid var(--line)}.bar input{flex:1;min-width:80px;height:30px;padding:0 12px;border:1px solid var(--line);border-radius:7px;background:none}
.head{display:flex;align-items:center;gap:8px;padding:14px 20px 8px}h1{font-size:17px;font-weight:600;margin:0;flex:1;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.head button{padding:3px 10px;color:var(--soft)}
#list{flex:1;overflow:auto;padding:0 12px 60px;outline:none}
.r{display:flex;align-items:center;gap:12px;height:44px;padding:0 10px;border-radius:8px;position:relative}.r:hover{background:var(--hover)}.r.on{background:var(--pick)}.r.above:before{content:"";position:absolute;left:8px;right:8px;top:-1px;height:2px;background:var(--accent)}
.i{flex:none;width:20px;height:20px;border-radius:5px;object-fit:contain;display:grid;place-items:center;font-size:11px;font-weight:600;color:#fff}.t{flex:1;min-width:0}.t b,.t small{display:block;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}.t b{font-weight:500}.t small{color:var(--soft);font-size:12px}
.r button{opacity:0;padding:3px 9px}.r:hover button,.r:focus-within button,.r.on button{opacity:1}
.none{padding:56px 24px;text-align:center;color:var(--soft)}.none p{margin:0 auto 16px;max-width:360px;font-size:14px}
#toast{position:absolute;left:50%;bottom:16px;transform:translateX(-50%);display:none;align-items:center;gap:12px;background:var(--text);color:var(--page);border-radius:9px;padding:8px 8px 8px 16px;max-width:92%;width:max-content;white-space:nowrap}#toast button{background:none;border-color:transparent;color:inherit;font-weight:600;text-decoration:underline}
dialog{border:1px solid var(--line);border-radius:12px;background:var(--page);color:var(--text);padding:20px;width:400px;box-shadow:0 18px 50px #0006}dialog::backdrop{background:#0005}dialog h2{font-size:15px;margin:0 0 14px}dialog label{display:block;color:var(--soft);margin-bottom:12px}dialog input,dialog select{display:block;width:100%;height:32px;margin-top:4px;padding:0 10px;border:1px solid var(--line);border-radius:7px;background:var(--page);color:var(--text)}
.err{color:var(--accent);min-height:18px;margin:0 0 10px}.end{display:flex;justify-content:flex-end;gap:8px}.pick{display:flex;flex-direction:column;gap:8px;margin-bottom:16px}.pick button{text-align:left;padding:9px 12px}
</style>
<aside id="folders" aria-label="Mappen"></aside>
<section><div class="bar"><input id="q" type="search" placeholder="Zoek in bladwijzers" aria-label="Zoek in bladwijzers"><button id="add">Voeg toe</button><button id="imp">Importeer</button><button id="exp">Exporteer</button></div>
<div class="head"><h1 id="title"></h1><button id="sort">Sorteer op naam</button><button id="ren">Hernoem</button><button id="del">Verwijder map</button><button id="all">Verwijder alles</button></div>
<div id="list" tabindex="0" role="listbox" aria-multiselectable="true" aria-label="Bladwijzers"></div><div id="toast" role="status"><span></span><button>Ongedaan maken</button></div></section>
<dialog id="dlg"></dialog>
<script>
const $ = (id) => document.getElementById(id), ask = (m) => webkit.messageHandlers.bookmarks.postMessage(m);
const ALL = '*', norm = (s) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
let data = { pages: [], folders: [] }, folder = ALL, picked = new Set(), anchor = null, shown = [], limit = 200, icons = {}, toastTimer;
const el = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
const nameOf = (p) => p.slice(p.lastIndexOf('/') + 1), host = (u) => { try { return new URL(u).host.replace(/^www\./, '') || u; } catch { return u; } };
const svg = (d) => { const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'); for (const [k, v] of Object.entries({ width: 15, height: 15, viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'stroke-width': 1.9, 'stroke-linejoin': 'round', 'aria-hidden': true })) s.setAttribute(k, v); const p = document.createElementNS(s.namespaceURI, 'path'); p.setAttribute('d', d); s.append(p); return s; };
const COLORS = ['#b5532f', '#96690f', '#3d6a9e', '#a33d50', '#7d5a94'];

function folderRow(path, label, count, depth, icon) {
  const b = el('button', { className: 'f' + (folder === path ? ' on' : ''), title: label }, svg(icon), el('span', { textContent: label }), el('small', { textContent: count || '' }));
  b.style.paddingLeft = 10 + depth * 16 + 'px';
  b.onclick = () => { folder = path; picked.clear(); limit = 200; $('q').value = ''; draw(); };
  if (path && path !== ALL) { b.draggable = true; b.ondragstart = (e) => { e.dataTransfer.setData('dune/folder', path); }; b.ondblclick = () => renameFolder(path); }
  if (path !== ALL) {
    b.ondragover = (e) => { e.preventDefault(); b.classList.add('drop'); }; b.ondragleave = () => b.classList.remove('drop');
    b.ondrop = (e) => {
      e.preventDefault(); const map = e.dataTransfer.getData('dune/folder');
      if (map) { if (map !== path && !path.startsWith(map + '/')) change({ kind: 'relocate', path: map, to: (path ? path + '/' : '') + nameOf(map) }, 'Map verplaatst'); else draw(); }
      else if (picked.size) change({ kind: 'move', urls: [...picked], folder: path }, moved(picked.size));
    };
  }
  return b;
}
const moved = (n) => n === 1 ? 'Bladwijzer verplaatst' : n + ' bladwijzers verplaatst';
const FOLDER = 'M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z', STAR = 'M12 4l2.5 5.2 5.5.8-4 4 1 5.7-5-2.7-5 2.7 1-5.7-4-4 5.5-.8z', PLUS = 'M12 5v14M5 12h14';

function draw() {
  if (folder !== ALL && folder && !data.folders.includes(folder)) folder = ALL;
  const count = {}; for (const p of data.pages) count[p.folder] = (count[p.folder] || 0) + 1;
  const rows = [folderRow(ALL, 'Alle bladwijzers', data.pages.length, 0, STAR), folderRow('', 'Zonder map', count[''], 0, FOLDER)];
  const walk = (parent, depth) => { for (const f of data.folders) if ((f.includes('/') ? f.slice(0, f.lastIndexOf('/')) : '') === parent) { rows.push(folderRow(f, nameOf(f), count[f], depth, FOLDER)); walk(f, depth + 1); } };
  walk('', 0);
  const add = el('button', { className: 'f new' }, svg(PLUS), el('span', { textContent: 'Nieuwe map' })); add.onclick = newFolder;
  const y = $('folders').scrollTop; $('folders').replaceChildren(...rows, add); $('folders').scrollTop = y;

  const words = norm($('q').value).split(/\s+/).filter(Boolean);
  shown = data.pages.filter((p) => words.length ? words.every((w) => norm(p.title + ' ' + p.url + ' ' + p.folder).includes(w)) : folder === ALL || p.folder === folder);
  const urls = new Set(shown.map((p) => p.url)); for (const u of picked) if (!urls.has(u)) picked.delete(u);
  $('title').textContent = words.length ? (shown.length === 1 ? '1 resultaat' : shown.length + ' resultaten') : folder === ALL ? 'Alle bladwijzers' : folder ? nameOf(folder) : 'Zonder map';
  const real = !words.length && folder !== ALL; $('sort').hidden = !real || shown.length < 2; $('ren').hidden = $('del').hidden = !real || !folder; $('all').hidden = words.length || folder !== ALL || !(data.pages.length || data.folders.length);
  drawList(!!words.length);
}
function drawList(searching) {
  const list = $('list'), y = list.scrollTop;
  if (!shown.length) {
    const box = el('div', { className: 'none' }), first = !data.pages.length;
    box.append(el('p', { textContent: searching ? 'Niets gevonden. Probeer een ander woord.' : first ? 'Nog geen bladwijzers. Haal ze uit je andere browser, of druk op een pagina op ⌘D.' : 'Deze map is leeg. Sleep er bladwijzers naartoe.' }));
    if (first && !searching) { const b = el('button', { className: 'main', textContent: 'Importeer bladwijzers' }); b.onclick = importDialog; box.append(b); }
    return list.replaceChildren(box);
  }
  list.replaceChildren(...shown.slice(0, limit).map((p) => {
    const r = el('div', { className: 'r' + (picked.has(p.url) ? ' on' : ''), draggable: true, title: p.url }); r.setAttribute('role', 'option'); r.setAttribute('aria-selected', picked.has(p.url)); r.dataset.url = p.url;
    const h = host(p.url), src = icons[h]; let icon;
    if (src) icon = el('img', { className: 'i', src, alt: '', draggable: false }); else { icon = el('span', { className: 'i', textContent: (h[0] || '?').toUpperCase() }); icon.style.background = COLORS[[...h].reduce((a, c) => a + c.charCodeAt(0), 0) % COLORS.length]; }
    const edit = el('button', { textContent: 'Wijzig' }); edit.onclick = (e) => { e.stopPropagation(); editDialog(p); };
    r.append(icon, el('div', { className: 't' }, el('b', { textContent: p.title || h }), el('small', { textContent: h + (p.folder && (searching || folder === ALL) ? ' in ' + p.folder.replaceAll('/', ' › ') : '') })), edit);
    r.onclick = (e) => pick(p.url, e); r.ondblclick = () => ask({ kind: 'open', urls: [p.url] });
    r.ondragstart = (e) => { if (!picked.has(p.url)) { picked = new Set([p.url]); mark(); } e.dataTransfer.setData('text/uri-list', p.url); e.dataTransfer.effectAllowed = 'move'; };
    if (!searching && folder !== ALL) { r.ondragover = (e) => { if (e.dataTransfer.types.includes('dune/folder')) return; e.preventDefault(); r.classList.add('above'); }; r.ondragleave = () => r.classList.remove('above'); r.ondrop = (e) => { e.preventDefault(); e.stopPropagation(); r.classList.remove('above'); if (e.dataTransfer.types.includes('dune/folder')) return; if (picked.size && !picked.has(p.url)) change({ kind: 'move', urls: [...picked], folder, before: p.url }); }; }
    return r;
  }));
  list.scrollTop = y; loadIcons();
}
const mark = () => { for (const r of $('list').children) { const on = picked.has(r.dataset.url); r.classList.toggle('on', on); r.setAttribute('aria-selected', on); } };
function pick(url, e) {
  if (e.shiftKey && anchor) { const a = shown.findIndex((p) => p.url === anchor), b = shown.findIndex((p) => p.url === url); if (a >= 0) picked = new Set(shown.slice(Math.min(a, b), Math.max(a, b) + 1).map((p) => p.url)); }
  else if (e.metaKey) { picked.has(url) ? picked.delete(url) : picked.add(url); anchor = url; } else { picked = new Set([url]); anchor = url; }
  mark(); $('list').focus({ preventScroll: true });
}
let asking = false;
async function loadIcons() {
  const want = [...new Set(shown.slice(0, limit).map((p) => p.url))].filter((u) => !(host(u) in icons)); if (!want.length || asking) return; asking = true;
  const got = await ask({ kind: 'icons', urls: want }); asking = false; let any = false; for (const u of want) { icons[host(u)] = got[u] || icons[host(u)] || null; any = any || !!got[u]; } if (any) drawList(!!$('q').value.trim());
}
async function change(message, text, undo = true) {
  const r = await ask(message); if (r.error) return r; data = r; draw(); if (text) toast(text, undo); return r;
}
function toast(text, undo) { const t = $('toast'); t.firstChild.textContent = text; t.lastChild.style.display = undo ? '' : 'none'; t.style.paddingRight = undo ? '8px' : '16px'; t.style.display = 'flex'; clearTimeout(toastTimer); toastTimer = setTimeout(() => t.style.display = 'none', 8000); }
const undo = async () => { $('toast').style.display = 'none'; const r = await change({ kind: 'undo' }); if (r.undone) toast('Ongedaan gemaakt', false); };
$('toast').lastChild.onclick = undo;
const removePicked = () => { const n = picked.size; if (n) change({ kind: 'remove', urls: [...picked] }, n === 1 ? 'Bladwijzer verwijderd' : n + ' bladwijzers verwijderd'); };

function dialog(title, fields, ok, run) {
  const d = $('dlg'), err = el('p', { className: 'err' }), form = el('form', { method: 'dialog' }, el('h2', { textContent: title }));
  for (const f of fields) { const i = f.options ? el('select', {}, ...f.options.map(([v, l]) => el('option', { value: v, textContent: l }))) : el('input', { type: 'text', spellcheck: false }); i.name = f.name; i.value = f.value ?? ''; form.append(el('label', { textContent: f.label }, i)); }
  const no = el('button', { type: 'button', textContent: 'Annuleer' }); no.onclick = () => d.close();
  form.append(err, el('div', { className: 'end' }, no, el('button', { className: 'main', textContent: ok })));
  form.onsubmit = async (e) => { e.preventDefault(); const r = await run(Object.fromEntries(new FormData(form))); if (r?.error) err.textContent = r.error; else d.close(); };
  d.replaceChildren(form); d.showModal(); form.querySelector('input,select')?.select?.();
}
const folderOptions = () => [['', 'Zonder map'], ...data.folders.slice().sort((a, b) => a.localeCompare(b)).map((f) => [f, f.replaceAll('/', ' › ')])];
const here = () => folder === ALL ? '' : folder;
const editDialog = (p) => dialog('Bladwijzer wijzigen', [{ name: 'title', label: 'Naam', value: p.title }, { name: 'newURL', label: 'Adres', value: p.url }, { name: 'folder', label: 'Map', value: p.folder, options: folderOptions() }], 'Bewaar', (v) => change({ kind: 'edit', url: p.url, ...v }, 'Bewaard'));
const newFolder = () => dialog('Nieuwe map', [{ name: 'name', label: 'Naam' }, { name: 'parent', label: 'In', value: here(), options: folderOptions() }], 'Maak map', async (v) => { const r = await change({ kind: 'newFolder', ...v }, 'Map gemaakt'); if (r.path) { folder = r.path; draw(); } return r; });
const renameFolder = (path) => dialog('Map hernoemen', [{ name: 'name', label: 'Naam', value: nameOf(path) }], 'Bewaar', async (v) => { const r = await change({ kind: 'rename', path, name: v.name }, 'Map hernoemd'); if (r.path) { folder = r.path; draw(); } return r; });
$('add').onclick = () => dialog('Bladwijzer toevoegen', [{ name: 'url', label: 'Adres' }, { name: 'title', label: 'Naam' }, { name: 'folder', label: 'Map', value: here(), options: folderOptions() }], 'Voeg toe', (v) => change({ kind: 'add', ...v }, 'Toegevoegd'));
$('ren').onclick = () => renameFolder(folder);
$('del').onclick = () => { const n = data.pages.filter((p) => p.folder === folder || p.folder.startsWith(folder + '/')).length, name = nameOf(folder); change({ kind: 'deleteFolder', path: folder }, `Map ${name} verwijderd` + (n ? `, met ${n} ${n === 1 ? 'bladwijzer' : 'bladwijzers'}` : '')); };
$('all').onclick = () => { const n = data.pages.length; change({ kind: 'removeAll' }, n === 1 ? 'De bladwijzer is verwijderd' : `Alle ${n} bladwijzers verwijderd`); };
$('sort').onclick = () => change({ kind: 'sort', folder }, 'Gesorteerd op naam');
$('exp').onclick = async () => { const r = await ask({ kind: 'export' }); if (r.saved) toast('Bladwijzers bewaard als bestand', false); };
$('imp').onclick = importDialog;
async function importDialog() {
  const d = $('dlg'), found = await ask({ kind: 'sources' }), box = el('div', { className: 'pick' }), err = el('p', { className: 'err' });
  const go = async (source) => {
    const r = await ask({ kind: 'import', source }); if (r.cancelled) return; if (r.error) { err.textContent = r.error; return; }
    d.close(); data = r; folder = ALL; draw(); toast(`${r.added} toegevoegd` + (r.double ? `, ${r.double} had je al` : '') + (r.skipped ? `, ${r.skipped} overgeslagen` : ''), r.added > 0);
  };
  for (const s of found) { const b = el('button', { textContent: 'Uit ' + s.name }); b.onclick = () => go(s.id); box.append(b); }
  const file = el('button', { textContent: 'Uit een bestand (Safari, Firefox of een andere browser)' }); file.onclick = () => go('file'); box.append(file);
  const no = el('button', { textContent: 'Annuleer' }); no.onclick = () => d.close();
  d.replaceChildren(el('h2', { textContent: 'Bladwijzers importeren' }), box, el('p', { style: 'color:var(--soft);margin:0 0 12px', textContent: 'In Safari maak je het bestand via Archief > Exporteer. Wat je al hebt, komt er niet dubbel in.' }), err, el('div', { className: 'end' }, no)); d.showModal();
}
// Onder de laatste regel loslaten zet de bladwijzer achteraan.
const toEnd = (e) => folder !== ALL && !$('q').value && picked.size && !e.dataTransfer.types.includes('dune/folder');
$('list').ondragover = (e) => { if (e.target === $('list') && toEnd(e)) e.preventDefault(); };
$('list').ondrop = (e) => { if (e.target === $('list') && toEnd(e)) { e.preventDefault(); change({ kind: 'move', urls: [...picked], folder }); } };
$('q').oninput = () => { limit = 200; $('list').scrollTop = 0; draw(); };
$('list').onscroll = () => { const l = $('list'); if (limit < shown.length && l.scrollTop + l.clientHeight > l.scrollHeight - 400) { limit += 200; drawList(!!$('q').value.trim()); } };
addEventListener('keydown', (e) => {
  if ($('dlg').open) return; const typing = e.target.matches('input,select');
  if (e.metaKey && e.key === 'f') { e.preventDefault(); $('q').select(); }
  else if (e.key === 'Escape' && $('q').value) { $('q').value = ''; draw(); }
  else if (e.metaKey && e.key === 'z' && !typing) { e.preventDefault(); undo(); }
  else if (typing) { if (e.key === 'ArrowDown' && shown.length) { e.preventDefault(); pick(shown[0].url, {}); } }
  else if (e.metaKey && e.key === 'a') { e.preventDefault(); picked = new Set(shown.map((p) => p.url)); mark(); }
  else if (e.key === 'Backspace' || e.key === 'Delete') { e.preventDefault(); removePicked(); }
  else if (e.key === 'Enter' && document.activeElement === $('list') && picked.size) ask({ kind: 'open', urls: [...picked] });
  else if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && document.activeElement === $('list') && shown.length) {
    e.preventDefault(); const i = shown.findIndex((p) => p.url === anchor), n = Math.max(0, Math.min(shown.length - 1, i + (e.key === 'ArrowDown' ? 1 : -1))); if (n >= limit) { limit += 200; drawList(false); }
    pick(shown[n].url, {}); $('list').children[n]?.scrollIntoView({ block: 'nearest' });
  }
});
window.reload = async () => { data = await ask({ kind: 'load' }); draw(); };
reload();
</script></html>
"""#
}
