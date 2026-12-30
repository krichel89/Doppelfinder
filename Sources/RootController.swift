import AppKit
import Quartz

/// Hält beide Seiten zusammen und führt Kopieren/Bewegen aus.
final class RootController: NSViewController {
    let left = PaneController(id: "links")
    let right = PaneController(id: "rechts")
    let sidebar = SidebarController()

    var bookmarks: [Bookmark] = BookmarkStore.load() {
        didSet {
            BookmarkStore.save(bookmarks)
            sidebar.reload()
            fillNetworkMenu()
        }
    }
    /// Besuchte Ordner, neueste zuerst.
    var history: [Bookmark] = BookmarkStore.load(BookmarkStore.history) {
        didSet { BookmarkStore.save(history, as: BookmarkStore.history) }
    }
    var connecting = Set<UUID>() { didSet { sidebar.reload() } }
    var connectingAddresses = Set<String>()
    var networkMenu: NSMenu? { didSet { fillNetworkMenu() } }
    private(set) var active: PaneController
    private let split = NSSplitView()
    private let panes = PaneSplitView()
    private var job: TransferJob?
    private var progress: ProgressSheet?

    var isBusy: Bool { return job != nil }

    static var showHidden: Bool {
        get { return UserDefaults.standard.bool(forKey: "showHidden") }
        set { UserDefaults.standard.set(newValue, forKey: "showHidden") }
    }

    init() {
        active = left
        super.init(nibName: nil, bundle: nil)
        left.root = self
        right.root = self
        sidebar.root = self
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    override func loadView() {
        addChild(sidebar)
        addChild(left)
        addChild(right)
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(sidebar.view)
        panes.isVertical = true
        panes.addArrangedSubview(left.view)
        panes.addArrangedSubview(right.view)
        split.addArrangedSubview(panes)
        // Beim Vergrößern des Fensters behält die Seitenleiste ihre Breite.
        split.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)

        let copyButton = NSButton(title: "Kopieren  F5", target: self, action: #selector(copyClicked(_:)))
        let moveButton = NSButton(title: "Bewegen  F6", target: self, action: #selector(moveClicked(_:)))
        let deleteButton = NSButton(title: "Löschen  F8", target: self, action: #selector(deleteClicked(_:)))
        deleteButton.toolTip = "Auswahl in den Papierkorb legen"
        copyButton.toolTip = "Auswahl auf die andere Seite kopieren"
        moveButton.toolTip = "Auswahl auf die andere Seite bewegen"
        let buttons = NSStackView(views: [copyButton, moveButton, deleteButton])
        buttons.spacing = 12
        buttons.setHuggingPriority(.required, for: .vertical)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        split.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(split)
        container.addSubview(buttons)
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: container.topAnchor),
            split.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            split.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
            buttons.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            buttons.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8)
        ])
        view = container
    }

    func windowIsReady() {
        view.layoutSubtreeIfNeeded()
        let sideWidth: CGFloat = 210
        split.setPosition(sideWidth, ofDividerAt: 0)
        split.layoutSubtreeIfNeeded()
        panes.setPosition((panes.bounds.width - panes.dividerThickness) / 2, ofDividerAt: 0)
        left.focus()
    }

    // MARK: Aktive Seite

    func other(than pane: PaneController) -> PaneController { return pane === left ? right : left }

    func activate(_ pane: PaneController) {
        active = pane
        left.setActive(pane === left)
        right.setActive(pane === right)
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.updateController()
        }
    }

    func switchPane() { other(than: active).focus() }

    func reloadBoth() {
        left.reload()
        right.reload()
    }

    @objc private func copyClicked(_ sender: Any?) { active.copyToOther(sender) }
    @objc private func deleteClicked(_ sender: Any?) { active.trashSelection(sender) }
    @objc private func moveClicked(_ sender: Any?) { active.moveToOther(sender) }

    @objc func toggleSidebar(_ sender: Any?) { sidebar.view.isHidden.toggle() }

    @objc func toggleHidden(_ sender: Any?) {
        RootController.showHidden.toggle()
        reloadBoth()
    }

    // MARK: Schriftgröße

    @objc func largerFont(_ sender: Any?) { setFontSize(Look.size + 1) }
    @objc func smallerFont(_ sender: Any?) { setFontSize(Look.size - 1) }
    @objc func normalFont(_ sender: Any?) { setFontSize(Look.normalSize) }

    private func setFontSize(_ size: CGFloat) {
        Look.size = size
        for pane in [left, right] { pane.applyFontSize() }
        sidebar.applyFontSize()
    }

    @objc func clearHistory(_ sender: Any?) { history = [] }

    // MARK: Kopieren und Bewegen

    func transfer(_ sources: [URL], to folder: URL, move: Bool) {
        guard !sources.isEmpty, !isBusy else {
            NSSound.beep()
            return
        }
        guard let items = plan(sources, to: folder, move: move), !items.isEmpty else { return }
        run(items, folder: folder, move: move)
    }

    private enum Choice { case both, replace, skip, cancel }

    /// Klärt alle Namenskonflikte vor dem Start. nil = abgebrochen.
    private func plan(_ sources: [URL], to folder: URL, move: Bool) -> [TransferItem]? {
        var items: [TransferItem] = []
        var taken = Set<String>()
        var forAll: Choice?
        let folderID = Files.identity(Files.real(folder))

        for source in sources {
            let isFolder = Entry(url: source).isFolder
            let isSymlink = (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
            if !isSymlink, Files.isInside(folder, source) {
                showError("Nicht möglich", "„\(source.lastPathComponent)“ kann nicht in sich selbst gelegt werden.")
                return nil
            }
            let sameFolder = folderID != nil
                && Files.identity(Files.real(source.deletingLastPathComponent())) == folderID
            if sameFolder && move { continue }

            var target = folder.appendingPathComponent(source.lastPathComponent)
            var replace = false
            let clash = taken.contains(target.path.lowercased())
            if sameFolder || clash {
                // Gleicher Ordner oder zwei gleichnamige Quellen: immer beide behalten.
                target = Files.freeName(for: target, isFolder: isFolder, taken: taken)
            } else if Files.exists(target) {
                var choice = forAll
                if choice == nil {
                    let answer = askConflict(source, folder: folder, several: sources.count > 1)
                    choice = answer.choice
                    if answer.forAll { forAll = answer.choice }
                }
                switch choice ?? .cancel {
                case .both: target = Files.freeName(for: target, isFolder: isFolder, taken: taken)
                case .replace: replace = true
                case .skip: continue
                case .cancel: return nil
                }
            }
            taken.insert(target.path.lowercased())
            items.append(TransferItem(source: source, target: target, replace: replace))
        }
        return items
    }

    private func askConflict(_ source: URL, folder: URL, several: Bool) -> (choice: Choice, forAll: Bool) {
        let alert = NSAlert()
        alert.messageText = "„\(source.lastPathComponent)“ gibt es in „\(folder.lastPathComponent)“ schon."
        alert.informativeText = "Beim Ersetzen kommt das vorhandene Objekt in den Papierkorb. Ordner werden als Ganzes ersetzt, nicht zusammengeführt."
        alert.addButton(withTitle: "Beide behalten")
        alert.addButton(withTitle: "Ersetzen")
        alert.addButton(withTitle: "Überspringen")
        alert.addButton(withTitle: "Abbrechen").keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = several
        alert.suppressionButton?.title = "Für alle übernehmen"
        let answer = alert.runModal()
        let forAll = several && alert.suppressionButton?.state == .on
        switch answer {
        case .alertFirstButtonReturn: return (.both, forAll)
        case .alertSecondButtonReturn: return (.replace, forAll)
        case .alertThirdButtonReturn: return (.skip, forAll)
        default: return (.cancel, false)
        }
    }

    private func run(_ items: [TransferItem], folder: URL, move: Bool) {
        let newJob = TransferJob(items: items, move: move)
        job = newJob
        let sheet = ProgressSheet(title: move ? "Bewegen …" : "Kopieren …") { newJob.cancel() }
        progress = sheet
        newJob.onProgress = { done, total, name in
            DispatchQueue.main.async { sheet.update(done, total, name) }
        }
        // Kurze Vorgänge ohne aufblitzendes Fenster.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, self.job === newJob, let window = self.view.window else { return }
            window.beginSheet(sheet.window, completionHandler: nil)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = newJob.run()
            DispatchQueue.main.async { [weak self] in
                self?.finish(result, folder: folder)
            }
        }
    }

    private func finish(_ result: TransferResult, folder: URL) {
        if let sheet = progress?.window, let parent = sheet.sheetParent { parent.endSheet(sheet) }
        progress = nil
        job = nil
        let new = Set(result.done.map { $0.path })
        for pane in [left, right] {
            pane.reload(selecting: pane.directory.path == folder.path ? new : [])
        }
        if !result.errors.isEmpty {
            let shown = result.errors.prefix(8).joined(separator: "\n")
            let rest = result.errors.count > 8 ? "\n… und \(result.errors.count - 8) weitere" : ""
            showError("Nicht alles hat geklappt", shown + rest)
        }
    }

    // MARK: Dialoge

    func showError(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    func showInfo(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    func confirm(_ question: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = question
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Abbrechen").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    func askText(_ title: String, button: String, value: String, selectLength: Int? = nil,
                 then: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Abbrechen").keyEquivalent = "\u{1b}"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if let length = selectLength {
            // Läuft erst in der modalen Schleife, wenn das Feld schon sichtbar ist.
            DispatchQueue.main.async {
                field.currentEditor()?.selectedRange = NSRange(location: 0, length: length)
            }
        }
        if alert.runModal() == .alertFirstButtonReturn { then(field.stringValue) }
    }
}

/// Kleines Fenster mit Balken und Abbrechen-Knopf.
@MainActor
final class ProgressSheet: NSObject {
    let window: NSWindow
    private let bar = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "Vorbereiten …")
    private let onCancel: () -> Void

    init(title: String, onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 130),
                          styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        super.init()

        let heading = NSTextField(labelWithString: title)
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        let cancel = NSButton(title: "Abbrechen", target: self, action: #selector(cancelClicked(_:)))
        cancel.keyEquivalent = "\u{1b}"

        let stack = NSStackView(views: [heading, bar, label, cancel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        window.contentView = stack
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 420),
            bar.widthAnchor.constraint(equalToConstant: 388),
            label.widthAnchor.constraint(equalToConstant: 388)
        ])
    }

    func update(_ done: Int, _ total: Int, _ name: String) {
        if total > 0 {
            bar.isIndeterminate = false
            bar.maxValue = Double(total)
            bar.doubleValue = Double(done)
        }
        label.stringValue = "\(done) von \(total): \(name)"
    }

    @objc private func cancelClicked(_ sender: NSButton) {
        sender.isEnabled = false
        label.stringValue = "Bricht nach der laufenden Datei ab …"
        onCancel()
    }
}
