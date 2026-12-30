import AppKit

/// Was Liste und Symbolansicht an ihre Seite melden.
struct FileViewActions {
    var onFocus: (() -> Void)?
    var onTab: (() -> Void)?
    var onReturn: (() -> Void)?
    var onSpace: (() -> Void)?
    var onDelete: (() -> Void)?
    var onOpen: (() -> Void)?
    var onSelect: (() -> Void)?

    /// Finder-Tasten. Liefert false, wenn die Ansicht die Taste selbst behandeln soll.
    func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        let action: (() -> Void)?
        switch event.keyCode {
        case 48: action = onTab
        case 36, 76: action = onReturn      // Return, Enter
        case 49: action = onSpace
        case 100: action = onDelete         // F8
        default: return false
        }
        action?()
        return action != nil
    }
}

/// Tabelle mit Finder-Tasten und Rückmeldung, wenn sie aktiv wird.
final class FileTable: NSTableView {
    var actions = FileViewActions()

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { actions.onFocus?() }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        if !actions.handle(event) { super.keyDown(with: event) }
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
