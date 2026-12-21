import Foundation
import SwiftUI

struct Disk: Identifiable, Hashable {
    let id: String          // z. B. "disk4"
    let name: String
    let size: Int64
    var device: String { "/dev/\(id)" }
}

enum Mode: Hashable { case write, clone, test }

/// Gemessene Durchschnittsgeschwindigkeit eines Abschnitts (Schreiben oder Lesen).
struct SpeedStat {
    var bytes: Int64
    var seconds: Double
    var avg: Double { seconds > 0 ? Double(bytes) / seconds : 0 }     // Bytes pro Sekunde
}

/// Geschwindigkeitsklassen von SD-Karten: Die Zahl ist die garantierte Mindest-Schreibgeschwindigkeit in MB/s.
enum SpeedClass {
    static let printed: [(label: String, mbps: Double)] = [
        ("Class 2", 2), ("Class 4", 4), ("Class 6", 6), ("Class 10", 10),
        ("U1", 10), ("U3", 30),
        ("V6", 6), ("V10", 10), ("V30", 30), ("V60", 60), ("V90", 90),
    ]

    static func minMBps(_ label: String) -> Double? { printed.first { $0.label == label }?.mbps }

    /// Beschreibung der höchsten Klasse, die die gemessene Geschwindigkeit (Bytes/s) mindestens erfüllt.
    static func achieved(_ bytesPerSecond: Double) -> String {
        let v = bytesPerSecond / 1e6
        switch v {
        case 90...: return "V90, V60, U3, Class 10"
        case 60...: return "V60, V30, U3, Class 10"
        case 30...: return "U3, V30, Class 10"
        case 10...: return "Class 10, U1, V10"
        case 6...:  return "Class 6, V6"
        case 4...:  return "Class 4"
        case 2...:  return "Class 2"
        default:    return "unter Class 2"
        }
    }
}
enum ChoiceContext { case clone, image }

struct SizeOption: Identifiable {
    let id: Int              // Ziel-Nennkapazität in GB, 0 = unverändert
    let targetGB: Int?       // nil = Image unverändert übernehmen
    let title: String
    let subtitle: String
}

enum Phase: Equatable {
    case idle, writing, verifying, choosing, done
    case failed(String)
}

// MARK: Image-Analyse (Partitionstabelle + ext4-Belegung)

struct PartInfo: Identifiable {
    let id: Int
    let start: Int64
    let size: Int64
    var fs: String            // "FAT", "ext4", "unbekannt"
    var used: Int64?          // nur bei ext4: belegter Platz laut Dateisystem
    var slot: Int = -1        // MBR-Eintrag 0...3 (für spätere Anpassung), bei GPT -1
}

struct ImageAnalysis {
    var scheme: String                // "MBR" oder "GPT"
    var parts: [PartInfo]
    var shrunkBytes: Int64?           // Hinweis-Schätzung, nur wenn mindestens 5 % gespart würden
    var minBytes: Int64?              // geschätzte Mindestgröße des Images bei verkleinerter letzter ext4-Partition
}

enum ImageInspector {
    /// Liest einzelne Bereiche aus dem (ggf. entpackten) Image, ohne das ganze Image zu entpacken.
    static func readRanges(_ url: URL, gz: Bool, ranges: [(off: Int64, len: Int)]) -> [Data]? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        if !gz {
            return ranges.map { r in
                try? fh.seek(toOffset: UInt64(r.off))
                return (try? fh.read(upToCount: r.len)) ?? Data()
            }
        }
        guard let dec = Formats.decoder(for: url) else { return nil }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: dec.exe); p.arguments = dec.args
        if dec.stdinFile { p.standardInput = fh }
        p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        var out = ranges.map { _ in Data() }
        let need = ranges.map { $0.off + Int64($0.len) }.max() ?? 0
        var pos: Int64 = 0
        let rd = pipe.fileHandleForReading
        while pos < need {
            let chunk = rd.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            for (i, r) in ranges.enumerated() {
                let lo = max(pos, r.off), hi = min(pos + Int64(chunk.count), r.off + Int64(r.len))
                if lo < hi { out[i].append(chunk.subdata(in: Int(lo - pos) ..< Int(hi - pos))) }
            }
            pos += Int64(chunk.count)
        }
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        return out
    }

    private static func u8(_ d: Data, _ o: Int) -> Int { o >= 0 && o < d.count ? Int(d[d.startIndex + o]) : 0 }
    private static func u16(_ d: Data, _ o: Int) -> Int { u8(d, o) | u8(d, o + 1) << 8 }
    private static func u32(_ d: Data, _ o: Int) -> Int64 { Int64(u16(d, o)) | Int64(u16(d, o + 2)) << 16 }
    private static func u64(_ d: Data, _ o: Int) -> Int64 { u32(d, o) | u32(d, o + 4) << 32 }

    /// ext4-Superblock (1024 Bytes ab Offset `sb` im Fenster) → Gesamtgröße, belegt, Blockgröße.
    static func ext4Info(_ w: Data, at sb: Int = 1024) -> (total: Int64, used: Int64, bs: Int64)? {
        guard w.count >= sb + 1024, u16(w, sb + 56) == 0xEF53 else { return nil }
        var blocks = u32(w, sb + 4), free = u32(w, sb + 12)
        if u32(w, sb + 96) & 0x80 != 0 {                       // 64bit-Feature
            blocks |= u32(w, sb + 336) << 32; free |= u32(w, sb + 344) << 32
        }
        let bs = Int64(1024) << u32(w, sb + 24)
        guard blocks >= free else { return nil }
        return (blocks * bs, (blocks - free) * bs, bs)
    }

    static func analyze(_ url: URL, gz: Bool) -> ImageAnalysis? {
        guard let head = readRanges(url, gz: gz, ranges: [(0, 1 << 20)])?.first, head.count >= 1024,
              u8(head, 510) == 0x55, u8(head, 511) == 0xAA else { return nil }

        // Partitionen (Start, Größe in Bytes)
        var raw: [(Int64, Int64, Int)] = []
        var scheme = "MBR"
        if u8(head, 450) == 0xEE, head.count >= 512 + 92, head.subdata(in: head.startIndex + 512 ..< head.startIndex + 520) == Data("EFI PART".utf8) {
            scheme = "GPT"
            let lba = Int(u64(head, 512 + 72)), n = Int(u32(head, 512 + 80)), sz = Int(u32(head, 512 + 84))
            if sz >= 128, lba > 0 {
                for i in 0 ..< min(n, 128) {
                    let o = lba * 512 + i * sz
                    if o + 48 > head.count { break }
                    if (0 ..< 16).allSatisfy({ u8(head, o + $0) == 0 }) { continue }
                    let f = u64(head, o + 32), l = u64(head, o + 40)
                    if l >= f { raw.append((f * 512, (l - f + 1) * 512, -1)) }
                }
            }
        } else {
            for i in 0 ..< 4 {
                let o = 446 + 16 * i
                let t = u8(head, o + 4), st = u32(head, o + 8), c = u32(head, o + 12)
                if t != 0, t != 0x05, t != 0x0F, c > 0 { raw.append((st * 512, c * 512, i)) }
            }
        }
        raw.sort { $0.0 < $1.0 }
        guard !raw.isEmpty else { return nil }

        // Dateisystem-Kopf jeder Partition (2 KiB ab Partitionsstart): FAT-Bootsektor bzw. ext4-Superblock bei +1024
        let wins = raw.map { (off: $0.0, len: 2048) }
        guard let heads = readRanges(url, gz: gz, ranges: wins) else { return nil }

        var parts: [PartInfo] = []
        for (i, r) in raw.enumerated() {
            let w = heads[i]
            var fs = "unbekannt"; var used: Int64?
            if w.count >= 2048, let info = ext4Info(w) {
                fs = "ext4"; used = info.used
            } else if w.count >= 512, u8(w, 510) == 0x55, u8(w, 511) == 0xAA {
                fs = "FAT"
            }
            parts.append(PartInfo(id: i + 1, start: r.0, size: r.1, fs: fs, used: used, slot: r.2))
        }

        // Verkleinerungs-Schätzung: nur die letzte Partition, nur ext4. 10 % + 128 MiB Reserve, wie resize2fs -M grob braucht.
        var shrunk: Int64?, minB: Int64?
        if let last = parts.last, last.fs == "ext4", let u = last.used {
            let est = last.start + Int64(Double(u) * 1.10) + (128 << 20)
            minB = est
            if Double(est) < Double(last.start + last.size) * 0.95 { shrunk = est }
        }
        return ImageAnalysis(scheme: scheme, parts: parts, shrunkBytes: shrunk, minBytes: minB)
    }
}

// MARK: Bausteine zum Verkleinern / Zwischenabbild

struct BuildError: Error { let msg: String }

final class BuildJob: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    private var proc: Process?
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; let p = proc; lock.unlock(); if let p, p.isRunning { p.terminate() } }
    func setProc(_ p: Process?) { lock.lock(); proc = p; lock.unlock() }
}

/// Schreibt n Bytes an `offset`, lässt aber reine Nullblöcke (64 KiB) aus – die Datei bleibt dünn besetzt.
func sparseWrite(_ rfd: Int32, _ p: UnsafeRawPointer, _ n: Int, at offset: Int64, zero: UnsafeRawPointer) -> Bool {
    var off = 0
    while off < n {
        let take = min(n - off, 1 << 16)
        if memcmp(p + off, zero, take) != 0 {
            var w = 0
            while w < take {
                let r = pwrite(rfd, p + off + w, take - w, off_t(offset) + off_t(off + w))
                if r < 0 { if errno == EINTR { continue }; return false }
                w += r
            }
        }
        off += take
    }
    return true
}

/// Liest bis `limit` Bytes aus der FIFO `src` und legt sie dünn besetzt in der Datei `rfd` ab (Zwischenabbild der Karte).
func pumpSparse(from src: Int32, to rfd: Int32, counter: ByteCounter, limit: Int64) {
    signal(SIGPIPE, SIG_IGN)
    let size = 4 << 20
    let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
    let zero = UnsafeMutableRawPointer.allocate(byteCount: 1 << 16, alignment: 16)
    memset(zero, 0, 1 << 16)
    defer { buf.deallocate(); zero.deallocate() }
    _ = fcntl(src, F_SETFL, fcntl(src, F_GETFL) | O_NONBLOCK)
    var pos: Int64 = 0
    while !counter.stopped && pos < limit {
        let n = read(src, buf, Int(min(Int64(size), limit - pos)))
        if n < 0 {
            if errno == EINTR { continue }
            if errno == EAGAIN { var p = pollfd(fd: src, events: Int16(POLLIN), revents: 0); _ = poll(&p, 1, 200); continue }
            return
        }
        if n == 0 { usleep(50_000); continue }
        if !sparseWrite(rfd, buf, n, at: pos, zero: zero) { return }        // z. B. Speicher voll
        pos += Int64(n); counter.add(Int64(n))
    }
}

func pumpSparseAsync(from src: Int32, to rfd: Int32, counter: ByteCounter, limit: Int64) async {
    await withCheckedContinuation { c in
        DispatchQueue.global().async { pumpSparse(from: src, to: rfd, counter: counter, limit: limit); c.resume() }
    }
}

enum ShrinkOps {
    static func tool(_ name: String) -> String? {
        for base in ["/opt/homebrew/opt/e2fsprogs/sbin", "/usr/local/opt/e2fsprogs/sbin"] {
            let p = "\(base)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    static func bin(_ name: String) -> String? {
        for d in ["/opt/homebrew/bin", "/usr/local/bin"] {
            let p = "\(d)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    /// Welches Komprimierprogramm für neue Images benutzt wird (laut Einstellungen und installierten Werkzeugen).
    static func compressor() -> (exe: String, args: [String], ext: String) {
        if Pref.string(Pref.outputFormat, default: "gz") == "xz", let x = bin("xz") { return (x, ["-T0", "-6", "-c"], "xz") }
        if Pref.bool(Pref.parallel, default: true), let p = bin("pigz") { return (p, ["-5", "-c"], "gz") }
        return ("/usr/bin/gzip", ["-c", "-5"], "gz")
    }

    static func sha256(of url: URL, job: BuildJob) throws -> String {
        let (st, out) = try run("/usr/bin/shasum", ["-a", "256", url.path], job: job)
        guard st == 0, let h = out.split(separator: " ").first, h.count == 64 else {
            throw BuildError(msg: "Prüfsumme konnte nicht berechnet werden.")
        }
        return String(h)
    }

    static func tail(_ s: String) -> String { String(s.trimmingCharacters(in: .whitespacesAndNewlines).suffix(400)) }

    static func run(_ path: String, _ args: [String], job: BuildJob) throws -> (Int32, String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        try p.run(); job.setProc(p)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); job.setProc(nil)
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    static func writeAll(_ fd: Int32, _ p: UnsafeRawPointer, _ n: Int) throws {
        var w = 0
        while w < n {
            let r = write(fd, p + w, n - w)
            if r < 0 { if errno == EINTR { continue }; throw BuildError(msg: "Schreibfehler (Speicher voll?).") }
            w += r
        }
    }

    static func setSize(_ url: URL, _ size: Int64) throws {
        let fd = open(url.path, O_RDWR)
        guard fd >= 0 else { throw BuildError(msg: "Arbeitsdatei nicht lesbar.") }
        defer { close(fd) }
        guard ftruncate(fd, off_t(size)) == 0 else { throw BuildError(msg: "Arbeitsdatei konnte nicht angepasst werden.") }
    }

    /// Trägt die neue Größe (in Sektoren) der Partition `slot` in der MBR ein.
    static func patchMBR(_ head: URL, slot: Int, sectors: Int64) throws {
        guard slot >= 0, slot < 4, sectors > 0, sectors < Int64(UInt32.max) else { throw BuildError(msg: "Partitionstabelle konnte nicht angepasst werden.") }
        let fh = try FileHandle(forUpdating: head)
        defer { try? fh.close() }
        try fh.seek(toOffset: UInt64(446 + 16 * slot + 12))
        var v = UInt32(sectors).littleEndian
        try fh.write(contentsOf: Data(bytes: &v, count: 4))
    }

    /// Zerlegt das Image: [0, rootStart) → head.bin, die letzte Partition → root.img (dünn besetzt).
    static func extract(source: URL, gz: Bool, rootStart: Int64, rootLen: Int64, headURL: URL, rootURL: URL,
                        counter: ByteCounter, job: BuildJob) throws {
        let fh = try FileHandle(forReadingFrom: source)
        defer { try? fh.close() }
        var proc: Process?
        var pipeKeep: Pipe?
        var srcFD = fh.fileDescriptor
        if gz {
            guard let dec = Formats.decoder(for: source) else { throw BuildError(msg: "Das Image kann nicht entpackt werden (Werkzeug fehlt).") }
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: dec.exe); p.arguments = dec.args
            if dec.stdinFile { p.standardInput = fh }
            p.standardOutput = pipe; p.standardError = Pipe()
            try p.run(); job.setProc(p); proc = p; pipeKeep = pipe
            srcFD = pipe.fileHandleForReading.fileDescriptor
        }
        defer {
            if let p = proc { if p.isRunning { p.terminate() }; p.waitUntilExit() }
            job.setProc(nil); _ = pipeKeep
        }
        guard FileManager.default.createFile(atPath: headURL.path, contents: nil) else { throw BuildError(msg: "Arbeitsdatei konnte nicht angelegt werden.") }
        let hfd = open(headURL.path, O_WRONLY)
        guard hfd >= 0 else { throw BuildError(msg: "Arbeitsdatei konnte nicht geöffnet werden.") }
        defer { close(hfd) }
        let rfd = open(rootURL.path, O_RDWR | O_CREAT | O_TRUNC, 0o644)
        guard rfd >= 0, ftruncate(rfd, off_t(rootLen)) == 0 else { throw BuildError(msg: "Arbeitsdatei konnte nicht angelegt werden (Speicher voll?).") }
        defer { close(rfd) }

        let bufSize = 4 << 20
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 16)
        let zero = UnsafeMutableRawPointer.allocate(byteCount: 1 << 16, alignment: 16)
        memset(zero, 0, 1 << 16)
        defer { buf.deallocate(); zero.deallocate() }

        var pos: Int64 = 0
        let end = rootStart + rootLen
        while pos < end {
            if job.cancelled { throw BuildError(msg: "cancelled") }
            let n = read(srcFD, buf, Int(min(Int64(bufSize), end - pos)))
            if n < 0 { if errno == EINTR { continue }; throw BuildError(msg: "Lesefehler im Image.") }
            if n == 0 { throw BuildError(msg: "Das Image ist kürzer, als die Partitionstabelle angibt.") }
            var off = 0
            while off < n {
                let at = pos + Int64(off)
                if at < rootStart {
                    let take = Int(min(Int64(n - off), rootStart - at))
                    try writeAll(hfd, buf + off, take); off += take
                } else {
                    let take = n - off
                    if !sparseWrite(rfd, buf + off, take, at: at - rootStart, zero: zero) {
                        throw BuildError(msg: "Die Arbeitsdatei konnte nicht geschrieben werden (Speicher voll?).")
                    }
                    off += take
                }
            }
            pos += Int64(n); counter.add(Int64(n))
        }
    }

    /// Hängt die Dateien (je höchstens `limit` Bytes) aneinander und komprimiert sie mit gzip in `out`.
    static func compress(parts: [(URL, Int64)], out: FileHandle, counter: ByteCounter, job: BuildJob) throws {
        signal(SIGPIPE, SIG_IGN)
        let gz = Process(), inPipe = Pipe()
        let comp = compressor()
        gz.executableURL = URL(fileURLWithPath: comp.exe); gz.arguments = comp.args
        gz.standardInput = inPipe; gz.standardOutput = out; gz.standardError = Pipe()
        try gz.run(); job.setProc(gz)
        let wfd = inPipe.fileHandleForWriting.fileDescriptor
        let bufSize = 4 << 20
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 16)
        defer { buf.deallocate() }
        do {
            for (url, limit) in parts {
                let fd = open(url.path, O_RDONLY)
                guard fd >= 0 else { throw BuildError(msg: "Arbeitsdatei nicht lesbar.") }
                defer { close(fd) }
                var done: Int64 = 0
                while done < limit {
                    if job.cancelled { throw BuildError(msg: "cancelled") }
                    let n = read(fd, buf, Int(min(Int64(bufSize), limit - done)))
                    if n < 0 { if errno == EINTR { continue }; throw BuildError(msg: "Lesefehler in der Arbeitsdatei.") }
                    if n == 0 { break }
                    try writeAll(wfd, buf, n)
                    done += Int64(n); counter.add(Int64(n))
                }
            }
        } catch {
            try? inPipe.fileHandleForWriting.close()
            if gz.isRunning { gz.terminate() }
            gz.waitUntilExit(); job.setProc(nil)
            throw error
        }
        try? inPipe.fileHandleForWriting.close()
        gz.waitUntilExit(); job.setProc(nil)
        if job.cancelled { throw BuildError(msg: "cancelled") }
        guard gz.terminationStatus == 0 else { throw BuildError(msg: "Komprimieren fehlgeschlagen.") }
    }
}

/// Zählt Bytes, die durch eine Pipe laufen (thread-sicher).
final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n: Int64 = 0, halted = false
    var value: Int64 { lock.lock(); defer { lock.unlock() }; return n }
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return halted }
    func add(_ k: Int64) { lock.lock(); n += k; lock.unlock() }
    func stop() { lock.lock(); halted = true; lock.unlock() }
}

/// Kopiert src → dst in 4-MiB-Blöcken und zählt dabei. Schreibt nicht blockierend,
/// damit der Vorgang abgebrochen werden kann, auch wenn der Leser nicht mehr liest.
func pump(from src: Int32, to dst: Int32, counter: ByteCounter) {
    signal(SIGPIPE, SIG_IGN)
    let size = 4 << 20
    let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
    defer { buf.deallocate() }
    _ = fcntl(dst, F_SETFL, fcntl(dst, F_GETFL) | O_NONBLOCK)
    while !counter.stopped {
        let n = read(src, buf, size)
        if n < 0 { if errno == EINTR { continue }; return }
        if n == 0 { return }
        var off = 0
        while off < n {
            if counter.stopped { return }
            let w = write(dst, buf + off, n - off)
            if w < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN { var p = pollfd(fd: dst, events: Int16(POLLOUT), revents: 0); _ = poll(&p, 1, 200); continue }
                return
            }
            off += w
        }
        counter.add(Int64(n))
    }
}

/// Wie pump, aber liest nicht blockierend aus einer FIFO (die wir selbst auch zum Schreiben offen halten)
/// und hört nach `limit` Bytes auf. Zum Klonen: Wir kennen die Kartengröße.
func pumpLimited(from src: Int32, to dst: Int32, counter: ByteCounter, limit: Int64) {
    signal(SIGPIPE, SIG_IGN)
    let size = 4 << 20
    let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
    defer { buf.deallocate() }
    _ = fcntl(src, F_SETFL, fcntl(src, F_GETFL) | O_NONBLOCK)
    while !counter.stopped && counter.value < limit {
        let want = Int(min(Int64(size), limit - counter.value))
        let n = read(src, buf, want)
        if n < 0 {
            if errno == EINTR { continue }
            if errno == EAGAIN { var p = pollfd(fd: src, events: Int16(POLLIN), revents: 0); _ = poll(&p, 1, 200); continue }
            return
        }
        if n == 0 { usleep(50_000); continue }
        var off = 0
        while off < n {
            let w = write(dst, buf + off, n - off)
            if w < 0 { if errno == EINTR { continue }; return }
            off += w
        }
        counter.add(Int64(n))
    }
}

func pumpLimitedAsync(from src: Int32, to dst: Int32, counter: ByteCounter, limit: Int64) async {
    await withCheckedContinuation { c in
        DispatchQueue.global().async { pumpLimited(from: src, to: dst, counter: counter, limit: limit); c.resume() }
    }
}

func pumpAsync(from src: Int32, to dst: Int32, counter: ByteCounter) async {
    await withCheckedContinuation { c in
        DispatchQueue.global().async { pump(from: src, to: dst, counter: counter); c.resume() }
    }
}

@MainActor
final class FlashModel: ObservableObject {
    @Published var imageURL: URL?
    @Published var imageSize: Int64 = 0
    @Published var disks: [Disk] = []
    @Published var selectedID: String?
    @Published var phase: Phase = .idle { didSet { updateAwake() } }
    @Published var bytesWritten: Int64 = 0
    @Published var requiredBytes: Int64 = 0   // entpackte Image-Größe = Mindestgröße der Karte (0 = unbekannt)
    @Published var scanningRequired = false
    @Published var analysis: ImageAnalysis?
    @Published var analyzing = false
    @Published var totalBytes: Int64 = 0   // entpackte Gesamtgröße (0 = noch unbekannt)
    @Published var remaining: TimeInterval?
    @Published var speed: Double = 0
    @Published var confirming = false
    @Published var verify = true        // Nach dem Schreiben mit dem Image vergleichen
    @Published var mode: Mode = .write
    @Published var cloneOutput: URL?
    @Published var cloneSize: Int64 = 0     // Größe der fertigen .img.gz
    @Published var outputSize: Int64 = 0    // bisherige Größe der .img.gz während des Klonens
    @Published var verified = false     // Ergebnis: Vergleich erfolgreich abgeschlossen
    // Mehrstufiges Erstellen eines (ggf. verkleinerten) Images
    @Published var staged = false
    @Published var stageTitle = ""
    @Published var stageCounted = true
    @Published var stageFraction = 0.0
    @Published var options: [SizeOption] = []
    @Published var selectedOption: Int?
    @Published var choiceContext: ChoiceContext = .clone
    @Published var choiceUsed: Int64 = 0
    @Published var choiceTotal: Int64 = 0
    @Published var toolsOK = true
    @Published var builtOutput: URL?
    @Published var resultHash: String?
    @Published var resultHashLabel = ""
    @Published var cardsDone = 0                 // Karten, die mit demselben Image fertig sind
    @Published var imageProblem: String?
    @Published var expandFS = true               // Dateisystem nach dem Schreiben auf die Kartengröße erweitern
    @Published var enableSSH = false
    @Published var bootFiles: [URL] = []         // werden nach dem Schreiben auf die Boot-Partition kopiert
    @Published var customizeWarning: String?
    @Published var testBadAt: Int64?             // Kartentest: erste fehlerhafte Position, nil = fehlerfrei
    @Published var testTested: Int64 = 0
    @Published var writeStat: SpeedStat?          // gemessenes Ø-Schreibtempo
    @Published var readStat: SpeedStat?           // gemessenes Ø-Lesetempo

    private var workDir: URL?
    private var pollTask: Task<Void, Never>?
    private var srcURL: URL?
    private var srcGZ = false
    private var srcAnalysis: ImageAnalysis?
    private var cloneDir: URL?
    private var buildJob: BuildJob?
    private var customDone = false
    private var customizing = false
    private var activity: NSObjectProtocol?
    private var stageIndex = 0
    private var stageLo = 0.0, stageHi = 1.0

    var selectedDisk: Disk? { disks.first { $0.id == selectedID } }
    var progress: Double {
        if staged { return stageFraction }
        return totalBytes > 0 ? min(1, Double(bytesWritten) / Double(totalBytes)) : 0
    }
    var isBusy: Bool { phase == .writing || phase == .verifying || phase == .choosing }
    var canProceed: Bool {
        guard let sel = selectedOption, let o = options.first(where: { $0.id == sel }) else { return false }
        return o.targetGB == nil || toolsOK
    }
    var canShrinkImage: Bool {
        mode == .write && !isBusy && requiredBytes > 0 &&
        !makeOptions(analysis: analysis, total: requiredBytes, includeUnchanged: false).isEmpty
    }
    var isCompressed: Bool { imageURL.map { Formats.isCompressed($0) } ?? false }
    var imageFitsDisk: Bool {
        guard let d = selectedDisk else { return true }
        let need = requiredBytes > 0 ? requiredBytes : (isCompressed ? 0 : imageSize)
        return need <= d.size
    }
    /// Kleinste gängige Karten-Nennkapazität, die das Image fassen sollte (Karten haben etwas weniger nutzbar als aufgedruckt).
    var suggestedCardGB: Int? { requiredBytes > 0 ? Self.cardGB(for: requiredBytes) : nil }
    static func cardGB(for bytes: Int64) -> Int? {
        [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024].first { Double($0) * 1e9 * 0.98 >= Double(bytes) }
    }
    var canClone: Bool { selectedDisk != nil && !isBusy }
    var canStart: Bool { imageURL != nil && imageProblem == nil && selectedDisk != nil && imageFitsDisk && !isBusy }
    var expandSlot: Int? {
        guard mode == .write, let an = analysis, an.scheme == "MBR", let last = an.parts.last, last.fs == "ext4", last.slot >= 0 else { return nil }
        return last.slot
    }
    /// Auto-Erweitern ist sinnvoll, wenn die Karte merklich größer ist als das Image.
    var canExpand: Bool {
        guard expandSlot != nil, toolsOK, let d = selectedDisk, requiredBytes > 0 else { return false }
        return Double(d.size) > Double(requiredBytes) * 1.05
    }

    private func updateAwake() {
        let want = (phase == .writing || phase == .verifying) && Pref.bool(Pref.keepAwake, default: true)
        if want, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "SD-Flasher arbeitet an einer SD-Karte")
        } else if !want, let a = activity {
            ProcessInfo.processInfo.endActivity(a); activity = nil
        }
    }

    /// Mit demselben Image die nächste Karte beschreiben.
    func nextCard() {
        phase = .idle; verified = false; bytesWritten = 0
        resultHash = nil; customizeWarning = nil; selectedID = nil
        refreshDisks()
    }

    func setImage(_ url: URL) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let gz = Formats.isCompressed(url)
        imageURL = url; imageSize = size; totalBytes = gz ? 0 : size
        cardsDone = 0; resultHash = nil; customizeWarning = nil
        imageProblem = Formats.missingTool(for: url).map { "Für diese Datei wird „\($0)“ gebraucht. Installiere es in der Hilfe unter „Zusatzwerkzeuge“ (Menü Hilfe)." }
        AppLog.add("Image gewählt: \(url.lastPathComponent) (\(Self.fmt(size)))")
        requiredBytes = gz ? 0 : size; scanningRequired = gz && imageProblem == nil
        previewProc?.terminate(); previewProc = nil
        if gz && imageProblem == nil { scanRequired(url) }
        analysis = nil; analyzing = imageProblem == nil
        if imageProblem != nil { return }
        Task.detached {
            let result = ImageInspector.analyze(url, gz: gz)
            await MainActor.run {
                guard self.imageURL == url else { return }     // inzwischen anderes Image gewählt
                self.analysis = result; self.analyzing = false
            }
        }
        phase = .idle; bytesWritten = 0
    }

    // MARK: Laufwerke

    func refreshDisks() {
        Task.detached {
            let found = Self.listExternalDisks()
            await MainActor.run {
                self.disks = found
                if self.selectedDisk == nil { self.selectedID = found.count == 1 ? found[0].id : nil }
            }
        }
    }

    nonisolated static func plist(_ args: [String]) -> [String: Any]? {
        let p = Process(); let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        p.arguments = args; p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    nonisolated static func listExternalDisks() -> [Disk] {
        guard let list = plist(["list", "-plist", "physical"]),
              let entries = list["AllDisksAndPartitions"] as? [[String: Any]] else { return [] }
        return entries.compactMap { e in
            guard let id = e["DeviceIdentifier"] as? String,
                  let size = (e["Size"] as? NSNumber)?.int64Value else { return nil }
            let info = plist(["info", "-plist", id])
            // Interne Laufwerke mit APFS (= Systemplatte) niemals anbieten.
            let isInternal = (info?["Internal"] as? Bool) ?? true
            let parts = (e["Partitions"] as? [[String: Any]]) ?? []
            let hasAPFS = parts.contains { ($0["Content"] as? String)?.hasPrefix("Apple_APFS") == true }
            if isInternal && hasAPFS { return nil }
            if isInternal && size > 2_000_000_000_000 { return nil }
            let media = (info?["MediaName"] as? String) ?? ""
            let vol = (e["Partitions"] as? [[String: Any]])?.compactMap { $0["VolumeName"] as? String }.first ?? ""
            let name = [media, vol].first { !$0.isEmpty } ?? "Unbenannt"
            return Disk(id: id, name: name, size: size)
        }
    }

    // MARK: Schreiben
    //
    // Die App liest/entpackt das Image selbst (mit den Rechten des Benutzers – root darf z. B.
    // ~/Desktop nicht lesen) und schiebt die Daten durch eine Pipe an ein kleines Skript,
    // das als Administrator nur auf das Laufwerk schreibt.

    private var reader: Process?
    private var osa: Process?
    private var inputHandle: FileHandle?
    private var cancelled = false
    private var verifyStarted = false
    private var verifyAborted = false
    private var hashTask: Task<String?, Never>?
    private var hashProcs: [Process] = []
    private var scanProc: Process?
    private var previewProc: Process?
    private var counter = ByteCounter()

    func start() {
        guard let img = imageURL, let disk = selectedDisk else { return }
        let input: FileHandle
        do { input = try FileHandle(forReadingFrom: img) }
        catch { phase = .failed("Image kann nicht gelesen werden: \(error.localizedDescription)"); return }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sdflasher-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fifo = dir.appendingPathComponent("pipe")
        guard mkfifo(fifo.path, 0o600) == 0 else {
            phase = .failed("Pipe konnte nicht angelegt werden."); return
        }
        // O_RDWR: öffnet sofort, ohne auf den Leser zu warten.
        let fd = open(fifo.path, O_RDWR)
        guard fd >= 0 else { phase = .failed("Pipe konnte nicht geöffnet werden."); return }

        let script = dir.appendingPathComponent("flash.sh")
        try? Self.script.write(to: script, atomically: true, encoding: .utf8)

        // sudo statt "with administrator privileges": der Schreibprozess bleibt damit ein Kind
        // der App und erbt deren Datenschutz-Erlaubnis (Voller Festplattenzugriff).
        let askpass = dir.appendingPathComponent("askpass.sh")
        try? """
        #!/bin/bash
        /usr/bin/osascript -e 'text returned of (display dialog "SD-Flasher braucht dein Passwort, um auf die SD-Karte zu schreiben." default answer "" with hidden answer with icon caution buttons {"Abbrechen", "OK"} default button "OK" cancel button "Abbrechen")'
        """.write(to: askpass, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: askpass.path)

        let eject = Pref.bool(Pref.autoEject, default: true)
        let expand = canExpand && expandFS
        let custom = enableSSH || !bootFiles.isEmpty
        let slot = expandSlot ?? 0
        let osaP = Process(), osaErr = Pipe()
        osaP.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        osaP.arguments = ["-A", "/bin/bash", script.path, disk.device, dir.path, verify ? "1" : "0", eject ? "1" : "0",
                          expand ? "1" : "0", String(slot), String(disk.size),
                          ShrinkOps.tool("e2fsck") ?? "", ShrinkOps.tool("resize2fs") ?? "", custom ? "1" : "0"]
        var env = ProcessInfo.processInfo.environment
        env["SUDO_ASKPASS"] = askpass.path
        osaP.environment = env
        osaP.standardError = osaErr; osaP.standardOutput = Pipe(); osaP.standardInput = Pipe()
        AppLog.add("Schreiben: \(img.lastPathComponent) → \(disk.id) (\(disk.name), \(Self.fmt(disk.size))); Überprüfen=\(verify), Erweitern=\(expand), Boot-Anpassung=\(custom), Auswerfen=\(eject)")

        let readP = Process(), readErr = Pipe()
        let dec = Formats.decoder(for: img)
        readP.executableURL = URL(fileURLWithPath: dec?.exe ?? "/bin/cat"); readP.arguments = dec?.args ?? []
        let outPipe = Pipe()
        if dec?.stdinFile ?? true { readP.standardInput = input }
        readP.standardOutput = outPipe; readP.standardError = readErr
        let counter = ByteCounter(); self.counter = counter
        let srcFD = outPipe.fileHandleForReading.fileDescriptor

        phase = .writing; bytesWritten = 0; remaining = nil; speed = 0; cancelled = false
        verified = false; verifyStarted = false; verifyAborted = false; hashTask = nil
        resultHash = nil; customizeWarning = nil; customDone = false; customizing = custom; staged = false
        writeStat = nil; readStat = nil
        builtOutput = nil
        workDir = dir; inputHandle = input; osa = osaP; reader = readP
if isCompressed {
            if requiredBytes > 0 { totalBytes = requiredBytes }          // schon bei der Auswahl ermittelt
            else { totalBytes = 0; scanTotal(img) }
        } else { totalBytes = imageSize }
        pollTask = Task { await self.poll() }

        Task.detached {
            do { try osaP.run(); try readP.run() }
            catch {
                if osaP.isRunning { osaP.terminate() }
                close(fd); _ = outPipe
                await MainActor.run { self.finish(.failed("Konnte nicht gestartet werden.")) }
                return
            }
            let readerTask = Task.detached { () -> String in
                let pumpTask = Task.detached { await pumpAsync(from: srcFD, to: fd, counter: counter) }
                readP.waitUntilExit()
                let e = String(data: readErr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                await pumpTask.value
                close(fd)   // Schreibende der Pipe zu → dd bekommt EOF
                return e.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let osaTask = Task.detached { () -> String in
                osaP.waitUntilExit()
                counter.stop()
                if readP.isRunning { readP.terminate() }   // z. B. Passwortabfrage abgebrochen
                return String(data: osaErr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            }
            let readMsg = await readerTask.value
            let osaMsg = await osaTask.value
            let readStatus = readP.terminationStatus
            let status = (try? String(contentsOf: dir.appendingPathComponent("status"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            await self.conclude(osaMsg: osaMsg, status: status, readStatus: readStatus, readMsg: readMsg, dir: dir)
        }
    }

    /// Warnungen aus dem Admin-Skript (z. B. Erweitern nicht möglich) neben denen der Boot-Anpassung anzeigen.
    private func noteWarnings(_ dir: URL) {
        if let w = try? String(contentsOf: dir.appendingPathComponent("warn"), encoding: .utf8) {
            let t = w.trimmingCharacters(in: .whitespacesAndNewlines)
            customizeWarning = [customizeWarning, t].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            AppLog.add("Hinweis: \(t)")
        }
    }

    private func conclude(osaMsg: String, status: String, readStatus: Int32, readMsg: String, dir: URL) async {
        if verifyAborted { finish(.done); return }          // Überprüfung abgebrochen, Daten sind geschrieben
        if cancelled || osaMsg.contains("no password was provided") { finish(.idle); return }
        if status.hasPrefix("ERROR") { finish(.failed(String(status.dropFirst(6)))); return }
        if readStatus != 0 { finish(.failed("Image konnte nicht gelesen werden: \(readMsg)")); return }
        guard status == "OK" else { finish(.failed(osaMsg.isEmpty ? "Unbekannter Fehler." : osaMsg)); return }
        guard verify else { noteWarnings(dir); finish(.done); return }

        var imageHash: String?
        if let t = hashTask { imageHash = await t.value }
        let diskHash = (try? String(contentsOf: dir.appendingPathComponent("disk.sha"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if verifyAborted { finish(.done); return }
        guard let imageHash, !diskHash.isEmpty else {
            finish(.failed("Die Überprüfung konnte nicht abgeschlossen werden. Die Karte wurde beschrieben, aber nicht verglichen."))
            return
        }
        if imageHash == diskHash {
            verified = true; resultHash = imageHash; resultHashLabel = "SHA-256 des Images (entpackt)"
            AppLog.add("Überprüfung erfolgreich, SHA-256 \(imageHash)")
            noteWarnings(dir); finish(.done)
        }
        else { finish(.failed("Überprüfung fehlgeschlagen: Die Daten auf der Karte weichen vom Image ab. Die Karte ist möglicherweise defekt.")) }
    }

    /// Wie scanTotal, aber schon bei der Auswahl des Images – für den Tipp „Mindestgröße der Karte“.
    private func scanRequired(_ img: URL) {
        guard let inp = try? FileHandle(forReadingFrom: img) else { scanningRequired = false; return }
        let p = Process(), pipe = Pipe()
        guard let dec = Formats.decoder(for: img) else { return }
        p.executableURL = URL(fileURLWithPath: dec.exe); p.arguments = dec.args
        if dec.stdinFile { p.standardInput = inp }
        p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { scanningRequired = false; return }
        previewProc = p
        DispatchQueue.global().async {
            var total: Int64 = 0
            let fh = pipe.fileHandleForReading
            while true {
                let d = fh.readData(ofLength: 4 << 20)
                if d.isEmpty { break }
                total += Int64(d.count)
            }
            p.waitUntilExit()
            try? inp.close()
            let ok = p.terminationStatus == 0
            Task { @MainActor in
                guard self.imageURL == img else { return }     // inzwischen anderes Image gewählt
                self.scanningRequired = false
                if ok { self.requiredBytes = total }
            }
        }
    }

    /// Ermittelt im Hintergrund die entpackte Größe einer .gz-Datei (die Zahl im gzip-Footer reicht für > 4 GB nicht).
    /// Das geht viel schneller als das Schreiben auf die Karte; bis dahin ist die Restzeit unbekannt.
    private func scanTotal(_ img: URL) {
        guard let inp = try? FileHandle(forReadingFrom: img) else { return }
        let p = Process(), pipe = Pipe()
        guard let dec = Formats.decoder(for: img) else { return }
        p.executableURL = URL(fileURLWithPath: dec.exe); p.arguments = dec.args
        if dec.stdinFile { p.standardInput = inp }
        p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return }
        scanProc = p
        DispatchQueue.global().async {
            var total: Int64 = 0
            let fh = pipe.fileHandleForReading
            while true {
                let d = fh.readData(ofLength: 4 << 20)
                if d.isEmpty { break }
                total += Int64(d.count)
            }
            p.waitUntilExit()
            try? inp.close()
            let ok = p.terminationStatus == 0
            Task { @MainActor in if ok { self.totalBytes = total } }
        }
    }

    /// Zweiter Durchlauf: Image (ggf. entpackt) erneut lesen und SHA-256 bilden – parallel zum Zurücklesen der Karte.
    private func startVerify() {
        verifyStarted = true
        guard let img = imageURL, let input = try? FileHandle(forReadingFrom: img) else { return }
        try? inputHandle?.close(); inputHandle = input
        phase = .verifying; bytesWritten = 0; remaining = nil; speed = 0

        let r = Process(), h = Process(), mid1 = Pipe(), mid2 = Pipe(), out = Pipe()
        let dec = Formats.decoder(for: img)
        r.executableURL = URL(fileURLWithPath: dec?.exe ?? "/bin/cat"); r.arguments = dec?.args ?? []
        if dec?.stdinFile ?? true { r.standardInput = input }
        r.standardOutput = mid1; r.standardError = Pipe()
        h.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        h.arguments = ["-a", "256"]
        h.standardInput = mid2; h.standardOutput = out; h.standardError = Pipe()
        do { try r.run(); try h.run() } catch { return }
        hashProcs = [r, h]
        let c = ByteCounter(); counter = c
        let src = mid1.fileHandleForReading.fileDescriptor
        let wh = mid2.fileHandleForWriting
        hashTask = Task.detached { () -> String? in
            let pumpDone = Task.detached {
                await pumpAsync(from: src, to: wh.fileDescriptor, counter: c)
                try? wh.close()          // EOF für shasum
            }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            await pumpDone.value
            r.waitUntilExit(); h.waitUntilExit()
            guard r.terminationStatus == 0, h.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?.split(separator: " ").first.map(String.init)
        }
    }

    func cancel() {
        if phase == .choosing { cancelChoice(); return }
        if mode == .test {
            cancelled = true
            if let o = osa, o.isRunning { o.terminate() }
            return
        }
        if staged { buildJob?.cancel(); return }
        if mode == .clone {
            cancelled = true; counter.stop()
            if let o = osa, o.isRunning { o.terminate() }
            return
        }
        if phase == .verifying {
            verifyAborted = true
            for p in hashProcs where p.isRunning { p.terminate() }
            if let o = osa, o.isRunning { o.terminate() }
            return
        }
        cancelled = true
        if let r = reader, r.isRunning { r.terminate() }
        // Noch vor dem Start (Passwortabfrage offen)? Dann auch die Abfrage schließen.
        if let d = workDir, !FileManager.default.fileExists(atPath: d.appendingPathComponent("started").path),
           let o = osa, o.isRunning { o.terminate() }
    }

    private func finish(_ result: Phase) {
        pollTask?.cancel(); pollTask = nil
        try? inputHandle?.close(); inputHandle = nil
        reader = nil; osa = nil
        for p in hashProcs where p.isRunning { p.terminate() }
        if let sp = scanProc, sp.isRunning { sp.terminate() }
        hashProcs = []; hashTask = nil; scanProc = nil
        if result == .done { bytesWritten = totalBytes > 0 ? totalBytes : imageSize; remaining = 0 }
        if result == .done, mode == .write, builtOutput == nil { cardsDone += 1 }
        switch result {
        case .done: AppLog.add("Fertig")
        case .failed(let m): AppLog.add("Fehler: \(m)")
        case .idle: AppLog.add("Abgebrochen")
        default: break
        }
        phase = result
        staged = false; buildJob = nil
        if let d = workDir { try? FileManager.default.removeItem(at: d) }
        if let d = cloneDir { try? FileManager.default.removeItem(at: d) }
        workDir = nil; cloneDir = nil
        refreshDisks()
    }

    nonisolated static func bootMountPoint(_ disk: String) -> String? {
        guard let list = plist(["list", "-plist", disk]),
              let entries = list["AllDisksAndPartitions"] as? [[String: Any]],
              let parts = entries.first?["Partitions"] as? [[String: Any]] else { return nil }
        let mps = parts.compactMap { $0["MountPoint"] as? String }
        return mps.first { FileManager.default.fileExists(atPath: $0 + "/cmdline.txt") || FileManager.default.fileExists(atPath: $0 + "/config.txt") } ?? mps.first
    }

    /// Das Admin-Skript hat die Karte wieder eingehängt: SSH-Datei und eigene Dateien auf die Boot-Partition legen.
    private func applyCustomization() async {
        guard let d = workDir, let disk = selectedDisk else { return }
        var warn: String?
        var mount: String?
        for _ in 0..<20 {
            mount = await Task.detached { Self.bootMountPoint(disk.id) }.value
            if mount != nil { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        if let mp = mount {
            let fm = FileManager.default
            if enableSSH, !fm.createFile(atPath: mp + "/ssh", contents: Data()) { warn = "Die Datei „ssh“ konnte nicht angelegt werden." }
            for f in bootFiles {
                let dest = URL(fileURLWithPath: mp).appendingPathComponent(f.lastPathComponent)
                try? fm.removeItem(at: dest)
                do { try fm.copyItem(at: f, to: dest) }
                catch { warn = "„\(f.lastPathComponent)“ konnte nicht kopiert werden: \(error.localizedDescription)" }
            }
            AppLog.add("Boot-Partition \(mp): ssh=\(enableSSH), Dateien=\(bootFiles.map { $0.lastPathComponent })")
        } else {
            warn = "Die Boot-Partition wurde nicht gefunden; die Anpassungen wurden nicht übernommen."
        }
        customizeWarning = warn
        if let warn { AppLog.add("Hinweis: \(warn)") }
        FileManager.default.createFile(atPath: d.appendingPathComponent("customized").path, contents: nil)
    }

    /// Beim Überprüfen bestimmt das Zurücklesen der Karte das Tempo; dd meldet es per SIGINFO in rb.log.
    private static func readbackBytes(_ dir: URL, file: String = "rb.log") -> Int64 {
        guard let text = try? String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8),
              let re = try? NSRegularExpression(pattern: "(\\d+) bytes transferred") else { return 0 }
        let ns = text as NSString
        guard let m = re.matches(in: text, range: NSRange(location: 0, length: ns.length)).last else { return 0 }
        return Int64(ns.substring(with: m.range(at: 1))) ?? 0
    }

    /// Fortschritt = Anzahl der (entpackten) Bytes, die tatsächlich Richtung Karte laufen.
    private func poll() async {
        var lastBytes: Int64 = 0, lastTime = Date(), ema = 0.0
        var lastPhase = phase
        var t0: Date?, b0: Int64 = 0, tBytes: Int64 = 0       // Durchschnitt ab dem ersten Datenfluss (ohne Passwort-Wartezeit)
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(400))
            if mode == .write, verify, !verifyStarted, let d = workDir,
               FileManager.default.fileExists(atPath: d.appendingPathComponent("written").path) { startVerify() }
            if customizing, !customDone, let d = workDir,
               FileManager.default.fileExists(atPath: d.appendingPathComponent("mounted").path) {
                customDone = true
                Task { await self.applyCustomization() }
            }
            if phase != lastPhase { lastPhase = phase; lastBytes = 0; ema = 0; lastTime = Date(); t0 = nil; b0 = 0; tBytes = 0 }
            var b = counter.value
            if phase == .verifying, let d = workDir { b = Self.readbackBytes(d) }
            let now = Date(), dt = now.timeIntervalSince(lastTime)
            if dt > 0, b >= lastBytes {
                let inst = Double(b - lastBytes) / dt
                ema = ema == 0 ? inst : ema * 0.9 + inst * 0.1
                lastBytes = b; lastTime = now
            }
            bytesWritten = b; speed = ema
            if b > 0, t0 == nil { t0 = now; b0 = b; tBytes = b }
            if let start = t0, b > tBytes {
                tBytes = b
                let secs = now.timeIntervalSince(start)
                if secs >= 1 {
                    let st = SpeedStat(bytes: tBytes - b0, seconds: secs)
                    if phase == .verifying || mode == .clone { readStat = st } else if mode == .write { writeStat = st }
                }
            }
            if mode == .clone, let u = cloneOutput {
                outputSize = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? outputSize
            }
            if ema > 1, totalBytes > 0 { remaining = Double(max(0, totalBytes - b)) / ema }
        }
    }

    // MARK: Klonen (SD-Karte → Zwischenabbild → Auswahl der Kartengröße → .img.gz)
    //
    // 1) Das Admin-Skript liest die Karte roh in eine Pipe, die App legt sie als dünn besetzte Datei im Temp-Ordner ab.
    // 2) Das Zwischenabbild wird analysiert; der Benutzer wählt, für welche Kartengröße das Image passen soll.
    // 3) Daraus entsteht das .img.gz – unverändert oder mit verkleinertem Dateisystem.

    func startClone() {
        guard let disk = selectedDisk, canClone else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sdflasher-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fifo = dir.appendingPathComponent("pipe")
        guard mkfifo(fifo.path, 0o600) == 0 else { phase = .failed("Pipe konnte nicht angelegt werden."); return }
        let fd = open(fifo.path, O_RDWR)
        guard fd >= 0 else { phase = .failed("Pipe konnte nicht geöffnet werden."); return }

        let rawURL = dir.appendingPathComponent("card.img")
        let total = disk.size
        guard FileManager.default.createFile(atPath: rawURL.path, contents: nil) else { close(fd); phase = .failed("Zwischenabbild konnte nicht angelegt werden."); return }
        let rfd = open(rawURL.path, O_RDWR)
        guard rfd >= 0, ftruncate(rfd, off_t(total)) == 0 else { close(fd); phase = .failed("Zwischenabbild konnte nicht angelegt werden (Speicher voll?)."); return }

        let script = dir.appendingPathComponent("clone.sh")
        try? Self.cloneScript.write(to: script, atomically: true, encoding: .utf8)
        let askpass = dir.appendingPathComponent("askpass.sh")
        try? """
        #!/bin/bash
        /usr/bin/osascript -e 'text returned of (display dialog "SD-Flasher braucht dein Passwort, um die SD-Karte zu lesen." default answer "" with hidden answer with icon caution buttons {"Abbrechen", "OK"} default button "OK" cancel button "Abbrechen")'
        """.write(to: askpass, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: askpass.path)

        let osaP = Process(), osaErr = Pipe()
        osaP.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        osaP.arguments = ["-A", "/bin/bash", script.path, disk.device, dir.path]
        var env = ProcessInfo.processInfo.environment
        env["SUDO_ASKPASS"] = askpass.path
        osaP.environment = env
        osaP.standardError = osaErr; osaP.standardOutput = Pipe(); osaP.standardInput = Pipe()

        let counter = ByteCounter(); self.counter = counter
        phase = .writing; staged = false; bytesWritten = 0; remaining = nil; speed = 0; cancelled = false
        verified = false; builtOutput = nil; cloneOutput = nil; outputSize = 0; cloneSize = 0
        writeStat = nil; readStat = nil
        totalBytes = total; workDir = dir; osa = osaP; inputHandle = nil
        pollTask = Task { await self.poll() }

        Task.detached {
            do { try osaP.run() }
            catch {
                close(fd); close(rfd)
                await MainActor.run { self.finish(.failed("Konnte nicht gestartet werden.")) }
                return
            }
            let pumpTask = Task.detached { await pumpSparseAsync(from: fd, to: rfd, counter: counter, limit: total) }
            let osaTask = Task.detached { () -> String in
                osaP.waitUntilExit()
                counter.stop()                            // Skript beendet → Lesen beenden
                return String(data: osaErr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            }
            await pumpTask.value
            let osaMsg = await osaTask.value
            close(fd); close(rfd)
            let status = (try? String(contentsOf: dir.appendingPathComponent("status"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            await self.concludeClone(osaMsg: osaMsg, status: status, rawURL: rawURL, dir: dir, total: total)
        }
    }

    private func concludeClone(osaMsg: String, status: String, rawURL: URL, dir: URL, total: Int64) async {
        if cancelled || osaMsg.contains("no password was provided") { finish(.idle); return }
        if status.hasPrefix("ERROR") { finish(.failed(String(status.dropFirst(6)))); return }
        if counter.value < total {
            let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
            finish(.failed(free < (1 << 30) ? "Auf dem Mac ist nicht genug freier Speicher für das Zwischenabbild."
                                            : "Die Karte konnte nicht vollständig gelesen werden."))
            return
        }
        guard status == "OK" else { finish(.failed(osaMsg.isEmpty ? "Unbekannter Fehler." : osaMsg)); return }
        let result = await Task.detached { ImageInspector.analyze(rawURL, gz: false) }.value
        pollTask?.cancel(); pollTask = nil
        reader = nil; osa = nil
        srcURL = rawURL; srcGZ = false; srcAnalysis = result
        cloneDir = dir; workDir = nil                      // bleibt bis zum Ende erhalten (finish räumt auf)
        enterChoice(context: .clone, total: total)
        refreshDisks()
    }

    // MARK: Kartentest (schreibt Testmuster auf die ganze Karte, liest zurück und vergleicht)

    /// Passwortabfrage + sudo wie bei den anderen Aktionen.
    private static func makeSudo(dir: URL, script: String, args: [String], prompt: String) -> (Process, Pipe)? {
        let scriptURL = dir.appendingPathComponent("run.sh")
        let askpass = dir.appendingPathComponent("askpass.sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try "#!/bin/bash\n/usr/bin/osascript -e 'text returned of (display dialog \"\(prompt)\" default answer \"\" with hidden answer with icon caution buttons {\"Abbrechen\", \"OK\"} default button \"OK\" cancel button \"Abbrechen\")'\n"
                .write(to: askpass, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: askpass.path)
        } catch { return nil }
        let p = Process(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-A", "/bin/bash", scriptURL.path] + args
        var env = ProcessInfo.processInfo.environment
        env["SUDO_ASKPASS"] = askpass.path
        p.environment = env
        p.standardError = err; p.standardOutput = Pipe(); p.standardInput = Pipe()
        return (p, err)
    }

    func startTest() {
        guard let disk = selectedDisk, canClone else { return }
        let blocks = disk.size / 4_194_304
        guard blocks > 0 else { phase = .failed("Die Karte ist zu klein für den Test."); return }
        let total = blocks * 4_194_304
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sdflasher-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let (osaP, osaErr) = Self.makeSudo(dir: dir, script: Self.testScript, args: [disk.device, dir.path, String(total)],
                                                 prompt: "SD-Flasher braucht dein Passwort, um die SD-Karte zu testen.") else {
            phase = .failed("Der Test konnte nicht vorbereitet werden."); return
        }
        AppLog.add("Kartentest: \(disk.id) (\(disk.name), \(Self.fmt(disk.size)))")
        phase = .writing; staged = true; stageCounted = true; stageLo = 0; stageHi = 1; stageFraction = 0
        stageTitle = "Schritt 1 von 2 · Schreibe Testdaten …"
        bytesWritten = 0; totalBytes = total; remaining = nil; speed = 0; cancelled = false
        testBadAt = nil; testTested = total; builtOutput = nil
        writeStat = nil; readStat = nil
        workDir = dir; osa = osaP
        pollTask = Task { await self.testPoll(dir: dir, total: total) }

        Task.detached {
            do { try osaP.run() }
            catch { await MainActor.run { self.finish(.failed("Konnte nicht gestartet werden.")) }; return }
            osaP.waitUntilExit()
            let msg = String(data: osaErr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            func read(_ n: String) -> String {
                (try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            let status = read("status"), rc = read("cmp.rc"), out = read("cmp.out")
            await MainActor.run { self.concludeTest(osaMsg: msg, status: status, cmpRC: rc, cmpOut: out) }
        }
    }

    private func concludeTest(osaMsg: String, status: String, cmpRC: String, cmpOut: String) {
        if cancelled || osaMsg.contains("no password was provided") { finish(.idle); return }
        if status.hasPrefix("ERROR") { finish(.failed(String(status.dropFirst(6)))); return }
        guard status == "OK" else { finish(.failed(osaMsg.isEmpty ? "Unbekannter Fehler." : osaMsg)); return }
        if cmpRC == "0" {
            testBadAt = nil; AppLog.add("Kartentest: fehlerfrei"); finish(.done)
        } else if cmpRC == "1" {
            var at: Int64 = 0
            if let r = cmpOut.range(of: #"(?:char|byte) (\d+)"#, options: .regularExpression),
               let n = Int64(cmpOut[r].filter(\.isNumber)) { at = max(0, n - 1) }
            testBadAt = at; AppLog.add("Kartentest: Fehler ab Byte \(at)"); finish(.done)
        } else {
            finish(.failed("Der Vergleich konnte nicht abgeschlossen werden."))
        }
    }

    private func testPoll(dir: URL, total: Int64) async {
        var ema = 0.0, lastBytes: Int64 = 0, lastTime = Date(), lastPhase = 0
        var t0: Date?, b0: Int64 = 0, tBytes: Int64 = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            let reading = FileManager.default.fileExists(atPath: dir.appendingPathComponent("phase2").path)
            let ph = reading ? 2 : 1
            if ph != lastPhase {
                lastPhase = ph; lastBytes = 0; ema = 0; lastTime = Date(); t0 = nil; b0 = 0; tBytes = 0
                stageTitle = ph == 1 ? "Schritt 1 von 2 · Schreibe Testdaten …" : "Schritt 2 von 2 · Lese und vergleiche …"
            }
            let b = Self.readbackBytes(dir, file: reading ? "rd.log" : "wr.log")
            let now = Date(), dt = now.timeIntervalSince(lastTime)
            if dt > 0, b >= lastBytes {
                let inst = Double(b - lastBytes) / dt
                ema = ema == 0 ? inst : ema * 0.9 + inst * 0.1
                lastBytes = b; lastTime = now
            }
            bytesWritten = b; speed = ema
            if b > 0, t0 == nil { t0 = now; b0 = b; tBytes = b }
            if let start = t0, b > tBytes {
                tBytes = b
                let secs = now.timeIntervalSince(start)
                if secs >= 1 {
                    let st = SpeedStat(bytes: tBytes - b0, seconds: secs)
                    if ph == 1 { writeStat = st } else { readStat = st }
                }
            }
            stageFraction = (ph == 1 ? 0 : 0.5) + 0.5 * min(1, Double(b) / Double(max(1, total)))
            let left = Double(max(0, total - b)) + (ph == 1 ? Double(total) : 0)
            remaining = ema > 1 ? left / ema : nil
        }
    }

    static let testScript = #"""
    #!/bin/bash
    DEV="$1"; DIR="$2"; TOTAL="$3"
    case "$DEV" in /dev/disk[0-9]*) ;; *) echo "ERROR Ungültiges Ziel" > "$DIR/status"; exit 1;; esac
    diskutil unmountDisk "$DEV" >/dev/null 2>&1 || { echo "ERROR Laufwerk konnte nicht ausgehängt werden." > "$DIR/status"; exit 1; }
    RAW="/dev/r${DEV#/dev/}"
    BLOCKS=$((TOTAL / 4194304))
    umask 022
    trap 'pkill -f "dd (of|if)=$RAW" 2>/dev/null; exit 1' TERM
    # Reproduzierbarer Datenstrom (AES-CTR über Nullen): Schreiben und späteres Vergleichen nutzen denselben Strom
    gen() { /usr/bin/openssl enc -aes-128-ctr -K 00112233445566778899aabbccddeeff -iv 0123456789abcdef0123456789abcdef < /dev/zero 2>/dev/null; }
    touch "$DIR/started"
    ( gen | head -c "$TOTAL" | dd of="$RAW" ibs=1m obs=4m 2>"$DIR/wr.log"; echo "${PIPESTATUS[2]}" > "$DIR/wr.rc" ) &
    W=$!
    while kill -0 $W 2>/dev/null; do
      pkill -INFO -f "dd of=$RAW" 2>/dev/null
      sleep 0.5
    done
    wait $W
    if [ "$(cat "$DIR/wr.rc" 2>/dev/null)" != 0 ]; then
      MSG=$(grep -vE 'records|bytes transferred' "$DIR/wr.log" | tail -n 2 | tr '\n' ' ')
      echo "ERROR Schreiben fehlgeschlagen: $MSG" > "$DIR/status"; exit 1
    fi
    touch "$DIR/phase2"
    ( dd if="$RAW" bs=4m count="$BLOCKS" 2>"$DIR/rd.log" | cmp - <(gen | head -c "$TOTAL") > "$DIR/cmp.out" 2>&1; echo "${PIPESTATUS[1]}" > "$DIR/cmp.rc" ) &
    R=$!
    while kill -0 $R 2>/dev/null; do
      pkill -INFO -f "dd if=$RAW" 2>/dev/null
      sleep 0.5
    done
    wait $R
    diskutil eject "$DEV" >/dev/null 2>&1
    echo OK > "$DIR/status"
    """#

    // MARK: Auswahl der Kartengröße

    static func fmt(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    func makeOptions(analysis: ImageAnalysis?, total: Int64, includeUnchanged: Bool) -> [SizeOption] {
        var opts: [SizeOption] = []
        if let an = analysis, an.scheme == "MBR", let last = an.parts.last, last.fs == "ext4", last.slot >= 0, let minB = an.minBytes {
            for gb in [4, 8, 16, 32, 64, 128, 256] {
                let usable = Int64(Double(gb) * 1e9 * 0.98)
                if usable < total, usable >= minB + (256 << 20) {
                    opts.append(SizeOption(id: gb, targetGB: gb, title: "\(gb)-GB-Karte",
                                           subtitle: "Image höchstens \(Self.fmt(usable)) · Dateisystem wird angepasst"))
                }
            }
        }
        if includeUnchanged {
            opts.append(SizeOption(id: 0, targetGB: nil, title: "Unverändert",
                                   subtitle: "\(Self.fmt(total)) · nur für Karten mit mindestens dieser Größe"))
        }
        return opts
    }

    private func enterChoice(context: ChoiceContext, total: Int64) {
        choiceContext = context; choiceTotal = total
        toolsOK = ShrinkOps.tool("e2fsck") != nil && ShrinkOps.tool("resize2fs") != nil
        choiceUsed = srcAnalysis?.parts.reduce(0) { $0 + ($1.used ?? $1.size) } ?? 0
        options = makeOptions(analysis: srcAnalysis, total: total, includeUnchanged: context == .clone)
        selectedOption = (context == .clone || !toolsOK) ? options.last?.id : options.first?.id
        builtOutput = nil
        phase = .choosing
    }

    /// Vorhandenes Image auf eine kleinere Karte anpassen.
    func startImageChoice() {
        guard canShrinkImage, let url = imageURL else { return }
        srcURL = url; srcGZ = isCompressed; srcAnalysis = analysis; cloneDir = nil
        enterChoice(context: .image, total: requiredBytes)
    }

    func cancelChoice() { finish(.idle) }

    // MARK: Image erstellen (unverändert oder verkleinert)

    @discardableResult
    private func beginStage(_ idx: Int, _ title: String, lo: Double, hi: Double, total: Int64, counted: Bool) -> ByteCounter {
        AppLog.add(title)
        stageIndex = idx; stageTitle = title; stageLo = lo; stageHi = hi; stageCounted = counted
        totalBytes = total; stageFraction = lo; bytesWritten = 0
        let c = ByteCounter(); counter = c
        return c
    }

    func proceed() {
        guard canProceed, let sel = selectedOption, let opt = options.first(where: { $0.id == sel }), let src = srcURL else { return }
        let panel = NSSavePanel()
        var base: String
        if choiceContext == .clone {
            let stamp = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
            base = "\((selectedDisk?.name ?? "SD-Karte").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: " ", with: "-"))-\(stamp)"
        } else {
            base = imageURL?.lastPathComponent ?? "Image"
            for e in [".gz", ".xz", ".bz2", ".zip"] where base.lowercased().hasSuffix(e) { base = String(base.dropLast(e.count)) }
            if base.lowercased().hasSuffix(".img") { base = String(base.dropLast(4)) }
        }
        let ext = ShrinkOps.compressor().ext
        panel.nameFieldStringValue = base + (opt.targetGB.map { "-\($0)GB" } ?? "") + ".img." + ext
        panel.canCreateDirectories = true
        panel.message = "Wo soll das komprimierte Image gespeichert werden?"
        guard panel.runModal() == .OK, var out = panel.url else { return }
        if out.pathExtension.lowercased() != ext { out.appendPathExtension(ext) }
        let outURL = out
        guard FileManager.default.createFile(atPath: outURL.path, contents: nil),
              let outHandle = try? FileHandle(forWritingTo: outURL) else {
            phase = .failed("Die Zieldatei kann nicht angelegt werden."); return
        }

        let dir: URL
        if let d = cloneDir { dir = d } else {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("sdflasher-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        workDir = dir                                       // wird in finish() entfernt
        let job = BuildJob(); buildJob = job
        let gz = srcGZ, an = srcAnalysis, total = choiceTotal, gb = opt.targetGB
        let sum = Pref.bool(Pref.writeChecksum, default: true)
        resultHash = nil
        if choiceContext == .image { writeStat = nil; readStat = nil }
        AppLog.add("Image erstellen: \(outURL.lastPathComponent), Ziel \(gb.map { "\($0) GB" } ?? "unverändert"), Format \(ext)")

        builtOutput = nil; cloneOutput = outURL; outputSize = 0; cloneSize = 0
        phase = .writing; staged = true; verified = false; remaining = nil; speed = 0; bytesWritten = 0
        pollTask = Task { await self.stagePoll() }

        Task.detached {
            do {
                if let gb {
                    guard let an, let last = an.parts.last, last.slot >= 0,
                          let e2fsck = ShrinkOps.tool("e2fsck"), let resize = ShrinkOps.tool("resize2fs") else {
                        throw BuildError(msg: "e2fsprogs fehlt. Installiere es im Terminal mit: brew install e2fsprogs")
                    }
                    let rootStart = last.start, rootLen = last.size
                    let usable = Int64(Double(gb) * 1e9 * 0.98)
                    let newRoot = ((usable - rootStart) / 4096) * 4096
                    guard newRoot > 0 else { throw BuildError(msg: "Zielgröße zu klein.") }
                    let head = dir.appendingPathComponent("head.bin"), root = dir.appendingPathComponent("root.img")

                    var c = await self.beginStage(1, "Schritt 1 von 4 · Lese Daten …", lo: 0, hi: 0.30, total: rootStart + rootLen, counted: true)
                    try ShrinkOps.extract(source: src, gz: gz, rootStart: rootStart, rootLen: rootLen,
                                          headURL: head, rootURL: root, counter: c, job: job)

                    await self.beginStage(2, "Schritt 2 von 4 · Prüfe Dateisystem … (kann einige Minuten dauern)", lo: 0.30, hi: 0.40, total: 0, counted: false)
                    let (s1, o1) = try ShrinkOps.run(e2fsck, ["-f", "-y", root.path], job: job)
                    if job.cancelled { throw BuildError(msg: "cancelled") }
                    guard s1 < 4 else { throw BuildError(msg: "Die Dateisystem-Prüfung ist fehlgeschlagen: " + ShrinkOps.tail(o1)) }

                    await self.beginStage(3, "Schritt 3 von 4 · Verkleinere Dateisystem …", lo: 0.40, hi: 0.55, total: 0, counted: false)
                    let (s2, o2) = try ShrinkOps.run(resize, [root.path, "\(newRoot / 512)s"], job: job)
                    if job.cancelled { throw BuildError(msg: "cancelled") }
                    guard s2 == 0 else { throw BuildError(msg: "Das Verkleinern ist fehlgeschlagen: " + ShrinkOps.tail(o2)) }
                    try ShrinkOps.setSize(root, newRoot)
                    try ShrinkOps.patchMBR(head, slot: last.slot, sectors: newRoot / 512)

                    c = await self.beginStage(4, "Schritt 4 von 4 · Komprimiere …", lo: 0.55, hi: sum ? 0.92 : 1, total: rootStart + newRoot, counted: true)
                    try ShrinkOps.compress(parts: [(head, rootStart), (root, newRoot)], out: outHandle, counter: c, job: job)
                } else {
                    let c = await self.beginStage(1, "Komprimiere …", lo: 0, hi: sum ? 0.93 : 1, total: total, counted: true)
                    try ShrinkOps.compress(parts: [(src, total)], out: outHandle, counter: c, job: job)
                }
                try? outHandle.close()
                if sum {
                    // Prüfsumme der fertigen Datei; ein Fehler hier macht das Image nicht unbrauchbar.
                    await self.beginStage(5, "Berechne Prüfsumme …", lo: gb == nil ? 0.93 : 0.92, hi: 1, total: 0, counted: false)
                    if let h = try? ShrinkOps.sha256(of: outURL, job: job) {
                        try? "\(h)  \(outURL.lastPathComponent)\n".write(to: URL(fileURLWithPath: outURL.path + ".sha256"), atomically: true, encoding: .utf8)
                        await MainActor.run { self.resultHash = h; self.resultHashLabel = "SHA-256 der Datei" }
                        AppLog.add("SHA-256 \(h)  \(outURL.lastPathComponent)")
                    }
                }
                await self.concludeBuild(nil, out: outURL)
            } catch {
                try? outHandle.close()
                await self.concludeBuild(error, out: outURL)
            }
        }
    }

    private func concludeBuild(_ error: Error?, out: URL) {
        if let error {
            try? FileManager.default.removeItem(at: out)
            cloneOutput = nil
            let msg = (error as? BuildError)?.msg ?? error.localizedDescription
            if msg == "cancelled" || (buildJob?.cancelled ?? false) { finish(.idle) } else { finish(.failed(msg)) }
            return
        }
        cloneSize = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        builtOutput = out
        finish(.done)
    }

    private func stagePoll() async {
        var lastBytes: Int64 = 0, lastTime = Date(), ema = 0.0
        var lastStage = stageIndex
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(400))
            if stageIndex != lastStage { lastStage = stageIndex; lastBytes = 0; ema = 0; lastTime = Date() }
            let b = counter.value
            let now = Date(), dt = now.timeIntervalSince(lastTime)
            if stageCounted, dt > 0, b >= lastBytes {
                let inst = Double(b - lastBytes) / dt
                ema = ema == 0 ? inst : ema * 0.9 + inst * 0.1
                lastBytes = b; lastTime = now
            }
            let f = (stageCounted && totalBytes > 0) ? min(1, Double(b) / Double(totalBytes)) : 0
            stageFraction = stageLo + (stageHi - stageLo) * f
            bytesWritten = b
            speed = stageCounted ? ema : 0
            remaining = (stageCounted && ema > 1 && totalBytes > 0) ? Double(max(0, totalBytes - b)) / ema : nil
            if let u = cloneOutput {
                outputSize = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? outputSize
            }
        }
    }

    static let cloneScript = """
    #!/bin/bash
    DEV="$1"; DIR="$2"
    case "$DEV" in /dev/disk[0-9]*) ;; *) echo "ERROR Ungültiges Ziel" > "$DIR/status"; exit 1;; esac
    diskutil unmountDisk "$DEV" >/dev/null 2>&1 || { echo "ERROR Laufwerk konnte nicht ausgehängt werden." > "$DIR/status"; exit 1; }
    touch "$DIR/started"
    trap 'pkill -P $$ 2>/dev/null; exit 1' TERM
    umask 022
    dd if="/dev/r${DEV#/dev/}" of="$DIR/pipe" bs=4m 2>"$DIR/dd.log"
    RC=$?
    if [ $RC -ne 0 ]; then
      MSG=$(grep -vE 'records|bytes transferred' "$DIR/dd.log" | tail -n 2 | tr '\\n' ' ')
      echo "ERROR Lesen fehlgeschlagen: $MSG" > "$DIR/status"; exit 1
    fi
    diskutil mountDisk "$DEV" >/dev/null 2>&1
    echo OK > "$DIR/status"
    """

    // Läuft mit Administratorrechten und schreibt nur, was durch die Pipe kommt.
    static let script = #"""
    #!/bin/bash
    DEV="$1"; DIR="$2"; VERIFY="$3"; EJECT="$4"; EXPAND="$5"; SLOT="$6"; DISKBYTES="$7"; E2FSCK="$8"; RESIZE="$9"; CUSTOM="${10}"
    RAWDEV="/dev/r${DEV#/dev/}"
    case "$DEV" in /dev/disk[0-9]*) ;; *) echo "ERROR Ungültiges Ziel" > "$DIR/status"; exit 1;; esac
    diskutil unmountDisk "$DEV" >/dev/null 2>&1 || { echo "ERROR Laufwerk konnte nicht ausgehängt werden." > "$DIR/status"; exit 1; }
    touch "$DIR/started"
    dd if="$DIR/pipe" of="$RAWDEV" ibs=1m obs=4m 2>"$DIR/dd.log"
    RC=$?
    if [ $RC -ne 0 ]; then
      MSG=$(grep -vE 'records|bytes transferred' "$DIR/dd.log" | tail -n 2 | tr '\n' ' ')
      echo "ERROR Schreiben fehlgeschlagen: $MSG" > "$DIR/status"; exit 1
    fi
    if [ "$VERIFY" = 1 ]; then
      N=$(grep -Eo '^[0-9]+ bytes transferred' "$DIR/dd.log" | tail -n 1 | cut -d' ' -f1)
      if [ -z "$N" ]; then echo "ERROR Geschriebene Datenmenge unbekannt." > "$DIR/status"; exit 1; fi
      touch "$DIR/written"
      ( dd if="$RAWDEV" bs=1m 2>"$DIR/rb.log" | head -c "$N" | shasum -a 256 | cut -d' ' -f1 > "$DIR/disk.sha" ) &
      RB=$!
      while kill -0 $RB 2>/dev/null; do
        pkill -INFO -f "dd if=$RAWDEV" 2>/dev/null
        sleep 0.5
      done
      wait $RB
    fi
    sync
    # Letzte Partition auf die Kartengröße erweitern (Partitionstabelle + Dateisystem)
    if [ "$EXPAND" = 1 ] && [ -n "$E2FSCK" ] && [ -n "$RESIZE" ]; then
      dd if="$RAWDEV" of="$DIR/mbr.bin" bs=512 count=1 2>/dev/null
      OFF=$((446 + 16 * SLOT))
      START=$(od -An -t u4 -j $((OFF + 8)) -N 4 "$DIR/mbr.bin" | tr -d ' ')
      NEW=$((DISKBYTES / 512 - START))
      if [ "$NEW" -gt 0 ] && [ "$NEW" -lt 4294967295 ]; then
        printf "$(printf '\\%03o\\%03o\\%03o\\%03o' $((NEW & 255)) $(((NEW >> 8) & 255)) $(((NEW >> 16) & 255)) $(((NEW >> 24) & 255)))" | dd of="$DIR/mbr.bin" bs=1 seek=$((OFF + 12)) count=4 conv=notrunc 2>/dev/null
        dd if="$DIR/mbr.bin" of="$RAWDEV" bs=512 count=1 conv=notrunc 2>/dev/null
        sleep 2
        PART="${DEV}s$((SLOT + 1))"
        for i in 1 2 3 4 5 6 7 8 9 10; do [ -e "$PART" ] && break; sleep 1; done
        diskutil unmountDisk "$DEV" >/dev/null 2>&1
        { "$E2FSCK" -f -y "/dev/r${PART#/dev/}"; "$RESIZE" "/dev/r${PART#/dev/}"; } > "$DIR/expand.log" 2>&1 \
          || echo "Das Dateisystem konnte nicht auf die Kartengröße erweitert werden." > "$DIR/warn"
        if grep -q "Nothing to do" "$DIR/expand.log" 2>/dev/null; then
          echo "Das Dateisystem wurde nicht erweitert (macOS hat die neue Partitionsgröße noch nicht übernommen)." > "$DIR/warn"
        fi
      fi
    fi
    # Karte wieder einhängen, damit die App Dateien auf die Boot-Partition legen kann
    if [ "$CUSTOM" = 1 ]; then
      diskutil mountDisk "$DEV" >/dev/null 2>&1
      touch "$DIR/mounted"
      for i in $(seq 1 180); do [ -e "$DIR/customized" ] && break; sleep 1; done
      sync
    fi
    if [ "$EJECT" = 1 ]; then
      diskutil eject "$DEV" >/dev/null 2>&1
    elif [ "$CUSTOM" != 1 ]; then
      diskutil mountDisk "$DEV" >/dev/null 2>&1
    fi
    echo OK > "$DIR/status"
    """#

}
