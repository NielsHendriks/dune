// Besloten verbinding tussen twee programma's op deze Mac, via een bestand dat alleen jij mag openen.
// Er is geen netwerkpoort, dus websites en andere computers kunnen er niet bij.
import Foundation
#if canImport(Darwin)
import Darwin
private let streamType = SOCK_STREAM
#else
import Glibc
private let streamType = Int32(SOCK_STREAM.rawValue)
#endif

enum LocalSocket {
    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func readLine(_ socket: Int32) -> Data? {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(socket, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { return data.isEmpty ? nil : data }
            if let end = buffer[0..<count].firstIndex(of: 10) { data.append(contentsOf: buffer[0..<end]); return data }
            data.append(contentsOf: buffer[0..<count])
            if data.count > 50_000_000 { return nil }
        }
    }

    static func writeLine(_ data: Data, _ socket: Int32) {
        let bytes = [UInt8](data) + [10]
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { write(socket, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { return }
            sent += count
        }
    }

    /// Begint met luisteren. Geeft de verbinding terug, of nil als dat niet lukt.
    static func listen(at path: String, onRequest: @escaping (Data, @escaping (Data) -> Void) -> Void) -> Int32? {
        unlink(path)
        let server = socket(AF_UNIX, streamType, 0)
        guard server >= 0 else { return nil }
        let oldMask = umask(0o177)
        let bound = withAddress(path) { bind(server, $0, $1) }
        umask(oldMask)
        guard bound == 0, chmod(path, 0o600) == 0 else { close(server); return nil }
        #if canImport(Darwin)
        let listening = Darwin.listen(server, 8)
        #else
        let listening = Glibc.listen(server, 8)
        #endif
        guard listening == 0 else { close(server); return nil }

        Thread.detachNewThread {
            while true {
                let client = accept(server, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    return // De verbinding is gesloten.
                }
                #if canImport(Darwin)
                var user: uid_t = 0, group: gid_t = 0
                guard getpeereid(client, &user, &group) == 0, user == getuid() else { close(client); continue }
                #endif
                Thread.detachNewThread {
                    guard let request = readLine(client) else { close(client); return }
                    onRequest(request) { answer in
                        DispatchQueue.global().async { writeLine(answer, client); close(client) }
                    }
                }
            }
        }
        return server
    }

    static func stop(_ server: Int32, path: String) {
        shutdown(server, Int32(SHUT_RDWR))
        close(server)
        unlink(path)
    }

    /// Stuurt één vraag en wacht op het antwoord.
    static func ask(_ path: String, _ request: Data) -> Data? {
        let client = socket(AF_UNIX, streamType, 0)
        guard client >= 0 else { return nil }
        defer { close(client) }
        guard withAddress(path, { connect(client, $0, $1) }) == 0 else { return nil }
        writeLine(request, client)
        return readLine(client)
    }
}
