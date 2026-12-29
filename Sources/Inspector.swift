// De webinspecteur van WebKit. Apple biedt hier geen openbare opdracht voor, dus elke stap
// controleert eerst of WebKit hem kent. Ontbreekt er iets, dan gebeurt er niets.
import AppKit
import WebKit

@MainActor
enum Inspector {
    /// Zet "Inspecteer element" in het rechtsklikmenu. Moet gebeuren voordat de weergave gemaakt wordt.
    static func allow(in configuration: WKWebViewConfiguration) {
        if configuration.preferences.responds(to: Selector(("_setDeveloperExtrasEnabled:"))) {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
    }

    private static func inspector(of view: WKWebView) -> NSObject? {
        let getter = Selector(("_inspector"))
        guard view.responds(to: getter) else { return nil }
        return view.perform(getter)?.takeUnretainedValue() as? NSObject
    }

    private static func send(_ name: String, _ inspector: NSObject) -> Bool {
        let selector = Selector((name))
        guard inspector.responds(to: selector) else { return false }
        _ = inspector.perform(selector)
        return true
    }

    static func isOpen(_ view: WKWebView) -> Bool {
        guard let inspector = inspector(of: view), inspector.responds(to: Selector(("isVisible"))) else { return false }
        return inspector.value(forKey: "isVisible") as? Bool ?? false
    }

    /// Geeft terug of het gelukt is.
    static func toggle(_ view: WKWebView) -> Bool {
        guard let inspector = inspector(of: view) else { return false }
        return send(isOpen(view) ? "close" : "show", inspector)
    }

    static func showConsole(_ view: WKWebView) -> Bool {
        guard let inspector = inspector(of: view) else { return false }
        return send("showConsole", inspector)
    }

    static func close(_ view: WKWebView) {
        if isOpen(view), let inspector = inspector(of: view) { _ = send("close", inspector) }
    }
}
