# Doppelfinder

Einfacher nativer Dateimanager für macOS mit zwei Seiten nebeneinander (Swift/AppKit, ohne fremde Bibliotheken).

- Voraussetzung: Mac mit Apple-Chip, macOS 12 oder neuer
- Fertige App: [neueste Version](https://github.com/krichel89/Doppelfinder/releases/latest)
- Testversionen: **Actions** → neuester Lauf → **Artifacts** → `Doppelfinder`
- Selbst bauen: `bash build.sh` (braucht die Xcode Command Line Tools)

## Netzwerkfreigaben

- **⌘K** oder „Server verbinden …“: `nas`, `nas/fotos` oder `smb://benutzer@nas/fotos`. Verbundene Freigaben werden automatisch gemerkt.
- Ordner auf die Seitenleiste ziehen oder **⌃⌘T**: Ordner merken, auch Unterordner auf Servern.
- Klick in der Seitenleiste oder **⌘1** bis **⌘9**: verbinden und öffnen.
- Möglich sind SMB, NFS, WebDAV, AFP und FTP, soweit macOS sie einbinden kann.
- Kennwörter speichert Doppelfinder nicht, das übernimmt der Schlüsselbund.

## Ansicht

- **⌥⌘1** Liste, **⌥⌘2** Symbole mit Vorschau. Nach dem Start ist es immer die Liste.
- **⌘L** zuletzt besuchte Ordner, **⌘+**, **⌘-** und **⌘0** Schriftgröße.
- Einmal am Tag fragt die App bei GitHub nach einer neuen Version. Abschalten: Menü „Doppelfinder“.

## Hinweis

Veröffentlichte Versionen sind signiert und von Apple beglaubigt. Testversionen aus **Actions** sind es nicht. Dort nach dem Herunterladen einmalig:

    xattr -dr com.apple.quarantine Doppelfinder.app

## iPad

Unter `iPad/` liegt eine eigene App für iPadOS 16 und neuer, bisher nur für den Simulator. Sie teilt sich `Model.swift` und `Transfer.swift` mit der Mac-App. Projekt erzeugen: `brew install xcodegen`, dann `xcodegen --spec iPad/project.yml`.

## Veröffentlichen

Die Signatur-Geheimnisse liegen im Repo Cammello, deshalb in zwei Schritten:

1. In Cammello den Ablauf [Doppelfinder fuer den Mac signieren](https://github.com/krichel89/Cammello/actions/workflows/doppelfinder-mac.yml) starten, mit der Nummer N für Version 0.1.N.
2. Hier den Ablauf [Signierte Version veröffentlichen](https://github.com/krichel89/Doppelfinder/actions/workflows/veroeffentlichen.yml) starten, mit Laufnummer, Prüfsumme und derselben Nummer. Er legt Tag und Release an.
