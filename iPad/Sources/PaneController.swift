import QuickLook
import UIKit

/// Eine Dateiseite: Navigationsleiste, Liste oder Symbole, Statuszeile.
final class PaneController: UIViewController {
    private let store: Store
    private let id: String
    weak var panes: PanesController?

    private(set) var place: Place
    private(set) var directory: URL?
    private(set) var entries: [Entry] = []
    private var byPath: [String: Entry] = [:]
    private var backStack: [Place] = []
    private var forwardStack: [Place] = []
    private var order = SortOrder()
    /// Nach dem Start immer die Liste.
    private(set) var showsIcons = false

    private(set) var collection: UICollectionView!
    private var source: UICollectionViewDiffableDataSource<Int, String>!
    private let marker = UIView()
    private let backButton = UIButton(type: .system)
    private let forwardButton = UIButton(type: .system)
    private let upButton = UIButton(type: .system)
    private let historyButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let selectButton = UIButton(type: .system)
    private let modeSwitch = UISegmentedControl(items: [UIImage(systemName: "list.bullet")!, UIImage(systemName: "square.grid.2x2")!])
    private let pathLabel = UILabel()
    private let status = UILabel()

    private var watcher: DispatchSourceFileSystemObject?
    private var loadToken = 0
    private var freeBytes: Int64?
    private var previewed: [URL] = []

    private let dates: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    init(store: Store, id: String) {
        self.store = store
        self.id = id
        let saved = UserDefaults.standard.data(forKey: "place." + id).flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
        place = saved ?? Place(root: Store.ownID, path: "", name: "")
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    // MARK: Aufbau

    override func viewDidLoad() {
        super.viewDidLoad()
        setUp(backButton, "chevron.left", "Zurück") { [weak self] in self?.goBack() }
        setUp(forwardButton, "chevron.right", "Vorwärts") { [weak self] in self?.goForward() }
        setUp(upButton, "arrow.up", "Übergeordneter Ordner") { [weak self] in self?.goUp() }
        setUp(selectButton, "checkmark.circle", "Auswählen") { [weak self] in
            guard let self = self else { return }
            self.setSelecting(!self.collection.isEditing)
        }
        for (b, symbol, label) in [(historyButton, "clock.arrow.circlepath", "Zuletzt besucht"), (moreButton, "ellipsis.circle", "Mehr")] {
            b.setImage(UIImage(systemName: symbol), for: .normal)
            b.accessibilityLabel = label
            b.showsMenuAsPrimaryAction = true
        }
        historyButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] in $0(self?.historyItems() ?? []) }])
        moreButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] in $0(self?.moreItems() ?? []) }])
        modeSwitch.selectedSegmentIndex = 0
        modeSwitch.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.setIcons(self.modeSwitch.selectedSegmentIndex == 1)
        }, for: .valueChanged)

        let gap = UIView()
        gap.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        let bar = UIStackView(arrangedSubviews: [backButton, forwardButton, upButton, historyButton, gap, selectButton, modeSwitch, moreButton])
        bar.spacing = 14
        bar.alignment = .center
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.textColor = .secondaryLabel
        status.textColor = .secondaryLabel
        status.textAlignment = .center

        setUpCollection()
        for v in [marker, bar, pathLabel, collection, status] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
            let inset: CGFloat = v === marker || v === collection ? 0 : 12
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset).isActive = true
            let right = v.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset)
            // Vor dem ersten Layout ist die Seite 0 Punkte breit.
            right.priority = UILayoutPriority(999)
            right.isActive = true
        }
        let bottom = status.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4)
        bottom.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            marker.topAnchor.constraint(equalTo: view.topAnchor),
            marker.heightAnchor.constraint(equalToConstant: 3),
            bar.topAnchor.constraint(equalTo: marker.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),
            pathLabel.topAnchor.constraint(equalTo: bar.bottomAnchor),
            collection.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 4),
            status.topAnchor.constraint(equalTo: collection.bottomAnchor, constant: 4),
            bottom
        ])
        applyFontSize()
        show(place)
    }

    private func setUp(_ b: UIButton, _ symbol: String, _ label: String, _ run: @escaping () -> Void) {
        b.setImage(UIImage(systemName: symbol), for: .normal)
        b.accessibilityLabel = label
        b.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.panes?.activate(self)
            run()
        }, for: .touchUpInside)
    }

    private func setUpCollection() {
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout())
        collection.delegate = self
        collection.dragDelegate = self
        collection.dropDelegate = self
        collection.dragInteractionEnabled = true
        collection.allowsMultipleSelectionDuringEditing = true
        collection.alwaysBounceVertical = true
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.reload() }, for: .valueChanged)
        collection.refreshControl = refresh

        let row = UICollectionView.CellRegistration<FileRow, Entry> { [weak self] cell, _, e in
            cell.show(e, detail: self?.detail(e) ?? "")
        }
        let tile = UICollectionView.CellRegistration<FileTile, Entry> { cell, _, e in cell.show(e) }
        source = UICollectionViewDiffableDataSource<Int, String>(collectionView: collection) { [weak self] view, path, key in
            guard let self = self, let e = self.byPath[key] else { return UICollectionViewCell() }
            return self.showsIcons
                ? view.dequeueConfiguredReusableCell(using: tile, for: path, item: e)
                : view.dequeueConfiguredReusableCell(using: row, for: path, item: e)
        }
    }

    private func layout() -> UICollectionViewLayout {
        guard showsIcons else {
            return UICollectionViewCompositionalLayout.list(using: UICollectionLayoutListConfiguration(appearance: .plain))
        }
        let flow = UICollectionViewFlowLayout()
        flow.itemSize = CGSize(width: PadLook.size * 5 + 28, height: PadLook.size * 5 + ceil(PadLook.size * 2.6) + 16)
        flow.sectionInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        flow.minimumInteritemSpacing = 6
        flow.minimumLineSpacing = 8
        return flow
    }

    func setActive(_ on: Bool) { marker.backgroundColor = on ? .tintColor : .clear }

    func setIcons(_ on: Bool) {
        modeSwitch.selectedSegmentIndex = on ? 1 : 0
        guard on != showsIcons else { return }
        showsIcons = on
        rebuild()
    }

    func applyFontSize() {
        pathLabel.font = PadLook.smallFont
        status.font = PadLook.smallFont
        rebuild()
    }

    /// Zeichnet alle Zellen neu und behält die Auswahl.
    private func rebuild() {
        let keep = selectedKeys
        collection.setCollectionViewLayout(layout(), animated: false)
        source.applySnapshotUsingReloadData(source.snapshot())
        select(keep)
    }

    // MARK: Navigation

    func open(_ target: Place) {
        panes?.activate(self)
        guard store.url(for: target) == nil else {
            go(to: target)
            return
        }
        status.text = "Verbindet …"
        store.connect(target.root) { [weak self] url in
            guard let self = self else { return }
            if url != nil {
                self.go(to: target)
            } else {
                self.updateStatus()
                self.panes?.showError("Ordner nicht erreichbar",
                                      "Liegt er auf einem Server, verbinde ihn zuerst in der Dateien-App neu. Danach hier noch einmal tippen.")
            }
        }
    }

    private func go(to target: Place) {
        if target != place {
            backStack.append(place)
            forwardStack.removeAll()
        }
        show(target)
    }

    private func show(_ target: Place) {
        place = target
        directory = store.url(for: target)
        if let data = try? JSONEncoder().encode(target) { UserDefaults.standard.set(data, forKey: "place." + id) }
        setSelecting(false)
        pathLabel.text = store.title(of: target)
        backButton.isEnabled = !backStack.isEmpty
        forwardButton.isEnabled = !forwardStack.isEmpty
        upButton.isEnabled = !target.path.isEmpty
        watch()
        if directory == nil {
            fill([])
            status.text = "Ordner nicht erreichbar"
        } else {
            reload()
        }
    }

    func rootsChanged() {
        guard isViewLoaded else { return }
        if !store.roots.contains(where: { $0.id == place.root }) {
            backStack.removeAll { $0.root == place.root }
            forwardStack.removeAll { $0.root == place.root }
            show(Place(root: Store.ownID, path: "", name: ""))
        } else if directory != store.url(for: place) {
            show(place)
        } else {
            pathLabel.text = store.title(of: place)
        }
    }

    func goBack() {
        guard let p = backStack.popLast() else { return }
        forwardStack.append(place)
        show(p)
    }

    func goForward() {
        guard let p = forwardStack.popLast() else { return }
        backStack.append(place)
        show(p)
    }

    /// Höher als bis zum freigegebenen Ordner lässt iPadOS nicht zu.
    func goUp() {
        guard !place.path.isEmpty else { return }
        let parent = (place.path as NSString).deletingLastPathComponent
        go(to: Place(root: place.root, path: parent, name: (parent as NSString).lastPathComponent))
    }

    // MARK: Laden

    func reload() {
        guard let dir = directory else {
            collection?.refreshControl?.endRefreshing()
            return
        }
        loadToken += 1
        let token = loadToken
        let order = self.order
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Files.list(dir, showHidden: false, order: order) }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, token == self.loadToken else { return }
                self.collection.refreshControl?.endRefreshing()
                switch result {
                case .success(let listing):
                    self.freeBytes = listing.freeBytes
                    self.fill(listing.entries)
                    let named = Place(root: self.place.root, path: self.place.path,
                                      name: self.store.place(for: dir)?.name ?? dir.lastPathComponent)
                    if self.store.history.first != named { self.store.visited(named) }
                case .failure(let error):
                    self.fill([])
                    self.status.text = error.localizedDescription
                }
            }
        }
    }

    private func fill(_ list: [Entry]) {
        let old = byPath
        entries = list
        byPath = Dictionary(list.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        var s = NSDiffableDataSourceSnapshot<Int, String>()
        s.appendSections([0])
        s.appendItems(list.map { $0.url.path })
        // Gleicher Name, aber geänderte Datei: Zeile auffrischen.
        s.reconfigureItems(list.filter { e in
            old[e.url.path].map { $0.size != e.size || $0.modified != e.modified } ?? false
        }.map { $0.url.path })
        source.apply(s, animatingDifferences: false)
        updateStatus()
        panes?.selectionChanged()
    }

    private func watch() {
        watcher?.cancel()
        watcher = nil
        guard let dir = directory else { return }
        let fd = Darwin.open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let w = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        var waiting = false
        w.setEventHandler { [weak self] in
            // Viele Änderungen kurz hintereinander zusammenfassen.
            if waiting { return }
            waiting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                waiting = false
                self?.reload()
            }
        }
        w.setCancelHandler { close(fd) }
        w.resume()
        watcher = w
    }

    // MARK: Auswahl

    private var selectedKeys: [String] {
        return (collection.indexPathsForSelectedItems ?? []).sorted().compactMap { source.itemIdentifier(for: $0) }
    }

    var selectedURLs: [URL] {
        guard isViewLoaded, collection.isEditing else { return [] }
        return selectedKeys.compactMap { byPath[$0]?.url }
    }

    func select(_ keys: [String]) {
        for k in keys {
            if let path = source.indexPath(for: k) { collection.selectItem(at: path, animated: false, scrollPosition: []) }
        }
        updateStatus()
        panes?.selectionChanged()
    }

    func setSelecting(_ on: Bool) {
        collection.isEditing = on
        selectButton.setImage(UIImage(systemName: on ? "checkmark.circle.fill" : "checkmark.circle"), for: .normal)
        updateStatus()
        panes?.selectionChanged()
    }

    func endSelecting() { setSelecting(false) }

    func selectEverything() {
        setSelecting(true)
        select(entries.map { $0.url.path })
    }

    private func updateStatus() {
        guard directory != nil else { return }
        var parts: [String] = []
        let chosen = selectedURLs
        if chosen.isEmpty {
            parts.append(entries.count == 1 ? "1 Objekt" : "\(entries.count) Objekte")
        } else {
            parts.append("\(chosen.count) von \(entries.count) ausgewählt")
            let bytes = chosen.reduce(Int64(0)) { $0 + (byPath[$1.path]?.size ?? 0) }
            if bytes > 0 { parts.append(sizeText(bytes)) }
        }
        if let free = freeBytes, free > 0 { parts.append(sizeText(free) + " frei") }
        status.text = parts.joined(separator: "  ·  ")
    }

    private func sizeText(_ bytes: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func detail(_ e: Entry) -> String {
        return [e.modified.map { dates.string(from: $0) }, e.size.map { sizeText($0) }].compactMap { $0 }.joined(separator: "  ·  ")
    }

    // MARK: Menüs

    private func historyItems() -> [UIMenuElement] {
        let items: [UIMenuElement] = store.history.filter { $0 != place }.map { p in
            UIAction(title: p.name, subtitle: store.title(of: p), image: UIImage(systemName: "folder")) { [weak self] _ in self?.open(p) }
        }
        guard !items.isEmpty else { return [UIAction(title: "Noch keine Ordner besucht", attributes: .disabled) { _ in }] }
        let clear = UIAction(title: "Verlauf löschen", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.store.clearHistory()
        }
        return items + [UIMenu(options: .displayInline, children: [clear])]
    }

    private func moreItems() -> [UIMenuElement] {
        let keys = [("name", "Name"), ("date", "Änderungsdatum"), ("size", "Größe"), ("kind", "Art")]
        let sort = UIMenu(title: "Sortieren nach", image: UIImage(systemName: "arrow.up.arrow.down"), children: keys.map { key, title in
            UIAction(title: title, state: order.key == key ? .on : .off) { [weak self] _ in self?.sort(by: key) }
        })
        var items: [UIMenuElement] = [
            UIAction(title: "Neuer Ordner …", image: UIImage(systemName: "folder.badge.plus")) { [weak self] _ in self?.newFolder() },
            sort,
            UIAction(title: "Gleicher Ordner wie andere Seite", image: UIImage(systemName: "rectangle.split.2x1")) { [weak self] _ in
                guard let self = self, let other = self.panes?.other(than: self) else { return }
                self.open(other.place)
            }
        ]
        if !place.path.isEmpty {
            items.append(UIAction(title: "In Seitenleiste merken", image: UIImage(systemName: "star")) { [weak self] _ in
                guard let self = self else { return }
                self.store.addFavorite(Place(root: self.place.root, path: self.place.path, name: (self.place.path as NSString).lastPathComponent))
            })
        }
        return items
    }

    /// Dieselbe Reihenfolge noch einmal gewählt: umdrehen.
    func sort(by key: String) {
        order = SortOrder(key: key, ascending: order.key == key ? !order.ascending : (key == "name" || key == "kind"))
        fill(order.sorted(entries))
    }

    private func itemMenu(_ e: Entry) -> UIMenu {
        let urls = selectedURLs.contains(e.url) ? selectedURLs : [e.url]
        func action(_ title: String, _ symbol: String, _ attributes: UIMenuElement.Attributes = [], _ run: @escaping (PaneController) -> Void) -> UIAction {
            return UIAction(title: title, image: UIImage(systemName: symbol), attributes: attributes) { [weak self] _ in
                guard let self = self else { return }
                self.panes?.activate(self)
                run(self)
            }
        }
        var items = [
            action("Auf andere Seite kopieren", "doc.on.doc") { $0.panes?.send(urls, from: $0, move: false) },
            action("Auf andere Seite bewegen", "arrow.left.arrow.right") { $0.panes?.send(urls, from: $0, move: true) },
            action("Umbenennen …", "pencil") { $0.rename(e) },
            action("Teilen …", "square.and.arrow.up") { $0.share(urls, at: e) }
        ]
        if e.isFolder {
            items.append(action("In Seitenleiste merken", "star") { pane in
                if let p = pane.store.place(for: e.url) { pane.store.addFavorite(p) }
            })
        }
        items.append(action("Löschen …", "trash", .destructive) { $0.panes?.delete(urls) })
        return UIMenu(children: items)
    }

    // MARK: Dateiaktionen

    func newFolder() {
        guard let dir = directory else { return }
        panes?.askText("Neuer Ordner", button: "Anlegen", value: "Neuer Ordner") { [weak self] name in
            guard let self = self, self.checkName(name) else { return }
            do {
                try FileManager.default.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: false)
                self.reload()
            } catch {
                self.panes?.showError("Ordner konnte nicht angelegt werden", error.localizedDescription)
            }
        }
    }

    private func rename(_ e: Entry) {
        let old = e.url.lastPathComponent
        panes?.askText("Umbenennen", button: "Umbenennen", value: old) { [weak self] name in
            guard let self = self, name != old, self.checkName(name) else { return }
            do {
                _ = try Files.rename(e.url, to: name)
                self.reload()
            } catch {
                self.panes?.showError("Umbenennen nicht möglich", error.localizedDescription)
            }
        }
    }

    private func checkName(_ name: String) -> Bool {
        if name.isEmpty || name == "." || name == ".." || name.contains("/") || name.contains(":") {
            panes?.showError("Ungültiger Name", "Der Name darf nicht leer sein und weder „/“ noch „:“ enthalten.")
            return false
        }
        return true
    }

    private func share(_ urls: [URL], at e: Entry) {
        let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        let cell = source.indexPath(for: e.url.path).flatMap { collection.cellForItem(at: $0) }
        sheet.popoverPresentationController?.sourceView = cell ?? view
        sheet.popoverPresentationController?.sourceRect = (cell ?? view).bounds
        present(sheet, animated: true)
    }

    private func preview(_ e: Entry) {
        // Innerhalb des Ordners lässt sich in der Vorschau weiterblättern.
        previewed = entries.filter { !$0.isFolder }.map { $0.url }
        let viewer = QLPreviewController()
        viewer.dataSource = self
        viewer.currentPreviewItemIndex = previewed.firstIndex(of: e.url) ?? 0
        present(viewer, animated: true)
    }
}

// MARK: - Tippen, Mehrfachauswahl, Kontextmenü

extension PaneController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        panes?.activate(self)
        guard !collectionView.isEditing else {
            updateStatus()
            return
        }
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let key = source.itemIdentifier(for: indexPath), let e = byPath[key] else { return }
        if e.isFolder, let p = store.place(for: e.url) { open(p) } else { preview(e) }
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        updateStatus()
        panes?.selectionChanged()
    }

    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool {
        return true
    }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        panes?.activate(self)
        setSelecting(true)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, let key = source.itemIdentifier(for: path), let e = byPath[key] else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.itemMenu(e) })
    }
}

extension PaneController: QLPreviewControllerDataSource {
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { return previewed.count }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        return previewed[index] as NSURL
    }
}

// MARK: - Ziehen und Ablegen

extension PaneController: UICollectionViewDragDelegate, UICollectionViewDropDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        guard let key = source.itemIdentifier(for: indexPath), let e = byPath[key] else { return [] }
        let urls = selectedURLs.contains(e.url) ? selectedURLs : [e.url]
        return urls.map(dragItem)
    }

    func collectionView(_ collectionView: UICollectionView, itemsForAddingTo session: UIDragSession, at indexPath: IndexPath,
                        point: CGPoint) -> [UIDragItem] {
        guard let key = source.itemIdentifier(for: indexPath), let e = byPath[key] else { return [] }
        return [dragItem(e.url)]
    }

    private func dragItem(_ url: URL) -> UIDragItem {
        let item = UIDragItem(itemProvider: NSItemProvider(contentsOf: url) ?? NSItemProvider())
        item.localObject = url
        return item
    }

    private func folder(at path: IndexPath?) -> URL? {
        guard let path = path, let key = source.itemIdentifier(for: path), let e = byPath[key], e.isFolder else { return nil }
        return e.url
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destination: IndexPath?) -> UICollectionViewDropProposal {
        guard let dir = directory, panes?.isBusy == false else { return UICollectionViewDropProposal(operation: .cancel) }
        let onto = folder(at: destination)
        let target = onto ?? dir
        let urls = session.items.compactMap { $0.localObject as? URL }
        if urls.contains(target) || (!urls.isEmpty && urls.allSatisfy { $0.deletingLastPathComponent().path == target.path }) {
            return UICollectionViewDropProposal(operation: .cancel)
        }
        return UICollectionViewDropProposal(operation: moves(urls, to: target) ? .move : .copy,
                                            intent: onto == nil ? .unspecified : .insertIntoDestinationIndexPath)
    }

    /// Innerhalb desselben freigegebenen Ordners wird bewegt, sonst kopiert.
    private func moves(_ urls: [URL], to target: URL) -> Bool {
        let home = store.place(for: target)?.root
        return !urls.isEmpty && urls.allSatisfy { store.place(for: $0)?.root == home }
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        guard let dir = directory else { return }
        let target = coordinator.proposal.intent == .insertIntoDestinationIndexPath
            ? folder(at: coordinator.destinationIndexPath) ?? dir : dir
        let urls = coordinator.items.compactMap { $0.dragItem.localObject as? URL }
        if !urls.isEmpty {
            panes?.transfer(urls, to: target, move: moves(urls, to: target))
            return
        }
        for item in coordinator.items { receive(item.dragItem.itemProvider, into: target) }
    }

    /// Dateien aus anderen Apps, z. B. aus Fotos.
    private func receive(_ provider: NSItemProvider, into folder: URL) {
        guard let type = provider.registeredTypeIdentifiers.first else { return }
        provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
            var problem = error
            if let url = url {
                // Die gelieferte Datei gibt es nur, bis dieser Block endet.
                var target = folder.appendingPathComponent(url.lastPathComponent)
                if Files.exists(target) { target = Files.freeName(for: target, isFolder: false, taken: []) }
                do { try FileManager.default.copyItem(at: url, to: target) } catch { problem = error }
            }
            DispatchQueue.main.async { [weak self, problem] in
                self?.reload()
                if let problem = problem { self?.panes?.showError("Datei konnte nicht übernommen werden", problem.localizedDescription) }
            }
        }
    }
}
