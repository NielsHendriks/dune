import asyncio
from playwright.async_api import async_playwright
I=lambda p,s=16:f'<svg width="{s}" height="{s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">{p}</svg>'
back=I('<path d="M15 5l-7 7 7 7"/>');fwd=I('<path d="M9 5l7 7-7 7"/>');rel=I('<path d="M20 11a8 8 0 1 0-2.3 6.2M20 5v6h-6"/>')
plus=I('<path d="M12 5v14M5 12h14"/>');lock=I('<rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',13)
star=I('<path d="M12 4l2.5 5.2 5.5.8-4 4 1 5.7-5-2.7-5 2.7 1-5.7-4-4 5.5-.8z"/>');x=I('<path d="M7 7l10 10M17 7L7 17"/>',13)
puz=I('<path d="M9 4h4v3a2 2 0 1 0 4 0h3v5h-2a2 2 0 1 0 0 4h2v4H4v-5h2a2 2 0 1 0 0-4H4V7h5z"/>');side=I('<rect x="3" y="5" width="18" height="14" rx="3"/><path d="M9 5v14"/>')
mail=I('<rect x="3" y="6" width="18" height="13" rx="2"/><path d="M4 8l8 6 8-6"/>',19);cal=I('<rect x="4" y="5" width="16" height="15" rx="2"/><path d="M4 10h16M8 3v4M16 3v4"/>',19)
bag=I('<path d="M6 8h12l1 12H5zM9 8a3 3 0 0 1 6 0"/>',19);bar=I('<path d="M5 20V11M12 20V5M19 20v-6"/>',19);chk=I('<path d="M4 12l5 5L20 7"/>',19);mus=I('<path d="M9 18V6l10-2v12"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="16.5" cy="16" r="2.5"/>',19)
pic=I('<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 16l5-5 5 5 3-3 5 4"/>',19);chat=I('<path d="M4 5h16v11H10l-5 4v-4H4z"/>',19)
pins=[("Mail",mail,"#c2502e"),("Agenda",cal,"#2b64b8"),("Webshop",bag,"#3c7a4a"),("Cijfers",bar,"#8a4fa3"),("Taken",chk,"#b3324a"),("Muziek",mus,"#1f7f7a"),("Ontwerp",pic,"#a8730f"),("Chat",chat,"#4a56b0")]
css='''*{box-sizing:border-box;margin:0}body{width:1520px;height:960px;background:linear-gradient(160deg,#7f9ea6,#b9c6bf 60%,#d3cdb6);font:14px/1.4 Inter;color:var(--fg);padding:36px 40px;--side:#dbe5e4;--fg:#1c2a2d;--soft:#5b6b6e;--pg:#fff;--hov:#ffffff8c;--line:#d5dddc;--acc:#16606b}
.dark{--side:#1d2a2d;--fg:#e6eeed;--soft:#93a4a6;--pg:#141d1f;--hov:#ffffff14;--line:#2d3c3f;--acc:#7cc4cc}
.w{height:888px;border-radius:12px;overflow:hidden;display:flex;flex-direction:column;background:var(--side);box-shadow:0 0 0 1px #0003,0 28px 70px #10252b66;position:relative}
.m{flex:1;display:flex;min-height:0}.s{width:252px;padding:4px 10px 10px;display:flex;flex-direction:column;gap:2px}.l{display:flex;gap:8px;margin-right:8px}.l i{width:12px;height:12px;border-radius:50%}
.grid{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;margin-bottom:12px}.tile{height:48px;border-radius:9px;background:var(--hov);display:grid;place-items:center}.tile.on{background:var(--pg);box-shadow:0 0 0 2px var(--acc)}
.t{display:flex;align-items:center;gap:10px;height:34px;border-radius:8px;padding:0 10px}.t b{flex:1;font-weight:450;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.t.on{background:var(--pg);box-shadow:0 1px 3px #0002}.t.on b{font-weight:550}.t svg{flex:none}.t .f{width:17px;height:17px;border-radius:5px;color:#fff;font:600 10px/17px Inter;text-align:center}.t.new{color:var(--soft)}
hr{border:0;border-top:1px solid var(--line);margin:8px 8px;filter:brightness(.93)}.dark hr{filter:none}
.b{margin-top:auto;display:flex;gap:16px;color:var(--soft);padding:8px}
.c{flex:1;margin:0 8px 8px 0;background:var(--pg);border-radius:9px;display:flex;flex-direction:column;overflow:hidden;box-shadow:0 1px 4px #0002}
.a{display:flex;align-items:center;gap:14px;height:54px;padding:0 16px;color:var(--soft)}.a .u{flex:1;display:flex;justify-content:center;align-items:center;gap:7px;height:36px;border-radius:9px;font-size:15px;background:var(--pg);color:var(--fg)}.a .dim{opacity:.35}
.v{padding:64px 88px;display:grid;grid-template-columns:1.25fr 1fr;column-gap:80px;align-content:start}.v header{grid-column:1/3;display:flex;justify-content:space-between;align-items:end;margin-bottom:52px}
h1{font:600 52px/1.05 "Inter Display";letter-spacing:-.025em}.wx{text-align:right;color:var(--soft)}.wx strong{display:block;font:500 28px/1.2 "Inter Display";color:var(--fg)}
.q{grid-column:1/3;height:50px;border:1.5px solid var(--acc);border-radius:10px;display:flex;align-items:center;padding:0 18px;color:var(--soft);font-size:16px;margin-bottom:44px}
h2{font:600 17px Inter;margin-bottom:12px}.r{display:flex;gap:18px;padding:12px 0;border-top:1px solid var(--line);font-size:15px}.r time{width:48px;color:var(--soft);font-variant-numeric:tabular-nums}.r small{display:block;color:var(--soft);font-size:13px}.r.now time{color:var(--acc);font-weight:600}.r .o{width:18px;height:18px;border:1.5px solid var(--soft);border-radius:50%;margin-top:1px}.r.done{color:var(--soft);text-decoration:line-through}.r.done .o{background:var(--acc);border-color:var(--acc)}
.art{padding:60px 0;width:640px;margin:0 auto;font-size:17px;line-height:1.65}.art h1{font-size:44px;margin-bottom:18px}.art p{margin-bottom:18px;color:var(--fg)}.ph{height:290px;border-radius:8px;margin-bottom:28px;background:linear-gradient(#c9d9dd 0 45%,#7da0a8 45% 62%,#d9cda6 62%)}.dark .ph{filter:brightness(.75)}
.pop{position:absolute;right:14px;top:50px;width:318px;background:var(--pg);border-radius:11px;box-shadow:0 0 0 1px var(--line),0 16px 44px #0006;padding:14px}.pop h2{margin:2px 4px 8px;font-size:15px}.e{display:flex;align-items:center;gap:12px;padding:9px 4px}.e div{flex:1}.e small{display:block;color:var(--soft);font-size:12px}.e .ic{flex:none;width:30px;height:30px;border-radius:8px;color:#fff;display:grid;place-items:center;font-weight:600}.sw{width:34px;height:20px;border-radius:10px;background:#7a8a8c66;position:relative}.sw:after{content:"";position:absolute;width:16px;height:16px;top:2px;left:2px;border-radius:50%;background:#fff}.sw.on{background:var(--acc)}.sw.on:after{left:16px}
.add{margin-top:8px;border-top:1px solid var(--line);padding:12px 4px 2px;color:var(--acc);font-weight:550}'''
def tab(n,c,on=0): return f'<div class="t {"on" if on else ""}"><span class="f" style="background:{c}">{n[0]}</span><b>{n}</b>{x if on else ""}</div>'
def win(dark,tiles,addr,body,active,pop=""):
    p='<div class="grid">'+''.join(f'<div class="tile" style="color:{c}">{i}</div>' for n,i,c in pins)+'</div>' if tiles else ''.join(f'<div class="t"><span style="color:{c};display:flex">{i.replace(chr(34)+"19"+chr(34),chr(34)+"17"+chr(34))}</span><b>{n}</b></div>' for n,i,c in pins[:5])+'<hr>'
    ts=[("Vandaag","#16606b"),("Wandelen langs de duinrand","#a8730f"),("Reisplanner","#2b64b8"),("Recept: linzensoep","#3c7a4a")]
    return f'''<style>{css}</style><body class="{'dark' if dark else ''}"><div class="w"><div class="a"><div class="l"><i style="background:#ff5f57"></i><i style="background:#febc2e"></i><i style="background:#28c840"></i></div>{side}{back}<span class="dim" style="display:flex">{fwd}</span>{rel}<div class="u">{addr}</div>{star}{puz}</div><div class="m"><div class="s">{p}{''.join(tab(n,c,k==active) for k,(n,c) in enumerate(ts))}<div class="t new">{plus}<b>Nieuw tabblad</b></div></div><div class="c">{body}</div></div>{pop}</div>'''
v='''<div class="v"><header><h1>Dinsdag<br>29 december</h1><div class="wx"><strong>6°</strong>Bewolkt, droog tot 21.00</div></header>
<section><h2>Agenda</h2><div class="r"><time>09.30</time><div>Weekstart<small>Online, 30 minuten</small></div></div><div class="r now"><time>13.00</time><div>Lunch met Sam<small>Over 20 minuten</small></div></div><div class="r"><time>15.30</time><div>Voorbeeldafspraak<small>Vergaderruimte 2</small></div></div><div class="r"><time>19.00</time><div>Hardlopen<small>8 km</small></div></div></section>
<section><h2>Taken</h2><div class="r"><span class="o"></span>Offerte nakijken</div><div class="r"><span class="o"></span>Foto's uitzoeken</div><div class="r"><span class="o"></span>Pakketje ophalen</div><div class="r done"><span class="o"></span>Planning doorsturen</div></section></div>'''
art='<div class="art"><div class="ph"></div><h1>Wandelen langs de duinrand</h1><p>De mooiste route begint vroeg, als het zand nog koel is en het pad van niemand anders is. Volg de rand van het bos tot je de zee hoort.</p><p>Neem na het tweede hek de smalle afslag naar links. Daar opent het landschap zich, met uitzicht over de hele vallei.</p></div>'
def e(n,s,c,on): return f'<div class="e"><span class="ic" style="background:{c}">{n[0]}</span><div>{n}<small>{s}</small></div><span class="sw {"on" if on else ""}"></span></div>'
pop='<div class="pop"><h2>Extensies</h2>'+e("Wachtwoorden","Uit Chrome Web Store","#2b64b8",1)+e("Advertentieblokker","Uit Safari","#b3324a",1)+e("Vertaler","Uit een map","#3c7a4a",0)+'<div class="add">Extensie toevoegen</div></div>'
async def main():
    async with async_playwright() as p:
        b=await p.chromium.launch(); 
        for n,h in [("duin-ontwerp-startpagina",win(0,1,"<span style='color:var(--soft)'>Zoek of typ een adres</span>",v,0)),("duin-ontwerp-extensies-donker",win(1,0,lock+"duinpaden.example",art,1,pop))]:
            g=await b.new_page(viewport={"width":1520,"height":960},device_scale_factor=1.5); await g.set_content("<!doctype html>"+h); await g.wait_for_timeout(300); await g.screenshot(path=n+".png")
        await b.close()
asyncio.run(main())
