import Foundation

struct TransferItem {
    let source: URL
    let target: URL
    let replace: Bool
}

struct TransferResult {
    var done: [URL] = []
    var errors: [String] = []
    var cancelled = false
}

/// Kopiert oder bewegt im Hintergrund.
///
/// Sicherheitsregeln:
/// - Kopiert wird erst unter einem versteckten Zwischennamen; der richtige Name
///   erscheint erst, wenn die Kopie vollständig ist.
/// - Ersetztes landet im Papierkorb, es wird nie direkt überschrieben.
/// - Beim Bewegen auf ein anderes Laufwerk wird das Original erst nach
///   vollständiger und verglichener Kopie gelöscht.
final class TransferJob: NSObject, FileManagerDelegate, @unchecked Sendable {
    private let items: [TransferItem]
    private let move: Bool
    private let copier = FileManager()
    private let lock = NSLock()
    private var stop = false
    private var count = 0
    private var total = 0
    private var lastReport = Date.distantPast

    /// Wird aus dem Hintergrund aufgerufen: fertig, gesamt, aktueller Name.
    var onProgress: (@Sendable (Int, Int, String) -> Void)?

    /// Wohin Ersetztes kommt. Am Mac immer in den Papierkorb.
    var discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    /// Auch auf demselben Datenträger kopieren und dann löschen (iPad: zwischen getrennten Bereichen).
    var alwaysCopies = false
    /// Umschließt jeden Schritt, z. B. um Dateien aus der Cloud erst laden zu lassen.
    var coordinate: ((TransferItem, () throws -> Bool) throws -> Bool)?

    init(items: [TransferItem], move: Bool) {
        self.items = items
        self.move = move
        super.init()
        copier.delegate = self
    }

    func cancel() {
        lock.lock()
        stop = true
        lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stop
    }

    func run() -> TransferResult {
        // Der Mac soll bei langen Kopien weder einschlafen noch die App drosseln.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Dateien kopieren")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var result = TransferResult()
        for item in items where needsCopy(item) {
            total += countFiles(item.source)
        }
        for item in items {
            if isCancelled { break }
            do {
                let done: Bool
                if let coordinate = coordinate {
                    done = try coordinate(item) { try self.perform(item) }
                } else {
                    done = try perform(item)
                }
                if done { result.done.append(item.target) }
            } catch {
                result.errors.append("\(item.source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        result.cancelled = isCancelled
        return result
    }

    private func needsCopy(_ item: TransferItem) -> Bool {
        return !move || alwaysCopies || !Files.sameVolume(item.source, folder(of: item))
    }

    private func folder(of item: TransferItem) -> URL {
        return Files.real(item.target.deletingLastPathComponent())
    }

    private func countFiles(_ url: URL) -> Int {
        var n = 1
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            for _ in e {
                n += 1
                if isCancelled { break }
            }
        }
        return n
    }

    /// Liefert false, wenn abgebrochen wurde.
    private func perform(_ item: TransferItem) throws -> Bool {
        let fm = FileManager.default
        if move, !Files.sameVolume(item.source, item.source.deletingLastPathComponent()) {
            throw Problem("Ein ganzes Laufwerk lässt sich nicht bewegen, nur kopieren.")
        }
        if !needsCopy(item) {
            if !item.replace {
                try fm.moveItem(at: item.source, to: item.target)
                return true
            }
            let stage = stageURL(for: item)
            try fm.moveItem(at: item.source, to: stage)
            do {
                try discard(item.target)
                try fm.moveItem(at: stage, to: item.target)
            } catch {
                try Files.restore(stage, to: item.source, after: error)
            }
            return true
        }

        let stage = stageURL(for: item)
        do {
            try copier.copyItem(at: item.source, to: stage)
            if isCancelled {
                if Files.exists(stage) { try? fm.removeItem(at: stage) }
                return false
            }
            if item.replace { try discard(item.target) }
            try fm.moveItem(at: stage, to: item.target)
        } catch {
            if Files.exists(stage) { try? fm.removeItem(at: stage) }
            throw error
        }
        if move {
            guard Files.isCompleteCopy(of: item.source, at: item.target) else {
                throw Problem("Kopiert, aber das Original weicht inzwischen ab und bleibt deshalb stehen.")
            }
            do {
                try fm.removeItem(at: item.source)
            } catch {
                throw Problem("Kopiert, aber das Original ließ sich nicht vollständig löschen (\(error.localizedDescription))")
            }
        }
        return true
    }

    private func stageURL(for item: TransferItem) -> URL {
        return item.target.deletingLastPathComponent()
            .appendingPathComponent(".doppelfinder-" + UUID().uuidString)
    }

    // MARK: FileManagerDelegate – wird vor jeder einzelnen Datei gefragt

    func fileManager(_ fileManager: FileManager, shouldCopyItemAt srcURL: URL, to dstURL: URL) -> Bool {
        if isCancelled { return false }
        count += 1
        let now = Date()
        if now.timeIntervalSince(lastReport) > 0.1 {
            lastReport = now
            onProgress?(count, total, srcURL.lastPathComponent)
        }
        return true
    }
}
