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

        root.bookmarks = []
        print(failures == 0 ? "Fensterprüfung bestanden" : "\(failures) Fensterprüfungen fehlgeschlagen")
        exit(failures == 0 ? 0 : 1)
    }
}
