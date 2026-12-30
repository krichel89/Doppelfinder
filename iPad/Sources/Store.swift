import Foundation

/// Ein Ordner, den die App dauerhaft benutzen darf.
struct Root {
    let id: String
    var name: String
    var url: URL?       // nil: gerade nicht erreichbar
}

/// Ein Ort relativ zu einem freigegebenen Ordner. Absolute Pfade ändern sich auf dem iPad.
struct Place: Codable, Hashable {
    let root: String
    let path: String
    let name: String

    static func == (a: Place, b: Place) -> Bool { return a.root == b.root && a.path == b.path }

    func hash(into hasher: inout Hasher) {
        hasher.combine(root)
        hasher.combine(path)
    }
}

/// Freigegebene Ordner, Favoriten und Verlauf.
@MainActor
final class Store {
    static let ownID = "eigener"
    static let historyLimit = 50

    private struct Saved: Codable {
        let id: String
        var name: String
        var bookmark: Data
    }

    private let defaults: UserDefaults
    private var saved: [Saved] = []
    private(set) var roots: [Root] = []
    private(set) var favorites: [Place]
    private(set) var history: [Place]
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = Store.load([Place].self, "favorites", defaults) ?? []
        history = Store.load([Place].self, "history", defaults) ?? []
        saved = Store.load([Saved].self, "roots", defaults) ?? []
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        roots = [Root(id: Store.ownID, name: "Doppelfinder", url: Files.real(documents))]
            + saved.map { Root(id: $0.id, name: $0.name, url: nil) }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        return defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    // MARK: Freigegebene Ordner

    func connectAll() { saved.forEach { connect($0.id) } }

    /// Öffnet einen gemerkten Ordner wieder. Das kann bei Servern dauern, deshalb im Hintergrund.
    func connect(_ id: String, done: ((URL?) -> Void)? = nil) {
        guard let entry = saved.first(where: { $0.id == id }) else {
            done?(url(of: id))
            return
        }
        let data = entry.bookmark
        DispatchQueue.global(qos: .userInitiated).async {
            var stale = false
            let found = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
            // Der Zugriff bleibt offen, solange die App läuft.
            let open = found?.startAccessingSecurityScopedResource() ?? false
            let readable = found.map { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) != nil } ?? false
            let fresh = stale && readable ? try? found?.bookmarkData() : nil
            if open && !readable { found?.stopAccessingSecurityScopedResource() }
            let usable = readable ? found.map(Files.real) : nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if let i = self.roots.firstIndex(where: { $0.id == id }) { self.roots[i].url = usable }
                if let fresh = fresh, let i = self.saved.firstIndex(where: { $0.id == id }) {
                    self.saved[i].bookmark = fresh
                    self.save(self.saved, "roots")
                }
                self.onChange?()
                done?(usable)
            }
        }
    }

    /// Merkt einen Ordner, den der Nutzer gerade ausgewählt hat.
    func add(_ picked: URL) throws -> Place {
        let open = picked.startAccessingSecurityScopedResource()
        let real = Files.real(picked)
        if let known = place(for: real) {
            if open { picked.stopAccessingSecurityScopedResource() }
            return known
        }
        let id = UUID().uuidString
        let name = FileManager.default.displayName(atPath: real.path)
        do {
            saved.append(Saved(id: id, name: name, bookmark: try picked.bookmarkData()))
        } catch {
            if open { picked.stopAccessingSecurityScopedResource() }
            throw error
        }
        save(saved, "roots")
        roots.append(Root(id: id, name: name, url: real))
        onChange?()
        return Place(root: id, path: "", name: name)
    }

    func removeRoot(_ id: String) {
        guard id != Store.ownID else { return }
        saved.removeAll { $0.id == id }
        roots.removeAll { $0.id == id }
        favorites.removeAll { $0.root == id }
        history.removeAll { $0.root == id }
        save(saved, "roots")
        save(favorites, "favorites")
        save(history, "history")
        onChange?()
    }

    func renameRoot(_ id: String, to name: String) {
        guard !name.isEmpty, let i = saved.firstIndex(where: { $0.id == id }) else { return }
        saved[i].name = name
        if let j = roots.firstIndex(where: { $0.id == id }) { roots[j].name = name }
        save(saved, "roots")
        onChange?()
    }

    // MARK: Orte

    func url(of root: String) -> URL? { return roots.first { $0.id == root }?.url }

    func url(for place: Place) -> URL? {
        guard let base = url(of: place.root) else { return nil }
        return place.path.isEmpty ? base : base.appendingPathComponent(place.path, isDirectory: true)
    }

    /// Der engste freigegebene Ordner, in dem `url` liegt.
    func place(for url: URL) -> Place? {
        let candidates = roots.compactMap { r -> (Root, String)? in
            guard let base = r.url?.path else { return nil }
            if url.path == base { return (r, "") }
            return url.path.hasPrefix(base + "/") ? (r, String(url.path.dropFirst(base.count + 1))) : nil
        }
        guard let (root, path) = candidates.min(by: { $0.1.count < $1.1.count }) else { return nil }
        return Place(root: root.id, path: path, name: path.isEmpty ? root.name : (path as NSString).lastPathComponent)
    }

    /// Lesbare Ortsangabe: "Fotos › 2026 › Berlinale".
    func title(of place: Place) -> String {
        let name = roots.first { $0.id == place.root }?.name ?? "?"
        return ([name] + place.path.split(separator: "/").map(String.init)).joined(separator: " › ")
    }

    func visited(_ place: Place) {
        history.removeAll { $0 == place }
        history.insert(place, at: 0)
        history = Array(history.prefix(Store.historyLimit))
        save(history, "history")
    }

    func clearHistory() {
        history = []
        save(history, "history")
    }

    func addFavorite(_ place: Place) {
        guard !place.path.isEmpty, !favorites.contains(place) else { return }
        favorites.append(place)
        save(favorites, "favorites")
        onChange?()
    }

    func removeFavorite(_ place: Place) {
        favorites.removeAll { $0 == place }
        save(favorites, "favorites")
        onChange?()
    }
}
