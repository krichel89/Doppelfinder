import AppKit

/// Seitenleiste mit gemerkten Orten, gefundenen Servern und Laufwerken.
/// Ein Klick öffnet den Ort in der aktiven Dateiseite.
final class SidebarController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    enum Row {
        case header(String)
        case hint(String)
        case place(URL)
        case bookmark(Bookmark, connected: Bool)
        case found(FoundServer)
        case volume(Mount)
    }

    weak var root: RootController?
    private let table = NSTableView()
    private var rows: [Row] = []
    private let browser = ServerBrowser()

    override func loadView() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 24
        table.selectionHighlightStyle = .none
        table.refusesFirstResponder = true      // Tastatur bleibt bei der Dateiliste
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        table.registerForDraggedTypes([.fileURL])
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let add = NSButton(title: "Server verbinden …", target: self, action: #selector(connect(_:)))
        add.bezelStyle = .rounded
        add.toolTip = "Mit Server verbinden (⌘K)"

        let container = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 210, height: 600))
        container.material = .sidebar
        for v in [scroll, add] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            container.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: add.topAnchor, constant: -6),
            add.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            add.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8)
        ])
        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(self, selector: #selector(volumesChanged(_:)), name: name, object: nil)
        }
        browser.onChange = { [weak self] in self?.reload() }
        browser.start()
        reload()
    }

    @objc private func volumesChanged(_ note: Notification) {
        if note.name == NSWorkspace.didUnmountNotification,
           let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL {
            root?.volumeDisappeared(url)
        }
        reload()
    }

    func reload() {
        guard let root = root else { return }
        let fm = FileManager.default
        let mounts = Mount.current()
        var list: [Row] = [.header("Netzwerk")]

        let remote = root.bookmarks.filter { $0.address != nil }
        for b in remote {
            list.append(.bookmark(b, connected: Mount.localURL(for: b.address!, in: mounts) != nil))
        }
        if remote.isEmpty { list.append(.hint("Ordner hierher ziehen")) }

        let found = browser.servers
        if !found.isEmpty {
            list.append(.header("Im Netz gefunden"))
            list += found.map { .found($0) }
        }

        list.append(.header("Favoriten"))
        list.append(.place(fm.homeDirectoryForCurrentUser))
        let folders: [FileManager.SearchPathDirectory] = [
            .desktopDirectory, .documentDirectory, .downloadsDirectory, .picturesDirectory
        ]
        for f in folders { list += fm.urls(for: f, in: .userDomainMask).map { .place($0) } }
        for b in root.bookmarks where b.address == nil { list.append(.bookmark(b, connected: true)) }

        list.append(.header("Laufwerke"))
        list += mounts.filter { $0.path == "/" || $0.path.hasPrefix("/Volumes/") }.map { .volume($0) }
        rows = list
        table.reloadData()
    }

    // MARK: Klicks und Menü

    @objc private func connect(_ sender: Any?) { root?.connectToServer(sender) }

    @objc private func clicked(_ sender: Any?) {
        guard let row = clickedRow, let root = root else { return }
        open(row, in: root.active)
    }

    private var clickedRow: Row? {
        let i = table.clickedRow
        return i >= 0 && i < rows.count ? rows[i] : nil
    }

    private func open(_ row: Row, in pane: PaneController) {
        guard let root = root else { return }
        pane.focus()
        switch row {
        case .header, .hint: break
        case .place(let url): pane.navigate(to: url)
        case .volume(let m): pane.navigate(to: URL(fileURLWithPath: m.path, isDirectory: true))
        case .found(let s): root.connect(to: s.address, password: nil, in: pane)
        case .bookmark(let b, _): root.open(b, in: pane)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let row = clickedRow, let root = root else { return }
        switch row {
        case .header, .hint: return
        default: break
        }
        add(menu, "Öffnen") { [weak self] in self?.open(row, in: root.active) }
        add(menu, "Auf der anderen Seite öffnen") { [weak self] in self?.open(row, in: root.other(than: root.active)) }

        switch row {
        case .bookmark(let b, let connected):
            menu.addItem(.separator())
            add(menu, "Umbenennen …") { root.renameBookmark(b) }
            if b.address != nil { add(menu, "Adresse kopieren") { root.copyText(b.detail) } }
            if b.address != nil, connected, let a = b.address,
               let url = Mount.localURL(for: a, in: Mount.current()),
               let m = Mount.containing(url, in: Mount.current()) {
                add(menu, "Trennen") { root.eject(m) }
            }
            add(menu, "Aus der Liste entfernen") { root.removeBookmark(b) }
        case .volume(let m) where m.path != "/":
            menu.addItem(.separator())
            if m.remote != nil {
                add(menu, "Freigabe merken") { root.remember(URL(fileURLWithPath: m.path, isDirectory: true)) }
            }
            add(menu, m.isLocal ? "Auswerfen" : "Trennen") { root.eject(m) }
        case .found(let s):
            menu.addItem(.separator())
            add(menu, "Adresse kopieren") { root.copyText(s.address.text) }
        default: break
        }
    }

    private func add(_ menu: NSMenu, _ title: String, _ run: @escaping () -> Void) {
        let item = NSMenuItem(title: title, action: #selector(runItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = MenuAction(run)
        menu.addItem(item)
    }

    @objc private func runItem(_ sender: NSMenuItem) { (sender.representedObject as? MenuAction)?.run() }

    // MARK: Tabelle

    func numberOfRows(in tableView: NSTableView) -> Int { return rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { return false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title): return textCell(title, header: true)
        case .hint(let title): return textCell(title, header: false)
        case .place(let url):
            return iconCell(FileManager.default.displayName(atPath: url.path), fileIcon(url.path), url.path)
        case .bookmark(let b, let connected):
            if b.address == nil { return iconCell(b.name, fileIcon(b.localPath ?? "/"), b.detail) }
            let busy = root?.isConnecting(b) ?? false
            let state = busy ? "wird verbunden" : (connected ? "verbunden" : "nicht verbunden, Klick verbindet")
            let cell = iconCell(busy ? b.name + " …" : b.name,
                                symbol(connected ? "externaldrive.connected.to.line.below.fill" : "externaldrive.connected.to.line.below"),
                                b.detail + "\n" + state)
            cell.imageView?.contentTintColor = connected ? .controlAccentColor : .secondaryLabelColor
            return cell
        case .found(let s): return iconCell(s.name, symbol("server.rack"), s.address.text)
        case .volume(let m):
            let name = m.path == "/" ? FileManager.default.displayName(atPath: "/") : (m.path as NSString).lastPathComponent
            // Bei Netzlaufwerken kein Dateisymbol abfragen: ein toter Server würde die App anhalten.
            let icon = m.isLocal ? fileIcon(m.path) : symbol("externaldrive.connected.to.line.below")
            return iconCell(name, icon, m.remote?.text ?? m.path)
        }
    }

    private func fileIcon(_ path: String) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 18, height: 18)
        return icon
    }

    private func symbol(_ name: String) -> NSImage {
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "externaldrive", accessibilityDescription: nil) ?? NSImage()
    }

    private func textCell(_ title: String, header: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: title)
        text.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: header ? .semibold : .regular)
        text.textColor = header ? .secondaryLabelColor : .tertiaryLabelColor
        place(text, in: cell, after: cell.leadingAnchor)
        return cell
    }

    private func iconCell(_ title: String, _ image: NSImage, _ tip: String) -> NSTableCellView {
        let cell = NSTableCellView()
        let icon = NSImageView(image: image)
        icon.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(icon)
        cell.imageView = icon
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18)
        ])
        place(NSTextField(labelWithString: title), in: cell, after: icon.trailingAnchor)
        cell.toolTip = tip
        return cell
    }

    private func place(_ text: NSTextField, in cell: NSTableCellView, after anchor: NSLayoutXAxisAnchor) {
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(text)
        cell.textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: anchor, constant: 5),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
    }

    // MARK: Ordner auf die Leiste ziehen = merken

    private func folders(_ info: NSDraggingInfo) -> [URL] {
        let found = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (found ?? []).compactMap { ($0 as? NSURL)?.filePathURL }.filter { Entry(url: $0).isFolder }
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard !folders(info).isEmpty else { return [] }
        tableView.setDropRow(-1, dropOperation: .on)
        let mask = info.draggingSourceOperationMask
        return mask.contains(.link) ? .link : (mask.contains(.generic) ? .generic : .copy)
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let urls = folders(info)
        urls.forEach { root?.remember($0) }
        return !urls.isEmpty
    }
}

private final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}
