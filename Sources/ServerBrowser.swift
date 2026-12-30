import Foundation

struct FoundServer {
    let name: String
    let address: RemoteAddress
}

/// Sucht über Bonjour nach Servern im lokalen Netz. Nur auf der Hauptwarteschlange benutzen.
final class ServerBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    var onChange: (() -> Void)?
    private var browsers: [NetServiceBrowser] = []
    private var services: [NetService] = []

    // Reihenfolge = Vorrang, wenn ein Gerät mehrere Arten anbietet.
    private static let types: [(type: String, scheme: String)] = [
        ("_smb._tcp.", "smb"), ("_afpovertcp._tcp.", "afp"), ("_nfs._tcp.", "nfs"),
        ("_webdavs._tcp.", "https"), ("_webdav._tcp.", "http"), ("_ftp._tcp.", "ftp")
    ]

    func start() {
        for t in ServerBrowser.types {
            let b = NetServiceBrowser()
            b.delegate = self
            b.searchForServices(ofType: t.type, inDomain: "local.")
            browsers.append(b)
        }
    }

    /// Jedes Gerät einmal, mit der bevorzugten Verbindungsart; ohne diesen Mac.
    var servers: [FoundServer] {
        let me = RemoteAddress(scheme: "smb", host: ProcessInfo.processInfo.hostName).shortHost
        var seen = Set<String>()
        var result: [FoundServer] = []
        for t in ServerBrowser.types {
            for s in services where s.type == t.type {
                guard var host = s.hostName, s.port > 0 else { continue }
                while host.hasSuffix(".") { host.removeLast() }
                var path: [String] = []
                if t.scheme.hasPrefix("http"), let txt = s.txtRecordData(),
                   let raw = NetService.dictionary(fromTXTRecord: txt)["path"] {
                    path = String(decoding: raw, as: UTF8.self).split(separator: "/").map(String.init)
                    // Die Angabe kommt ungeprüft aus dem Netz.
                    if path.contains(".") || path.contains("..") { continue }
                }
                let a = RemoteAddress(scheme: t.scheme, host: host, port: s.port, path: path)
                if a.shortHost != me, seen.insert(a.shortHost).inserted {
                    result.append(FoundServer(name: s.name, address: a))
                }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 10)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        onChange?()
    }

    func netServiceDidResolveAddress(_ sender: NetService) { onChange?() }
}
