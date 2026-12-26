import SwiftUI

// MARK: Zusatzwerkzeuge (Homebrew + e2fsprogs)

/// Erkennt Homebrew und e2fsprogs und kann die Installation im Terminal anstoßen.
@MainActor
final class Tools: ObservableObject {
    static let shared = Tools()
    static let brewInstallCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#

    @Published var brewPath: String?
    @Published var e2fsOK = false
    @Published var pigzOK = false
    @Published var xzOK = false
    @Published var installerStarted = false
    @Published var installFailed = false

    init() { refresh() }

    func refresh() {
        brewPath = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
        e2fsOK = ShrinkOps.tool("e2fsck") != nil && ShrinkOps.tool("resize2fs") != nil
        pigzOK = ShrinkOps.bin("pigz") != nil
        xzOK = ShrinkOps.bin("xz") != nil
        if e2fsOK && pigzOK && xzOK { installerStarted = false; installFailed = false }
    }

    /// Schreibt ein kleines Installationsskript und öffnet es im Terminal. Dort sieht der Benutzer den Fortschritt
    /// und kann sein Passwort eingeben (Homebrew braucht das). Klappt etwas nicht, wird `installFailed` gesetzt.
    func install() {
        installFailed = false
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sdflasher-install-\(UUID().uuidString)")
        let file = dir.appendingPathComponent("SD-Flasher Werkzeuge installieren.command")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Self.script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        } catch { installFailed = true; return }
        if NSWorkspace.shared.open(file) { installerStarted = true } else { installFailed = true }
    }

    static let script = """
    #!/bin/bash
    clear
    echo "SD-Flasher · Zusatzwerkzeuge installieren"
    echo "========================================="
    echo
    find_brew() {
      BREW=""
      for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -x "$b" ]; then BREW="$b"; break; fi
      done
    }
    find_brew
    if [ -z "$BREW" ]; then
      echo "Homebrew ist nicht installiert und wird jetzt installiert."
      echo "Du wirst nach deinem Mac-Passwort gefragt (die Eingabe bleibt unsichtbar)."
      echo
      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
      find_brew
    fi
    if [ -z "$BREW" ]; then
      echo
      echo "Homebrew konnte nicht installiert werden."
      echo "Bitte folge der Anleitung in der SD-Flasher-Hilfe (Menü Hilfe)."
      read -n 1 -s -r -p "Taste drücken zum Schließen …"
      exit 1
    fi
    eval "$("$BREW" shellenv)"
    echo
    echo "e2fsprogs, pigz und xz werden installiert …"
    brew install e2fsprogs pigz xz
    echo
    if [ -x "$(brew --prefix e2fsprogs 2>/dev/null)/sbin/resize2fs" ]; then
      echo "Fertig. Du kannst dieses Fenster schließen und zu SD-Flasher zurückkehren."
    else
      echo "Die Installation von e2fsprogs ist fehlgeschlagen."
      echo "Bitte folge der Anleitung in der SD-Flasher-Hilfe (Menü Hilfe)."
    fi
    read -n 1 -s -r -p "Taste drücken zum Schließen …"
    """
}

extension View {
    /// Aktualisiert den Werkzeug-Status, wenn die App wieder aktiv wird und während eine Installation läuft.
    func watchTools() -> some View {
        self
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Tools.shared.refresh()
            }
            .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
                if Tools.shared.installerStarted { Tools.shared.refresh() }
            }
    }
}

/// Kurze Anleitung zum manuellen Installieren – erscheint, wenn die automatische Installation nicht klappt.
struct ToolsInstructions: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("So installierst du die Werkzeuge selbst:").font(.system(size: 13, weight: .semibold))
            step("1", "Öffne das Programm „Terminal“ (Programme → Dienstprogramme).")
            step("2", "Falls Homebrew fehlt: Füge diesen Befehl ein und bestätige mit Return. Folge den Anweisungen; am Ende zeigt Homebrew unter „Next steps“ noch Befehle, die du ebenfalls einfügen musst.")
            code(Tools.brewInstallCommand)
            step("3", "Installiere dann die Werkzeuge:")
            code("brew install e2fsprogs pigz xz")
            step("4", "Wechsle zurück zu SD-Flasher. Der Status aktualisiert sich automatisch.")
        }
        .font(.callout)
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(n).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func code(_ c: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(c).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Kopieren") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(c, forType: .string)
            }
            .buttonStyle(.link).font(.caption)
        }
        .padding(10)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.leading, 22)
    }
}

// MARK: Hilfe-Fenster

struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("SD-Flasher Hilfe") { openWindow(id: "help") }
                .keyboardShortcut("?", modifiers: .command)
            Divider()
            Button("Protokoll im Finder zeigen") { AppLog.reveal() }
        }
    }
}

struct HelpView: View {
    @ObservedObject private var tools = Tools.shared
    @State private var showManual = false

    private struct Topic: Identifiable {
        let id = UUID()
        let icon: String, title: String, text: String
    }

    private let topics: [Topic] = [
        Topic(icon: "sdcard.fill", title: "Image auf SD-Karte schreiben",
              text: "Wähle ein Image per Klick oder ziehe es ins Fenster. Möglich sind .img, .iso und gepackte Dateien (.gz, .xz, .bz2, .zip mit einem Image darin); gepackte Dateien werden beim Schreiben automatisch entpackt. Wähle dann die SD-Karte als Ziel und klicke auf „Image schreiben“. Vorher fragt SD-Flasher, ob die Karte gelöscht werden darf, und danach nach deinem Passwort. Während des Schreibens siehst du Prozent, Restzeit und Geschwindigkeit. Neu eingesteckte Karten erkennt SD-Flasher selbst. Der Mac schläft währenddessen nicht ein."),
        Topic(icon: "list.number", title: "Mehrere Karten nacheinander",
              text: "Nach dem Schreiben zeigt SD-Flasher „Nächste Karte beschreiben“. Das Image bleibt gewählt: Du steckst die nächste Karte ein, SD-Flasher erkennt sie, und du klickst nur noch auf „Image schreiben“. Die Anzeige zählt mit, die wievielte Karte mit diesem Image fertig ist. Mehrere Karten gleichzeitig beschreibt SD-Flasher nicht."),
        Topic(icon: "info.circle", title: "Tipp zur Kartengröße und Analyse",
              text: "Sobald ein Image gewählt ist, zeigt SD-Flasher, wie groß es entpackt ist und welche Kartengröße mindestens nötig ist. Dazu liest es die Partitionen und zeigt, wie viel davon wirklich belegt ist. Bei gepackten Dateien dauert die Ermittlung ein bis zwei Minuten. Ist die Karte kleiner als das Image, warnt SD-Flasher."),
        Topic(icon: "checkmark.shield", title: "Überprüfung und Prüfsumme",
              text: "Ist „Nach dem Schreiben überprüfen“ an, liest SD-Flasher die Karte zurück und vergleicht sie mit dem Image (SHA-256). Das dauert etwa so lange wie das Schreiben. Du kannst es abbrechen; das Image ist dann trotzdem geschrieben, nur nicht überprüft. Die Prüfsumme zeigt SD-Flasher am Ende zum Kopieren an."),
        Topic(icon: "slider.horizontal.3", title: "Erweiterte Optionen beim Schreiben",
              text: "Unter „Erweitert“ kannst du nach dem Schreiben das Dateisystem der letzten Partition auf die Kartengröße erweitern (nur wenn die Karte merklich größer ist als das Image; experimentell; braucht e2fsprogs). Außerdem kannst du SSH aktivieren (legt die Datei „ssh“ auf die Boot-Partition) und eigene Dateien auf die Boot-Partition kopieren, zum Beispiel eine Konfiguration. Hostname und WLAN setzen Raspberry-Pi-Systeme je nach Version unterschiedlich; dafür kopierst du die passende Datei deines Systems mit. Klappt etwas davon nicht, zeigt SD-Flasher am Ende einen orangefarbenen Hinweis."),
        Topic(icon: "doc.zipper", title: "Image von SD-Karte erstellen",
              text: "Wähle oben das linke Symbol und die Karte als Quelle. SD-Flasher liest die Karte in ein Zwischenabbild auf deinem Mac; dafür braucht es bis zu so viel freien Speicher, wie die Karte groß ist. Danach analysiert es die Karte und fragt, für welche Kartengröße das Image passen soll (siehe unten). Du speicherst es als .img.gz oder .img.xz, je nach Einstellung. Daneben legt SD-Flasher eine Prüfsummen-Datei (.sha256) ab, die du mit „shasum -a 256 -c“ prüfen kannst. Die Karte selbst wird nicht verändert."),
        Topic(icon: "arrow.down.right.and.arrow.up.left", title: "Kartengröße anpassen (verkleinern)",
              text: "Stammt ein Image von einer 32-GB-Karte, ist aber nur zum Teil belegt, kannst du es für eine kleinere Karte anpassen, zum Beispiel 16 GB. Beim Erstellen fragt SD-Flasher danach automatisch; bei einem vorhandenen Image erscheint unter dem Image-Feld „Image für kleinere Karte anpassen …“. Das geht bei Images mit klassischer Partitionstabelle (MBR) und ext4 als letzter Partition, wie bei Raspberry Pi üblich. Das Dateisystem der letzten Partition wird verkleinert; das Original bleibt unverändert. Das Ergebnis füllt die gewählte Karte; auf einer größeren Karte kannst du es beim Schreiben unter „Erweitert“ wieder erweitern. Du brauchst dafür die Zusatzwerkzeuge unten und kurzzeitig freien Speicher auf dem Mac. Es läuft in vier Schritten; die Schritte „Prüfen“ und „Verkleinern“ haben keine Prozentanzeige und können einige Minuten dauern."),
        Topic(icon: "checkmark.shield", title: "Karte testen",
              text: "Das dritte Symbol oben testet eine Karte: SD-Flasher schreibt ein Testmuster auf die ganze Karte, liest es zurück und vergleicht. So erkennt es defekte Karten und solche, die mehr Speicher vortäuschen, als sie haben. Bei einem Fehler zeigt es die Stelle und schätzt die verlässlich nutzbare Größe. Der Test löscht alle Daten und dauert bei großen Karten länger als eine halbe Stunde. Danach ist die Karte leer; schreibe ein Image darauf, bevor du sie benutzt."),
        Topic(icon: "speedometer", title: "Geschwindigkeit und Kartenklasse",
              text: "Nach dem Schreiben, Erstellen und im Kartentest zeigt SD-Flasher die gemessene Durchschnittsgeschwindigkeit (Schreiben und Lesen) und ordnet sie in die Klassen ein: Class 2/4/6/10, U1/U3 und V6 bis V90. Diese Klassen versprechen eine Mindest-Schreibgeschwindigkeit. Welche Klasse die Karte laut Hersteller hat, kann SD-Flasher nicht zuverlässig auslesen; wähle sie unter „Auf der Karte steht“ aus, dann vergleicht SD-Flasher sie mit dem Messwert. Der Wert hängt von deinem Mac und Kartenleser ab und ist eher eine Untergrenze; beim Image-Schreiben bremst auch das Entpacken. Am genauesten misst der Kartentest. Die Klassen A1/A2 betreffen zufällige Zugriffe und lassen sich so nicht messen."),
        Topic(icon: "arrow.triangle.2.circlepath", title: "Updates",
              text: "SD-Flasher sucht beim Start (höchstens alle 12 Stunden) auf GitHub nach einer neueren Version und bietet sie zum Herunterladen an; installiert wird nichts automatisch. Du kannst jederzeit über SD-Flasher → „Nach Updates suchen …“ prüfen. Den Hinweis erhältst du erst, wenn die App gerade nichts schreibt oder liest, und du kannst eine Version überspringen. Abschalten lässt sich die automatische Suche in den Einstellungen. Dabei sieht GitHub deine IP-Adresse; sonst wird nichts übertragen."),
        Topic(icon: "gearshape", title: "Einstellungen und Protokoll",
              text: "Unter SD-Flasher → Einstellungen (⌘,) stellst du ein, ob der Mac während einer Aktion wach bleibt, ob die Karte nach dem Schreiben ausgeworfen wird, in welchem Format Images gespeichert werden (gzip oder xz), ob parallel komprimiert wird und ob eine Prüfsummen-Datei angelegt wird. Alle Aktionen landen in einem Protokoll; du öffnest es über Hilfe → Protokoll im Finder zeigen. Diese Hilfe öffnest du mit ⌘?."),
        Topic(icon: "lock.shield", title: "Berechtigungen",
              text: "Für den Zugriff auf SD-Karten verlangt macOS zwei Dinge: dein Passwort (SD-Flasher fragt in einem eigenen Dialog) und „Voller Festplattenzugriff“ für die App unter Systemeinstellungen → Datenschutz & Sicherheit. Erscheint „Operation not permitted“, fehlt Letzteres. Nach dem Aktivieren die App beenden und neu starten."),
        Topic(icon: "questionmark.circle", title: "Wenn etwas nicht klappt",
              text: "Karte fehlt in der Liste: neu einstecken, SD-Flasher aktualisiert die Liste von selbst; sonst auf ↻ klicken. Eine .xz-Datei lässt sich nicht öffnen: xz unter „Zusatzwerkzeuge“ installieren. Keine Verkleinern-Option: Das Image braucht MBR und ext4 als letzte Partition, und die Werkzeuge müssen installiert sein. Zu wenig Speicher beim Erstellen oder Verkleinern: Platz auf dem Mac freigeben. Abbrechen ist jederzeit möglich; angefangene Dateien werden dabei gelöscht. Bei anderen Fehlern hilft das Protokoll."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("SD-Flasher Hilfe")
                    .font(.system(size: 26, weight: .bold)).tracking(-0.4)
                Text("SD-Flasher schreibt Images auf SD-Karten, erstellt Images von SD-Karten und testet Karten. Die drei Symbole oben im Fenster wechseln zwischen Image erstellen, Image schreiben und Karte testen; ein Hinweistext erscheint, wenn du mit der Maus darüber fährst.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                ForEach(topics) { t in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: t.icon).font(.system(size: 18)).foregroundStyle(Color.accentColor).frame(width: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.title).font(.system(size: 14, weight: .semibold))
                            Text(t.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
                }

                toolsCard
                supportCard
            }
            .padding(28)
        }
        .frame(width: 560, height: 640)
        .background(VisualEffect().ignoresSafeArea())
        .onAppear { tools.refresh() }
        .watchTools()
    }

    private var supportCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "heart").font(.system(size: 18)).foregroundStyle(Color.accentColor).frame(width: 26)
            VStack(alignment: .leading, spacing: 8) {
                Text("SD-Flasher unterstützen").font(.system(size: 14, weight: .semibold))
                Text("SD-Flasher ist kostenlos, der Quellcode ist einsehbar. Wenn es dir gefällt, freue ich mich über einen Kaffee.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Per PayPal unterstützen") { NSWorkspace.shared.open(URL(string: "https://paypal.me/moestaverne")!) }
                    .buttonStyle(PressStyle())
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var toolsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "wrench.and.screwdriver").font(.system(size: 18)).foregroundStyle(Color.accentColor).frame(width: 26)
                Text("Zusatzwerkzeuge").font(.system(size: 14, weight: .semibold))
            }
            Text("Nur für das Verkleinern und Erweitern, schnelleres Komprimieren und .xz-Dateien nötig. Alles andere funktioniert ohne.")
                .font(.callout).foregroundStyle(.secondary)

            statusRow("Homebrew", ok: tools.brewPath != nil)
            statusRow("e2fsprogs (Verkleinern, Erweitern)", ok: tools.e2fsOK)
            statusRow("pigz (schnelleres Komprimieren, optional)", ok: tools.pigzOK)
            statusRow("xz (.xz-Dateien lesen und schreiben, optional)", ok: tools.xzOK)

            if tools.e2fsOK && tools.pigzOK && tools.xzOK {
                Text("Alles bereit.").font(.callout).foregroundStyle(.green)
            } else {
                Button(tools.installerStarted ? "Installation läuft im Terminal …" : "Automatisch installieren") { tools.install() }
                    .buttonStyle(PressStyle(prominent: true)).disabled(tools.installerStarted)
                if tools.installerStarted {
                    Text("Folge den Anweisungen im Terminal-Fenster. Sobald die Installation fertig ist, zeigt dieser Status „bereit“.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if tools.installFailed {
                    Text("Die automatische Installation konnte nicht gestartet werden. Bitte installiere die Werkzeuge selbst:")
                        .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup("Manuell installieren", isExpanded: Binding(get: { showManual || tools.installFailed }, set: { showManual = $0 })) {
                    ToolsInstructions().padding(.top, 6)
                }
                .font(.system(size: 13))
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func statusRow(_ name: String, ok: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? Color.green : .secondary)
            Text(name).font(.callout)
            Text(ok ? "installiert" : "nicht gefunden").font(.callout).foregroundStyle(.secondary)
        }
    }
}
