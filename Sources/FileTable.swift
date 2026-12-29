import AppKit

/// Tabelle mit Finder-Tasten und Rückmeldung, wenn sie aktiv wird.
final class FileTable: NSTableView {
    var onFocus: (() -> Void)?
    var onTab: (() -> Void)?
    var onReturn: (() -> Void)?
    var onSpace: (() -> Void)?
    var onDelete: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocus?() }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 48: onTab?()          // Tab
        case 36, 76: onReturn?()   // Return, Enter
        case 49: onSpace?()        // Leertaste
        case 100: onDelete?()      // F8
        default: super.keyDown(with: event)
        }
    }

    /// Rechtsklick wählt die Zeile darunter aus.
    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        if clicked < 0 {
            deselectAll(nil)
        } else if !selectedRowIndexes.contains(clicked) {
            selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
        }
        return menu
    }
}
