import UIKit
import UniformTypeIdentifiers

/// Seitenleiste: freigegebene Ordner und Favoriten. Öffnet in der aktiven Seite.
final class SidebarController: UICollectionViewController, UIDocumentPickerDelegate {
    private enum Item: Hashable {
        case root(String)
        case favorite(Place)
        case add
    }

    private let store: Store
    private weak var panes: PanesController?
    private var source: UICollectionViewDiffableDataSource<String, Item>?

    init(store: Store, panes: PanesController) {
        self.store = store
        self.panes = panes
        var config = UICollectionLayoutListConfiguration(appearance: .sidebar)
        config.headerMode = .supplementary
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        title = "Doppelfinder"
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            self?.fill(cell, item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, path in
            var content = UIListContentConfiguration.sidebarHeader()
            content.text = self?.source?.snapshot().sectionIdentifiers[path.section]
            view.contentConfiguration = content
        }
        let data = UICollectionViewDiffableDataSource<String, Item>(collectionView: collectionView) { view, path, item in
            view.dequeueConfiguredReusableCell(using: cell, for: path, item: item)
        }
        data.supplementaryViewProvider = { view, _, path in
            view.dequeueConfiguredReusableSupplementary(using: header, for: path)
        }
        source = data
        store.onChange = { [weak self] in
            self?.reload()
            self?.panes?.rootsChanged()
        }
        reload()
    }

    private func reload() {
        guard let source = source else { return }
        var s = NSDiffableDataSourceSnapshot<String, Item>()
        s.appendSections(["Ordner"])
        s.appendItems(store.roots.map { .root($0.id) } + [.add])
        if !store.favorites.isEmpty {
            s.appendSections(["Favoriten"])
            s.appendItems(store.favorites.map { .favorite($0) })
        }
        // Namen und Erreichbarkeit können sich bei gleichem Eintrag ändern.
        let old = Set(source.snapshot().itemIdentifiers)
        s.reconfigureItems(s.itemIdentifiers.filter { old.contains($0) })
        source.apply(s, animatingDifferences: false)
    }

    private func fill(_ cell: UICollectionViewListCell, _ item: Item) {
        var content = UIListContentConfiguration.sidebarCell()
        switch item {
        case .root(let id):
            let root = store.roots.first { $0.id == id }
            content.text = root?.name
            content.image = UIImage(systemName: id == Store.ownID ? "ipad" : "folder")
            if root?.url == nil {
                content.secondaryText = "nicht erreichbar, tippen zum Verbinden"
                content.textProperties.color = .secondaryLabel
            }
        case .favorite(let place):
            content.text = place.name
            content.image = UIImage(systemName: "star")
        case .add:
            content.text = "Ordner hinzufügen …"
            content.image = UIImage(systemName: "plus")
            content.textProperties.color = .tintColor
        }
        cell.contentConfiguration = content
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = source?.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .root(let id): panes?.open(Place(root: id, path: "", name: ""))
        case .favorite(let place): panes?.open(place)
        case .add: pickFolder()
        }
        if item != .add { splitViewController?.show(.secondary) }
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, let item = source?.itemIdentifier(for: path) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.menu(for: item) })
    }

    private func menu(for item: Item) -> UIMenu? {
        switch item {
        case .root(let id) where id != Store.ownID:
            let name = store.roots.first { $0.id == id }?.name ?? ""
            return UIMenu(children: [
                UIAction(title: "Umbenennen …", image: UIImage(systemName: "pencil")) { [weak self] _ in
                    self?.askText("Name in der Seitenleiste", button: "Umbenennen", value: name) { self?.store.renameRoot(id, to: $0) }
                },
                UIAction(title: "Aus der Liste entfernen", image: UIImage(systemName: "minus.circle"), attributes: .destructive) { [weak self] _ in
                    self?.store.removeRoot(id)
                }
            ])
        case .favorite(let place):
            return UIMenu(children: [
                UIAction(title: "Aus der Liste entfernen", image: UIImage(systemName: "minus.circle"), attributes: .destructive) { [weak self] _ in
                    self?.store.removeFavorite(place)
                }
            ])
        default: return nil
        }
    }

    private func pickFolder() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        do {
            panes?.open(try store.add(url))
        } catch {
            showError("Ordner konnte nicht gemerkt werden", error.localizedDescription)
        }
    }
}
