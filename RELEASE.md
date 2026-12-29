Erste Veröffentlichung: nativer Dateimanager für macOS mit zwei Seiten nebeneinander.

**Voraussetzung:** Mac mit Apple-Chip, macOS 12 oder neuer

**Funktionen**
- Kopieren (F5), Bewegen (F6) und Löschen in den Papierkorb (F8) zwischen zwei Seiten, dazu Ziehen und Ablegen
- Seitenleiste mit Netzwerkfreigaben: verbinden (⌘K), automatisch merken, mit ⌘1 bis ⌘9 öffnen (SMB, NFS, WebDAV, AFP, FTP, soweit macOS sie unterstützt)
- Übersicht mit der Leertaste, „Öffnen mit“, Laufwerke auswerfen
- Ersetzte Dateien kommen in den Papierkorb, nichts wird ungefragt überschrieben

**Installation**
1. `Doppelfinder.zip` laden, entpacken und die App in den Ordner „Programme“ legen.
2. Die App ist nicht von Apple beglaubigt. Deshalb einmalig im Terminal:

       xattr -dr com.apple.quarantine /Applications/Doppelfinder.app

**Bekannte Grenzen**
- Frühe Version, bitte zuerst mit unwichtigen Dateien ausprobieren.
- Kein Widerrufen, Ordner werden ersetzt statt zusammengeführt.
- NFS, AFP und FTP sind nicht getestet.
