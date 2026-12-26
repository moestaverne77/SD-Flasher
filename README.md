# SD-Flasher

### [⬇ SD-Flasher 1.0.2 für den Mac herunterladen](https://github.com/moestaverne77/SD-Flasher/releases/download/v1.0.2/SD-Flasher-1.0.2.zip)

Alle Versionen: [Releases](https://github.com/moestaverne77/SD-Flasher/releases) · Kurzanleitung: [docs/Hilfe.md](docs/Hilfe.md)

Gefällt dir SD-Flasher? [Spendiere gern einen Kaffee über PayPal](https://paypal.me/moestaverne) ☕️ – die App bleibt kostenlos.

*A small native macOS app to write disk images to SD cards, create compressed images from SD cards and test cards for defects.*

SD-Flasher ist eine kleine Mac-App (SwiftUI) zum Beschreiben und Klonen von SD-Karten.

## Download

Die fertige, signierte App gibt es unter [**Releases**](https://github.com/moestaverne77/SD-Flasher/releases) als `SD-Flasher-<Version>.zip` (mit `.sha256`-Prüfsumme). Eine Kurzanleitung steht in [docs/Hilfe.md](docs/Hilfe.md).

> **Achtung:** SD-Flasher schreibt direkt auf Laufwerke und löscht dabei alle Daten auf der gewählten Karte. Prüfe vor jedem Schreiben, dass die richtige Karte ausgewählt ist. Die Nutzung erfolgt auf eigene Gefahr.

## Funktionen

- **Image schreiben** – `.img`, `.iso` und gepackte Dateien (`.gz`, `.xz`, `.bz2`, `.zip`) werden beim Schreiben entpackt. Anzeige von Prozent, Restzeit und Geschwindigkeit.
- **Überprüfung** – nach dem Schreiben wird die Karte zurückgelesen und per SHA-256 mit dem Image verglichen.
- **Image erstellen** – liest eine SD-Karte und speichert sie als `.img.gz` oder `.img.xz`, mit `.sha256`-Datei.
- **Kartengröße anpassen** – ein Image einer großen Karte lässt sich für eine kleinere Karte verkleinern (MBR, ext4 als letzte Partition; benötigt `e2fsprogs`).
- **Mehrere Karten nacheinander** – dasselbe Image schnell auf eine Serie von Karten schreiben.
- **Erweitert** – Dateisystem nach dem Schreiben auf die Kartengröße erweitern (experimentell), SSH aktivieren, eigene Dateien auf die Boot-Partition kopieren.
- **Karte testen** – schreibt ein Testmuster auf die ganze Karte, liest es zurück und erkennt defekte oder gefälschte Karten.
- Der Mac schläft während einer Aktion nicht ein; alle Aktionen werden protokolliert.

Die App enthält eine eingebaute Hilfe (Menü *Hilfe*, ⌘?).

## Voraussetzungen

- macOS (Standard-Mindestversion **27.0**, einstellbar beim Bauen, siehe unten), Xcode oder die Command Line Tools
- Zugriff auf SD-Karten: dein Passwort (die App fragt in einem eigenen Dialog) und **Voller Festplattenzugriff** für die App unter *Systemeinstellungen → Datenschutz & Sicherheit*
- Optional, über Homebrew: `brew install e2fsprogs pigz xz` – für Verkleinern/Erweitern, schnelleres Komprimieren und `.xz`. Die App kann das aus der Hilfe heraus selbst anstoßen.

## Bauen

```sh
./build.sh
```

Das erzeugt `SDFlasher.app` und signiert sie „ad hoc“. Eine so signierte App läuft nur auf dem eigenen Mac, und macOS vergisst die Freigabe „Voller Festplattenzugriff“ nach jedem Neubau.

Optionen (Umgebungsvariablen): `MIN_MACOS=14.0` ändert die Mindestversion, `SIGN_IDENTITY="…"` signiert mit einem Zertifikat, `NO_OPEN=1` startet die App nicht.

## Signieren und Notarisieren

Für die Weitergabe braucht die App eine Signatur mit einem Zertifikat **„Developer ID Application“** (Apple Developer Program) und eine Notarisierung durch Apple.

1. Zertifikat im Schlüsselbund prüfen:
   ```sh
   security find-identity -v -p codesigning
   ```
   Gesucht ist eine Zeile `Developer ID Application: … (TEAMID)`.
2. Notarisierungs-Zugang einmalig ablegen (ein app-spezifisches Passwort von appleid.apple.com verwenden):
   ```sh
   xcrun notarytool store-credentials "sdflasher-notary" --apple-id <Apple-ID> --team-id <TEAMID>
   ```
3. Bauen, signieren, notarisieren und packen:
   ```sh
   SIGN_IDENTITY="Developer ID Application: Firma (TEAMID)" NOTARY_PROFILE=sdflasher-notary ./release.sh
   ```
   Ergebnis ist `SD-Flasher-<Version>.zip` mit Prüfsumme, bereit für ein GitHub-Release.

Mit einer festen Signatur muss „Voller Festplattenzugriff“ nur einmal erteilt werden.

## Automatischer Release-Build (GitHub Actions)

Statt `release.sh` von Hand auszuführen, kann GitHub die App bei jedem Versions-Tag selbst bauen, signieren, notarisieren und als Release veröffentlichen (Datei `.github/workflows/release.yml`).

**Einmalig einrichten**

1. In der Schlüsselbundverwaltung das Zertifikat „Developer ID Application“ **samt privatem Schlüssel** als `.p12`-Datei exportieren (mit einem Passwort).
2. Die Datei in Base64 umwandeln und in die Zwischenablage legen:
   ```sh
   base64 -i zertifikat.p12 | pbcopy
   ```
3. Auf GitHub unter *Settings → Secrets and variables → Actions → New repository secret* diese fünf Secrets anlegen:

   | Secret | Inhalt |
   | --- | --- |
   | `MACOS_CERT_P12` | Zwischenablage aus Schritt 2 |
   | `MACOS_CERT_PASSWORD` | Passwort der `.p12`-Datei |
   | `APPLE_ID` | Apple-ID für die Notarisierung |
   | `APPLE_TEAM_ID` | Team-ID (steht im Zertifikatsnamen in Klammern) |
   | `APPLE_APP_PASSWORD` | App-spezifisches Passwort von appleid.apple.com |

**Ein Release veröffentlichen**

1. In `Info.plist` die Version (`CFBundleShortVersionString`) erhöhen und committen.
2. Tag setzen und hochladen – er muss zur Version passen (`v` + Version):
   ```sh
   git tag v1.0 && git push origin v1.0
   ```
3. Nach einigen Minuten erscheint das Release mit `SD-Flasher-<Version>.zip` unter *Releases*. Den Fortschritt siehst du im Reiter *Actions*.

Fehlen die Secrets, baut der Workflow nur eine unsignierte Testversion und markiert das Release als Vorabversion. Läuft der Build auf dem Standard-Server nicht (SDK zu alt), kann in den Repository-Variablen `RUNNER_LABEL` (zum Beispiel `macos-26`) gesetzt werden.

## Aufbau

| Datei | Inhalt |
| --- | --- |
| `Sources/App.swift` | Fenster, Oberfläche |
| `Sources/Model.swift` | Ablauf: Schreiben, Klonen, Verkleinern, Kartentest |
| `Sources/Support.swift` | Einstellungen, Protokoll, Archivformate |
| `Sources/Help.swift` | Hilfe-Fenster, Werkzeug-Installation |
| `Icon/` | App-Icon (Skript `make_icon.py` erzeugt die Bilder) |

## Stand

Die App ist in aktiver Entwicklung und noch nicht auf allen Systemen getestet. Als experimentell gelten das Erweitern des Dateisystems nach dem Schreiben und das Kopieren von Dateien auf die Boot-Partition. Fehler gern als Issue melden, am besten mit dem Protokoll (*Hilfe → Protokoll im Finder zeigen*).

## Datenschutz

SD-Flasher sendet keine eigenen Daten. Einzige Netzwerkverbindung der App ist die Updatesuche: Sie ruft die öffentliche Release-Seite auf GitHub ab (GitHub sieht dabei die IP-Adresse). Du kannst sie in den Einstellungen abschalten. Lokal speichert die App nur Einstellungen und ein Protokoll unter `~/Library/Logs/SD-Flasher`.

## Unterstützen

SD-Flasher ist kostenlos, der Quellcode ist einsehbar. Wenn es dir gefällt, spendiere gern einen Kaffee über [PayPal](https://paypal.me/moestaverne) – in der App unter *Hilfe › SD-Flasher unterstützen* und über den Sponsor-Button oben im Repository.

## Lizenz

[MIT-Lizenz mit Commons Clause](LICENSE): Du darfst den Code ansehen, nutzen, ändern und weitergeben, aber SD-Flasher oder ein im Wesentlichen darauf beruhendes Produkt nicht verkaufen. Bis zum 26.12.2026 veröffentlichte Versionen stehen weiterhin unter der reinen MIT-Lizenz.

*License: MIT with Commons Clause. You may view, use, modify and share the code, but you may not sell SD-Flasher or a product substantially based on it.*

© 2026 Moritz Hertel
