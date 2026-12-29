import Foundation

public enum ProjectError: LocalizedError {
    case newerVersion(Int), unreadable(String)
    public var errorDescription: String? {
        switch self {
        case .newerVersion: "This project was made with a newer version of Faderwood. Update Faderwood to open it."
        case .unreadable(let why): "This project can’t be read. \(why)"
        }
    }
}

/// An `.faderwood` folder: project.json, autosave.json while there are unsaved changes, and Audio/.
public struct ProjectFile: Equatable, Sendable {
    public let url: URL
    public init(_ url: URL) { self.url = url }
    public var audio: URL { url.appendingPathComponent("Audio", isDirectory: true) }
    var main: URL { url.appendingPathComponent("project.json") }
    var autosave: URL { url.appendingPathComponent("autosave.json") }
    public var name: String { url.deletingPathExtension().lastPathComponent }

    public func create() throws { try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true) }
    private func write(_ p: Project, _ to: URL) throws {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        var p = p; p.formatVersion = p.neededFormat
        try e.encode(p).write(to: to, options: .atomic)
    }
    public func save(_ p: Project) throws { try create(); try write(p, main); try? FileManager.default.removeItem(at: autosave) }
    public func autosave(_ p: Project) throws { try create(); try write(p, autosave) }
    public func discardAutosave() { try? FileManager.default.removeItem(at: autosave) }

    private func read(_ u: URL) throws -> Project {
        struct Version: Decodable { var formatVersion: Int }
        let d: Data
        do { d = try Data(contentsOf: u) } catch { throw ProjectError.unreadable("Its project file is missing.") }
        if let v = try? JSONDecoder().decode(Version.self, from: d), v.formatVersion > Project.newestFormat { throw ProjectError.newerVersion(v.formatVersion) }
        do { var p = try JSONDecoder().decode(Project.self, from: d); p.formatVersion = 1; return p } catch { throw ProjectError.unreadable("Its project file is damaged.") }
    }
    /// `recovered` is true when unsaved work from an earlier session was found.
    public func load() throws -> (project: Project, recovered: Bool) {
        if FileManager.default.fileExists(atPath: autosave.path), let p = try? read(autosave) { return (p, true) }
        return (try read(main), false)
    }
    /// Takes left behind when the app stopped in the middle of recording.
    public func interruptedTakes() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: audio, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasSuffix(".recording.wav") }
    }
    public func freshAudioName(_ base: String) -> String {
        let clean = base.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        var name = clean + ".wav", n = 2
        while FileManager.default.fileExists(atPath: audio.appendingPathComponent(name).path) { name = "\(clean) \(n).wav"; n += 1 }
        return name
    }
}

/// Writes WAV files whose header is brought up to date as data arrives, so a crash loses at most a second.
public final class WavWriter {
    public enum Format { case float32, int16, int24 }
    private let handle: FileHandle, channels: Int, format: Format
    public private(set) var frames = 0
    private var sinceHeader = 0
    private let rate: Double
    public init(_ url: URL, rate: Double, channels: Int, format: Format = .float32) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        self.rate = rate; self.channels = channels; self.format = format
        try handle.write(contentsOf: header())
    }
    private var width: Int { switch format { case .float32: 4; case .int16: 2; case .int24: 3 } }
    private func header() -> Data {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(clamping: v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        let bytes = frames * channels * width
        d.append(contentsOf: "RIFF".utf8); u32(36 + bytes); d.append(contentsOf: "WAVEfmt ".utf8); u32(16)
        u16(format == .float32 ? 3 : 1); u16(channels); u32(Int(rate.rounded())); u32(Int(rate.rounded()) * channels * width); u16(channels * width); u16(width * 8)
        d.append(contentsOf: "data".utf8); u32(bytes)
        return d
    }
    /// Interleaved samples.
    public func write(_ s: UnsafeBufferPointer<Float>) throws {
        guard !s.isEmpty else { return }
        switch format {
        case .float32: try handle.write(contentsOf: UnsafeRawBufferPointer(s))
        case .int16:
            let v = s.map { Int16(max(-32768, min(32767, (Double($0) * 32767 + Double.random(in: -0.5...0.5) + Double.random(in: -0.5...0.5)).rounded()))).littleEndian }
            try v.withUnsafeBytes { try handle.write(contentsOf: $0) }
        case .int24:
            var d = Data(capacity: s.count * 3)
            for x in s { let v = Int32(max(-8388608, min(8388607, (Double(x) * 8388607).rounded()))); d.append(UInt8(truncatingIfNeeded: v)); d.append(UInt8(truncatingIfNeeded: v >> 8)); d.append(UInt8(truncatingIfNeeded: v >> 16)) }
            try handle.write(contentsOf: d)
        }
        frames += s.count / channels; sinceHeader += s.count / channels
        if Double(sinceHeader) > rate { sinceHeader = 0; try patch() }
    }
    private func patch() throws { let end = try handle.offset(); try handle.seek(toOffset: 0); try handle.write(contentsOf: header()); try handle.seek(toOffset: end) }
    public func close() throws { try patch(); try handle.close() }
}
