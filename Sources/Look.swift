import AppKit

/// Schriftgröße und davon abgeleitete Maße, gemeinsam für das ganze Fenster.
enum Look {
    static let normalSize: CGFloat = 13
    static let sizes: ClosedRange<CGFloat> = 10...24
    private static let key = "fontSize"

    static var size: CGFloat {
        get {
            let saved = CGFloat(UserDefaults.standard.double(forKey: key))
            return sizes.contains(saved) ? saved : normalSize
        }
        set { UserDefaults.standard.set(Double(min(max(newValue, sizes.lowerBound), sizes.upperBound)), forKey: key) }
    }

    static var font: NSFont { return .systemFont(ofSize: size) }
    static var smallFont: NSFont { return .systemFont(ofSize: size - 2) }
    static var rowHeight: CGFloat { return ceil(size * 1.7) }
    static var smallIcon: CGFloat { return round(size * 1.25) }
    static var largeIcon: CGFloat { return round(size * 6) }
}

/// Breiter, ruhiger Trenner: macht aus den beiden Seiten sichtbar zwei Fenster.
final class PaneSplitView: NSSplitView {
    override var dividerThickness: CGFloat { return 10 }

    override func drawDivider(in rect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        rect.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: rect.minX, y: rect.minY, width: 1, height: rect.height).fill(using: .sourceOver)
        NSRect(x: rect.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill(using: .sourceOver)
    }
}

enum Places {
    /// Benutzerordner, Schreibtisch, Dokumente, Downloads, Bilder.
    static var standard: [URL] {
        let fm = FileManager.default
        let folders: [FileManager.SearchPathDirectory] = [
            .desktopDirectory, .documentDirectory, .downloadsDirectory, .picturesDirectory
        ]
        return [fm.homeDirectoryForCurrentUser] + folders.flatMap { fm.urls(for: $0, in: .userDomainMask) }
    }
}
