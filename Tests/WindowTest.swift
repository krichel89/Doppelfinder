// Spielt den Umgang mit Netzwerkfreigaben im echten Fenster durch.
// Braucht den Testserver aus Tests/server.sh.
import AppKit

@main
enum WindowTest {
    @MainActor static var failures = 0

    @MainActor static func check(_ ok: Bool, _ name: String) {
        print((ok ? "ok      " : "FEHLER  ") + name)
        if !ok { failures += 1 }
    }

    @MainActor static func wait(_ seconds: Double = 20, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }

    @MainActor static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        _ = NSApplication.shared
        for m in Mount.current() where m.remote?.scheme == "smb" { unmount(m.path, MNT_FORCE) }

        let root = RootController()
        root.bookmarks = []
        root.history = []
        Look.size = Look.normalSize
        let window = NSWindow(contentViewController: root)
        window.setContentSize(NSSize(width: 1380, height: 740))
        window.makeKeyAndOrderFront(nil)
        root.windowIsReady()
        _ = wait(1) { false }
        let w = [root.sidebar.view, root.left.view, root.right.view].map { $0.frame.width }
        print("         Breiten:", w, "Höhe:", root.view.frame.height)
        check(abs(w[0] - 210) < 5 && abs(w[1] - w[2]) < 5 && w[1] > 500, "Seitenleiste schmal, beide Seiten gleich breit")

        let p = RemoteAddress.parse("smb://tester:probe@127.0.0.1:4450/probe/Unterordner", defaultScheme: "smb")!
        root.connect(to: p.address, password: p.password, in: root.right)
        check(wait { root.right.directory.lastPathComponent == "Unterordner" }, "verbinden öffnet den Unterordner")
        check(root.bookmarks.count == 1 && root.bookmarks[0].root?.path == ["probe"], "Freigabe automatisch gemerkt")
        root.remember(root.right.directory)
        check(root.bookmarks.count == 1, "derselbe Ordner wird nicht doppelt gemerkt")
        root.remember(root.right.directory.deletingLastPathComponent())
        check(root.bookmarks.count == 2, "zweiter Ordner auf demselben Server gemerkt")
        check(BookmarkStore.load() == root.bookmarks, "Liste übersteht einen Neustart")

        root.open(root.bookmarks[0], in: root.left)
        check(wait(5) { root.left.directory.path == root.right.directory.path }, "Klick öffnet verbundene Freigabe sofort")

        if let m = Mount.containing(root.left.directory, in: Mount.current()) { root.eject(m) }
        check(wait { !Mount.current().contains { $0.remote?.scheme == "smb" } }, "trennen")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        check(wait(10) { root.left.directory.path == home && root.right.directory.path == home }, "beide Seiten verlassen das getrennte Laufwerk")

        // Trenner, Verlauf, Schriftgröße, Symbolansicht
        let gapWidth = root.right.view.convert(NSPoint.zero, to: nil).x - root.left.view.convert(NSPoint.zero, to: nil).x - root.left.view.frame.width
        check(abs(gapWidth - 10) < 1.5, "breiter Trenner zwischen den Seiten (\(gapWidth))")
        check(!root.left.showsIcons && !root.right.showsIcons, "beide Seiten beginnen mit der Liste")
        check(root.history.contains { $0.address?.path.last == "Unterordner" }, "Freigabe steht im Verlauf")
        let many = FileManager.default.temporaryDirectory.appendingPathComponent("verlauf-" + UUID().uuidString)
        for i in 0..<60 {
            let d = many.appendingPathComponent("o\(i)")
            try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            root.recordVisit(Files.real(d))
        }
        root.recordVisit(Files.real(many.appendingPathComponent("o30")))
        check(root.history.count == 50 && root.history[0].localPath?.hasSuffix("/o30") == true
              && root.history.filter { $0.localPath?.hasSuffix("/o30") == true }.count == 1, "Verlauf: neueste oben, begrenzt, nichts doppelt")
        check(BookmarkStore.load(BookmarkStore.history) == root.history, "Verlauf übersteht einen Neustart")
        root.openVisit(root.history[0], in: root.left)
        check(wait(5) { root.left.directory.lastPathComponent == "o30" }, "Ordner aus dem Verlauf öffnen")
        root.left.showHistory(nil)
        check(wait(3) { NSApp.windows.contains { String(describing: type(of: $0)).contains("Popover") && $0.isVisible } }, "Verlauf klappt auf")
        root.left.showHistory(nil)
        root.largerFont(nil)
        check(Look.size == 14, "Schrift größer")
        for _ in 0..<30 { root.largerFont(nil) }
        check(Look.size == 24, "Schrift nach oben begrenzt")
        root.normalFont(nil)

        // F8 legt die Auswahl in den Papierkorb
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("f8-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in ["weg.txt", "bleibt.txt"] { try! n.write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8) }
        root.left.navigate(to: dir)
        root.left.focus()
        root.left.reload(selecting: [Files.real(dir).appendingPathComponent("weg.txt").path])
        check(wait(10) { root.left.selectedURLs.count == 1 }, "Datei ausgewählt")
        let f8 = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function], timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, characters: "\u{F70B}",
                                  charactersIgnoringModifiers: "\u{F70B}", isARepeat: false, keyCode: 100)!
        window.firstResponder?.keyDown(with: f8)
        check(wait(15) { !Files.exists(dir.appendingPathComponent("weg.txt")) }, "F8 löscht die Auswahl")
        check(Files.exists(dir.appendingPathComponent("bleibt.txt")), "F8 lässt andere Dateien stehen")

        // Dasselbe in der Symbolansicht
        for n in ["eins.txt", "zwei.txt"] { try! n.write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8) }
        root.left.setIcons(true)
        check(wait(10) { root.left.entries.count == 3 }, "Symbolansicht zeigt alle Dateien")
        root.left.reload(selecting: [Files.real(dir).appendingPathComponent("eins.txt").path])
        check(wait(10) { root.left.selectedURLs.map { $0.lastPathComponent } == ["eins.txt"] }, "Symbol ausgewählt")
        check(wait(3) { root.left.grid.item(at: 0) != nil } && window.firstResponder === root.left.grid, "Symbole gezeichnet, Tastatur aktiv")
        root.largerFont(nil)
        check(root.left.selectedURLs.count == 1, "Auswahl übersteht andere Schriftgröße")
        root.normalFont(nil)
        window.firstResponder?.keyDown(with: f8)
        check(wait(15) { !Files.exists(dir.appendingPathComponent("eins.txt")) } && Files.exists(dir.appendingPathComponent("zwei.txt")),
              "F8 in der Symbolansicht löscht nur die Auswahl")
        root.left.setIcons(false)
        check(window.firstResponder !== root.left.grid && !root.left.showsIcons, "zurück zur Liste")
        root.history = []

        root.bookmarks = []
        print(failures == 0 ? "Fensterprüfung bestanden" : "\(failures) Fensterprüfungen fehlgeschlagen")
        exit(failures == 0 ? 0 : 1)
    }
}
