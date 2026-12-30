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
    let isLocal: Bool
}

struct SortOrder: Equatable {
    var key = "name"
    var ascending = true

    /// Ordner stehen immer oben; bei Gleichstand entscheidet der Name.
    func sorted(_ entries: [Entry]) -> [Entry] {
        return entries.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            var order = ComparisonResult.orderedSame
            switch key {
            case "date":
                order = (a.modified ?? .distantPast).compare(b.modified ?? .distantPast)
            case "size":
                let x = a.size ?? -1, y = b.size ?? -1
                order = x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
            case "kind":
                order = a.kind.localizedStandardCompare(b.kind)
            default:
                break
            }
            if order == .orderedSame {
                order = a.name.localizedStandardCompare(b.name)
                if key != "name" { return order == .orderedAscending }
            }
            return order == (ascending ? .orderedAscending : .orderedDescending)
        }
    }
}

enum Files {
    /// Löst symbolische Links vollständig auf.
    static func real(_ url: URL) -> URL {
        guard let p = realpath(url.path, nil) else { return url }
        defer { free(p) }
        return URL(fileURLWithPath: String(cString: p), isDirectory: true)
    }

    static func list(_ dir: URL, showHidden: Bool, order: SortOrder) throws -> Listing {
        let urls = try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: Array(Entry.keys),
            options: showHidden ? [] : [.skipsHiddenFiles])
        let volume = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeIsLocalKey])
        return Listing(entries: order.sorted(urls.map { Entry(url: $0) }),
                       freeBytes: volume?.volumeAvailableCapacity.map { Int64($0) },
                       isLocal: volume?.volumeIsLocal ?? true)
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
                try restore(temp, to: url, after: error)
            }
        } else {
            try fm.moveItem(at: url, to: target)
        }
        return target
    }
}

/// Was passiert, wenn ein Objekt in einen Ordner soll.
enum Placement {
    case alreadyThere
    case insideItself
    case free(URL)
    case taken(URL)
}

extension Files {
    static func placement(of source: URL, in folder: URL, move: Bool, taken: Set<String>) -> Placement {
        let isLink = (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
        if !isLink, isInside(folder, source) { return .insideItself }
        let home = identity(real(source.deletingLastPathComponent()))
        let sameFolder = home != nil && home == identity(real(folder))
        if sameFolder && move { return .alreadyThere }
        let target = folder.appendingPathComponent(source.lastPathComponent)
        // Gleicher Ordner oder zwei gleichnamige Quellen: immer beide behalten.
        if sameFolder || taken.contains(target.path.lowercased()) {
            return .free(freeName(for: target, isFolder: Entry(url: source).isFolder, taken: taken))
        }
        return exists(target) ? .taken(target) : .free(target)
    }

    /// Macht einen halben Schritt rückgängig. Klappt auch das nicht, erfährt man, wo die Datei liegt.
    static func restore(_ temp: URL, to original: URL, after error: Error) throws -> Never {
        do {
            try FileManager.default.moveItem(at: temp, to: original)
        } catch {
            throw Problem("Das Objekt liegt jetzt versteckt unter \(temp.path)")
        }
        throw error
    }

    /// Vergleicht vor dem Löschen eines Originals: alles da, gleiche Art, gleiche Größe?
    static func isCompleteCopy(of source: URL, at copy: URL) -> Bool {
        guard sameShape(source, copy) else { return false }
        guard isRealFolder(source) else { return true }
        var readable = true
        let options: FileManager.DirectoryEnumerationOptions = [.producesRelativePathURLs]
        guard let list = FileManager.default.enumerator(at: source, includingPropertiesForKeys: nil, options: options,
                                                        errorHandler: { _, _ in readable = false; return false }) else { return false }
        for case let item as URL in list {
            // Metadaten von macOS: ändern sich nebenher oder gehen im Dateisystem auf.
            let name = item.lastPathComponent
            if name == ".DS_Store" || name.hasPrefix("._") { continue }
            let path = item.relativePath
            if !sameShape(source.appendingPathComponent(path), copy.appendingPathComponent(path)) { return false }
        }
        return readable
    }

    private static func isRealFolder(_ url: URL) -> Bool {
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        return type == .typeDirectory
    }

    private static func sameShape(_ a: URL, _ b: URL) -> Bool {
        guard let x = try? FileManager.default.attributesOfItem(atPath: a.path),
              let y = try? FileManager.default.attributesOfItem(atPath: b.path),
              let type = x[.type] as? FileAttributeType, type == y[.type] as? FileAttributeType else { return false }
        return type != .typeRegular || (x[.size] as? NSNumber) == (y[.size] as? NSNumber)
    }
}

struct Problem: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { return text }
}
