import Foundation

/// Fragt bei GitHub nach der neuesten veröffentlichten Version.
enum Updates {
    static let page = URL(string: "https://github.com/krichel89/Doppelfinder/releases/latest")!

    /// Ist `a` neuer als `b`? Verglichen wird Zahl für Zahl, damit 0.1.10 nach 0.1.9 kommt.
    static func isNewer(_ a: String, than b: String) -> Bool {
        guard let x = numbers(a), let y = numbers(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// "v0.1.16" → [0, 1, 16]; alles andere ist keine Version.
    static func numbers(_ version: String) -> [Int]? {
        let text = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains { $0 == nil || $0! < 0 } ? nil : parts.compactMap { $0 }
    }

    /// Die Adresse "latest" leitet auf ".../tag/v0.1.N" weiter; daraus ergibt sich die Version.
    /// So braucht es weder Anmeldung noch die mengenbegrenzte Schnittstelle von GitHub.
    static func latest(done: @escaping (String?) -> Void) {
        var request = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: request) { _, response, _ in
            var version: String?
            if let http = response as? HTTPURLResponse, http.statusCode == 200, let url = http.url,
               url.host == "github.com", url.deletingLastPathComponent().lastPathComponent == "tag",
               numbers(url.lastPathComponent) != nil {
                version = String(url.lastPathComponent.drop { $0 == "v" })
            }
            DispatchQueue.main.async { done(version) }
        }.resume()
        session.finishTasksAndInvalidate()
    }
}
