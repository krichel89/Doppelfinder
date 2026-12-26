# Doppelfinder

Einfacher nativer Dateimanager für macOS mit zwei Seiten nebeneinander (Swift/AppKit, ohne fremde Bibliotheken).

- Voraussetzung: Mac mit Apple-Chip, macOS 12 oder neuer
- Fertige App: **Actions** → neuester Lauf → **Artifacts** → `Doppelfinder`
- Selbst bauen: `bash build.sh` (braucht die Xcode Command Line Tools)

Die App ist nicht von Apple beglaubigt. Nach dem Herunterladen einmalig:

    xattr -dr com.apple.quarantine Doppelfinder.app
