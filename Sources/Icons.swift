// Haalt favicons op bij de site zelf en bewaart ze, zodat ze meteen verschijnen.
import AppKit
import WebKit

@MainActor
final class IconStore {
    static let shared = IconStore()

    private var memory: [String: NSImage] = [:]
    private var fetchedAt: [String: Date] = [:]
    private let folder: URL
    private let session: URLSession

    private init() {
        folder = Store.shared.folder.appendingPathComponent("Iconen", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        // Sommige sites weigeren aanvragen die niet van een browser lijken te komen.
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15",
            "Accept": "image/avif,image/webp,image/png,image/svg+xml,image/*;q=0.8,*/*;q=0.5",
        ]
        session = URLSession(configuration: configuration)
    }

    private func key(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return url.port.map { "\(host)_\($0)" } ?? host
    }

    private func file(_ key: String) -> URL { folder.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_")) }

    /// Het bewaarde icoon, zonder te wachten op internet.
    func cached(for url: URL?) -> NSImage? {
        guard let url, let key = key(url) else { return nil }
        if let image = memory[key] { return image }
        guard let data = try? Data(contentsOf: file(key)), let image = Self.image(from: data) else { return nil }
        memory[key] = image
        return image
    }

    /// Klein plaatje voor in een lijst, alleen als het al bewaard is.
    func png(for url: URL?) -> Data? {
        guard let icon = cached(for: url) else { return nil }
        let size = 40
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }

    private static func image(from data: Data) -> NSImage? {
        guard Favicon.looksLikeImage(data), let image = NSImage(data: data), image.isValid,
              image.size.width > 0, image.size.height > 0 else { return nil }
        return image
    }

    /// Leest de iconen uit de pagina en probeert ze een voor een, tot er een echt plaatje tussen zit.
    func fetch(from webView: WKWebView, isPrivate: Bool) async -> NSImage? {
        guard let page = webView.url, page.scheme == "http" || page.scheme == "https", let key = key(page) else { return nil }
        if let time = fetchedAt[key], Date().timeIntervalSince(time) < 24 * 3600, let image = memory[key] { return image }

        let script = """
        const out = [...document.querySelectorAll('link[rel~="icon" i],link[rel*="apple-touch-icon" i]')]
          .filter(l => !l.media || matchMedia(l.media).matches)
          .map(l => [l.href, l.rel, l.getAttribute('sizes') || '', l.type || '']);
        const m = document.querySelector('link[rel="manifest" i]');
        if (m && !out.length) {
          try {
            const j = await (await fetch(m.href, { credentials: 'same-origin' })).json();
            for (const i of j.icons || []) if (!(i.purpose || '').includes('monochrome')) out.push([new URL(i.src, m.href).href, 'icon', i.sizes || '', i.type || '']);
          } catch {}
        }
        return out;
        """
        let raw = try? await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        let links = (raw as? [[String]] ?? []).filter { $0.count == 4 }
            .map { IconLink(href: $0[0], rel: $0[1], sizes: $0[2], type: $0[3]) }

        for url in Favicon.candidates(links: links, page: page) {
            var data = await download(url)
            // Achter een login of bot-controle lukt het alleen vanuit de pagina zelf, met haar eigen cookies.
            if data == nil, url.host == page.host { data = await downloadInPage(url, webView) }
            guard let data, let image = Self.image(from: data) else { continue }
            memory[key] = image
            fetchedAt[key] = Date()
            if !isPrivate { try? data.write(to: file(key), options: .atomic) }
            return image
        }
        return cached(for: page)
    }

    private func download(_ url: URL) async -> Data? {
        if url.scheme == "data" { return url.absoluteString.utf8.count < 700_000 ? try? Data(contentsOf: url) : nil }
        guard url.scheme == "http" || url.scheme == "https", let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 500_000, Favicon.looksLikeImage(data) else { return nil }
        return data
    }

    private func downloadInPage(_ url: URL, _ webView: WKWebView) async -> Data? {
        let script = """
        const r = await fetch(url, { credentials: 'same-origin' });
        if (!r.ok) return null;
        const b = new Uint8Array(await r.arrayBuffer());
        if (b.length > 500000) return null;
        let s = ''; for (const x of b) s += String.fromCharCode(x);
        return btoa(s);
        """
        let raw = try? await webView.callAsyncJavaScript(script, arguments: ["url": url.absoluteString], in: nil, contentWorld: .defaultClient)
        guard let text = raw as? String, let data = Data(base64Encoded: text), Favicon.looksLikeImage(data) else { return nil }
        return data
    }

    func clear() {
        memory = [:]
        fetchedAt = [:]
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
