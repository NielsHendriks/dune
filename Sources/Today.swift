// Vandaag, ingebakken als startpagina. De app Vandaag op deze Mac levert de pagina met agenda en taken;
// Dune vult aan wat een browserextensie normaal toevoegt: bladwijzers, opslag en je locatie.
import AppKit
import CoreLocation
import WebKit

@MainActor
final class Today: NSObject, WKScriptMessageHandlerWithReply, CLLocationManagerDelegate {
    static let shared = Today(shared: ())
    static let url = URL(string: "http://127.0.0.1:47811/newtab")!
    private static let appID = "com.nielshendriks.vandaag"

    private let locationManager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    static func isToday(_ url: URL?) -> Bool { url?.host == "127.0.0.1" && url?.port == 47811 && url?.path == "/newtab" }

    static let script = WKUserScript(source: """
    (() => {
      if (location.origin !== "http://127.0.0.1:47811") return;
      const ask = (message) => webkit.messageHandlers.dune.postMessage(message);
      const noop = { addListener() {} };
      const store = {
        async get(key) { try { const v = localStorage.getItem("v:" + key); return v ? { [key]: JSON.parse(v) } : {}; } catch { return {}; } },
        async set(obj) { try { for (const [k, v] of Object.entries(obj)) localStorage.setItem("v:" + k, JSON.stringify(v)); } catch {} },
      };
      let safari = null;
      const getTree = async () => {
        if (!(await ask({ kind: "safari" }))) safari = [];
        else if (!safari) {
          safari = [];
          try {
            const r = await fetch("/bookmarks", { headers: { "X-Otto-Token": OTTO.token }, signal: AbortSignal.timeout(4000) });
            const j = await r.json();
            if (j.access) { const root = j.tree[0]; safari = ((root.children || []).find((c) => c.id === "1") || root.children[0] || {}).children || []; }
          } catch {}
        }
        const own = await ask({ kind: "bookmarks" });
        return [{ id: "0", children: [{ id: "1", title: "Bladwijzers", children: own.concat(safari) }] }];
      };
      const search = async (q) => {
        const out = [], needle = q.toLowerCase();
        const walk = (n) => { if (n.url && ((n.title || "") + " " + n.url).toLowerCase().includes(needle)) out.push(n); (n.children || []).forEach(walk); };
        (await getTree()).forEach(walk);
        return out;
      };
      window.chrome = {
        runtime: { id: "dune", getURL: (p) => location.origin + "/" + p },
        storage: { local: store },
        bookmarks: { getTree, search, onCreated: noop, onRemoved: noop, onChanged: noop, onMoved: noop },
      };
      const getCurrentPosition = (ok, no) => ask({ kind: "location" }).then((p) =>
        p ? ok({ coords: { latitude: p[0], longitude: p[1], accuracy: 1000 }, timestamp: Date.now() }) : no && no({ code: 1 }), () => no && no({ code: 2 }));
      Object.defineProperty(navigator, "geolocation", { value: { getCurrentPosition, watchPosition: () => 0, clearWatch() {} } });
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true)

    private init(shared: Void) {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        // Alleen de Vandaag-pagina mag bladwijzers en locatie opvragen, geen enkele andere site.
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "http", origin.host == "127.0.0.1", origin.port == 47811,
              let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return (nil, "Niet toegestaan") }
        switch kind {
        case "bookmarks":
            return (Store.shared.library.tree(), nil)
        case "safari":
            return (NSNumber(value: Store.shared.showsSafariBookmarks), nil)
        case "location":
            guard let place = await location() else { return (NSNull(), nil) }
            return ([place.coordinate.latitude, place.coordinate.longitude], nil)
        default:
            return (nil, "Onbekende vraag")
        }
    }

    /// Start de Vandaag-app onzichtbaar en wacht tot hij antwoordt.
    func wake() async -> Bool {
        if await isAwake() { return true }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.appID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        for _ in 0..<16 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if await isAwake() { return true }
        }
        return false
    }

    private func isAwake() async -> Bool {
        var request = URLRequest(url: Self.url)
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func location() async -> CLLocation? {
        if let last = locationManager.location, Date().timeIntervalSince(last.timestamp) < 3600 { return last }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 {
                if locationManager.authorizationStatus == .notDetermined {
                    locationManager.requestWhenInUseAuthorization()
                } else {
                    locationManager.requestLocation()
                }
            }
        }
    }

    private func finish(_ place: CLLocation?) {
        let all = waiting
        waiting = []
        all.forEach { $0.resume(returning: place) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard !waiting.isEmpty else { return }
            switch locationManager.authorizationStatus {
            case .notDetermined: break
            case .denied, .restricted: finish(nil)
            default: locationManager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let place = locations.last
        MainActor.assumeIsolated { finish(place) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(nil) }
    }
}
