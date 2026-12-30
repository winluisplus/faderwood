import AVFoundation
import FaderwoodCore

/// A file or folder of recorded loops that the user added. They stay where they are; a song gets its own copy.
public struct LoopFolder: Identifiable, Equatable, Sendable {
    public let url: URL, files: [URL], missing: Bool
    public var id: String { url.path }
    public var name: String { url.lastPathComponent }
    public static let kinds: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "caf", "m4a", "mp3", "flac"], most = 20_000

    public static func read(_ url: URL) -> LoopFolder {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return LoopFolder(url: url, files: [], missing: true) }
        guard isFolder.boolValue else { return LoopFolder(url: url, files: [url], missing: false) }
        var found: [URL] = []
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let u as URL in e where kinds.contains(u.pathExtension.lowercased()) { found.append(u); if found.count == most { break } }
        }
        return LoopFolder(url: url, files: found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }, missing: false)
    }
}

extension LoopInfo {
    /// Reads tempo and key from the file, then from its name, and last works the tempo out from the length.
    public init?(file url: URL) {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return nil }
        let seconds = Double(f.length) / f.processingFormat.sampleRate, name = url.deletingPathExtension().lastPathComponent
        let inside = Self.chunk(url)
        self.init(seconds: seconds, key: inside?.key ?? Self.key(in: name))
        if inside?.oneShot == true || name.range(of: "one[ _-]?shot", options: [.regularExpression, .caseInsensitive]) != nil { return }
        if let b = inside?.beats, b > 0, Self.speeds.contains(Double(b) * 60 / seconds) { bpm = Double(b) * 60 / seconds; return }
        if let t = Self.tempo(in: name, seconds: seconds) { bpm = t; return }
        // A whole number of bars between 80 and 160 beats a minute. Shorter is a single hit, longer is a song.
        for beats in [4.0, 8, 16, 32, 64] where (80..<160).contains(beats * 60 / seconds) { bpm = beats * 60 / seconds; guessed = true; return }
    }
    static func tempo(in name: String, seconds: Double) -> Double? {
        func first(_ pattern: String) -> [Double] {
            let r = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            return r.matches(in: name, range: NSRange(name.startIndex..., in: name)).compactMap { Range($0.range(at: 1), in: name).flatMap { Double(name[$0]) } }.filter(speeds.contains)
        }
        if let t = first("(?<![0-9.])([0-9]{2,3}(?:\\.[0-9]+)?)[ _-]?bpm").first ?? first("bpm[ _-]?([0-9]{2,3}(?:\\.[0-9]+)?)(?![0-9])").first { return t }
        // A number alone could be anything, so it has to fit the length.
        return first("(?<![0-9A-Za-z.])([0-9]{2,3})(?![0-9A-Za-z])").first { let b = seconds * $0 / 60; return b > 1.9 && abs(b - b.rounded()) < min(0.02 * b, 0.1) }
    }
    static func key(in name: String) -> Scale? {
        let r = try! NSRegularExpression(pattern: "(?<![A-Za-z#])([A-G])([#b♯♭]?)[ _-]?(major|minor|maj|min|m)(?![A-Za-z])")
        guard let m = r.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { return nil }
        func part(_ i: Int) -> String { Range(m.range(at: i), in: name).map { String(name[$0]) } ?? "" }
        let root = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][part(1)]! + (["#", "♯"].contains(part(2)) ? 1 : part(2).isEmpty ? 0 : 11)
        return Scale(root: root % 12, minor: !part(3).hasPrefix("maj"))
    }
    /// The notes that loop makers leave in WAV ("acid") and in AIFF and CAF files ("basc").
    static func chunk(_ url: URL) -> (beats: Int, key: Scale?, oneShot: Bool)? {
        guard let f = try? FileHandle(forReadingFrom: url) else { return nil }; defer { try? f.close() }
        func read(_ at: UInt64, _ n: Int) -> [UInt8]? { guard (try? f.seek(toOffset: at)) != nil, let d = try? f.read(upToCount: n), d.count == n else { return nil }; return [UInt8](d) }
        func big(_ b: ArraySlice<UInt8>) -> UInt64 { b.reduce(0) { $0 << 8 | UInt64($1) } }
        func little(_ b: ArraySlice<UInt8>) -> UInt64 { b.reversed().reduce(0) { $0 << 8 | UInt64($1) } }
        guard let h = read(0, 12) else { return nil }
        let kind = String(decoding: h[0..<4], as: UTF8.self), wav = kind == "RIFF", caf = kind == "caff"; guard wav || caf || kind == "FORM" else { return nil }
        var at: UInt64 = caf ? 8 : 12
        for _ in 0..<200 {
            guard let c = read(at, caf ? 12 : 8) else { return nil }
            let name = String(decoding: c[0..<4], as: UTF8.self), size = wav ? little(c[4..<8]) : big(c[4...]), body = at + UInt64(c.count)
            if wav, name == "acid", let b = read(body, 24) { let flags = little(b[0..<4]); return (Int(little(b[12..<16])), nil, flags & 1 == 1) }
            if !wav, name == "basc", let b = read(body, 18) {
                let root = Int(big(b[8..<10])), scale = big(b[10..<12]), once = big(b[16..<18]) == 2
                return (Int(clamping: big(b[4..<8])), root > 0 && (1...2).contains(scale) ? Scale(root: root % 12, minor: scale == 1) : nil, once)
            }
            guard size < UInt64(Int64.max) / 2 else { return nil }      // sound data that goes on to the end of the file
            at = body + size + (caf ? 0 : size & 1)
        }
        return nil
    }
}
