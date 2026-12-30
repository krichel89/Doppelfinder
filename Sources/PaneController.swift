import AppKit
import Quartz
import UniformTypeIdentifiers

/// Eine Seite des Fensters: Navigationsleiste, Dateiliste, Statuszeile.
final class PaneController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
                            NSMenuDelegate, NSMenuItemValidation,
                            QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private let id: String
    weak var root: RootController?

    private(set) var directory: URL
    private(set) var entries: [Entry] = []
    private var freeBytes: Int64?
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []

    private let table = FileTable()
    private let tableScroll = NSScrollView()
    let grid = FileGrid()
    private let gridScroll = NSScrollView()
    let previews = NSCache<NSString, NSImage>()
    /// Jede Seite beginnt nach dem Start mit der Liste.
    private(set) var showsIcons = false
    private let modeSwitch = NSSegmentedControl()
    private var historyButton = NSButton()
    private var historyPopover: NSPopover?
    private var recorded: String?
    private var pathHeight: NSLayoutConstraint?
    private let pathControl = NSPathControl()
    private let places = NSPopUpButton(frame: .zero, pullsDown: true)
    private let placesMenu = NSMenu()
    private let openWithMenu = NSMenu()
    private let status = NSTextField(labelWithString: "")
    private let marker = NSBox()
    private var backButton = NSButton()
    private var forwardButton = NSButton()

    private var watcher: DispatchSourceFileSystemObject?
    private var pendingReload: DispatchWorkItem?
    private var loadToken = 0
    private var isLoading = false
    private var loadSeconds = 0.0
    private var isLocal = true
    private var typeIcons: [String: NSImage] = [:]

    private let dates: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    init(id: String) {
        self.id = id
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let saved = UserDefaults.standard.string(forKey: "path." + id),
           FileManager.default.fileExists(atPath: saved) {
            directory = URL(fileURLWithPath: saved, isDirectory: true)
        } else {
            directory = home
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    // MARK: Aufbau

    override func loadView() {
        backButton = iconButton("chevron.left", "Zurück", #selector(goBack(_:)))
        forwardButton = iconButton("chevron.right", "Vorwärts", #selector(goForward(_:)))
        let upButton = iconButton("arrow.up", "Übergeordneter Ordner", #selector(goUp(_:)))

        placesMenu.delegate = self
        places.menu = placesMenu
        placesMenu.addItem(withTitle: "Orte", action: nil, keyEquivalent: "")
        places.setContentHuggingPriority(.required, for: .horizontal)

        pathControl.pathStyle = .standard
        pathControl.isEditable = false
        pathControl.target = self
        pathControl.action = #selector(pathClicked(_:))
        pathControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        historyButton = NSButton(title: "Zuletzt", target: self, action: #selector(showHistory(_:)))
        historyButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        historyButton.imagePosition = .imageTrailing
        historyButton.bezelStyle = .texturedRounded
        historyButton.toolTip = "Zuletzt besuchte Ordner (⌘L)"

        modeSwitch.segmentCount = 2
        for (i, (symbol, tip)) in [("list.bullet", "Als Liste"), ("square.grid.2x2", "Als Symbole")].enumerated() {
            modeSwitch.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: tip), forSegment: i)
            modeSwitch.setToolTip(tip, forSegment: i)
        }
        modeSwitch.selectedSegment = 0
        modeSwitch.target = self
        modeSwitch.action = #selector(modeSwitched(_:))

        let gap = NSView()
        gap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let bar = NSStackView(views: [backButton, forwardButton, upButton, historyButton, places, gap, modeSwitch])
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)

        setUpTable()
        setUpGrid()
        grid.actions = table.actions
        grid.menu = table.menu
        for (scroll, content) in [(tableScroll, table), (gridScroll, grid)] as [(NSScrollView, NSView)] {
            scroll.documentView = content
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
        }
        tableScroll.hasHorizontalScroller = true
        gridScroll.isHidden = true

        marker.boxType = .custom
        marker.borderWidth = 0
        marker.titlePosition = .noTitle
        marker.contentViewMargins = .zero

        status.textColor = .secondaryLabelColor
        status.alignment = .center
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 550, height: 600))
        for v in [marker, bar, pathControl, tableScroll, gridScroll, status] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
            let inset: CGFloat = v === pathControl ? 6 : 0
            v.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset).isActive = true
            v.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset).isActive = true
        }
        let height = pathControl.heightAnchor.constraint(equalToConstant: 22)
        pathHeight = height
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: 380),
            marker.topAnchor.constraint(equalTo: container.topAnchor),
            marker.heightAnchor.constraint(equalToConstant: 3),
            bar.topAnchor.constraint(equalTo: marker.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 34),
            pathControl.topAnchor.constraint(equalTo: bar.bottomAnchor),
            height,
            tableScroll.topAnchor.constraint(equalTo: pathControl.bottomAnchor, constant: 3),
            tableScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
            gridScroll.topAnchor.constraint(equalTo: tableScroll.topAnchor),
            gridScroll.bottomAnchor.constraint(equalTo: tableScroll.bottomAnchor),
            status.topAnchor.constraint(equalTo: tableScroll.bottomAnchor, constant: 4),
            status.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4)
        ])
        view = container
        setActive(false)
        applyFontSize()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        show(directory)
    }

    private func iconButton(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
        let b = NSButton(image: image, target: self, action: action)
        b.bezelStyle = .texturedRounded
        b.toolTip = label
        b.setContentHuggingPriority(.required, for: .horizontal)
        return b
    }

    private func setUpTable() {
        let columns: [(String, String, CGFloat)] = [
            ("name", "Name", 260), ("date", "Änderungsdatum", 150),
            ("size", "Größe", 80), ("kind", "Art", 120)
        ]
        for (key, title, width) in columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            c.title = title
            c.width = width
            c.minWidth = 50
            c.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: key == "name" || key == "kind")
            table.addTableColumn(c)
        }
        table.style = .fullWidth
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked(_:))
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        table.autosaveName = "table." + id
        table.autosaveTableColumns = true
        if table.sortDescriptors.isEmpty {
            table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        }
        table.actions.onFocus = { [weak self] in
            guard let self = self else { return }
            self.root?.activate(self)
        }
        table.actions.onTab = { [weak self] in self?.root?.switchPane() }
        table.actions.onReturn = { [weak self] in self?.renameSelection(nil) }
        table.actions.onDelete = { [weak self] in self?.trashSelection(nil) }
        table.actions.onSpace = { [weak self] in self?.togglePreview(nil) }

        table.actions.onOpen = { [weak self] in self?.openSelection(nil) }
        table.actions.onSelect = { [weak self] in self?.selectionChanged() }

        openWithMenu.delegate = self
        let m = NSMenu()
        m.addItem(withTitle: "Öffnen", action: #selector(openSelection(_:)), keyEquivalent: "")
        let with = m.addItem(withTitle: "Öffnen mit", action: nil, keyEquivalent: "")
        with.submenu = openWithMenu
        m.addItem(withTitle: "Übersicht", action: #selector(togglePreview(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Auf andere Seite kopieren", action: #selector(copyToOther(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Auf andere Seite bewegen", action: #selector(moveToOther(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Kopieren", action: #selector(copy(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Einsetzen", action: #selector(paste(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Pfad kopieren", action: #selector(copyPath(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Umbenennen …", action: #selector(renameSelection(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Neuer Ordner …", action: #selector(newFolder(_:)), keyEquivalent: "")
        m.addItem(withTitle: "In Seitenleiste merken", action: #selector(rememberFolder(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Im Finder zeigen", action: #selector(revealInFinder(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "In den Papierkorb", action: #selector(trashSelection(_:)), keyEquivalent: "")
        table.menu = m
    }

    func setActive(_ active: Bool) {
        marker.fillColor = active ? .controlAccentColor : .clear
    }

    func focus() {
        view.window?.makeFirstResponder(showsIcons ? grid : table)
    }

    // MARK: Ansicht

    @objc private func modeSwitched(_ sender: Any?) { setIcons(modeSwitch.selectedSegment == 1) }
    @objc func showAsList(_ sender: Any?) { setIcons(false) }
    @objc func showAsIcons(_ sender: Any?) { setIcons(true) }

    func setIcons(_ on: Bool) {
        modeSwitch.selectedSegment = on ? 1 : 0
        if on != showsIcons {
            let keep = Set(selectedURLs.map { $0.path })
            showsIcons = on
            tableScroll.isHidden = on
            gridScroll.isHidden = !on
            reloadView()
            select(keep, scroll: true)
        }
        focus()
    }

    /// Spalten zum Sortieren, in der Reihenfolge des Menüs.
    static let sortKeys = ["name", "date", "size", "kind"]

    /// Wählt man dieselbe Reihenfolge noch einmal, dreht sie sich um.
    @objc func sortByMenu(_ sender: NSMenuItem) {
        guard PaneController.sortKeys.indices.contains(sender.tag) else { return }
        let key = PaneController.sortKeys[sender.tag]
        let now = sortOrder
        let up = now.key == key ? !now.ascending : (key == "name" || key == "kind")
        table.sortDescriptors = [NSSortDescriptor(key: key, ascending: up)]
    }

    func applyFontSize() {
        table.rowHeight = Look.rowHeight
        pathControl.font = Look.font
        pathHeight?.constant = Look.rowHeight
        status.font = Look.smallFont
        fitGrid()
        let keep = Set(selectedURLs.map { $0.path })
        reloadView()
        select(keep, scroll: false)
    }

    private func reloadView() {
        if showsIcons { grid.reloadData() } else { table.reloadData() }
    }

    private var selectedRows: IndexSet {
        return showsIcons ? grid.selectionIndexes : table.selectedRowIndexes
    }

    func selectionChanged() {
        updateStatus()
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.reloadData()
        }
    }

    // MARK: Zuletzt besucht

    @objc func showHistory(_ sender: Any?) {
        focus()
        if let open = historyPopover, open.isShown {
            open.close()
            return
        }
        guard let root = root else { return }
        let here = Bookmark.forFolder(directory, in: Mount.current())
        let items = root.history.filter { b in here.map { !b.isSamePlace(as: $0) } ?? true }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = HistoryController(items: items) { [weak self, weak popover] b in
            popover?.close()
            guard let self = self else { return }
            self.focus()
            self.root?.openVisit(b, in: self)
        }
        historyPopover = popover
        popover.show(relativeTo: historyButton.bounds, of: historyButton, preferredEdge: .maxY)
    }

    // MARK: Navigation und Laden

    func navigate(to url: URL, selecting: Set<String> = []) {
        let target = Files.real(url)
        if target.path != directory.path {
            backStack.append(directory)
            forwardStack.removeAll()
        }
        show(target, selecting: selecting)
    }

    private func show(_ url: URL, selecting: Set<String> = []) {
        directory = url
        UserDefaults.standard.set(url.path, forKey: "path." + id)
        pathControl.url = url
        backButton.isEnabled = !backStack.isEmpty
        forwardButton.isEnabled = !forwardStack.isEmpty
        entries = []
        reloadView()
        status.stringValue = "Lädt …"
        watch(url)
        reload(selecting: selecting)
    }

    /// Lädt neu und behält die Auswahl, außer es wird eine neue vorgegeben.
    func reload(selecting: Set<String> = []) {
        pendingReload?.cancel()
        loadToken += 1
        isLoading = true
        let token = loadToken
        let dir = directory
        let hidden = RootController.showHidden
        let order = sortOrder
        DispatchQueue.global(qos: .userInitiated).async {
            let start = Date()
            let result = Result { try Files.list(dir, showHidden: hidden, order: order) }
            let seconds = Date().timeIntervalSince(start)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, token == self.loadToken else { return }
                self.isLoading = false
                self.loadSeconds = seconds
                self.finishLoading(result, dir: dir, order: order, selecting: selecting)
            }
        }
    }

    private func finishLoading(_ result: Result<Listing, Error>, dir: URL, order: SortOrder, selecting: Set<String>) {
        switch result {
        case .success(let listing):
            let keep = selecting.isEmpty ? Set(selectedEntries().map { $0.url.path }) : selecting
            // Während des Ladens umsortiert? Dann gilt die neue Reihenfolge.
            entries = order == sortOrder ? listing.entries : sortOrder.sorted(listing.entries)
            freeBytes = listing.freeBytes
            isLocal = listing.isLocal
            if recorded != dir.path {
                recorded = dir.path
                root?.recordVisit(dir)
            }
            reloadView()
            select(keep, scroll: !selecting.isEmpty)
            updateStatus()
        case .failure(let error):
            if !FileManager.default.fileExists(atPath: dir.path), dir.path != "/" {
                // Ordner gelöscht oder Laufwerk ausgeworfen: zum nächsten vorhandenen Ordner.
                var parent = dir.deletingLastPathComponent()
                while !FileManager.default.fileExists(atPath: parent.path), parent.path != "/" {
                    parent = parent.deletingLastPathComponent()
                }
                show(parent)
                return
            }
            entries = []
            reloadView()
            status.stringValue = error.localizedDescription
        }
    }

    private func select(_ paths: Set<String>, scroll: Bool) {
        var rows = IndexSet()
        for (i, e) in entries.enumerated() where paths.contains(e.url.path) { rows.insert(i) }
        if showsIcons {
            grid.layoutSubtreeIfNeeded()
            grid.selectionIndexes = rows
            if scroll, let first = rows.first {
                grid.scrollToItems(at: [IndexPath(item: first, section: 0)], scrollPosition: .nearestHorizontalEdge)
            }
            updateStatus()
        } else {
            table.selectRowIndexes(rows, byExtendingSelection: false)
            if scroll, let first = rows.first { table.scrollRowToVisible(first) }
        }
    }

    /// Beobachtet den Ordner und lädt bei Änderungen verzögert neu.
    private func watch(_ url: URL) {
        watcher?.cancel()
        watcher = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleReload() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func scheduleReload() {
        // Nicht ständig zurückstellen, sonst bliebe die Liste bei Dauerbetrieb stehen.
        if let p = pendingReload, !p.isCancelled { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingReload = nil
            // Ein laufendes Laden nicht überholen: es käme sonst nie an.
            if self.isLoading { self.scheduleReload() } else { self.reload() }
        }
        pendingReload = work
        // Große oder langsame Ordner entsprechend seltener neu lesen.
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.4, loadSeconds * 3), execute: work)
    }

    private var sortOrder: SortOrder {
        guard let d = table.sortDescriptors.first, let key = d.key else { return SortOrder() }
        return SortOrder(key: key, ascending: d.ascending)
    }

    private func selectedEntries() -> [Entry] {
        return selectedRows.compactMap { $0 < entries.count ? entries[$0] : nil }
    }

    var selectedURLs: [URL] { return selectedEntries().map { $0.url } }

    private func updateStatus() {
        let chosen = selectedEntries()
        var parts: [String] = []
        if chosen.isEmpty {
            parts.append(entries.count == 1 ? "1 Objekt" : "\(entries.count) Objekte")
        } else {
            parts.append("\(chosen.count) von \(entries.count) ausgewählt")
            let bytes = chosen.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
            if bytes > 0 { parts.append(sizeText(bytes)) }
        }
        if let free = freeBytes { parts.append(sizeText(free) + " frei") }
        status.stringValue = parts.joined(separator: "  ·  ")
    }

    private func sizeText(_ bytes: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @objc func goBack(_ sender: Any?) {
        focus()
        guard let url = backStack.popLast() else { return }
        forwardStack.append(directory)
        show(url)
    }

    @objc func goForward(_ sender: Any?) {
        focus()
        guard let url = forwardStack.popLast() else { return }
        backStack.append(directory)
        show(url)
    }

    @objc func goUp(_ sender: Any?) {
        focus()
        guard directory.path != "/" else { return }
        navigate(to: directory.deletingLastPathComponent(), selecting: [directory.path])
    }

    @objc private func pathClicked(_ sender: Any?) {
        focus()
        if let url = pathControl.clickedPathItem?.url { navigate(to: url) }
    }

    @objc private func placeChosen(_ sender: NSMenuItem) {
        focus()
        if let url = sender.representedObject as? URL { navigate(to: url) }
    }

    @objc func goToFolder(_ sender: Any?) {
        root?.askText("Gehe zum Ordner", button: "Öffnen", value: directory.path) { [weak self] text in
            let path = (text as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                self?.navigate(to: URL(fileURLWithPath: path, isDirectory: true))
            } else {
                self?.root?.showError("Ordner nicht gefunden", text)
            }
        }
    }

    @objc func showSameAsOther(_ sender: Any?) {
        if let other = root?.other(than: self) { navigate(to: other.directory) }
    }

    @objc func reloadNow(_ sender: Any?) { reload() }

    // MARK: Öffnen

    @objc private func doubleClicked(_ sender: Any?) {
        if table.clickedRow >= 0 { openSelection(sender) }
    }

    @objc func openSelection(_ sender: Any?) {
        let chosen = selectedEntries()
        if chosen.count == 1, let folder = folderBehind(chosen[0]) {
            navigate(to: folder)
            return
        }
        let files = chosen.filter { !$0.isFolder }
        if files.count > 20, root?.confirm("\(files.count) Dateien öffnen?", button: "Öffnen") != true { return }
        for e in files { NSWorkspace.shared.open(e.url) }
    }

    /// Ordner selbst oder Ziel eines Alias/Links auf einen Ordner.
    private func folderBehind(_ e: Entry) -> URL? {
        if e.isFolder { return e.url }
        let isAlias = (try? e.url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile ?? false
        guard isAlias, let target = try? URL(resolvingAliasFileAt: e.url, options: [.withoutUI, .withoutMounting]) else { return nil }
        return Entry(url: target).isFolder ? target : nil
    }

    @objc private func openWithApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(selectedURLs, withApplicationAt: app,
                                configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    @objc func revealInFinder(_ sender: Any?) {
        let urls = selectedURLs
        NSWorkspace.shared.activateFileViewerSelecting(urls.isEmpty ? [directory] : urls)
    }

    // MARK: Dateiaktionen

    @objc func copyToOther(_ sender: Any?) { sendToOther(move: false) }
    @objc func moveToOther(_ sender: Any?) { sendToOther(move: true) }

    private func sendToOther(move: Bool) {
        guard let root = root else { return }
        root.transfer(selectedURLs, to: root.other(than: self).directory, move: move)
    }

    @objc func copy(_ sender: Any?) {
        let urls = selectedURLs
        guard !urls.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(urls.map { $0 as NSURL })
    }

    @objc func copyPath(_ sender: Any?) {
        let urls = selectedURLs.isEmpty ? [directory] : selectedURLs
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(urls.map { $0.path }.joined(separator: "\n"), forType: .string)
    }

    @objc func paste(_ sender: Any?) {
        root?.transfer(fileURLs(on: .general), to: directory, move: false)
    }

    @objc func pasteMove(_ sender: Any?) {
        root?.transfer(fileURLs(on: .general), to: directory, move: true)
    }

    private func fileURLs(on board: NSPasteboard) -> [URL] {
        let found = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        // Finder liefert teils Datei-Referenzen; filePathURL macht daraus normale Pfade.
        return (found ?? []).compactMap { ($0 as? NSURL)?.filePathURL }
    }

    @objc func trashSelection(_ sender: Any?) {
        let urls = selectedURLs
        guard !urls.isEmpty, root?.isBusy == false else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.recycle(urls) { _, error in
            DispatchQueue.main.async { [weak self] in
                self?.root?.reloadBoth()
                if let error = error {
                    self?.root?.showError("Nicht alles konnte in den Papierkorb gelegt werden", error.localizedDescription)
                }
            }
        }
    }

    @objc func newFolder(_ sender: Any?) {
        let dir = directory
        root?.askText("Neuer Ordner", button: "Anlegen", value: "Neuer Ordner") { [weak self] name in
            guard let self = self, self.checkName(name) else { return }
            let url = dir.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                self.reload(selecting: [url.path])
            } catch {
                self.root?.showError("Ordner konnte nicht angelegt werden", error.localizedDescription)
            }
        }
    }

    @objc func renameSelection(_ sender: Any?) {
        let chosen = selectedEntries()
        guard chosen.count == 1, let entry = chosen.first else {
            NSSound.beep()
            return
        }
        let old = entry.url.lastPathComponent
        let stem = entry.isFolder ? old : (old as NSString).deletingPathExtension
        root?.askText("„\(old)“ umbenennen", button: "Umbenennen", value: old,
                      selectLength: (stem as NSString).length) { [weak self] name in
            guard let self = self, name != old, self.checkName(name) else { return }
            do {
                let new = try Files.rename(entry.url, to: name)
                self.reload(selecting: [new.path])
            } catch {
                self.root?.showError("Umbenennen nicht möglich", error.localizedDescription)
            }
        }
    }

    private func checkName(_ name: String) -> Bool {
        if name.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains(":") {
            root?.showError("Ungültiger Name", "Der Name darf nicht leer sein und weder „/“ noch „:“ enthalten.")
            return false
        }
        return true
    }

    @objc func ejectVolume(_ sender: Any?) {
        if let volume = currentVolume() { root?.eject(volume) }
    }

    private func currentVolume() -> Mount? {
        guard let m = Mount.containing(directory, in: Mount.current()), m.path.hasPrefix("/Volumes/") else { return nil }
        return m
    }

    /// Ein ausgewählter Ordner, sonst der angezeigte.
    var folderToRemember: URL {
        let chosen = selectedEntries()
        return chosen.count == 1 && chosen[0].isFolder ? chosen[0].url : directory
    }

    @objc func rememberFolder(_ sender: Any?) { root?.remember(folderToRemember) }

    // MARK: Menüs

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let n = selectedRows.count
        switch item.action {
        case #selector(showAsList(_:)), #selector(showAsIcons(_:)):
            item.state = (item.action == #selector(showAsIcons(_:))) == showsIcons ? .on : .off
            return true
        case #selector(sortByMenu(_:)):
            item.state = PaneController.sortKeys.firstIndex(of: sortOrder.key) == item.tag ? .on : .off
            return true
        case #selector(openSelection(_:)), #selector(togglePreview(_:)), #selector(copy(_:)):
            return n > 0
        case #selector(copyToOther(_:)), #selector(moveToOther(_:)), #selector(trashSelection(_:)):
            return n > 0 && root?.isBusy == false
        case #selector(renameSelection(_:)):
            return n == 1
        case #selector(paste(_:)), #selector(pasteMove(_:)):
            return root?.isBusy == false && NSPasteboard.general.canReadObject(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        case #selector(goBack(_:)): return !backStack.isEmpty
        case #selector(goForward(_:)): return !forwardStack.isEmpty
        case #selector(goUp(_:)): return directory.path != "/"
        case #selector(ejectVolume(_:)): return currentVolume() != nil
        default: return true
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === placesMenu { fillPlaces() }
        if menu === openWithMenu { fillOpenWith() }
    }

    private func fillPlaces() {
        placesMenu.removeAllItems()
        placesMenu.addItem(withTitle: "Orte", action: nil, keyEquivalent: "")
        for url in Places.standard + [URL(fileURLWithPath: "/Applications", isDirectory: true)] {
            addPlace(url, FileManager.default.displayName(atPath: url.path), smallIcon(url))
        }
        placesMenu.addItem(.separator())
        for m in Mount.current() where m.isVisibleVolume {
            let url = URL(fileURLWithPath: m.path, isDirectory: true)
            // Netzlaufwerke nicht befragen: ein toter Server würde die App anhalten.
            addPlace(url, m.name, m.isLocal ? smallIcon(url) : typeIcon(.folder))
        }
    }

    private func addPlace(_ url: URL, _ title: String, _ icon: NSImage) {
        let item = placesMenu.addItem(withTitle: title, action: #selector(placeChosen(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = url
        item.image = icon
    }

    private func fillOpenWith() {
        openWithMenu.removeAllItems()
        guard let first = selectedURLs.first else { return }
        for app in NSWorkspace.shared.urlsForApplications(toOpen: first) {
            let item = openWithMenu.addItem(withTitle: FileManager.default.displayName(atPath: app.path),
                                            action: #selector(openWithApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app
            item.image = smallIcon(app)
        }
    }

    private func smallIcon(_ url: URL, side: CGFloat = 16) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: side, height: side)
        return icon
    }

    /// Symbol nach Dateityp, ohne die Datei selbst anzufassen.
    private func typeIcon(_ type: UTType, side: CGFloat = 16) -> NSImage {
        let key = "\(type.identifier)@\(side)"
        if let known = typeIcons[key] { return known }
        let original = NSWorkspace.shared.icon(for: type)
        let icon = (original.copy() as? NSImage) ?? original
        icon.size = NSSize(width: side, height: side)
        typeIcons[key] = icon
        return icon
    }

    /// Auf Servern genügt das Symbol des Dateityps; Einzelabfragen würden das Blättern bremsen.
    func icon(for e: Entry, side: CGFloat) -> NSImage {
        if isLocal { return smallIcon(e.url, side: side) }
        return typeIcon(e.isFolder ? .folder : UTType(filenameExtension: e.url.pathExtension) ?? .data, side: side)
    }

    // MARK: Tabelle

    func numberOfRows(in tableView: NSTableView) -> Int { return entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, row < entries.count else { return nil }
        let key = column.identifier
        // Die Schriftgröße gehört zur Kennung, damit keine alten Zellen wiederkommen.
        let id = NSUserInterfaceItemIdentifier("\(key.rawValue)@\(Look.size)")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView) ?? makeCell(key, id)
        let e = entries[row]
        switch key.rawValue {
        case "name":
            cell.textField?.stringValue = e.name
            cell.imageView?.image = icon(for: e, side: Look.smallIcon)
        case "date": cell.textField?.stringValue = e.modified.map { dates.string(from: $0) } ?? "–"
        case "size": cell.textField?.stringValue = e.size.map { sizeText($0) } ?? "–"
        default: cell.textField?.stringValue = e.kind
        }
        cell.alphaValue = e.isHidden ? 0.5 : 1
        return cell
    }

    private func makeCell(_ key: NSUserInterfaceItemIdentifier, _ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let text = NSTextField(labelWithString: "")
        text.font = Look.font
        text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(text)
        cell.textField = text
        var lead = cell.leadingAnchor
        if key.rawValue == "name" {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: Look.smallIcon),
                image.heightAnchor.constraint(equalToConstant: Look.smallIcon)
            ])
            lead = image.trailingAnchor
        } else {
            text.textColor = .secondaryLabelColor
            if key.rawValue == "size" { text.alignment = .right }
        }
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: lead, constant: 5),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        let keep = Set(selectedEntries().map { $0.url.path })
        entries = sortOrder.sorted(entries)
        reloadView()
        select(keep, scroll: false)
    }

    func tableViewSelectionDidChange(_ notification: Notification) { selectionChanged() }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        guard tableColumn?.identifier.rawValue == "name", row < entries.count else { return nil }
        return entries[row].name
    }

    // MARK: Ziehen und Ablegen

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row < entries.count else { return nil }
        return entries[row].url as NSURL
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        let folder = dropOperation == .on ? self.folder(at: row) : nil
        if folder == nil { tableView.setDropRow(-1, dropOperation: .on) }
        return dragOperation(info, onto: folder ?? directory)
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let folder = dropOperation == .on ? self.folder(at: row) : nil
        return drop(info, onto: folder ?? directory)
    }

    func folder(at row: Int) -> URL? {
        return entries.indices.contains(row) && entries[row].isFolder ? entries[row].url : nil
    }

    /// Wie im Finder: Wahltaste kopiert, Befehlstaste bewegt,
    /// sonst gleiches Laufwerk = bewegen, anderes = kopieren.
    func dragOperation(_ info: NSDraggingInfo, onto target: URL) -> NSDragOperation {
        guard root?.isBusy == false else { return [] }
        let sources = fileURLs(on: info.draggingPasteboard)
        guard let first = sources.first, !sources.contains(where: { $0.path == target.path }) else { return [] }
        let mask = info.draggingSourceOperationMask
        let operation: NSDragOperation
        if mask.contains(.copy) && mask.contains(.move) {
            operation = Files.sameVolume(first, target) ? .move : .copy
        } else {
            operation = ([.copy, .move, .generic] as [NSDragOperation]).first { mask.contains($0) } ?? []
        }
        if operation != .copy, sources.allSatisfy({ $0.deletingLastPathComponent().path == target.path }) { return [] }
        return operation
    }

    func drop(_ info: NSDraggingInfo, onto target: URL) -> Bool {
        let sources = fileURLs(on: info.draggingPasteboard)
        let operation = dragOperation(info, onto: target)
        guard !sources.isEmpty, operation != [] else { return false }
        // Erst den Ziehvorgang beenden, dann evtl. Rückfragen stellen.
        DispatchQueue.main.async { [weak self] in
            self?.root?.transfer(sources, to: target, move: operation != .copy)
        }
        return true
    }

    // MARK: Übersicht (Quick Look)

    @objc func togglePreview(_ sender: Any?) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else if !selectedURLs.isEmpty {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { return true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { return selectedURLs.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let urls = selectedURLs
        guard index < urls.count else { return nil }
        return urls[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        // Pfeiltasten blättern weiter, in der Symbolansicht auch seitwärts.
        guard event.type == .keyDown, (showsIcons ? 123...126 : 125...126).contains(event.keyCode) else { return false }
        if showsIcons { grid.keyDown(with: event) } else { table.keyDown(with: event) }
        return true
    }
}
