# SD-Flasher – Kurzanleitung

SD-Flasher schreibt Images auf SD-Karten, erstellt komprimierte Images von SD-Karten und testet Karten auf Defekte. Diese Anleitung ist die Kurzfassung; die ausführliche Hilfe steckt in der App (Menü **Hilfe**, ⌘?).

> **Achtung:** Beim Schreiben und beim Kartentest werden **alle Daten auf der gewählten Karte gelöscht**. Prüfe vor dem Start, dass die richtige Karte ausgewählt ist.

## Installieren

1. Lade unter [Releases](https://github.com/moestaverne77/SD-Flasher/releases) die Datei `SD-Flasher-<Version>.zip` herunter.
2. Entpacke sie und ziehe **SD-Flasher** in den Ordner *Programme*.
3. Starte die App per Doppelklick.

## Erster Start: Berechtigungen

macOS schützt Laufwerke. SD-Flasher braucht deshalb zwei Dinge:

- **Dein Passwort.** Die App fragt in einem eigenen Dialog, sobald es auf eine Karte zugreift.
- **Voller Festplattenzugriff.** Öffne *Systemeinstellungen → Datenschutz & Sicherheit → Voller Festplattenzugriff*, schalte **SD-Flasher** ein und starte die App danach neu.

Erscheint später die Meldung „Operation not permitted“, fehlt der Festplattenzugriff.

## Image auf eine Karte schreiben

1. Oben das mittlere Symbol wählen (**Image schreiben**).
2. Image auswählen oder ins Fenster ziehen. Möglich sind `.img`, `.iso`, `.gz`, `.xz`, `.bz2` und `.zip`.
3. Die Karte als Ziel wählen. Der Tipp unter dem Image zeigt, welche Kartengröße mindestens nötig ist.
4. **Image schreiben** klicken und das Löschen bestätigen.
5. Warten. Du siehst Prozent, Restzeit und Geschwindigkeit. Am Ende wird die Karte (auf Wunsch) überprüft und ausgeworfen.

Mit **Nächste Karte beschreiben** schreibst du dasselbe Image auf die nächste Karte.

## Image von einer Karte erstellen

1. Oben das linke Symbol wählen (**Image erstellen**).
2. Die Karte als Quelle wählen und **Image erstellen und speichern** klicken.
3. SD-Flasher liest die Karte und fragt, für welche **Kartengröße** das Image passen soll (zum Beispiel 16 GB oder unverändert).
4. Speicherort wählen. Es entsteht ein `.img.gz` (oder `.img.xz`) samt Prüfsummen-Datei `.sha256`.

Die Karte selbst wird dabei nicht verändert.

## Karte testen

Oben das rechte Symbol wählen (**Karte testen**). SD-Flasher schreibt ein Testmuster auf die ganze Karte, liest es zurück und erkennt defekte oder gefälschte Karten. Der Test löscht die Karte und dauert bei großen Karten mehr als eine halbe Stunde.

## Geschwindigkeit und Kartenklasse

Nach dem Schreiben, Erstellen und im Kartentest zeigt SD-Flasher die gemessene **Durchschnittsgeschwindigkeit** und ordnet sie in die Klassen ein (Class 2/4/6/10, U1/U3, V6–V90). Die aufgedruckte Klasse der Karte kannst du dort auswählen; SD-Flasher vergleicht sie dann mit dem Messwert. Der Wert hängt von Mac und Kartenleser ab und ist eher eine Untergrenze. Am genauesten misst der Kartentest.

## Updates

SD-Flasher sucht beim Start nach einer neueren Version und bietet sie zum Herunterladen an. Du kannst auch jederzeit unter **SD-Flasher → Nach Updates suchen …** prüfen. Abschalten lässt sich die automatische Suche in den **Einstellungen** (⌘,). Dabei sieht GitHub deine IP-Adresse, sonst wird nichts übertragen.

## Zusatzwerkzeuge (optional)

Zum **Verkleinern** von Images, zum schnelleren Komprimieren und für `.xz`-Dateien braucht SD-Flasher Zusatzwerkzeuge (`e2fsprogs`, `pigz`, `xz`). In der Hilfe unter **Zusatzwerkzeuge** installiert die App sie mit einem Klick über Homebrew oder zeigt dir eine kurze Anleitung dazu. Alles andere funktioniert ohne.

## Wenn etwas nicht klappt

| Problem | Lösung |
| --- | --- |
| Karte erscheint nicht in der Liste | Karte neu einstecken; bei Bedarf auf ↻ klicken |
| „Operation not permitted“ | Voller Festplattenzugriff fehlt (siehe oben), App danach neu starten |
| Keine Option zum Verkleinern | Das Image braucht eine klassische Partitionstabelle (MBR) mit ext4 als letzter Partition; Zusatzwerkzeuge müssen installiert sein |
| `.xz`-Datei lässt sich nicht öffnen | `xz` unter *Hilfe → Zusatzwerkzeuge* installieren |
| Zu wenig Speicher beim Erstellen | Platz auf dem Mac freigeben (bis zur Kartengröße) |
| Etwas anderes | *Hilfe → Protokoll im Finder zeigen* und das Protokoll an einen Issue anhängen |

Einstellungen (Mac wachhalten, Auswerfen, Format, Prüfsumme) findest du unter **SD-Flasher → Einstellungen** (⌘,).

## SD-Flasher unterstützen

SD-Flasher ist kostenlos. Wenn es dir gefällt, freue ich mich über einen Kaffee über [PayPal](https://paypal.me/moestaverne). In der App findest du den Link unter *Hilfe › SD-Flasher Hilfe*.
