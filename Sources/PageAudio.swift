// Geluid per tabblad. WebKit biedt dempen niet officieel aan, dus elke stap controleert eerst of het kan.
import AppKit
import WebKit

@MainActor
enum PageAudio {
    static func isPlaying(_ view: WKWebView) -> Bool {
        guard view.responds(to: Selector(("_isPlayingAudio"))) else { return false }
        return view.value(forKey: "isPlayingAudio") as? Bool ?? false
    }

    static func setMuted(_ muted: Bool, _ view: WKWebView) -> Bool {
        let selector = Selector(("_setPageMuted:"))
        guard view.responds(to: selector), let method = view.method(for: selector) else { return false }
        typealias Function = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(method, to: Function.self)(view, selector, muted ? 1 : 0)
        return true
    }
}
