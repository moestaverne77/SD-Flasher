# SD-Flasher

*A small native macOS app to write disk images to SD cards, create compressed images from SD cards and test cards for defects.*

SD-Flasher ist eine kleine Mac-App (SwiftUI) zum Beschreiben und Klonen von SD-Karten. Entwickelt für die teldoc GmbH.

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

## Lizenz

[MIT-Lizenz](LICENSE). © 2026 teldoc GmbH
