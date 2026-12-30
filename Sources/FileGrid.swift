import AppKit
import QuickLookThumbnailing

/// Symbolansicht mit denselben Tasten wie die Liste.
final class FileGrid: NSCollectionView {
    var actions = FileViewActions()

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { actions.onFocus?() }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        if !actions.handle(event) { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
        if event.clickCount == 2, indexPathForItem(at: convert(event.locationInWindow, from: nil)) != nil {
            actions.onOpen?()
        }
    }

    /// Rechtsklick wählt das Symbol darunter aus.
    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        if let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) {
            if !selectionIndexPaths.contains(path) { selectionIndexPaths = [path] }
        } else {
            selectionIndexPaths = []
        }
        actions.onSelect?()
        return menu
    }
}

/// Ein Symbol mit Namen darunter.
final class GridItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("GridItem")
    private let back = NSBox()
    private let picture = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")
    private var pictureSize: NSLayoutConstraint?
    private var request: QLThumbnailGenerator.Request?

    override func loadView() {
        let box = NSView()
        back.boxType = .custom
        back.borderWidth = 0
        back.cornerRadius = 6
        back.titlePosition = .noTitle
        picture.imageScaling = .scaleProportionallyUpOrDown
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byTruncatingMiddle
        label.cell?.truncatesLastVisibleLine = true
        label.isSelectable = false
        for v in [back, picture, label] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
        }
        let size = picture.widthAnchor.constraint(equalToConstant: 64)
        pictureSize = size
        NSLayoutConstraint.activate([
            back.topAnchor.constraint(equalTo: box.topAnchor),
            back.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            back.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            back.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            size,
            picture.heightAnchor.constraint(equalTo: picture.widthAnchor),
            picture.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            picture.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            label.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 4),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -4)
        ])
        view = box
    }

    override var isSelected: Bool { didSet { showState() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { showState() } }

    private func showState() {
        let on = highlightState == .forSelection || highlightState == .asDropTarget
            || (isSelected && highlightState != .forDeselection)
        back.fillColor = on ? NSColor.controlAccentColor.withAlphaComponent(0.25) : .clear
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelPreview()
    }

    private func cancelPreview() {
        if let r = request { QLThumbnailGenerator.shared.cancel(r) }
        request = nil
    }

    func show(_ e: Entry, icon: NSImage, cache: NSCache<NSString, NSImage>) {
        cancelPreview()
        let side = Look.largeIcon
        pictureSize?.constant = side
        label.font = Look.font
        label.stringValue = e.name
        view.toolTip = e.name
        view.alphaValue = e.isHidden ? 0.5 : 1
        picture.image = icon
        showState()
        guard !e.isFolder, (e.size ?? 0) > 0 else { return }

        // Vorschaubild erst zeigen, wenn es fertig ist; bis dahin das Symbol.
        let key = "\(e.url.path)|\(e.modified?.timeIntervalSince1970 ?? 0)|\(e.size ?? 0)|\(side)" as NSString
        if let known = cache.object(forKey: key) {
            picture.image = known
            return
        }
        let r = QLThumbnailGenerator.Request(fileAt: e.url, size: CGSize(width: side, height: side),
                                             scale: view.window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        request = r
        QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { result, _ in
            guard let image = result?.nsImage else { return }
            DispatchQueue.main.async { [weak self] in
                cache.setObject(image, forKey: key)
                // Das Feld kann inzwischen eine andere Datei zeigen.
                if self?.request === r { self?.picture.image = image }
            }
        }
    }
}

// MARK: - Die Dateiseite als Datenquelle der Symbolansicht

extension PaneController: NSCollectionViewDataSource, NSCollectionViewDelegate {
    func setUpGrid() {
        grid.collectionViewLayout = NSCollectionViewFlowLayout()
        grid.register(GridItem.self, forItemWithIdentifier: GridItem.id)
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.backgroundColors = [.controlBackgroundColor]
        grid.dataSource = self
        grid.delegate = self
        grid.registerForDraggedTypes([.fileURL])
        grid.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        grid.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: false)
        fitGrid()
    }

    func fitGrid() {
        guard let layout = grid.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        layout.itemSize = NSSize(width: Look.largeIcon + 36, height: Look.largeIcon + ceil(Look.size * 2.6) + 16)
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 8
        layout.invalidateLayout()
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        return entries.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: GridItem.id, for: indexPath)
        if let g = item as? GridItem, indexPath.item < entries.count {
            let e = entries[indexPath.item]
            g.show(e, icon: icon(for: e, side: Look.largeIcon), cache: previews)
        }
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard indexPath.item < entries.count else { return nil }
        return entries[indexPath.item].url as NSURL
    }

    func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo,
                        proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let folder = proposedDropOperation.pointee == .on ? self.folder(at: proposedDropIndexPath.pointee.item) : nil
        if folder == nil { proposedDropOperation.pointee = .before }
        return dragOperation(draggingInfo, onto: folder ?? directory)
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo,
                        indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        let folder = dropOperation == .on ? self.folder(at: indexPath.item) : nil
        return drop(draggingInfo, onto: folder ?? directory)
    }
}
