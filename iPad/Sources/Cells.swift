import QuickLookThumbnailing
import UIKit
import UniformTypeIdentifiers

/// Vorschaubilder und Typsymbole.
@MainActor
enum Pictures {
    private static let cache = NSCache<NSString, UIImage>()

    static func symbol(for e: Entry) -> UIImage? {
        if e.isFolder { return UIImage(systemName: "folder.fill") }
        let type = UTType(filenameExtension: e.url.pathExtension) ?? .data
        let names: [(UTType, String)] = [
            (.image, "photo"), (.movie, "film"), (.audio, "music.note"), (.pdf, "doc.richtext"),
            (.archive, "doc.zipper"), (.text, "doc.text")
        ]
        return UIImage(systemName: names.first { type.conforms(to: $0.0) }?.1 ?? "doc")
    }

    /// Ruft `done` nur auf, wenn es ein Vorschaubild gibt.
    static func preview(of e: Entry, side: CGFloat, done: @escaping (UIImage) -> Void) {
        guard !e.isFolder, (e.size ?? 0) > 0 else { return }
        let key = "\(e.url.path)|\(e.modified?.timeIntervalSince1970 ?? 0)|\(e.size ?? 0)|\(side)" as NSString
        if let known = cache.object(forKey: key) {
            done(known)
            return
        }
        let request = QLThumbnailGenerator.Request(fileAt: e.url, size: CGSize(width: side, height: side),
                                                   scale: UITraitCollection.current.displayScale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, _ in
            guard let image = result?.uiImage else { return }
            DispatchQueue.main.async {
                cache.setObject(image, forKey: key)
                done(image)
            }
        }
    }
}

/// Zeile der Listenansicht.
final class FileRow: UICollectionViewListCell {
    private var shown: URL?

    func show(_ e: Entry, detail: String) {
        shown = e.url
        let side = PadLook.size * 2
        var content = UIListContentConfiguration.subtitleCell()
        content.text = e.name
        content.textProperties.font = PadLook.font
        content.textProperties.numberOfLines = 1
        content.textProperties.lineBreakMode = .byTruncatingMiddle
        content.secondaryText = detail
        content.secondaryTextProperties.font = PadLook.smallFont
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = Pictures.symbol(for: e)
        content.imageProperties.reservedLayoutSize = CGSize(width: side, height: side)
        content.imageProperties.maximumSize = CGSize(width: side, height: side)
        content.imageProperties.cornerRadius = 3
        contentConfiguration = content
        accessories = [.multiselect(displayed: .whenEditing)]
        Pictures.preview(of: e, side: side) { [weak self] image in
            // Die Zeile kann inzwischen eine andere Datei zeigen.
            guard let self = self, self.shown == e.url,
                  var now = self.contentConfiguration as? UIListContentConfiguration else { return }
            now.image = image
            self.contentConfiguration = now
        }
    }
}

/// Feld der Symbolansicht.
final class FileTile: UICollectionViewCell {
    private let picture = UIImageView()
    private let label = UILabel()
    private var side: NSLayoutConstraint?
    private var shown: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.contentMode = .scaleAspectFit
        label.textAlignment = .center
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingMiddle
        for v in [picture, label] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(v)
        }
        let size = picture.widthAnchor.constraint(equalToConstant: 80)
        side = size
        NSLayoutConstraint.activate([
            size,
            picture.heightAnchor.constraint(equalTo: picture.widthAnchor),
            picture.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            picture.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            label.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 4),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) { fatalError("nicht verwendet") }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        var back = UIBackgroundConfiguration.clear()
        back.cornerRadius = 8
        if state.isSelected || state.isHighlighted || state.cellDropState == .targeted {
            back.backgroundColor = UIColor.tintColor.withAlphaComponent(0.25)
        }
        backgroundConfiguration = back
    }

    func show(_ e: Entry) {
        shown = e.url
        let size = PadLook.size * 5
        side?.constant = size
        label.font = PadLook.font
        label.text = e.name
        picture.image = Pictures.symbol(for: e)
        isAccessibilityElement = true
        accessibilityLabel = e.name
        Pictures.preview(of: e, side: size) { [weak self] image in
            if self?.shown == e.url { self?.picture.image = image }
        }
    }
}
