import SwiftUI
import UniformTypeIdentifiers

@main
struct SDFlasherApp: App {
    var body: some Scene {
        WindowGroup("SD-Flasher") {
            ContentView()
                .frame(width: 460)
                .background(VisualEffect().ignoresSafeArea())
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            HelpCommands()
            UpdateCommands()
            CommandGroup(replacing: .appInfo) {
                Button("Über SD-Flasher") {
                    let center = NSMutableParagraphStyle(); center.alignment = .center
                    let credits = NSAttributedString(
                        string: "Image schreiben und erstellen für SD-Karten.",
                        attributes: [.font: NSFont.systemFont(ofSize: 12),
                                     .foregroundColor: NSColor.secondaryLabelColor,
                                     .paragraphStyle: center])
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationName: "SD-Flasher",
                        .credits: credits,
                        NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© 2026 Moritz Hertel"
                    ])
                }
            }
        }

        Window("SD-Flasher Hilfe", id: "help") {
            HelpView()
        }
        .windowResizability(.contentSize)

        Settings { SettingsView() }
    }
}

struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Nach Updates suchen …") { Task { await UpdateChecker.shared.check(manual: true) } }
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Feedback beim Drücken, sofort – nicht erst beim Loslassen.
struct PressStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? Color.accentColor : Color.primary.opacity(0.08), in: Capsule())
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Fläche für Felder (Image, Laufwerke): deutlich abgesetzt vom Fenster – Füllung, helle Kante, weicher Schatten.
extension View {
    func card(highlight: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return self
            .background {
                shape.fill(Color.primary.opacity(0.10))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
                    .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
            }
            .overlay { shape.strokeBorder(Color.accentColor, lineWidth: highlight ? 2 : 0) }
    }
}

/// Spendenknopf oben in der Mitte (PayPal wie bei Regal). Keine Abfrage, kein Pop-up – nur dieser Knopf.
struct SupportButton: View {
    private struct Style: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .brightness(configuration.isPressed ? -0.06 : 0)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
    @State private var hover = false

    var body: some View {
        Button { NSWorkspace.shared.open(URL(string: "https://paypal.me/moestaverne")!) } label: {
            HStack(spacing: 6) {
                Text("☕️")
                Text("Kaffee spendieren")
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background {
                Capsule().fill(Color(red: 1.0, green: 0.77, blue: 0.22))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(hover ? 0.5 : 0.3), lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(Style())
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help("SD-Flasher ist kostenlos. Spendiere gern einen Kaffee über PayPal.")
        .accessibilityLabel("Kaffee spendieren über PayPal")
    }
}

/// Zwei Icons statt Tabs; der Text erscheint, sobald man mit der Maus darüber fährt.
struct ModeSwitcher: View {
    @Binding var mode: Mode
    var disabled: Bool
    @State private var hovered: Mode?

    private let items: [(mode: Mode, symbol: String, title: String)] = [
        (.clone, "doc.zipper", "SD-Karte Image erstellen"),
        (.write, "sdcard.fill", "SD-Karte Image schreiben"),
        (.test, "checkmark.shield", "SD-Karte testen"),
    ]

    private struct IconPress: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(items, id: \.mode) { item in
                    let selected = mode == item.mode
                    Button { mode = item.mode } label: {
                        Image(systemName: item.symbol)
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 48, height: 34)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background {
                                Capsule()
                                    .fill(selected ? Color.accentColor
                                                   : (hovered == item.mode ? Color.primary.opacity(0.12) : Color.clear))
                                    .shadow(color: selected ? Color.accentColor.opacity(0.45) : .clear, radius: 5, y: 1)
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(IconPress())
                    .focusEffectDisabled()
                    .onHover { inside in
                        if inside { hovered = item.mode } else if hovered == item.mode { hovered = nil }
                    }
                    .accessibilityLabel(item.title)
                }
            }
            .padding(4)
            .background {
                Capsule().fill(Color.primary.opacity(0.14))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))   // helle Kante
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
            }

            // Platz ist immer reserviert, damit nichts springt, wenn der Text erscheint.
            Text(items.first(where: { $0.mode == hovered })?.title ?? " ")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .opacity(hovered == nil ? 0 : 1)
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.15), value: hovered)
        .disabled(disabled).opacity(disabled ? 0.5 : 1)
    }
}

struct ContentView: View {
    @StateObject private var m = FlashModel()
    @ObservedObject private var tools = Tools.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @Environment(\.openWindow) private var openWindow
    @State private var picking = false
    @State private var targeted = false
    @State private var pickingBoot = false
    @State private var confirmingTest = false
    @State private var showAdvanced = false
    @State private var printedClass = "–"          // aufgedruckte Klasse der Karte (zum Vergleich)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var spring: Animation? { reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0) }

    /// Der Update-Hinweis erscheint erst, wenn die App nicht gerade schreibt oder liest.
    private var updateAlert: Binding<Bool> {
        Binding(get: { updates.pending != nil && !m.isBusy },
                set: { if !$0 { updates.pending = nil } })
    }

    private var heading: String {
        if m.phase == .choosing { return "Für welche Karte soll das Image sein?" }
        switch m.mode {
        case .write: return "Image auf SD-Karte schreiben"
        case .clone: return "Image von SD-Karte erstellen"
        case .test:  return "SD-Karte testen"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SupportButton().frame(maxWidth: .infinity)

            ModeSwitcher(mode: $m.mode, disabled: m.isBusy)

            Text(heading)
                .font(.system(size: 26, weight: .bold)).tracking(-0.4)

            switch m.phase {
            case .writing, .verifying: progressView.transition(.opacity)
            case .choosing: choiceView.transition(.opacity)
            case .done: doneView.transition(.opacity)
            default: setupView.transition(.opacity)
            }
        }
        .padding(28)
        .padding(.top, 8)
        .animation(spring, value: m.phase)
        .onAppear { m.refreshDisks(); tools.refresh() }
        .task { await updates.autoCheckIfNeeded() }
        .onReceive(tools.$e2fsOK) { m.toolsOK = $0 }
        .watchTools()
        .onReceive(Timer.publish(every: 4, on: .main, in: .common).autoconnect()) { _ in
            if m.phase == .idle { m.refreshDisks() }          // neu eingesteckte Karten automatisch erkennen
        }
        .onChange(of: m.mode) { _, _ in if case .failed = m.phase { m.phase = .idle } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { r in
            if case .success(let url) = r { m.setImage(url) }
        }
        .alert(updates.title, isPresented: updateAlert) {
            if case .available(let info) = updates.pending {
                Button("Herunterladen") { updates.open(info) }
                Button("Diese Version überspringen") { updates.skip(info) }
                Button("Später", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(updates.message)
        }
        .confirmationDialog("„\(m.selectedDisk?.name ?? "")“ wird gelöscht", isPresented: $m.confirming, titleVisibility: .visible) {
            Button("Löschen und beschreiben", role: .destructive) { m.start() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Alle Daten auf diesem Laufwerk gehen unwiderruflich verloren.")
        }
    }

    // MARK: Auswahl

    private var imageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Image")
            Button { picking = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: m.imageURL == nil ? "arrow.down.doc" : "doc.fill")
                        .font(.system(size: 20)).foregroundStyle(.secondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.imageURL?.lastPathComponent ?? "Image auswählen oder hierher ziehen")
                            .lineLimit(1).truncationMode(.middle)
                        if m.imageURL != nil {
                            Text(bytes(m.imageSize) + (m.isCompressed ? " · wird beim Schreiben entpackt" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .card(highlight: targeted)
            }
            .buttonStyle(.plain)
            .dropDestination(for: URL.self) { urls, _ in
                if let u = urls.first { m.setImage(u); return true }; return false
            } isTargeted: { targeted = $0 }

            if let problem = m.imageProblem {
                Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if m.imageURL != nil { sizeHint; analysisHint }
        }
    }

    /// Tipp: Welche Kartengröße das Image mindestens braucht.
    @ViewBuilder private var sizeHint: some View {
        HStack(alignment: .top, spacing: 8) {
            if m.scanningRequired {
                ProgressView().controlSize(.small)
                Text("Benötigte Kartengröße wird ermittelt …")
            } else if m.requiredBytes > 0 {
                Image(systemName: "info.circle")
                Text(hintText)
            }
        }
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .transition(.opacity)
    }

    /// Ergebnis der Analyse: Partitionen und – falls möglich – wie klein das Image werden könnte.
    @ViewBuilder private var analysisHint: some View {
        if m.analyzing {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Image wird analysiert …") }
                .font(.callout).foregroundStyle(.secondary)
        } else if let an = m.analysis {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(an.parts) { p in
                    Text(partLine(p)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if let s = an.shrunkBytes {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lightbulb")
                        Text("Belegt sind nur ca. \(bytes(s)). Verkleinert käme das Image mit einer Karte ab \(FlashModel.cardGB(for: s).map(String.init) ?? "?") GB aus.")
                    }
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if m.canShrinkImage {
                    Button("Image für kleinere Karte anpassen …") { m.startImageChoice() }
                        .buttonStyle(PressStyle()).padding(.top, 4)
                }
            }
            .transition(.opacity)
        }
    }

    private func partLine(_ p: PartInfo) -> String {
        var t = "Partition \(p.id) · \(p.fs) · \(bytes(p.size))"
        if let u = p.used { t += " · belegt \(bytes(u))" }
        return t
    }

    private var hintText: String {
        var t = "Tipp: Das Image ist entpackt \(bytes(m.requiredBytes)) groß. Die Karte muss mindestens so viel fassen"
        if let gb = m.suggestedCardGB { t += " – passend ist eine Karte ab \(gb) GB" }
        return t + "."
    }

    private var setupView: some View {
        VStack(alignment: .leading, spacing: 20) {
            if m.mode == .write { imageSection }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    label(m.mode == .write ? "Ziel" : (m.mode == .clone ? "Quelle" : "Karte"))
                    Spacer()
                    Button { m.refreshDisks() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Laufwerke neu laden")
                }
                if m.disks.isEmpty {
                    Text("Keine SD-Karte gefunden. Karte einstecken – die Liste aktualisiert sich über ↻.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                } else {
                    VStack(spacing: 6) {
                        ForEach(m.disks) { d in diskRow(d) }
                    }
                }
                if m.mode == .write, !m.imageFitsDisk {
                    Text("Das Image ist größer als das Ziel.").font(.callout).foregroundStyle(.red)
                }
                if case .failed(let msg) = m.phase {
                    Text(msg).font(.callout).foregroundStyle(.red)
                    if msg.contains("Operation not permitted") {
                        Text("macOS blockiert den Zugriff auf Laufwerke. Erlaube SDFlasher unter Datenschutz & Sicherheit → Voller Festplattenzugriff, starte die App neu und versuche es erneut.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Systemeinstellungen öffnen") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }.buttonStyle(PressStyle())
                    }
                }
            }

            switch m.mode {
            case .write:
                Toggle("Nach dem Schreiben überprüfen", isOn: $m.verify)
                    .toggleStyle(.switch).font(.system(size: 13))
                advancedGroup
                Button("Image schreiben") { m.confirming = true }
                    .buttonStyle(PressStyle(prominent: true))
                    .disabled(!m.canStart)
            case .clone:
                Button("Image erstellen und speichern …") { m.startClone() }
                    .buttonStyle(PressStyle(prominent: true))
                    .disabled(!m.canClone)
            case .test:
                Text("Der Test schreibt Testdaten auf die ganze Karte und liest sie wieder aus. Damit erkennt er defekte Karten und solche, die mehr Speicher vortäuschen, als sie haben. Alle Daten auf der Karte gehen dabei verloren. Bei einer 32-GB-Karte dauert das rund eine halbe Stunde oder länger.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Kartentest starten …") { confirmingTest = true }
                    .buttonStyle(PressStyle(prominent: true))
                    .disabled(!m.canClone)
                    .confirmationDialog("„\(m.selectedDisk?.name ?? "")“ wird gelöscht", isPresented: $confirmingTest, titleVisibility: .visible) {
                        Button("Löschen und testen", role: .destructive) { m.startTest() }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        Text("Alle Daten auf diesem Laufwerk gehen unwiderruflich verloren.")
                    }
            }
        }
    }

    /// Zusätzliche Optionen beim Schreiben.
    private var advancedGroup: some View {
        DisclosureGroup("Erweitert", isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 10) {
                if m.canExpand {
                    Toggle("Dateisystem auf die Kartengröße erweitern", isOn: $m.expandFS).toggleStyle(.switch)
                    Text("Experimentell: Die letzte Partition wird nach dem Schreiben bis zum Ende der Karte vergrößert. Das Image selbst bleibt unverändert.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("SSH aktivieren (Datei „ssh“ auf der Boot-Partition)", isOn: $m.enableSSH).toggleStyle(.switch)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Eigene Dateien auf die Boot-Partition kopieren")
                    ForEach(m.bootFiles, id: \.self) { f in
                        HStack(spacing: 6) {
                            Image(systemName: "doc")
                            Text(f.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { m.bootFiles.removeAll { $0 == f } } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                    Button("Datei hinzufügen …") { pickingBoot = true }.buttonStyle(.link).font(.caption)
                }
            }
            .padding(.top, 8)
        }
        .font(.system(size: 13))
        .fileImporter(isPresented: $pickingBoot, allowedContentTypes: [.data], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { for u in urls where !m.bootFiles.contains(u) { m.bootFiles.append(u) } }
        }
    }

    private func diskRow(_ d: Disk) -> some View {
        let on = m.selectedID == d.id
        return Button { m.selectedID = d.id } label: {
            HStack(spacing: 12) {
                Image(systemName: "sdcard.fill").font(.system(size: 18)).frame(width: 28)
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name)
                    Text("\(bytes(d.size)) · \(d.id)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
            }
            .padding(14).contentShape(Rectangle())
            .card(highlight: on)
        }
        .buttonStyle(.plain)
    }

    // MARK: Fortschritt

    private var progressView: some View {
        VStack(alignment: .leading, spacing: 18) {
            label(m.staged ? m.stageTitle : (m.mode == .clone ? "Lese Karte …" : (m.phase == .verifying ? "Überprüfe Daten …" : "Schreibe Image …")))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int(m.progress * 100))")
                    .font(.system(size: 64, weight: .bold)).tracking(-1.5).monospacedDigit()
                    .contentTransition(.numericText(value: m.progress))
                Text("%").font(.system(size: 28, weight: .semibold)).foregroundStyle(.secondary)
            }
            .animation(spring, value: Int(m.progress * 100))

            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(8, g.size.width * m.progress))
                        .animation(reduceMotion ? nil : .linear(duration: 0.4), value: m.progress)
                }
            }
            .frame(height: 8)

            HStack(alignment: .top, spacing: 24) {
                stat("Restzeit", m.remaining.map { duration($0) } ?? (m.staged && !m.stageCounted ? "–" : "Berechne …"))
                stat("Geschwindigkeit", m.speed > 1 ? rate(m.speed) : "–")
                if m.staged && m.outputSize > 0 { stat("Dateigröße", bytes(m.outputSize)) }
                Spacer()
            }
            if !(m.staged && !m.stageCounted) {
                Text(m.totalBytes > 0 ? "\(bytes(m.bytesWritten)) von \(bytes(m.totalBytes))"
                         : "\(bytes(m.bytesWritten)) · Gesamtgröße wird ermittelt …")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }

            Button("Abbrechen") { m.cancel() }.buttonStyle(PressStyle())
        }
    }

    @ViewBuilder private var hashRow: some View {
        if let h = m.resultHash {
            VStack(alignment: .leading, spacing: 4) {
                Text(m.resultHashLabel).font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 8) {
                    Text(h).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Kopieren") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(h, forType: .string)
                    }
                    .buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    /// Gemessene Geschwindigkeit, Einordnung in die Klassen und Vergleich mit der aufgedruckten Klasse.
    @ViewBuilder private var speedRow: some View {
        if m.writeStat != nil || m.readStat != nil {
            VStack(alignment: .leading, spacing: 6) {
                label("Gemessene Geschwindigkeit")
                if let w = m.writeStat {
                    Text("Schreiben Ø \(rate(w.avg)) · erreicht mindestens \(SpeedClass.achieved(w.avg))")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let r = m.readStat {
                    Text("Lesen Ø \(rate(r.avg))").font(.callout)
                }
                if let w = m.writeStat {
                    HStack(spacing: 8) {
                        Text("Auf der Karte steht:").font(.callout).foregroundStyle(.secondary)
                        Picker("", selection: $printedClass) {
                            Text("keine Angabe").tag("–")
                            ForEach(SpeedClass.printed, id: \.label) { Text($0.label).tag($0.label) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    if let need = SpeedClass.minMBps(printedClass) {
                        if w.avg / 1e6 >= need * 0.95 {
                            Text("✓ Erreicht die versprochene Mindestgeschwindigkeit von \(Int(need)) MB/s.")
                                .font(.callout).foregroundStyle(.green)
                        } else {
                            Text("⚠ Unter der versprochenen Mindestgeschwindigkeit von \(Int(need)) MB/s. Das muss nicht an der Karte liegen: Auch ein langsamer Kartenleser, USB oder beim Image-Schreiben das Entpacken bremsen. Der Kartentest misst am genauesten.")
                                .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text("Mittelwert auf deinem Mac mit deinem Kartenleser, eher eine Untergrenze. Die Klassen A1/A2 (zufällige Zugriffe) lassen sich so nicht messen.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var warningRow: some View {
        if let w = m.customizeWarning, !w.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                Text(w).fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout).foregroundStyle(.orange)
        }
    }

    private var doneView: some View {
        let testBad = m.mode == .test && m.testBadAt != nil
        return VStack(alignment: .leading, spacing: 18) {
            Image(systemName: testBad ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .font(.system(size: 56)).foregroundStyle(testBad ? Color.red : Color.green)
            if let url = m.builtOutput {
                Text("Fertig. Das Image wurde gespeichert.").font(.system(size: 15, weight: .medium))
                VStack(alignment: .leading, spacing: 3) {
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text("\(bytes(m.cloneSize)) komprimiert · entpackt \(bytes(m.totalBytes))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                hashRow
                speedRow
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(PressStyle(prominent: true))
                if m.choiceContext == .image {
                    Button("Dieses Image verwenden") { m.setImage(url); m.builtOutput = nil; m.phase = .idle }
                        .buttonStyle(PressStyle())
                } else {
                    Button("Weiteres Image erstellen") { m.phase = .idle; m.bytesWritten = 0; m.builtOutput = nil }
                        .buttonStyle(PressStyle())
                }
            } else if m.mode == .test {
                if let bad = m.testBadAt {
                    Text("Fehler gefunden. Die Karte ist vermutlich defekt oder täuscht mehr Speicher vor, als sie hat.")
                        .font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    Text("Der erste Fehler liegt bei \(bytes(bad)) von \(bytes(m.testTested)). Verlässlich nutzbar sind höchstens etwa \(bytes(bad)).")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Karte in Ordnung. Alle \(bytes(m.testTested)) wurden fehlerfrei geschrieben und gelesen.")
                        .font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    Text("Die Karte ist jetzt leer. Schreibe ein Image darauf, bevor du sie benutzt.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                speedRow
                Button("Weitere Karte testen") { m.phase = .idle; m.bytesWritten = 0; m.testBadAt = nil; m.selectedID = nil; m.refreshDisks() }
                    .buttonStyle(PressStyle(prominent: true))
            } else {
                Text(m.verified ? "Fertig und überprüft. Die SD-Karte kann entfernt werden." : "Fertig. Die SD-Karte kann entfernt werden.")
                    .font(.system(size: 15, weight: .medium))
                if m.cardsDone > 0 {
                    Text(m.cardsDone == 1 ? "Erste Karte mit diesem Image." : "Karte \(m.cardsDone) mit diesem Image.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                hashRow
                speedRow
                warningRow
                Button("Nächste Karte beschreiben") { m.nextCard() }
                    .buttonStyle(PressStyle(prominent: true))
                Button("Anderes Image beschreiben") {
                    m.phase = .idle; m.bytesWritten = 0; m.verified = false
                    m.imageURL = nil; m.analysis = nil; m.requiredBytes = 0; m.resultHash = nil; m.cardsDone = 0
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    // MARK: Auswahl der Kartengröße

    private var choiceView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(m.choiceUsed > 0
                 ? "Belegt sind ca. \(bytes(m.choiceUsed)) von \(bytes(m.choiceTotal)). Wähle, auf welche Kartengröße das Image später passen soll."
                 : "Das Image ist \(bytes(m.choiceTotal)) groß. Wähle, auf welche Kartengröße es passen soll.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 6) {
                ForEach(m.options) { o in optionRow(o) }
            }

            if m.options.contains(where: { $0.targetGB != nil }) && !m.toolsOK {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Zum Verkleinern braucht SD-Flasher Homebrew und e2fsprogs.")
                        .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Button(tools.installerStarted ? "Installation läuft im Terminal …" : "Werkzeuge installieren …") { tools.install() }
                        .buttonStyle(PressStyle()).disabled(tools.installerStarted)
                    if tools.installerStarted {
                        Text("Folge den Anweisungen im Terminal. Sobald die Installation fertig ist, wird die Auswahl hier freigegeben.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if tools.installFailed {
                        Text("Die automatische Installation konnte nicht gestartet werden.")
                            .font(.callout).foregroundStyle(.red)
                        ToolsInstructions()
                    }
                    Button("Hilfe öffnen") { openWindow(id: "help") }.buttonStyle(.link).font(.caption)
                }
            }
            if m.options.contains(where: { $0.targetGB != nil }) {
                Text("Das Original bleibt unverändert. Beim Verkleinern wird das Dateisystem der letzten Partition angepasst und das Ergebnis neu gespeichert.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Button("Speichern unter …") { m.proceed() }
                .buttonStyle(PressStyle(prominent: true)).disabled(!m.canProceed)
            Button("Abbrechen") { m.cancelChoice() }.buttonStyle(PressStyle())
        }
    }

    private func optionRow(_ o: SizeOption) -> some View {
        let on = m.selectedOption == o.id
        let off = o.targetGB != nil && !m.toolsOK
        return Button { m.selectedOption = o.id } label: {
            HStack(spacing: 12) {
                Image(systemName: o.targetGB == nil ? "sdcard" : "sdcard.fill").font(.system(size: 18)).frame(width: 28)
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(o.title)
                    Text(o.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
            }
            .padding(14).contentShape(Rectangle())
            .card(highlight: on)
        }
        .buttonStyle(.plain)
        .disabled(off).opacity(off ? 0.45 : 1)
    }

    // MARK: Helfer

    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).tracking(0.2)
    }
    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            label(title)
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                .contentTransition(.numericText())
        }
    }
    /// Passt die Einheit automatisch an: KB/s, MB/s oder GB/s.
    private func rate(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }
    private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    private func duration(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        if s < 60 { return "\(s) Sek." }
        if s < 3600 { return "\(s / 60) Min. \(s % 60) Sek." }
        return "\(s / 3600) Std. \((s % 3600) / 60) Min."
    }
}
