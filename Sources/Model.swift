import Foundation

/// Ein Eintrag in der Dateiliste.
struct Entry {
    let url: URL
    let name: String
    let isFolder: Bool      // echter Ordner, keine Programme/Pakete
    let isHidden: Bool
    let size: Int64?
    let modified: Date?
    let kind: String

    static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isHiddenKey, .fileSizeKey,
        .contentModificationDateKey, .localizedTypeDescriptionKey, .localizedNameKey
    ]

    init(url: URL) {
        let v = try? url.resourceValues(forKeys: Entry.keys)
        let folder = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
        self.url = url
        self.isFolder = folder
        // Ordner wie im Finder übersetzt anzeigen ("Schreibtisch"), Dateien mit echtem Namen.
        self.name = folder ? (v?.localizedName ?? url.lastPathComponent) : url.lastPathComponent
        self.isHidden = v?.isHidden ?? false
        self.size = (v?.isDirectory ?? false) ? nil : v?.fileSize.map { Int64($0) }
        self.modified = v?.contentModificationDate
        self.kind = v?.localizedTypeDescription ?? ""
    }
}

struct Listing {
    let entries: [Entry]
    let freeBytes: Int64?
}

enum Files {
    /// Löst symbolische Links vollständig auf.
    static func real(_ url: URL) -> URL {
        guard let p = realpath(url.path, nil) else { return url }
        defer { free(p) }
        return URL(fileURLWithPath: String(cString: p), isDirectory: true)
    }

    static func list(_ dir: URL, showHidden: Bool) throws -> Listing {
        let urls = try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: Array(Entry.keys),
            options: showHidden ? [] : [.skipsHiddenFiles])
        let free = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        return Listing(entries: urls.map { Entry(url: $0) }, freeBytes: free.map { Int64($0) })
    }

    /// Existiert der Pfad? Erkennt auch kaputte symbolische Links.
    static func exists(_ url: URL) -> Bool {
        return (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    struct Identity: Equatable {
        let device: Int
        let inode: Int
    }

    /// Eindeutige Kennung auf dem Datenträger, unabhängig von der Schreibweise des Pfads.
    static func identity(_ url: URL) -> Identity? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let d = a[.systemNumber] as? NSNumber,
              let i = a[.systemFileNumber] as? NSNumber else { return nil }
        return Identity(device: d.intValue, inode: i.intValue)
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        guard let x = identity(a), let y = identity(b) else { return false }
        return x.device == y.device
    }

    /// Ist `folder` gleich `item` oder liegt darin?
    static func isInside(_ folder: URL, _ item: URL) -> Bool {
        guard let wanted = identity(item) else { return false }
        var current = real(folder)
        while true {
            if identity(current) == wanted { return true }
            if current.path == "/" || current.path.isEmpty { return false }
            current = current.deletingLastPathComponent()
        }
    }

    /// Freier Name: "Bild Kopie.jpg", "Bild Kopie 2.jpg", …
    static func freeName(for url: URL, isFolder: Bool, taken: Set<String>) -> URL {
        let dir = url.deletingLastPathComponent()
        let ext = isFolder ? "" : url.pathExtension
        let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let name = stem + (n == 1 ? " Kopie" : " Kopie \(n)") + (ext.isEmpty ? "" : "." + ext)
            let candidate = dir.appendingPathComponent(name)
            if !exists(candidate) && !taken.contains(candidate.path.lowercased()) { return candidate }
            n += 1
        }
    }

    static func rename(_ url: URL, to newName: String) throws -> URL {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        let target = dir.appendingPathComponent(newName)
        if exists(target) {
            // Nur Groß-/Kleinschreibung geändert: Umweg über einen Zwischennamen.
            guard newName.lowercased() == url.lastPathComponent.lowercased(),
                  identity(target) == identity(url) else {
                throw Problem("„\(newName)“ gibt es hier schon.")
            }
            let temp = dir.appendingPathComponent(".doppelfinder-" + UUID().uuidString)
            try fm.moveItem(at: url, to: temp)
            do {
                try fm.moveItem(at: temp, to: target)
            } catch {
                try? fm.moveItem(at: temp, to: url)
                throw error
            }
        } else {
            try fm.moveItem(at: url, to: target)
        }
        return target
    }
}

struct Problem: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { return text }
}
