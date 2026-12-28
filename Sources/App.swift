import AppKit

@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var window: NSWindow?
    private lazy var root = RootController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = buildMenu()
        let w = NSWindow(contentViewController: root)
        w.title = "Doppelfinder"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setContentSize(NSSize(width: 1380, height: 740))
        w.center()
        w.setFrameAutosaveName("main")
        window = w
        w.makeKeyAndOrderFront(nil)
        root.windowIsReady()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { return true }

    func windowShouldClose(_ sender: NSWindow) -> Bool { return !blockedByJob() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        return blockedByJob() ? .terminateCancel : .terminateNow
    }

    private func blockedByJob() -> Bool {
        guard root.isBusy else { return false }
        root.showError("Es wird noch kopiert oder bewegt", "Bitte warten oder den Vorgang erst abbrechen.")
        return true
    }

    @objc private func toggleHidden(_ sender: Any?) { root.toggleHidden(sender) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleHidden(_:)) { item.state = RootController.showHidden ? .on : .off }
        return true
    }

    // MARK: Menüleiste

    private func buildMenu() -> NSMenu {
        let up = "\u{F700}", down = "\u{F701}", f5 = "\u{F708}", f6 = "\u{F709}", delete = "\u{8}"
        let bar = NSMenu()

        let app = add("Doppelfinder", to: bar)
        item(app, "Über Doppelfinder", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        item(app, "Doppelfinder ausblenden", #selector(NSApplication.hide(_:)), "h")
        item(app, "Andere ausblenden", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.addItem(.separator())
        item(app, "Doppelfinder beenden", #selector(NSApplication.terminate(_:)), "q")

        let file = add("Ablage", to: bar)
        item(file, "Neuer Ordner …", #selector(PaneController.newFolder(_:)), "n", [.command, .shift])
        item(file, "Öffnen", #selector(PaneController.openSelection(_:)), "o")
        item(file, "Übersicht", #selector(PaneController.togglePreview(_:)), "y")
        item(file, "Umbenennen …", #selector(PaneController.renameSelection(_:)))
        file.addItem(.separator())
        item(file, "Auf andere Seite kopieren", #selector(PaneController.copyToOther(_:)), f5, [])
        item(file, "Auf andere Seite bewegen", #selector(PaneController.moveToOther(_:)), f6, [])
        file.addItem(.separator())
        item(file, "In den Papierkorb", #selector(PaneController.trashSelection(_:)), delete)
        item(file, "Laufwerk auswerfen", #selector(PaneController.ejectVolume(_:)), "e")
        file.addItem(.separator())
        item(file, "Fenster schließen", #selector(NSWindow.performClose(_:)), "w")

        let edit = add("Bearbeiten", to: bar)
        item(edit, "Ausschneiden", #selector(NSText.cut(_:)), "x")
        item(edit, "Kopieren", #selector(NSText.copy(_:)), "c")
        item(edit, "Einsetzen", #selector(NSText.paste(_:)), "v")
        item(edit, "Objekte hierher bewegen", #selector(PaneController.pasteMove(_:)), "v", [.command, .option])
        item(edit, "Alles auswählen", #selector(NSText.selectAll(_:)), "a")
        item(edit, "Pfad kopieren", #selector(PaneController.copyPath(_:)), "c", [.command, .option])

        let look = add("Darstellung", to: bar)
        let hidden = item(look, "Versteckte Dateien", #selector(toggleHidden(_:)), ".", [.command, .shift])
        hidden.target = self
        item(look, "Neu laden", #selector(PaneController.reloadNow(_:)), "r")

        let side = item(look, "Seitenleiste ein/aus", #selector(RootController.toggleSidebar(_:)), "s", [.command, .option])
        side.target = root

        let go = add("Gehe zu", to: bar)
        item(go, "Zurück", #selector(PaneController.goBack(_:)), "ö")
        item(go, "Vorwärts", #selector(PaneController.goForward(_:)), "ä")
        item(go, "Übergeordneter Ordner", #selector(PaneController.goUp(_:)), up)
        item(go, "Auswahl öffnen", #selector(PaneController.openSelection(_:)), down)
        go.addItem(.separator())
        item(go, "Gleicher Ordner wie andere Seite", #selector(PaneController.showSameAsOther(_:)), "g", [.command, .option])
        item(go, "Gehe zum Ordner …", #selector(PaneController.goToFolder(_:)), "g", [.command, .shift])
        root.networkMenu = add("Netzwerk", to: bar)
        return bar
    }

    private func add(_ title: String, to bar: NSMenu) -> NSMenu {
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        holder.submenu = menu
        bar.addItem(holder)
        return menu
    }

    @discardableResult
    private func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        menu.addItem(i)
        return i
    }
}
