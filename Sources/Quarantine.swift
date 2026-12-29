// Merkt gedownloade bestanden, zodat macOS programma's controleert voordat je ze opent.
import CoreServices
import Foundation

enum Quarantine {
    static func mark(_ file: URL, from source: URL?) -> Bool {
        var properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Dune",
            kLSQuarantineAgentBundleIdentifierKey as String: "nl.nielshendriks.dune",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
        ]
        // Alleen de site, zodat er geen geheime link bij het bestand blijft staan.
        if let source, let host = source.host, let site = URL(string: "https://\(host)/") { properties[kLSQuarantineOriginURLKey as String] = site }
        var values = URLResourceValues()
        values.quarantineProperties = properties
        var target = file
        do { try target.setResourceValues(values) } catch { return false }
        return true
    }
}
