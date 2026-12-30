import AppKit

/// Gemerkte Orte und Netzwerkverbindungen.
extension RootController {
    // MARK: Merken

    /// Merkt einen Ordner. Liegt er auf einem Server, wird die Serveradresse gemerkt.
    func remember(_ folder: URL) {
        guard let b = Bookmark.forFolder(Files.real(folder), in: Mount.current()) else {
            showError("Nicht möglich", "Für diesen Ordner lässt sich keine Netzwerkadresse ermitteln.")
            return
        }
        add(b)
    }

    func add(_ b: Bookmark) {
        guard !bookmarks.contains(where: { $0.isSamePlace(as: b) }) else { return }
        bookmarks.append(b)
    }

    func removeBookmark(_ b: Bookmark) { bookmarks.removeAll { $0.id == b.id } }

    func renameBookmark(_ b: Bookmark) {
        askText("„\(b.name)“ umbenennen", button: "Umbenennen", value: b.name) { [weak self] name in
            guard let self = self, !name.isEmpty,
                  let i = self.bookmarks.firstIndex(where: { $0.id == b.id }) else { return }
            self.bookmarks[i].name = name
        }
    }

    func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Öffnen und verbinden

    func open(_ b: Bookmark, in pane: PaneController) {
        if let path = b.localPath {
            pane.navigate(to: URL(fileURLWithPath: path, isDirectory: true))
            return
        }
        guard let address = b.address else { return }
        if let url = Mount.localURL(for: address, in: Mount.current()) {
            pane.navigate(to: url)
            return
        }
        guard connecting.insert(b.id).inserted else { return }
        ServerConnector.connect(b.root ?? address.share) { [weak self] outcome in
            guard let self = self else { return }
            self.connecting.remove(b.id)
            self.finishConnecting(outcome, wanted: address, in: pane)
        }
    }

    func isConnecting(_ b: Bookmark) -> Bool { return connecting.contains(b.id) }

    /// Neue Adresse verbinden und bei Erfolg merken.
    func connect(to address: RemoteAddress, password: String?, in pane: PaneController) {
        if !address.path.isEmpty, let url = Mount.localURL(for: address, in: Mount.current()) {
            add(.remote(address))
            pane.navigate(to: url)
            return
        }
        // Mehrfachklicks sollen nicht mehrere Anmeldedialoge öffnen.
        let key = address.share.text
        guard connectingAddresses.insert(key).inserted else { return }
        ServerConnector.connect(address.share, password: password) { [weak self] outcome in
            guard let self = self else { return }
            self.connectingAddresses.remove(key)
            if case .mounted(let paths) = outcome {
                if address.path.isEmpty {
                    // Freigaben wurden im Systemdialog ausgewählt: genau diese merken.
                    paths.forEach { self.remember(URL(fileURLWithPath: $0, isDirectory: true)) }
                } else {
                    self.add(.remote(address))
                }
            }
            self.finishConnecting(outcome, wanted: address, in: pane)
        }
    }

    private func finishConnecting(_ outcome: ServerConnector.Outcome, wanted: RemoteAddress, in pane: PaneController) {
        sidebar.reload()
        switch outcome {
        case .cancelled: break
        case .failed(let text): showError("„\(wanted.shortHost)“ lässt sich nicht verbinden", text)
        case .mounted(let paths):
            if !wanted.path.isEmpty, let url = Mount.localURL(for: wanted, in: Mount.current()) {
                pane.navigate(to: url)
            } else if let first = paths.first {
                // Adresse nicht wiedererkannt: unterhalb der Freigabe selbst weitergehen.
                let rest = wanted.path.dropFirst(wanted.share.path.count)
                pane.navigate(to: rest.reduce(URL(fileURLWithPath: first, isDirectory: true)) {
                    $0.appendingPathComponent($1, isDirectory: true)
                })
            }
        }
    }

    func eject(_ m: Mount) {
        let options: FileManager.UnmountOptions = m.isLocal ? [.allPartitionsAndEjectDisk, .withoutUI] : [.withoutUI]
        FileManager.default.unmountVolume(at: URL(fileURLWithPath: m.path, isDirectory: true), options: options) { error in
            DispatchQueue.main.async { [weak self] in
                self?.sidebar.reload()
                if let error = error {
                    self?.showError(m.isLocal ? "Auswerfen nicht möglich" : "Trennen nicht möglich", error.localizedDescription)
                }
            }
        }
    }

    /// Seiten, die auf einem verschwundenen Laufwerk stehen, gehen in den Benutzerordner.
    func volumeDisappeared(_ volume: URL) {
        for pane in [left, right] where pane.directory.path == volume.path || pane.directory.path.hasPrefix(volume.path + "/") {
            pane.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
        }
    }

    // MARK: Menüaktionen

    @objc func connectToServer(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Mit Server verbinden"
        alert.informativeText = "Zum Beispiel „nas“ (Freigabe dann auswählen), „nas/fotos“ oder „smb://benutzer@nas/fotos“. Nach dem Kennwort fragt macOS."
        alert.addButton(withTitle: "Verbinden")
        alert.addButton(withTitle: "Abbrechen").keyEquivalent = "\u{1b}"
        let field = NSTextField(frame: NSRect(x: 0, y: 32, width: 340, height: 24))
        field.placeholderString = "nas/fotos"
        let kind = NSPopUpButton(frame: NSRect(x: -2, y: 0, width: 344, height: 26), pullsDown: false)
        kind.addItems(withTitles: RemoteAddress.kinds.map { $0.title })
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 58))
        box.addSubview(field)
        box.addSubview(kind)
        alert.accessoryView = box
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let scheme = RemoteAddress.kinds[max(0, kind.indexOfSelectedItem)].scheme
        guard let parsed = RemoteAddress.parse(field.stringValue, defaultScheme: scheme) else {
            showError("Adresse nicht verstanden", "Möglich sind SMB, NFS, WebDAV, AFP und FTP. SFTP kann macOS nicht von sich aus einbinden.")
            return
        }
        connect(to: parsed.address, password: parsed.password, in: active)
    }

    @objc func rememberCurrentFolder(_ sender: Any?) { remember(active.folderToRemember) }

    @objc func openNumberedBookmark(_ sender: NSMenuItem) {
        let remote = bookmarks.filter { $0.address != nil }
        if sender.tag >= 0, sender.tag < remote.count { open(remote[sender.tag], in: active) }
    }

    /// Füllt das Menü "Netzwerk"; die ersten neun Freigaben bekommen ⌘1 bis ⌘9.
    func fillNetworkMenu() {
        guard let menu = networkMenu else { return }
        menu.removeAllItems()
        menu.addItem(withTitle: "Mit Server verbinden …", action: #selector(connectToServer(_:)), keyEquivalent: "k").target = self
        let keep = menu.addItem(withTitle: "Ordner in Seitenleiste merken", action: #selector(rememberCurrentFolder(_:)), keyEquivalent: "t")
        keep.keyEquivalentModifierMask = [.command, .control]
        keep.target = self
        menu.addItem(.separator())
        for (i, b) in bookmarks.filter({ $0.address != nil }).enumerated() {
            let item = menu.addItem(withTitle: b.name, action: #selector(openNumberedBookmark(_:)),
                                    keyEquivalent: i < 9 ? String(i + 1) : "")
            item.tag = i
            item.target = self
        }
    }
}
