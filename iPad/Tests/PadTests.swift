import XCTest
@testable import DoppelfinderPad

@MainActor
final class PadTests: XCTestCase {
    private var panes: PanesController!
    private var store: Store { return panes.store }
    private var base: URL!
    private var baseName = ""

    override func setUp() async throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let split = scene?.windows.first?.rootViewController as? UISplitViewController
        panes = split?.viewController(for: .secondary) as? PanesController
        XCTAssertNotNil(panes)
        panes.normal()
        baseName = "Test-" + UUID().uuidString
        base = store.url(of: Store.ownID)!.appendingPathComponent(baseName)
        for d in ["a", "b", "a/Ordner"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        for (n, t) in [("a/eins.txt", "eins"), ("a/zwei.txt", "zwei"), ("a/Ordner/drei.txt", "drei"), ("b/eins.txt", "alt")] {
            try t.write(to: base.appendingPathComponent(n), atomically: true, encoding: .utf8)
        }
        panes.left.setIcons(false)
        panes.right.setIcons(false)
        panes.right.open(at("b"))
        panes.left.open(at("a"))
        try await until("Ordner geladen") { self.panes.left.entries.count == 3 && self.panes.right.entries.count == 1 }
    }

    override func tearDown() async throws {
        panes.presentedViewController?.dismiss(animated: false)
        let home = Place(root: Store.ownID, path: "", name: "")
        panes.left.open(home)
        panes.right.open(home)
        try? FileManager.default.removeItem(at: base)
        store.clearHistory()
    }

    private func at(_ path: String) -> Place {
        return Place(root: Store.ownID, path: baseName + "/" + path, name: path)
    }

    private func text(_ path: String) -> String? {
        return try? String(contentsOf: base.appendingPathComponent(path), encoding: .utf8)
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 {
            if done() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Zeit abgelaufen: " + what)
    }

    private func select(_ names: [String], in pane: PaneController) {
        pane.setSelecting(true)
        pane.select(names.map { pane.directory!.appendingPathComponent($0).path })
    }

    func testLayout() {
        panes.view.layoutIfNeeded()
        let l = panes.left.view.frame, r = panes.right.view.frame
        print("Seiten:", l, r)
        if l.minY == r.minY {
            XCTAssertEqual(l.width, r.width, accuracy: 2)
            XCTAssertEqual(r.minX - l.maxX, PanesController.dividerWidth, accuracy: 1)
        } else {
            XCTAssertEqual(r.minY - l.maxY, PanesController.dividerWidth, accuracy: 1)
        }
        XCTAssertGreaterThan(panes.left.collection.frame.height, 200)
    }

    func testListAndNavigation() async throws {
        XCTAssertFalse(panes.left.showsIcons)
        XCTAssertEqual(panes.left.entries.map { $0.name }, ["Ordner", "eins.txt", "zwei.txt"])
        panes.left.sort(by: "name")
        XCTAssertEqual(panes.left.entries.map { $0.name }, ["Ordner", "zwei.txt", "eins.txt"])
        panes.left.sort(by: "name")
        panes.left.open(at("a/Ordner"))
        try await until("Unterordner") { self.panes.left.entries.map { $0.name } == ["drei.txt"] }
        panes.left.goBack()
        try await until("zurück") { self.panes.left.entries.count == 3 }
        for _ in 0..<5 { panes.left.goUp() }
        XCTAssertEqual(panes.left.place.path, "", "nicht über den freigegebenen Ordner hinaus")
        XCTAssertEqual(panes.left.directory, store.url(of: Store.ownID))
    }

    func testHistory() async throws {
        panes.left.open(at("a/Ordner"))
        try await until("Verlauf") { self.store.history.first == self.at("a/Ordner") }
        XCTAssertEqual(store.history.filter { $0 == at("a") }.count, 1)
        for i in 0..<60 { store.visited(Place(root: Store.ownID, path: "p\(i)", name: "p\(i)")) }
        XCTAssertEqual(store.history.count, 50)
        XCTAssertEqual(Store().history, store.history, "übersteht einen Neustart")
    }

    func testCopyAndMove() async throws {
        panes.activate(panes.left)
        select(["zwei.txt", "Ordner"], in: panes.left)
        XCTAssertEqual(panes.left.selectedURLs.count, 2)
        panes.sendSelection(move: false)
        try await until("kopiert") { self.text("b/zwei.txt") == "zwei" && self.text("b/Ordner/drei.txt") == "drei" && !self.panes.isBusy }
        XCTAssertEqual(text("a/zwei.txt"), "zwei")
        try FileManager.default.removeItem(at: base.appendingPathComponent("b/zwei.txt"))
        select(["zwei.txt"], in: panes.left)
        panes.sendSelection(move: true)
        try await until("bewegt") { self.text("b/zwei.txt") == "zwei" && !self.panes.isBusy }
        XCTAssertNil(text("a/zwei.txt"))
    }

    func testConflicts() async throws {
        let ask = panes.decide
        defer { panes.decide = ask }
        var asked = 0
        func send(_ choice: PanesController.Choice, move: Bool) async throws {
            let before = asked
            panes.decide = { source, _ in
                asked += 1
                XCTAssertEqual(source.lastPathComponent, "eins.txt")
                return (choice, false)
            }
            panes.activate(panes.left)
            select(["eins.txt"], in: panes.left)
            panes.sendSelection(move: move)
            XCTAssertTrue(panes.isBusy)
            try await until("fertig") { asked == before + 1 && !self.panes.isBusy }
        }
        try await send(.cancel, move: true)
        try await send(.skip, move: true)
        XCTAssertEqual(text("b/eins.txt"), "alt")
        XCTAssertEqual(text("a/eins.txt"), "eins")
        try await send(.both, move: false)
        XCTAssertEqual(text("b/eins.txt"), "alt")
        XCTAssertEqual(text("b/eins Kopie.txt"), "eins")
        try await send(.replace, move: true)
        XCTAssertEqual(text("b/eins.txt"), "eins")
        XCTAssertNil(text("a/eins.txt"))
    }

    func testReplaceAndSeparateRoots() throws {
        let source = base.appendingPathComponent("a/eins.txt"), target = base.appendingPathComponent("b/eins.txt")
        let job = TransferJob(items: [TransferItem(source: source, target: target, replace: true)], move: true)
        job.alwaysCopies = true
        job.discard = PanesController.discard
        job.coordinate = { try PanesController.coordinated($0, move: true, $1) }
        let result = job.run()
        XCTAssertEqual(result.errors, [])
        XCTAssertEqual(text("b/eins.txt"), "eins")
        XCTAssertNil(text("a/eins.txt"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path), ["eins.txt"])
    }

    func testDelete() async throws {
        panes.reallyDelete([base.appendingPathComponent("a/eins.txt")])
        try await until("gelöscht") { self.text("a/eins.txt") == nil && self.panes.left.entries.count == 2 }
        XCTAssertEqual(text("a/zwei.txt"), "zwei")
    }

    func testIconsAndFont() async throws {
        select(["zwei.txt"], in: panes.left)
        panes.left.setIcons(true)
        panes.view.layoutIfNeeded()
        XCTAssertTrue(panes.left.collection.visibleCells.contains { $0 is FileTile })
        XCTAssertEqual(panes.left.selectedURLs.map { $0.lastPathComponent }, ["zwei.txt"])
        for _ in 0..<40 { panes.larger() }
        XCTAssertEqual(PadLook.size, 28)
        XCTAssertEqual(panes.left.selectedURLs.count, 1)
        panes.normal()
        panes.left.setIcons(false)
        panes.view.layoutIfNeeded()
        XCTAssertTrue(panes.left.collection.visibleCells.contains { $0 is FileRow })
    }

    func testFavoritesAndPlaces() {
        store.addFavorite(at("a"))
        store.addFavorite(at("a"))
        XCTAssertEqual(store.favorites.filter { $0 == at("a") }.count, 1)
        XCTAssertEqual(store.place(for: base.appendingPathComponent("a")), at("a"))
        XCTAssertNil(store.place(for: URL(fileURLWithPath: "/usr/lib")))
        store.removeFavorite(at("a"))
        XCTAssertFalse(store.favorites.contains(at("a")))
    }

    func testPickedFolderIsRemembered() async throws {
        let defaults = UserDefaults(suiteName: "test-" + UUID().uuidString)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gewählt-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = Store(defaults: defaults)
        let place = try first.add(folder)
        XCTAssertEqual(first.url(for: place), Files.real(folder))
        XCTAssertEqual(try first.add(folder), place, "nicht doppelt")

        let second = Store(defaults: defaults)
        XCTAssertNil(second.url(for: place))
        second.connectAll()
        try await until("wieder verbunden") { second.url(for: place) == Files.real(folder) }
        second.removeRoot(place.root)
        XCTAssertEqual(Store(defaults: defaults).roots.count, 1)
    }
}
