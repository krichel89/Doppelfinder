import Foundation
import NetFS

/// Adresse einer Netzwerkfreigabe, z. B. smb://harald@nas/fotos/2026.
/// Kennwörter gehören nicht hinein; sie liegen im Schlüsselbund von macOS.
struct RemoteAddress: Equatable, Codable {
    var scheme: String
    var user: String?
    var host: String
    var port: Int?
    var path: [String]      // lesbar, ohne Prozent-Kodierung

    static let kinds: [(scheme: String, title: String)] = [
        ("smb", "SMB (Windows, NAS, Mac)"), ("nfs", "NFS"), ("https", "WebDAV (https)"),
        ("http", "WebDAV (http, unverschlüsselt)"), ("afp", "AFP (ältere Macs/NAS)"),
        ("ftp", "FTP (nur lesen, unverschlüsselt)")
    ]
    private static let aliases = ["cifs": "smb", "dav": "http", "webdav": "http",
                                  "davs": "https", "webdavs": "https"]
    private static let defaultPorts = ["smb": 445, "afp": 548, "nfs": 2049, "http": 80, "https": 443, "ftp": 21]

    init(scheme: String, user: String? = nil, host: String, port: Int? = nil, path: [String] = []) {
        self.scheme = scheme
        self.user = user
        self.host = host
        self.port = port == RemoteAddress.defaultPorts[scheme] ? nil : port
        self.path = path
    }

    /// Versteht "nas/fotos", "\\nas\fotos", "smb://user:geheim@nas/fotos" und "nas:/export".
    static func parse(_ input: String, defaultScheme: String) -> (address: RemoteAddress, password: String?)? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        var scheme = defaultScheme
        if let r = text.range(of: "://") {
            let typed = text[..<r.lowerBound].lowercased()
            scheme = aliases[typed] ?? typed
            text = String(text[r.upperBound...])
        } else if scheme == "nfs", let r = text.range(of: ":/") {
            text.replaceSubrange(r, with: "/")
        }
        guard kinds.contains(where: { $0.scheme == scheme }) else { return nil }
        while text.hasPrefix("/") { text.removeFirst() }

        let parts = text.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard var authority = parts.first else { return nil }
        var user: String?
        var password: String?
        if let at = authority.lastIndex(of: "@") {
            let info = authority[..<at].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            user = info.first.map { decode(String($0)) }
            if info.count > 1 { password = decode(String(info[1])) }
            authority = String(authority[authority.index(after: at)...])
        }
        if user?.isEmpty ?? true || user?.lowercased() == "guest" { user = nil }
        if password?.isEmpty ?? true { password = nil }
        var port: Int?
        if let colon = authority.lastIndex(of: ":"), !authority.hasSuffix("]"),
           authority.hasPrefix("[") || authority.firstIndex(of: ":") == colon {
            guard let p = Int(authority[authority.index(after: colon)...]), (1...65535).contains(p) else { return nil }
            port = p
            authority = String(authority[..<colon])
        }
        let host = decode(authority)
        guard !host.isEmpty, host.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let path = parts.dropFirst().map(decode)
        guard !path.contains("."), !path.contains("..") else { return nil }
        return (RemoteAddress(scheme: scheme, user: user, host: host, port: port, path: path), password)
    }

    private static func decode(_ s: String) -> String { return s.removingPercentEncoding ?? s }

    /// Adresse für macOS, vollständig kodiert.
    var url: URL? {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/;")
        var c = URLComponents()
        c.scheme = scheme
        c.user = user
        c.host = host
        c.port = port
        c.percentEncodedPath = path.map { "/" + ($0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0) }.joined()
        return c.url
    }

    /// Lesbare Schreibweise für Anzeige und Zwischenablage.
    var text: String { return url?.absoluteString ?? "\(scheme)://\(host)/" + path.joined(separator: "/") }

    var title: String { return path.last ?? shortHost }

    /// "nas", "NAS.local" und "NAS._smb._tcp.local" meinen denselben Rechner.
    var shortHost: String {
        var h = host.lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        if let r = h.range(of: "._") { return String(h[..<r.lowerBound]) }
        if h.hasSuffix(".local") { h.removeLast(6) }
        return h
    }

    /// Was verbunden wird: bei SMB und AFP immer die Freigabe, sonst die ganze Adresse.
    var share: RemoteAddress {
        var a = self
        if scheme == "smb" || scheme == "afp" { a.path = Array(path.prefix(1)) }
        return a
    }

    /// Restpfad unterhalb von `base`, oder nil, wenn die Adresse nicht darin liegt.
    func remainder(below base: RemoteAddress) -> [String]? {
        guard scheme == base.scheme, shortHost == base.shortHost, port == base.port,
              path.count >= base.path.count else { return nil }
        if let a = user, let b = base.user, a.lowercased() != b.lowercased() { return nil }
        for (a, b) in zip(path, base.path) where key(a) != key(b) { return nil }
        return Array(path.dropFirst(base.path.count))
    }

    private func key(_ s: String) -> String {
        let n = s.precomposedStringWithCanonicalMapping
        return scheme == "smb" || scheme == "afp" ? n.lowercased() : n
    }
}

/// Ein eingehängtes Laufwerk. Die Abfrage wartet nie auf einen Server.
struct Mount {
    let path: String
    let isLocal: Bool
    let remote: RemoteAddress?

    /// Was in den Laufwerkslisten erscheint.
    var isVisibleVolume: Bool { return path == "/" || path.hasPrefix("/Volumes/") }

    var name: String {
        return path == "/" ? FileManager.default.displayName(atPath: "/") : (path as NSString).lastPathComponent
    }

    static func current() -> [Mount] {
        var buffer: UnsafeMutablePointer<statfs>?
        let n = getmntinfo_r_np(&buffer, MNT_NOWAIT)
        guard n > 0, let list = buffer else { return [] }
        defer { free(list) }
        var result: [Mount] = []
        for i in 0..<Int(n) {
            let fs = list[i]
            if fs.f_flags & UInt32(MNT_DONTBROWSE) != 0 { continue }
            let path = string(fs.f_mntonname)
            let local = fs.f_flags & UInt32(MNT_LOCAL) != 0
            let remote = local ? nil : address(source: string(fs.f_mntfromname), type: string(fs.f_fstypename), path: path)
            result.append(Mount(path: path, isLocal: local, remote: remote))
        }
        return result
    }

    private static func string<T>(_ tuple: T) -> String {
        return withUnsafeBytes(of: tuple) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    static func address(source: String, type: String, path: String) -> RemoteAddress? {
        switch type {
        case "smbfs": return RemoteAddress.parse("smb:" + source, defaultScheme: "smb")?.address
        case "nfs": return RemoteAddress.parse(source, defaultScheme: "nfs")?.address
        case "webdav": return RemoteAddress.parse(source, defaultScheme: "http")?.address
        case "ftp": return RemoteAddress.parse(source, defaultScheme: "ftp")?.address
        case "afpfs":
            // AFP verrät die Adresse nur über den Umweg "Adresse zum Wiederverbinden".
            let url = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeURLForRemountingKey]))?.volumeURLForRemounting
            return url.flatMap { RemoteAddress.parse($0.absoluteString, defaultScheme: "afp")?.address }
        default: return nil
        }
    }

    /// Lokaler Ordner zu einer Adresse, falls sie schon verbunden ist.
    static func localURL(for address: RemoteAddress, in mounts: [Mount]) -> URL? {
        var best: (depth: Int, url: URL)?
        for m in mounts {
            guard let base = m.remote, let rest = address.remainder(below: base) else { continue }
            if let b = best, b.depth >= base.path.count { continue }
            let url = rest.reduce(URL(fileURLWithPath: m.path, isDirectory: true)) {
                $0.appendingPathComponent($1, isDirectory: true)
            }
            best = (base.path.count, url)
        }
        return best?.url
    }

    /// Netzwerkadresse eines lokalen Ordners, falls er auf einem Server liegt.
    static func remoteAddress(of folder: URL, in mounts: [Mount]) -> RemoteAddress? {
        guard let m = containing(folder, in: mounts), var a = m.remote else { return nil }
        a.path += folder.path.dropFirst(m.path.count).split(separator: "/").map(String.init)
        return a
    }

    static func containing(_ folder: URL, in mounts: [Mount]) -> Mount? {
        return mounts
            .filter { $0.path == "/" || folder.path == $0.path || folder.path.hasPrefix($0.path + "/") }
            .max { $0.path.count < $1.path.count }
    }
}

/// Ein gemerkter Ordner: auf einem Server oder auf diesem Mac.
struct Bookmark: Codable, Equatable {
    var id = UUID()
    var name: String
    var address: RemoteAddress?     // Server
    var root: RemoteAddress?        // was dafür verbunden werden muss
    var localPath: String?          // dieser Mac

    static func remote(_ address: RemoteAddress, root: RemoteAddress? = nil, name: String? = nil) -> Bookmark {
        let title = address.path.isEmpty ? address.host : "\(address.title) – \(address.shortHost)"
        return Bookmark(name: name ?? title, address: address, root: root ?? address.share, localPath: nil)
    }

    static func local(_ url: URL) -> Bookmark {
        return Bookmark(name: FileManager.default.displayName(atPath: url.path), address: nil, root: nil, localPath: url.path)
    }

    static func forFolder(_ url: URL, in mounts: [Mount]) -> Bookmark? {
        guard let m = Mount.containing(url, in: mounts), !m.isLocal else { return local(url) }
        return Mount.remoteAddress(of: url, in: mounts).map { remote($0, root: m.remote) }
    }

    func isSamePlace(as other: Bookmark) -> Bool {
        if let a = address, let b = other.address { return a.user == b.user && a.remainder(below: b) == [] }
        return localPath != nil && localPath == other.localPath
    }

    var detail: String { return address?.text ?? localPath ?? "" }
}

enum BookmarkStore {
    static let bookmarks = "bookmarks"
    static let history = "history"

    static func load(_ key: String = bookmarks) -> [Bookmark] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Bookmark].self, from: data)) ?? []
    }

    static func save(_ list: [Bookmark], as key: String = bookmarks) {
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }
}

enum ServerConnector {
    enum Outcome {
        case mounted([String])
        case cancelled
        case failed(String)
    }

    /// Verbindet im Hintergrund. Anmeldung, Schlüsselbund und die Auswahl der
    /// Freigabe übernimmt der Systemdialog. `done` läuft auf der Hauptwarteschlange.
    static func connect(_ address: RemoteAddress, password: String? = nil, allowUI: Bool = true,
                        done: @escaping (Outcome) -> Void) {
        guard let url = address.url else {
            DispatchQueue.main.async { done(.failed("Die Adresse ist ungültig.")) }
            return
        }
        let options = NSMutableDictionary()
        if !allowUI { options["UIOption"] = "NoUI" }
        // Die synchrone Variante im Hintergrund: NetFSMountURLAsync lehnt den Aufruf ohne Vorgangsnummer ab.
        DispatchQueue.global(qos: .userInitiated).async {
            var points: Unmanaged<CFArray>?
            let status = NetFSMountURLSync(url as CFURL, nil, address.user as CFString?, password as CFString?,
                                           options as CFMutableDictionary, nil, &points)
            let paths = (points?.takeRetainedValue() as? [String]) ?? []
            let outcome: Outcome
            if status == 0 || (status == EEXIST && !paths.isEmpty) {
                outcome = .mounted(paths)
            } else if status == ECANCELED || status == -128 {
                outcome = .cancelled
            } else {
                outcome = .failed(message(status))
            }
            DispatchQueue.main.async { done(outcome) }
        }
    }

    static func message(_ status: Int32) -> String {
        switch status {
        case ENOENT, -6003: return "Die Freigabe gibt es auf diesem Server nicht."
        case EAUTH, EACCES, EPERM, -5045: return "Benutzername oder Kennwort stimmen nicht, oder der Zugriff ist nicht erlaubt."
        case EHOSTUNREACH, EHOSTDOWN, ENETUNREACH, ETIMEDOUT: return "Der Server ist nicht erreichbar."
        case ECONNREFUSED: return "Der Server nimmt diese Art von Verbindung nicht an."
        case -5999: return "Der Server bietet keine Freigaben an."
        case -5998, -5997: return "Der Server verlangt ein Verfahren, das macOS nicht unterstützt."
        default:
            let text = status > 0 ? String(cString: strerror(status)) : "Unbekannter Fehler"
            return "\(text) (Fehler \(status))"
        }
    }
}
