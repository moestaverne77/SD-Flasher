import SwiftUI

// MARK: Einstellungen

enum Pref {
    static let keepAwake = "keepAwake"                // Mac nicht einschlafen lassen
    static let autoEject = "autoEject"                // Karte nach dem Schreiben auswerfen
    static let writeChecksum = "writeChecksum"        // .sha256 neben das erstellte Image legen
    static let outputFormat = "outputFormat"          // "gz" oder "xz"
    static let parallel = "parallelCompression"       // pigz benutzen, wenn vorhanden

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
    @ObservedObject private var tools = Tools.shared

    var body: some View {
        Form {
            Section("Allgemein") {
                Toggle("Mac während einer Aktion nicht einschlafen lassen", isOn: $keepAwake)
                Toggle("Karte nach dem Schreiben auswerfen", isOn: $autoEject)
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
