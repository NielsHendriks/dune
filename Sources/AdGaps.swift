// Haalt de lege vakken weg die overblijven als een advertentie is tegengehouden.
import Foundation
import WebKit

enum AdGaps {
    /// Verbergt alleen vakken die als advertentie herkenbaar zijn én echt leeg zijn. Verschijnt er later toch
    /// inhoud in, dan komt het vak vanzelf terug.
    static let script = #"""
    (async () => {
      if (!/^https?:$/.test(location.protocol) || !(await webkit.messageHandlers.duneAds.postMessage(null))) return;
      const word = /(^|[^a-z])(ads?|adv|advert|adverts|advertentie|advertenties|advertisement|advertisements|advertising|advertorial|reclame|adslot|adsense|adsbygoogle|adunit|adbox|adblock|adspace|adbanner|adcontainer|adwrapper|adplacement|leaderboard|skyscraper|dfp|taboola|outbrain)([^a-z]|$)/i;
      // Deze woorden betekenen ook iets anders, dus dan moet het vak ook een advertentiemaat hebben.
      const vague = /(^|[^a-z])(billboard|gpt|gam|sponsored|ster)([^a-z]|$)/i;
      const adSize = (e) => { const r = e.getBoundingClientRect(); return [[970, 250], [970, 90], [970, 100], [728, 90], [300, 250], [300, 600], [336, 280], [160, 600], [120, 600], [320, 50], [320, 100], [320, 240], [800, 250], [468, 60]].some(([w, h]) => Math.abs(r.width - w) < 3 && Math.abs(r.height - h) < 3); };
      const split = (s) => String(s || '').replace(/([a-z])([A-Z])/g, '$1-$2');
      const rough = '[id*="ad" i],[class*="ad" i],[id*="reclame" i],[class*="reclame" i],[id*="gpt" i],[class*="gpt" i],[id*="dfp" i],[class*="dfp" i],[class*="billboard" i],[id*="billboard" i],[class*="skyscraper" i],[class*="taboola" i],[id*="taboola" i],[class*="outbrain" i],[data-ad],[data-ad-slot],[data-ad-unit],[data-google-query-id],[aria-label*="advert" i],ins';
      const isAd = (e) => e.matches('ins.adsbygoogle,[data-ad],[data-ad-slot],[data-ad-unit],[data-google-query-id],[id^="div-gpt-ad"],[id^="google_ads"]')
        || word.test(split(e.id)) || word.test(split(e.getAttribute('class'))) || /^advert/i.test(e.getAttribute('aria-label') || '')
        || vague.test(split(e.id) + ' ' + split(e.getAttribute('class'))) && adSize(e);
      const label = /\b(advertentie|advertenties|advertisement|advertisements|advertising|advertorial|reclame|ads?|gesponsord|sponsored|anzeige|werbung|publicité|publicite|de tekst gaat hieronder verder|lees verder onder de advertentie|artikel gaat verder onder (de )?advertentie|scroll to continue|x)\b/gi;
      const hidden = new Map();

      const picture = (e) => /url\(/.test(getComputedStyle(e).backgroundImage);
      const drawn = (e) => ['::before', '::after'].some((p) => { const c = getComputedStyle(e, p).content; return /url\(/.test(c) || /[\p{L}\p{N}]/u.test(c.replace(/^(none|normal)$/, '').replace(label, '')); });
      const filled = (e) => {
        if (hidden.has(e)) return false;
        // Knoppen, links en invulvelden zijn altijd echte inhoud, ook met alleen een icoontje.
        if (e.matches('button,a[href],summary,[role=button],[role=link],[contenteditable]:not([contenteditable=false])') && !(e.matches('a[href]') && !e.childElementCount && !e.textContent.trim())) {
          // Het kruisje van een advertentie telt niet mee.
          const strong = e.closest('ins.adsbygoogle,[data-ad],[data-ad-slot],[data-ad-unit],[data-google-query-id],[id^="div-gpt-ad"],[id^="google_ads"]');
          return !(strong && /^(x|×|✕|close|sluit(en)?)$/i.test(e.textContent.trim()));
        }
        switch (e.tagName) {
          case 'SCRIPT': case 'STYLE': case 'NOSCRIPT': case 'TEMPLATE': case 'LINK': case 'META': case 'BR': case 'HR': return false;
          case 'IMG': return !e.complete || e.naturalWidth > 2 || !!(e.dataset.src || e.dataset.srcset || e.dataset.lazySrc);
          case 'VIDEO': case 'AUDIO': return !!(e.currentSrc || e.src || e.querySelector('source'));
          case 'CANVAS': case 'OBJECT': case 'EMBED': case 'INPUT': case 'SELECT': case 'TEXTAREA': case 'MATH': return true;
          case 'SVG': case 'svg': { const r = e.getBoundingClientRect(); return r.width > 40 && r.height > 40; }
          case 'IFRAME': {
            // Een tegengehouden frame blijft een leeg document; een geladen frame van een andere site is niet te lezen.
            let d = null; try { d = e.contentDocument; } catch {}
            return !d || !!(d.body && (d.body.innerText.trim() || d.body.querySelector('img,video,canvas,iframe,svg')));
          }
        }
        let text = '';
        for (const n of e.childNodes) {
          if (n.nodeType === 3) text += n.data;
          else if (n.nodeType === 1 && filled(n)) return true;
        }
        if (e.shadowRoot && [...e.shadowRoot.children].some(filled)) return true;
        // Een onbekend webonderdeel kan van binnen gevuld zijn zonder dat we het zien.
        if (/-/.test(e.tagName) && !e.shadowRoot && e.matches(':defined') && !isAd(e)) return true;
        return /[\p{L}\p{N}]/u.test(text.replace(label, '')) || picture(e) || drawn(e);
      };
      // Een leeg vak naast de advertentie kan nog gevuld worden, bijvoorbeeld met artikelen die pas bij scrollen laden.
      const alone = (p, child) => [...p.children].every((c) => c === child || hidden.has(c) || /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|LINK|META|BR|HR)$/.test(c.tagName) || isAd(c) || !!c.textContent.trim() && !filled(c));
      const keep = (e) => !e || e === document.body || e === document.documentElement || e.matches('main,article,header,footer,nav,form,table,tbody,tr,ul,ol,dialog,[role=main],[role=dialog]') || /-/.test(e.tagName) && !isAd(e);
      const hide = (e) => {
        hidden.set(e, [e.style.getPropertyValue('display'), e.style.getPropertyPriority('display')]);
        e.style.setProperty('display', 'none', 'important');
      };
      const show = (e) => {
        const [value, priority] = hidden.get(e);
        hidden.delete(e);
        if (value) e.style.setProperty('display', value, priority); else e.style.removeProperty('display');
      };

      const sweep = () => {
        // Eerst terugzetten wat intussen inhoud kreeg, ook de vakken eromheen.
        for (const e of [...hidden.keys()]) {
          if (!hidden.has(e)) continue; // Al teruggezet samen met een vak eromheen.
          if (!e.isConnected) { hidden.delete(e); continue; }
          const old = hidden.get(e); hidden.delete(e);
          const back = filled(e); hidden.set(e, old);
          if (back) for (let p = e; p; p = p.parentElement) if (hidden.has(p)) show(p);
        }
        for (const e of document.querySelectorAll(rough)) {
          if (hidden.has(e) || !e.isConnected || keep(e) || !isAd(e)) continue;
          const r = e.getBoundingClientRect();
          if (r.height < 8 && r.width < 8 || filled(e)) continue;
          // Neem het vak eromheen mee zolang daar verder niets in staat.
          let box = e;
          hide(e);
          for (let p = e.parentElement; p && !keep(p) && alone(p, box) && !filled(p); p = p.parentElement) box = p;
          if (box !== e) hide(box);
        }
      };

      let timer = 0, last = 0;
      const plan = () => { if (timer) return; timer = setTimeout(() => { timer = 0; last = performance.now(); sweep(); }, Math.max(150, 600 - (performance.now() - last))); };
      sweep();
      new MutationObserver(plan).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['id', 'class', 'src', 'style'] });
      addEventListener('load', plan, true); // Ook als een plaatje of frame later klaar is.
      addEventListener('error', plan, true);
      setTimeout(plan, 1500); setTimeout(plan, 4000);
    })();
    """#
}

/// Vertelt het script of de adblocker aanstaat voor deze site.
@MainActor
final class AdGapHandler: NSObject, WKScriptMessageHandlerWithReply {
    private weak var tab: Tab?
    init(tab: Tab) { self.tab = tab }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        (NSNumber(value: tab?.isBlocking ?? false), nil)
    }
}
