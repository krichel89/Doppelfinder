// Prüft die Dateioperationen ohne Oberfläche. Aufruf: siehe test.sh
// Argument 1: Arbeitsordner, Argument 2: Ordner auf einem zweiten Laufwerk
import Foundation

let fm = FileManager.default
let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let other = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
var failures = 0

func check(_ ok: Bool, _ name: String) {
    print((ok ? "ok      " : "FEHLER  ") + name)
    if !ok { failures += 1 }
}
func dir(_ name: String, in parent: URL = base) -> URL {
    let u = parent.appendingPathComponent(name, isDirectory: true)
    try! fm.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}
@discardableResult
func file(_ name: String, _ text: String, in parent: URL) -> URL {
    let u = parent.appendingPathComponent(name)
    try! text.write(to: u, atomically: true, encoding: .utf8)
    return u
}
func text(_ u: URL) -> String? { return try? String(contentsOf: u, encoding: .utf8) }
func leftovers(_ u: URL) -> Bool {
    return try! fm.contentsOfDirectory(atPath: u.path).contains { $0.hasPrefix(".doppelfinder-") }
}
func transfer(_ s: URL, _ t: URL, replace: Bool = false, move: Bool) -> TransferResult {
    return TransferJob(items: [TransferItem(source: s, target: t, replace: replace)], move: move).run()
}

let a = dir("a"), b = dir("b"), x = dir("x", in: other)
check(!Files.sameVolume(a, x), "zweites Laufwerk erkannt")

// Kopieren
let f = file("bild.txt", "neu", in: a)
let old = Date(timeIntervalSince1970: 1_000_000_000)
try! fm.setAttributes([.modificationDate: old], ofItemAtPath: f.path)
var r = transfer(f, b.appendingPathComponent("bild.txt"), move: false)
check(r.errors.isEmpty && text(b.appendingPathComponent("bild.txt")) == "neu" && text(f) == "neu", "kopieren")
let date = try! fm.attributesOfItem(atPath: b.appendingPathComponent("bild.txt").path)[.modificationDate] as! Date
check(date == old, "Änderungsdatum bleibt erhalten")

// Ohne Ersetzen darf nichts überschrieben werden
let c = file("bild.txt", "alt", in: dir("c"))
r = transfer(f, c, move: false)
check(!r.errors.isEmpty && text(c) == "alt", "kopieren überschreibt nie ungefragt")
r = transfer(f, c, move: true)
check(!r.errors.isEmpty && text(c) == "alt" && text(f) == "neu", "bewegen überschreibt nie ungefragt")
check(!leftovers(c.deletingLastPathComponent()), "keine Reste nach Fehler")

// Ersetzen
r = transfer(f, c, replace: true, move: false)
print("        ", r.errors)
check(r.errors.isEmpty && text(c) == "neu", "ersetzen")
let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
if let names = try? fm.contentsOfDirectory(atPath: trash.path) {
    check(names.contains { text(trash.appendingPathComponent($0)) == "alt" }, "Ersetztes liegt im Papierkorb")
} else { print("ohne    Papierkorb nicht lesbar, nicht geprüft") }

// Ordner auf anderes Laufwerk bewegen
let d = dir("ordner", in: a)
for i in 0..<50 { file("\(i).txt", "\(i)", in: d) }
try! fm.createSymbolicLink(at: d.appendingPathComponent("link"), withDestinationURL: f)
let moved = x.appendingPathComponent("ordner")
r = transfer(d, moved, move: true)
check(r.errors.isEmpty && !Files.exists(d) && (0..<50).allSatisfy { text(moved.appendingPathComponent("\($0).txt")) == "\($0)" },
      "Ordner auf anderes Laufwerk bewegen")
check((try? fm.destinationOfSymbolicLink(atPath: moved.appendingPathComponent("link").path)) != nil && text(f) == "neu",
      "Link bleibt Link, Ziel unberührt")

// Abbrechen
let e = dir("abbruch", in: a)
for i in 0..<200 { file("\(i).txt", "\(i)", in: e) }
let stopTarget = x.appendingPathComponent("abbruch")
let job = TransferJob(items: [TransferItem(source: e, target: stopTarget, replace: false)], move: true)
job.onProgress = { _, _, _ in job.cancel() }
r = job.run()
check(r.cancelled && !Files.exists(stopTarget) && !leftovers(x)
      && (try! fm.contentsOfDirectory(atPath: e.path)).count == 200, "Abbruch lässt Original vollständig und keine Reste")

// Vergleich vor dem Löschen des Originals
let v1 = dir("vergleich1"), v2 = dir("vergleich2")
for v in [v1, v2] { file("x.txt", "gleich", in: v); file("y.txt", "auch", in: dir("unter", in: v)) }
check(Files.isCompleteCopy(of: v1, at: v2), "vollständige Kopie erkannt")
file(".DS_Store", "egal", in: v1)
check(Files.isCompleteCopy(of: v1, at: v2), "Metadaten von macOS stören nicht")
file("y.txt", "auch mehr", in: v1.appendingPathComponent("unter"))
check(!Files.isCompleteCopy(of: v1, at: v2), "geänderte Datei erkannt")
file("y.txt", "auch", in: v1.appendingPathComponent("unter"))
file("neu.txt", "dazu", in: v1)
check(!Files.isCompleteCopy(of: v1, at: v2), "nachträglich hinzugekommene Datei erkannt")

// Reihenfolge
let mixed = dir("sortiert")
for n in ["b10.txt", "B2.txt", "a.txt"] { file(n, String(repeating: "x", count: n.count), in: mixed) }
_ = dir("zz", in: mixed)
func names(_ o: SortOrder) -> [String] { return try! Files.list(mixed, showHidden: false, order: o).entries.map { $0.url.lastPathComponent } }
check(names(SortOrder()) == ["zz", "a.txt", "B2.txt", "b10.txt"], "Ordner oben, Zahlen natürlich sortiert")
check(names(SortOrder(key: "size", ascending: false)) == ["zz", "b10.txt", "B2.txt", "a.txt"], "nach Größe absteigend")

// Laufwerk selbst nicht bewegen
r = transfer(other, base.appendingPathComponent("volume"), move: true)
check(!r.errors.isEmpty && Files.exists(x), "Laufwerk lässt sich nicht bewegen")

// Hilfsfunktionen
let inner = dir("a/tief/tiefer")
check(Files.isInside(inner, a) && Files.isInside(a, a) && !Files.isInside(b, a), "Ordner in sich selbst erkannt")
check(Files.freeName(for: f, isFolder: false, taken: []).lastPathComponent == "bild Kopie.txt", "freier Name Datei")
check(Files.freeName(for: dir("v1.2"), isFolder: true, taken: []).lastPathComponent == "v1.2 Kopie", "freier Name Ordner")
if let n = try? Files.rename(f, to: "Bild.txt") {
    check(try! fm.contentsOfDirectory(atPath: a.path).contains("Bild.txt") && text(n) == "neu", "nur Groß-/Kleinschreibung umbenennen")
} else { check(false, "nur Groß-/Kleinschreibung umbenennen") }
file("belegt.txt", "belegt", in: a)
check((try? Files.rename(a.appendingPathComponent("belegt.txt"), to: "bild.TXT")) == nil
      && text(a.appendingPathComponent("Bild.txt")) == "neu", "umbenennen überschreibt nichts")

// Updateprüfung
check(Updates.isNewer("0.1.10", than: "0.1.9") && Updates.isNewer("v0.2", than: "0.1.99"), "neuere Version erkannt")
check(!Updates.isNewer("0.1.16", than: "0.1.16") && !Updates.isNewer("0.1.9", than: "0.1.10")
      && !Updates.isNewer("kaputt", than: "0.1") && !Updates.isNewer("0.1.x", than: "0.1.1"), "gleiche, ältere und ungültige Version")
var answer: String??
Updates.latest { answer = .some($0) }
let limit = Date().addingTimeInterval(20)
while answer == nil, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
if let found = answer ?? nil {
    check(Updates.isNewer(found, than: "0.1.14"), "neueste Version bei GitHub: \(found)")
} else { print("ohne    GitHub nicht erreichbar, nicht geprüft") }

// Netzwerkadressen
func parsed(_ s: String, _ scheme: String = "smb") -> String? { return RemoteAddress.parse(s, defaultScheme: scheme)?.address.text }
check(parsed("nas/fotos") == "smb://nas/fotos", "Adresse: kurz")
check(parsed("\\\\nas\\Meine Fotos") == "smb://nas/Meine%20Fotos", "Adresse: Windows-Schreibweise")
check(parsed("SMB://nas:445/a%20b/c") == "smb://nas/a%20b/c", "Adresse: kodiert, Standardport")
check(parsed("nas:/export/fotos", "nfs") == "nfs://nas/export/fotos", "Adresse: NFS")
check(parsed("davs://wolke.example:8443/dav") == "https://wolke.example:8443/dav", "Adresse: WebDAV")
check(parsed("sftp://nas/x") == nil && parsed("") == nil && parsed("nas/../x") == nil, "Adresse: Ungültiges abgelehnt")
let secret = RemoteAddress.parse("smb://harald:ge%40heim@nas/fotos", defaultScheme: "smb")!
check(secret.password == "ge@heim" && secret.address.user == "harald", "Adresse: Kennwort gelesen")
let stored = String(decoding: try! JSONEncoder().encode(Bookmark.remote(secret.address)), as: UTF8.self)
check(!stored.contains("heim"), "Kennwort wird nicht gespeichert")

let mounts = [Mount(path: "/", isLocal: true, remote: nil),
              Mount(path: "/Volumes/Fotos", isLocal: false,
                    remote: Mount.address(source: "//harald@NAS._smb._tcp.local/Fotos", type: "smbfs", path: "/Volumes/Fotos"))]
func local(_ s: String) -> String? {
    return Mount.localURL(for: RemoteAddress.parse(s, defaultScheme: "smb")!.address, in: mounts)?.path
}
check(local("nas/fotos/2026/März") == "/Volumes/Fotos/2026/März", "verbundene Freigabe wiedererkannt")
check(local("nas.local/fotos") == "/Volumes/Fotos", "Rechnername mit .local")
check(local("nas/fotos2") == nil && local("anderer/fotos") == nil && local("smb://eva@nas/fotos") == nil,
      "fremde Freigabe, Rechner, Benutzer unterschieden")
let mark = Bookmark.forFolder(URL(fileURLWithPath: "/Volumes/Fotos/2026/Cannes"), in: mounts)
check(mark?.address?.path == ["Fotos", "2026", "Cannes"] && mark?.root?.path == ["Fotos"], "Unterordner auf Server merken")
check(Mount.current().contains { $0.path == "/" && $0.isLocal }, "Laufwerke lesen")

// Echte Server, nur wenn über TESTSERVER_… angegeben. Bei http wartet macOS auf einen
// Warndialog, das Laufwerk ist dann aber schon da.
for (name, value) in ProcessInfo.processInfo.environment.sorted(by: { $0.key < $1.key }) where name.hasPrefix("TESTSERVER_") {
    guard let p = RemoteAddress.parse(value, defaultScheme: "smb") else { check(false, name); continue }
    var outcome: ServerConnector.Outcome?
    ServerConnector.connect(p.address.share, password: p.password, allowUI: false) { outcome = $0 }
    let end = Date().addingTimeInterval(20)
    while outcome == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let now = Mount.current()
    print("         \(name): \(outcome.map { "\($0)" } ?? "keine Antwort")", now.compactMap { $0.remote?.text })
    let found = Mount.localURL(for: p.address, in: now)
    check(found.flatMap { text($0.appendingPathComponent("probe.txt")) } == "vom Server\n", "\(name): verbunden, wiedererkannt, Datei gelesen")
}

print(failures == 0 ? "Alle Prüfungen bestanden" : "\(failures) Prüfungen fehlgeschlagen")
exit(failures == 0 ? 0 : 1)