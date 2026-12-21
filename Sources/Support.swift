import SwiftUI

// MARK: Einstellungen

enum Pref {
    static let keepAwake = "keepAwake"                // Mac nicht einschlafen lassen
    static let autoEject = "autoEject"                // Karte nach dem Schreiben auswerfen
    static let writeChecksum = "writeChecksum"        // .sha256 neben das erstellte Image legen
    static let outputFormat = "outputFormat"          // "gz" oder "xz"
    static let parallel = "parallelCompression"       // pigz benutzen, wenn vorhanden
    static let checkUpdates = "checkUpdates"          // beim Start nach einer neuen Version suchen
    static let lastUpdateCheck = "lastUpdateCheck"    // Zeitpunkt der letzten automatischen Suche
    static let skippedVersion = "skippedVersion"      // Version, für die der Hinweis unterdrückt wird

    static func bool(_ key: String, default d: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? d : UserDefaults.standard.bool(forKey: key)
    }
    static func string(_ key: String, default d: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? d
    }
}

struct SettingsView: View {
    @AppStorage(Pref.keepAwake) private var keepAwake = true
    @AppStorage(Pref.autoEject) private var autoEject = true
    @AppStorage(Pref.writeChecksum) private var writeChecksum = true
    @AppStorage(Pref.outputFormat) private var outputFormat = "gz"
    @AppStorage(Pref.parallel) private var parallel = true
    @AppStorage(Pref.checkUpdates) private var checkUpdates = true
    @ObservedObject private var tools = Tools.shared
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        Form {
            Section("Allgemein") {
                Toggle("Mac während einer Aktion nicht einschlafen lassen", isOn: $keepAwake)
                Toggle("Karte nach dem Schreiben auswerfen", isOn: $autoEject)
            }
            Section("Updates") {
                Toggle("Beim Start nach Updates suchen", isOn: $checkUpdates)
                HStack {
                    Button("Jetzt nach Updates suchen") { Task { await updates.check(manual: true) } }
                        .disabled(updates.checking)
                    if updates.checking { ProgressView().controlSize(.small) }
                }
                Text(updates.lastMessage ?? "Installiert ist Version \(updates.currentVersion).")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Dafür fragt SD-Flasher die öffentliche Release-Seite auf GitHub ab. Dabei sieht GitHub deine IP-Adresse; sonst wird nichts übertragen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Images erstellen") {
                Picker("Format", selection: $outputFormat) {
                    Text("gzip (.img.gz)").tag("gz")
                    Text("xz (.img.xz) – kleiner, aber langsamer").tag("xz")
                }
                if outputFormat == "xz" && !tools.xzOK {
                    Text("xz ist nicht installiert. Installiere es in der Hilfe unter „Zusatzwerkzeuge“, sonst wird gzip benutzt.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Parallel komprimieren (pigz)", isOn: $parallel).disabled(!tools.pigzOK)
                if !tools.pigzOK {
                    Text("pigz ist nicht installiert. Mit pigz geht das Komprimieren auf mehreren Prozessorkernen deutlich schneller.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Prüfsummen-Datei (.sha256) neben das Image legen", isOn: $writeChecksum)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear { tools.refresh() }
    }
}

// MARK: Protokoll

enum AppLog {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SD-Flasher")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sd-flasher.log")
    }()
    private static let queue = DispatchQueue(label: "sdflasher.log")

    static func add(_ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \(text)\n"
        queue.async {
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            if let fh = try? FileHandle(forWritingTo: url) {
                defer { try? fh.close() }
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: Data(line.utf8))
            }
        }
    }

    static func reveal() {
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: Archivformate

struct Decoder {
    let exe: String
    let args: [String]
    let stdinFile: Bool      // false: Datei steht schon in args (z. B. unzip)
}

enum Formats {
    static let compressedExts = ["gz", "xz", "bz2", "zip"]

    static func isCompressed(_ url: URL) -> Bool { compressedExts.contains(url.pathExtension.lowercased()) }

    /// Fehlendes Zusatzwerkzeug für dieses Format (nur xz muss nachinstalliert werden).
    static func missingTool(for url: URL) -> String? {
        url.pathExtension.lowercased() == "xz" && ShrinkOps.bin("xz") == nil ? "xz" : nil
    }

    static func decoder(for url: URL) -> Decoder? {
        switch url.pathExtension.lowercased() {
        case "gz":  return Decoder(exe: "/usr/bin/gunzip", args: ["-c"], stdinFile: true)
        case "bz2": return Decoder(exe: "/usr/bin/bzip2", args: ["-dc"], stdinFile: true)
        case "xz":  return ShrinkOps.bin("xz").map { Decoder(exe: $0, args: ["-dc"], stdinFile: true) }
        case "zip": return Decoder(exe: "/usr/bin/unzip", args: ["-p", url.path], stdinFile: false)
        default:    return nil
        }
    }
}

// MARK: Updates

struct UpdateInfo {
    let version: String
    let current: String
    let url: URL          // Zip-Datei des Releases oder, falls es keine gibt, die Release-Seite
    let notes: String
}

enum UpdateOutcome {
    case available(UpdateInfo)
    case upToDate(current: String)
    case failed(String)
}

/// Sucht auf GitHub nach einer neueren Version. Es wird nichts installiert: Bei einer neuen Version bietet die App den Download an.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    nonisolated static let repo = "moestaverne77/SD-Flasher"

    @Published var pending: UpdateOutcome?     // wird als Hinweis angezeigt, sobald die App nichts anderes tut
    @Published var checking = false
    @Published var lastMessage: String?

    var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    var title: String {
        switch pending {
        case .available(let i): return "Version \(i.version) ist verfügbar"
        case .upToDate: return "SD-Flasher ist aktuell"
        case .failed: return "Updatesuche nicht möglich"
        case nil: return ""
        }
    }

    var message: String {
        switch pending {
        case .available(let i):
            var t = "Du hast Version \(i.current). Möchtest du die neue Version herunterladen?"
            let notes = i.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty { t += "\n\n" + String(notes.prefix(300)) }
            return t
        case .upToDate(let c): return "Du hast die neueste Version (\(c))."
        case .failed(let m): return m
        case nil: return ""
        }
    }

    /// Beim Start: höchstens alle 12 Stunden und nur, wenn es in den Einstellungen nicht abgeschaltet ist.
    func autoCheckIfNeeded() async {
        guard Pref.bool(Pref.checkUpdates, default: true) else { return }
        let last = UserDefaults.standard.double(forKey: Pref.lastUpdateCheck)
        if last > 0, Date().timeIntervalSince1970 - last < 12 * 3600 { return }
        await check(manual: false)
    }

    func check(manual: Bool) async {
        if checking { return }
        checking = true
        defer { checking = false }
        if !manual { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Pref.lastUpdateCheck) }

        let outcome = await Self.fetch(current: currentVersion)
        switch outcome {
        case .available(let info):
            lastMessage = "Neue Version \(info.version) verfügbar."
            if manual || UserDefaults.standard.string(forKey: Pref.skippedVersion) != info.version { pending = outcome }
        case .upToDate(let c):
            lastMessage = "Du hast die neueste Version (\(c))."
            if manual { pending = outcome }
        case .failed(let m):
            lastMessage = m
            if manual { pending = outcome }      // beim automatischen Suchen bleibt ein Fehler still
        }
        AppLog.add("Updatesuche: \(lastMessage ?? "-")")
    }

    func open(_ info: UpdateInfo) { NSWorkspace.shared.open(info.url) }
    func skip(_ info: UpdateInfo) { UserDefaults.standard.set(info.version, forKey: Pref.skippedVersion) }

    // MARK: Abruf

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: String }
        let tag_name: String
        let html_url: String
        let body: String?
        let assets: [Asset]?
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int] { v.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0 ..< max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Nur https-Adressen von GitHub werden geöffnet.
    nonisolated private static func safe(_ s: String) -> URL? {
        guard let u = URL(string: s), u.scheme == "https", let h = u.host, h == "github.com" || h.hasSuffix(".github.com") else { return nil }
        return u
    }

    nonisolated private static func fetch(current: String) async -> UpdateOutcome {
        guard let api = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return .failed("Interner Fehler.") }
        var req = URLRequest(url: api)
        req.timeoutInterval = 15
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("SD-Flasher/\(current)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return .failed("Keine gültige Antwort von GitHub.") }
            if http.statusCode == 404 { return .failed("Es wurde noch keine veröffentlichte Version gefunden.") }
            guard http.statusCode == 200 else { return .failed("GitHub antwortet mit Status \(http.statusCode).") }
            let rel = try JSONDecoder().decode(Release.self, from: data)
            let latest = rel.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard isNewer(latest, than: current) else { return .upToDate(current: current) }
            let zip = rel.assets?.first { $0.name.hasSuffix(".zip") && !$0.name.contains("unsigniert") }
                .flatMap { safe($0.browser_download_url) }
            guard let url = zip ?? safe(rel.html_url) else { return .failed("Die Download-Adresse ist ungültig.") }
            return .available(UpdateInfo(version: latest, current: current, url: url, notes: rel.body ?? ""))
        } catch {
            return .failed("Keine Verbindung zu GitHub (\(error.localizedDescription)).")
        }
    }
}
