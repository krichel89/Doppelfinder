import AppKit

/// Aufklappliste der zuletzt besuchten Ordner: zehn sichtbar, der Rest zum Scrollen.
final class HistoryController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let items: [Bookmark]
    private let onPick: (Bookmark) -> Void
    private let table = FileTable()

    init(items: [Bookmark], onPick: @escaping (Bookmark) -> Void) {
        self.items = items
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    override func loadView() {
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ort")))
        table.headerView = nil
        table.style = .plain
        table.rowHeight = ceil(Look.size * 2.9)
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(picked(_:))
        table.actions.onReturn = { [weak self] in self?.pick(self?.table.selectedRow ?? -1) }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        view = scroll
        let rows = CGFloat(min(max(items.count, 1), 10))
        preferredContentSize = NSSize(width: 420, height: rows * (table.rowHeight + 2) + 4)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(table)
        if !items.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    @objc private func picked(_ sender: Any?) { pick(table.clickedRow) }

    private func pick(_ row: Int) {
        if row >= 0, row < items.count { onPick(items[row]) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { return max(items.count, 1) }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { return !items.isEmpty }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let title = NSTextField(labelWithString: items.isEmpty ? "Noch keine Ordner besucht" : items[row].name)
        title.font = Look.font
        title.lineBreakMode = .byTruncatingTail
        let place = NSTextField(labelWithString: items.isEmpty ? "" : items[row].detail)
        place.font = Look.smallFont
        place.textColor = .secondaryLabelColor
        place.lineBreakMode = .byTruncatingMiddle
        for t in [title, place] { t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let stack = NSStackView(views: [title, place])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        stack.toolTip = items.isEmpty ? nil : items[row].detail
        return stack
    }
}

/// Merkt sich besuchte Ordner für beide Seiten gemeinsam.
extension RootController {
    static let historyLimit = 50

    func recordVisit(_ folder: URL) {
        guard let b = Bookmark.forFolder(folder, in: Mount.current()) else { return }
        history.removeAll { $0.isSamePlace(as: b) }
        history.insert(b, at: 0)
        if history.count > RootController.historyLimit { history.removeLast(history.count - RootController.historyLimit) }
    }

    /// Öffnet einen besuchten Ordner; Freigaben werden dafür wieder verbunden.
    func openVisit(_ b: Bookmark, in pane: PaneController) {
        if let path = b.localPath, !FileManager.default.fileExists(atPath: path) {
            history.removeAll { $0.id == b.id }
            showError("Ordner nicht gefunden", path)
            return
        }
        open(b, in: pane)
    }
}
