// Haalt de lege vakken weg die overblijven als een advertentie is tegengehouden.
import Foundation
import WebKit

enum AdGaps {
    /// Verbergt alleen vakken die als advertentie herkenbaar zijn én echt leeg zijn. Verschijnt er later toch
    /// inhoud in, dan komt het vak vanzelf terug.
    static let script = #"""
    (async () => {
      if (!/^https?:$/.test(location.protocol) || !(await webkit.messageHandlers.duneAds.postMessage(null))) return;
      const word = /(^|[^a-z])(ads?|adv|advert|adverts|advertentie|advertenties|advertisement|advertisements|advertising|advertorial|reclame|adslot|adsense|adsbygoogle|adunit|adbox|adblock|adspace|adbanner|adcontainer|adwrapper|adplacement|leaderboard|skyscraper|billboard|dfp|gpt|gam|taboola|outbrain|sponsored|ster)([^a-z]|$)/i;
      const split = (s) => String(s || '').replace(/([a-z])([A-Z])/g, '$1-$2');
      const rough = '[id*="ad" i],[class*="ad" i],[id*="reclame" i],[class*="reclame" i],[id*="gpt" i],[class*="gpt" i],[id*="dfp" i],[class*="dfp" i],[class*="billboard" i],[id*="billboard" i],[class*="skyscraper" i],[class*="taboola" i],[id*="taboola" i],[class*="outbrain" i],[data-ad],[data-ad-slot],[data-ad-unit],[data-google-query-id],[aria-label*="advert" i],ins';
      const isAd = (e) => e.matches('ins.adsbygoogle,[data-ad],[data-ad-slot],[data-ad-unit],[data-google-query-id],[id^="div-gpt-ad"],[id^="google_ads"]')
        || word.test(split(e.id)) || word.test(split(e.getAttribute('class'))) || /^advert/i.test(e.getAttribute('aria-label') || '');
      const label = /\b(advertentie|advertenties|advertisement|advertisements|advertising|advertorial|reclame|ads?|gesponsord|sponsored|anzeige|werbung|publicité|publicite|de tekst gaat hieronder verder|lees verder onder de advertentie|artikel gaat verder onder (de )?advertentie|scroll to continue|sluiten|close|x)\b/gi;
      const hidden = new Map();

      const filled = (e) => {
        if (hidden.has(e)) return false;
        switch (e.tagName) {
          case 'SCRIPT': case 'STYLE': case 'NOSCRIPT': case 'TEMPLATE': case 'LINK': case 'META': case 'BR': case 'HR': return false;
          case 'IMG': return !e.complete || e.naturalWidth > 2;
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
        return /[\p{L}\p{N}]/u.test(text.replace(label, ''));
      };
      const keep = (e) => !e || e === document.body || e === document.documentElement || e.matches('main,article,header,footer,nav,form,table,tbody,tr,ul,ol,dialog,[role=main],[role=dialog]') || /-/.test(e.tagName) && !isAd(e);
      const picture = (e) => /url\(/.test(getComputedStyle(e).backgroundImage);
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
          for (let p = e.parentElement; p && !keep(p) && !filled(p) && !picture(p); p = p.parentElement) box = p;
          if (box !== e) hide(box);
        }
      };

      let timer = 0, last = 0;
      const plan = () => { if (timer) return; timer = setTimeout(() => { timer = 0; last = performance.now(); sweep(); }, Math.max(150, 600 - (performance.now() - last))); };
      sweep();
      new MutationObserver(plan).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['id', 'class', 'src'] });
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
