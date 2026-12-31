import UIKit

/// Zwei Dateiseiten mit breitem Trenner; führt Kopieren und Bewegen aus.
final class PanesController: UIViewController {
    static let dividerWidth: CGFloat = 12

    let store: Store
    let left: PaneController
    let right: PaneController
    private(set) var active: PaneController
    private let divider = UIView()
    private let area = UIView()
    private let bar = UIStackView()
    private var buttons: [UIButton] = []
    private var ratio: CGFloat = 0.5
    private var job: TransferJob?

    var isBusy: Bool { return job != nil || isPlanning }
    private var isPlanning = false

    init(store: Store) {
        self.store = store
        left = PaneController(store: store, id: "links")
        right = PaneController(store: store, id: "rechts")
        active = left
        super.init(nibName: nil, bundle: nil)
        left.panes = self
        right.panes = self
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    // MARK: Aufbau

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        for pane in [left, right] {
            addChild(pane)
            area.addSubview(pane.view)
            pane.didMove(toParent: self)
        }
        divider.backgroundColor = .secondarySystemBackground
        divider.layer.borderWidth = 0.5
        divider.layer.borderColor = UIColor.separator.cgColor
        divider.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragDivider(_:))))
        divider.addInteraction(UIPointerInteraction())
        area.addSubview(divider)

        buttons = [
            button("Kopieren", "doc.on.doc") { [weak self] in self?.sendSelection(move: false) },
            button("Bewegen", "arrow.left.arrow.right") { [weak self] in self?.sendSelection(move: true) },
            button("Löschen", "trash") { [weak self] in self?.deleteSelection() }
        ]
        buttons[2].tintColor = .systemRed
        buttons.forEach(bar.addArrangedSubview)
        bar.spacing = 12
        bar.distribution = .equalCentering

        for v in [area, bar] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            area.topAnchor.constraint(equalTo: safe.topAnchor),
            area.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            area.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            area.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -6),
            bar.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            bar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -6),
            bar.heightAnchor.constraint(equalToConstant: 40)
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), menu: fontMenu())
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Schriftgröße"
        activate(left)
    }

    private func button(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.title = title
        config.image = UIImage(systemName: symbol)
        config.imagePadding = 6
        return UIButton(configuration: config, primaryAction: UIAction { _ in run() })
    }

    private func fontMenu() -> UIMenu {
        return UIMenu(title: "Schriftgröße", children: [
            UIAction(title: "Größer", image: UIImage(systemName: "plus")) { [weak self] _ in self?.larger() },
            UIAction(title: "Kleiner", image: UIImage(systemName: "minus")) { [weak self] _ in self?.smaller() },
            UIAction(title: "Normal") { [weak self] _ in self?.normal() }
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = area.bounds.size
        let gap = PanesController.dividerWidth
        // In schmalen Fenstern stehen die Seiten übereinander.
        if size.width >= 560 {
            let first = round((size.width - gap) * ratio)
            left.view.frame = CGRect(x: 0, y: 0, width: first, height: size.height)
            divider.frame = CGRect(x: first, y: 0, width: gap, height: size.height)
            right.view.frame = CGRect(x: first + gap, y: 0, width: size.width - first - gap, height: size.height)
        } else {
            let first = round((size.height - gap) * ratio)
            left.view.frame = CGRect(x: 0, y: 0, width: size.width, height: first)
            divider.frame = CGRect(x: 0, y: first, width: size.width, height: gap)
            right.view.frame = CGRect(x: 0, y: first + gap, width: size.width, height: size.height - first - gap)
        }
    }

    @objc private func dragDivider(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: area)
        let wide = area.bounds.width >= 560
        let part = wide ? p.x / max(area.bounds.width, 1) : p.y / max(area.bounds.height, 1)
        ratio = min(max(part, 0.25), 0.75)
        view.setNeedsLayout()
    }

    // MARK: Aktive Seite

    func other(than pane: PaneController) -> PaneController { return pane === left ? right : left }

    func activate(_ pane: PaneController) {
        active = pane
        left.setActive(pane === left)
        right.setActive(pane === right)
        selectionChanged()
    }

    func selectionChanged() {
        let on = !active.selectedURLs.isEmpty && !isBusy
        buttons.forEach { $0.isEnabled = on }
    }

    func open(_ place: Place) { active.open(place) }

    func reloadBoth() {
        left.reload()
        right.reload()
    }

    /// Freigegebene Ordner sind dazugekommen, weggefallen oder wieder erreichbar.
    func rootsChanged() {
        left.rootsChanged()
        right.rootsChanged()
    }

    // MARK: Schriftgröße

    @objc func larger() { setFont(PadLook.size + 1) }
    @objc func smaller() { setFont(PadLook.size - 1) }
    @objc func normal() { setFont(PadLook.normal) }

    private func setFont(_ size: CGFloat) {
        PadLook.size = size
        left.applyFontSize()
        right.applyFontSize()
    }

    // MARK: Tastatur

    override var canBecomeFirstResponder: Bool { return true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override var keyCommands: [UIKeyCommand]? {
        func key(_ title: String, _ input: String, _ mods: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
            let k = UIKeyCommand(title: title, action: action, input: input, modifierFlags: mods)
            k.wantsPriorityOverSystemBehavior = true
            return k
        }
        return [
            key("Seite wechseln", "\t", [], #selector(switchPane)),
            key("Kopieren", UIKeyCommand.f5, [], #selector(copyKey)),
            key("Bewegen", UIKeyCommand.f6, [], #selector(moveKey)),
            key("Löschen", UIKeyCommand.f8, [], #selector(deleteSelection)),
            key("Löschen", "\u{8}", .command, #selector(deleteSelection)),
            key("Alles auswählen", "a", .command, #selector(selectAllKey)),
            key("Neuer Ordner", "n", [.command, .shift], #selector(newFolderKey)),
            key("Übergeordneter Ordner", UIKeyCommand.inputUpArrow, .command, #selector(upKey)),
            key("Neu laden", "r", .command, #selector(reloadKey)),
            key("Als Liste", "1", [.command, .alternate], #selector(listKey)),
            key("Als Symbole", "2", [.command, .alternate], #selector(iconsKey)),
            key("Größere Schrift", "+", .command, #selector(larger)),
            key("Kleinere Schrift", "-", .command, #selector(smaller)),
            key("Normale Schrift", "0", .command, #selector(normal))
        ]
    }

    @objc private func switchPane() { activate(other(than: active)) }
    @objc private func copyKey() { sendSelection(move: false) }
    @objc private func moveKey() { sendSelection(move: true) }
    @objc private func selectAllKey() { active.selectEverything() }
    @objc private func newFolderKey() { active.newFolder() }
    @objc private func upKey() { active.goUp() }
    @objc private func reloadKey() { reloadBoth() }
    @objc private func listKey() { active.setIcons(false) }
    @objc private func iconsKey() { active.setIcons(true) }

    // MARK: Löschen

    @objc func deleteSelection() { delete(active.selectedURLs) }

    func delete(_ urls: [URL]) {
        guard !urls.isEmpty, !isBusy else { return }
        let what = urls.count == 1 ? "„\(urls[0].lastPathComponent)“" : "\(urls.count) Objekte"
        let alert = UIAlertController(title: "\(what) löschen?",
                                      message: "Je nach Speicherort lässt sich das nicht widerrufen.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { [weak self] _ in self?.reallyDelete(urls) })
        present(alert, animated: true)
    }

    func reallyDelete(_ urls: [URL]) {
        DispatchQueue.global(qos: .userInitiated).async {
            var errors: [String] = []
            for url in urls {
                do {
                    try PanesController.discard(url)
                } catch {
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async { [weak self, errors] in
                self?.reloadBoth()
                if !errors.isEmpty { self?.showError("Nicht alles wurde gelöscht", errors.prefix(8).joined(separator: "\n")) }
            }
        }
    }

    /// Papierkorb, wo es einen gibt, sonst endgültig.
    nonisolated static func discard(_ url: URL) throws {
        let fm = FileManager.default
        if (try? fm.trashItem(at: url, resultingItemURL: nil)) == nil { try fm.removeItem(at: url) }
    }

    // MARK: Kopieren und Bewegen

    func sendSelection(move: Bool) {
        send(active.selectedURLs, from: active, move: move)
    }

    func send(_ urls: [URL], from pane: PaneController, move: Bool) {
        guard let folder = other(than: pane).directory else {
            showError("Kein Ziel", "Öffne auf der anderen Seite zuerst einen Ordner.")
            return
        }
        transfer(urls, to: folder, move: move)
    }

    func transfer(_ sources: [URL], to folder: URL, move: Bool) {
        guard !sources.isEmpty, !isBusy else { return }
        isPlanning = true
        Task { @MainActor in
            let items = await plan(sources, to: folder, move: move)
            isPlanning = false
            if let items = items, !items.isEmpty { run(items, folder: folder, move: move) }
            selectionChanged()
        }
    }

    enum Choice { case both, replace, skip, cancel }
    typealias Answer = (choice: Choice, forAll: Bool)

    /// Entscheidet bei Namenskonflikten; normalerweise fragt ein Dialog.
    lazy var decide: (_ source: URL, _ several: Bool) async -> Answer = { [weak self] source, several in
        await self?.askConflict(source, several: several) ?? (.cancel, false)
    }

    /// Klärt alle Namenskonflikte vor dem Start. nil = abgebrochen.
    private func plan(_ sources: [URL], to folder: URL, move: Bool) async -> [TransferItem]? {
        var items: [TransferItem] = []
        var taken = Set<String>()
        var forAll: Choice?
        for source in sources {
            let target: URL
            var replace = false
            switch Files.placement(of: source, in: folder, move: move, taken: taken) {
            case .alreadyThere: continue
            case .insideItself:
                showError("Nicht möglich", "„\(source.lastPathComponent)“ kann nicht in sich selbst gelegt werden.")
                return nil
            case .free(let url): target = url
            case .taken(let url):
                var choice = forAll
                if choice == nil {
                    let answer = await decide(source, sources.count > 1)
                    choice = answer.choice
                    if answer.forAll { forAll = answer.choice }
                }
                switch choice ?? .cancel {
                case .both: target = Files.freeName(for: url, isFolder: Entry(url: source).isFolder, taken: taken)
                case .replace: target = url; replace = true
                case .skip: continue
                case .cancel: return nil
                }
            }
            taken.insert(target.path.lowercased())
            items.append(TransferItem(source: source, target: target, replace: replace))
        }
        return items
    }

    private func askConflict(_ source: URL, several: Bool) async -> Answer {
        return await withCheckedContinuation { answer in
            let alert = UIAlertController(
                title: "„\(source.lastPathComponent)“ gibt es dort schon",
                message: "Ersetzen löscht das vorhandene Objekt, je nach Speicherort endgültig. Ordner werden als Ganzes ersetzt.",
                preferredStyle: .alert)
            @MainActor func add(_ title: String, _ style: UIAlertAction.Style, _ choice: Choice, _ all: Bool) {
                alert.addAction(UIAlertAction(title: title, style: style) { _ in answer.resume(returning: (choice, all)) })
            }
            add("Beide behalten", .default, .both, false)
            add("Ersetzen", .destructive, .replace, false)
            add("Überspringen", .default, .skip, false)
            if several {
                add("Immer beide behalten", .default, .both, true)
                add("Alle ersetzen", .destructive, .replace, true)
                add("Alle überspringen", .default, .skip, true)
            }
            add("Abbrechen", .cancel, .cancel, false)
            present(alert, animated: true)
        }
    }

    private func run(_ items: [TransferItem], folder: URL, move: Bool) {
        let newJob = TransferJob(items: items, move: move)
        // Verschiedene freigegebene Ordner gelten als getrennte Datenträger.
        let home = store.place(for: folder)?.root
        newJob.alwaysCopies = items.contains { store.place(for: $0.source)?.root != home }
        newJob.discard = PanesController.discard
        newJob.coordinate = { item, work in try PanesController.coordinated(item, move: move, work) }
        job = newJob
        selectionChanged()

        let overlay = ProgressOverlay(title: move ? "Bewegen …" : "Kopieren …") { newJob.cancel() }
        newJob.onProgress = { done, total, name in
            DispatchQueue.main.async { overlay.update(done, total, name) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, self.job === newJob else { return }
            overlay.frame = self.view.bounds
            self.view.addSubview(overlay)
        }
        // Im Hintergrund gibt iPadOS nur kurz Zeit; danach sauber abbrechen, Originale bleiben.
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        task = app.beginBackgroundTask { newJob.cancel() }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = newJob.run()
            DispatchQueue.main.async { [weak self] in
                overlay.removeFromSuperview()
                self?.finish(result, folder: folder)
                app.endBackgroundTask(task)
            }
        }
    }

    private func finish(_ result: TransferResult, folder: URL) {
        job = nil
        for pane in [left, right] {
            pane.endSelecting()
            pane.reload()
        }
        selectionChanged()
        if !result.errors.isEmpty {
            showError("Nicht alles hat geklappt", result.errors.prefix(8).joined(separator: "\n"))
        } else if result.cancelled {
            showError("Abgebrochen", "\(result.done.count) Objekte sind fertig, der Rest ist unverändert.")
        }
    }

    /// Lässt Dateien aus iCloud oder von Servern vorher laden und meldet Änderungen an andere Apps.
    nonisolated static func coordinated(_ item: TransferItem, move: Bool, _ work: () throws -> Bool) throws -> Bool {
        var result: Result<Bool, Error> = .success(false)
        var problem: NSError?
        let coordinator = NSFileCoordinator()
        if move {
            coordinator.coordinate(writingItemAt: item.source, options: .forMoving,
                                   writingItemAt: item.target, options: .forReplacing, error: &problem) { _, _ in
                result = Result { try work() }
            }
        } else {
            coordinator.coordinate(readingItemAt: item.source, options: [],
                                   writingItemAt: item.target, options: .forReplacing, error: &problem) { _, _ in
                result = Result { try work() }
            }
        }
        if let problem = problem { throw problem }
        return try result.get()
    }
}

/// Fortschritt mit Abbrechen-Knopf über beiden Seiten.
final class ProgressOverlay: UIView {
    private let bar = UIProgressView(progressViewStyle: .default)
    private let label = UILabel()

    init(title: String, onCancel: @escaping () -> Void) {
        super.init(frame: .zero)
        backgroundColor = UIColor.black.withAlphaComponent(0.25)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let heading = UILabel()
        heading.text = title
        heading.font = .preferredFont(forTextStyle: .headline)
        label.text = "Vorbereiten …"
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .secondaryLabel
        label.lineBreakMode = .byTruncatingMiddle
        let cancel = UIButton(configuration: .gray())
        cancel.configuration?.title = "Abbrechen"
        cancel.addAction(UIAction { [weak self, weak cancel] _ in
            cancel?.isEnabled = false
            self?.label.text = "Bricht nach der laufenden Datei ab …"
            onCancel()
        }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [heading, bar, label, cancel])
        stack.axis = .vertical
        stack.spacing = 12
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20)
        stack.backgroundColor = .systemBackground
        stack.layer.cornerRadius = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(equalToConstant: 340)
        ])
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    func update(_ done: Int, _ total: Int, _ name: String) {
        bar.progress = total > 0 ? Float(done) / Float(total) : 0
        label.text = "\(done) von \(total): \(name)"
    }
}
