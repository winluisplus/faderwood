import Foundation
import FaderwoodCore
import FaderwoodDSP

/// One instrument that can be fetched from a free library. Only the samples it uses are downloaded.
public struct RemoteInstrument: Identifiable, Hashable, Sendable {
    public var id: String { library.id + "/" + path }
    public let name, category: String, library: Library, path: String, layers: Int, megabytes: Int
    /// Where it lives once it is downloaded.
    public var folder: String { SoundLibrary.folderName(id) }
    public struct Library: Hashable, Sendable {
        public let id, title, licence, credit, repository, revision: String
        public var page: String { "https://github.com/" + repository }
        /// A public CDN first, then GitHub itself: either can be slow or limited on a shared connection.
        var sources: [String] { ["https://cdn.jsdelivr.net/gh/\(repository)@\(revision)/", "https://raw.githubusercontent.com/\(repository)/\(revision)/"] }
    }
    static let vsco = Library(id: "vsco2ce", title: "VSCO 2 Community Edition", licence: "CC0 (public domain)", credit: "Versilian Studios",
                              repository: "sgossner/VSCO-2-CE", revision: "6dd651d55dde97fd4028699be9d4481f26917891")
    static let salamander = Library(id: "salamander", title: "Salamander Grand Piano V3", licence: "CC BY 3.0", credit: "Alexander Holm, retuned by Markus Fiedler",
                              repository: "sfzinstruments/SalamanderGrandPiano", revision: "3382bf9496bba2486f5ab0de55a264d1dfc38404")
    static let virtuosity = Library(id: "virtuosity", title: "Virtuosity Drums", licence: "CC0 (public domain)", credit: "Versilian Studios and contributors",
                              repository: "sfzinstruments/virtuosity_drums", revision: "9f04cf9a734527edfbb0a4eee1f674e45bbf71bc")

    public static let catalog: [RemoteInstrument] = RemoteCatalog.all
    /// Every collection the catalog draws from, once.
    public static let libraries: [Library] = { var seen: Set<String> = []; return catalog.map(\.library).filter { seen.insert($0.id).inserted } }()
}

public struct InstalledInstrument: Codable, Identifiable, Hashable, Sendable {
    public var id: String { folder }
    public var name, category, folder, credit: String
    public var soundBank: String?       // file name when this is a SoundFont rather than an SFZ instrument
}

/// Keeps downloaded and user-added instruments in Application Support.
public final class SoundLibrary: @unchecked Sendable {   // stateless: everything lives on disk
    public let root: URL
    public init(root: URL) { self.root = root; try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    struct Manifest: Codable { var info: InstalledInstrument; var regions: [SFZRegion] }
    static func folderName(_ id: String) -> String { String(id.map { $0.isLetter || $0.isNumber ? $0 : "-" }) }
    public func isInstalled(_ r: RemoteInstrument) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(Self.folderName(r.id) + "/manifest.json").path) }

    public func installed() -> [InstalledInstrument] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { try? manifest($0.lastPathComponent).info }.sorted { $0.name < $1.name }
    }
    func manifest(_ folder: String) throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: root.appendingPathComponent(folder + "/manifest.json")))
    }
    public func remove(_ i: InstalledInstrument) throws { try FileManager.default.trashItem(at: root.appendingPathComponent(i.folder), resultingItemURL: nil) }

    // MARK: Installing

    typealias Fetch = @Sendable (String) async throws -> Data   // path relative to the library

    public func install(_ r: RemoteInstrument, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await build(folder: Self.folderName(r.id), info: { InstalledInstrument(name: r.name, category: r.category, folder: $0, credit: "\(r.library.title), \(r.library.credit), \(r.library.licence)") },
                        sfz: r.path, layers: r.layers, progress: progress) { path in
            try await Self.fetch(path, from: r.library)
        }
    }
    static func fetch(_ path: String, from library: RemoteInstrument.Library) async throws -> Data {
        guard let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?"))) else { throw URLError(.badURL) }
        let urls = library.sources.compactMap { URL(string: $0 + escaped) }
        for (i, u) in urls.enumerated() {
            do { return try await download(u, attempts: 3) }
            catch let e as URLError where e.code != .cancelled && e.code != .fileDoesNotExist && i + 1 < urls.count { continue }
        }
        throw URLError(.badURL)
    }
    /// A stalled connection is given up after 15 seconds so the retry can start, instead of the usual minute.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 15; c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()
    /// Retries when the connection drops or the server asks us to slow down.
    static func download(_ url: URL, attempts: Int) async throws -> Data {
        var wait = 1.0
        for attempt in 0..<attempts {
            do {
                let (d, response) = try await session.data(from: url)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 { return d }
                guard code == 429 || code >= 500 else { throw URLError(.fileDoesNotExist) }
                if let s = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) { wait = min(max(wait, s), 60) }
            } catch let e as URLError where e.code != .fileDoesNotExist && e.code != .cancelled && attempt + 1 < attempts {}
            try await Task.sleep(nanoseconds: UInt64(wait * 1e9)); wait = min(wait * 2, 30)
        }
        throw URLError(.timedOut)
    }
    /// Adds an instrument the user already has: an .sfz with its samples, or a SoundFont.
    public func add(_ file: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> InstalledInstrument {
        let name = file.deletingPathExtension().lastPathComponent, folder = "user-" + Self.folderName(name) + "-" + UUID().uuidString.prefix(6)
        if ["sf2", "dls"].contains(file.pathExtension.lowercased()) {
            let dir = root.appendingPathComponent(folder); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let local = "bank." + file.pathExtension.lowercased()
            try FileManager.default.copyItem(at: file, to: dir.appendingPathComponent(local))
            let info = InstalledInstrument(name: name, category: "My sounds", folder: folder, credit: "", soundBank: local)
            try JSONEncoder().encode(Manifest(info: info, regions: [])).write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
            return info
        }
        let dir = file.deletingLastPathComponent()
        try await build(folder: folder, info: { InstalledInstrument(name: name, category: "My sounds", folder: $0, credit: "") }, sfz: file.lastPathComponent, layers: 0, progress: progress) {
            try Data(contentsOf: dir.appendingPathComponent($0))
        }
        return try manifest(folder).info
    }

    /// Resolves "a/../b". Returns nil for a path that would leave the library.
    static func resolve(_ path: String, in dir: String) -> String? {
        var parts = dir.split(separator: "/").map(String.init)
        for p in path.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if p == "." { continue }
            if p == ".." { guard !parts.isEmpty else { return nil }; parts.removeLast() } else { parts.append(String(p)) }
        }
        return parts.joined(separator: "/")
    }

    static func regions(sfz: String, layers: Int, fetch: @escaping Fetch) async throws -> [SFZRegion] {
        let dir = sfz.split(separator: "/").dropLast().joined(separator: "/")
        let text = String(decoding: try await fetch(sfz), as: UTF8.self)
        // Includes can include more files, and their names can use definitions: parse until nothing new is asked for.
        var files: [String: String] = [:], regions: [SFZRegion] = []
        for _ in 0..<12 {
            var missing: Set<String> = []
            regions = SFZ.parse(text) { name in if let f = files[name] { return f }; missing.insert(name); return nil }
            if missing.isEmpty { break }
            try await withThrowingTaskGroup(of: (String, String).self) { group in
                var waiting = missing.sorted()[...]
                func start() {
                    guard let name = waiting.popFirst() else { return }
                    group.addTask {
                        guard let p = resolve(name, in: dir) else { return (name, "") }
                        do { return (name, String(decoding: try await fetch(p), as: UTF8.self)) }
                        catch let e as URLError where e.code != .fileDoesNotExist { throw e }   // offline: fail, don't install half an instrument
                        catch { return (name, "") }
                    }
                }
                for _ in 0..<4 { start() }
                while let (name, text) = try await group.next() { files[name] = text; start() }
            }
        }
        regions = regions.compactMap { r in guard let p = resolve(r.sample, in: dir) else { return nil }; var r = r; r.sample = p; return r }
        return layers > 0 ? SFZ.thin(regions, layers: layers) : regions
    }

    private func build(folder: String, info: (String) -> InstalledInstrument, sfz: String, layers: Int, progress: @escaping @Sendable (Double) -> Void, fetch: @escaping Fetch) async throws {
        var regions = try await Self.regions(sfz: sfz, layers: layers, fetch: fetch)
        guard !regions.isEmpty else { throw AudioError.unreadable(sfz) }
        let staging = root.appendingPathComponent(".staging-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        struct Sample: Sendable { let path, local: String; let ratio: Double; let loopStart, loopEnd: Int }
        let paths = Array(Set(regions.map(\.sample))).sorted()
        var done: [String: Sample] = [:]
        try await withThrowingTaskGroup(of: Sample.self) { group in
            var next = 0
            func start() {
                guard next < paths.count else { return }
                let path = paths[next], n = next; next += 1
                group.addTask {
                    let data = try await fetch(path)
                    let temp = staging.appendingPathComponent("in-\(n)." + (path.split(separator: ".").last.map(String.init) ?? "wav"))
                    try data.write(to: temp); defer { try? FileManager.default.removeItem(at: temp) }
                    let info = data.withUnsafeBytes { WavInfo($0) }
                    let rate = try AVRate.of(temp)
                    try AudioFiles.convert(temp, to: staging.appendingPathComponent("\(n).wav"), format: .int16)
                    return Sample(path: path, local: "\(n).wav", ratio: sampleRate / rate, loopStart: info?.loop?.0 ?? 0, loopEnd: info?.loop?.1 ?? 0)
                }
            }
            for _ in 0..<3 { start() }   // GitHub throttles clients that ask for many files at once
            while let s = try await group.next() { done[s.path] = s; progress(Double(done.count) / Double(paths.count)); start() }
        }
        for i in regions.indices {
            guard let s = done[regions[i].sample] else { continue }
            func scale(_ v: Int) -> Int { Int((Double(v) * s.ratio).rounded()) }
            var r = regions[i]
            r.sample = s.local; r.offset = scale(r.offset); r.end = r.end.map(scale)
            let a = r.loopStart ?? s.loopStart, b = r.loopEnd.map { $0 + 1 } ?? s.loopEnd
            let loops = r.loopMode.map { $0.hasPrefix("loop_") } ?? (s.loopEnd > 0)
            r.loopStart = loops ? scale(a) : nil; r.loopEnd = loops && b > a ? scale(b) : nil
            regions[i] = r
        }
        try JSONEncoder().encode(Manifest(info: info(folder), regions: regions)).write(to: staging.appendingPathComponent("manifest.json"))
        try Task.checkCancellation()
        let final = root.appendingPathComponent(folder)
        if FileManager.default.fileExists(atPath: final.path) { try FileManager.default.removeItem(at: final) }
        try FileManager.default.moveItem(at: staging, to: final)
    }

    // MARK: Loading

    public func loadZones(_ folder: String) throws -> ZoneSet {
        let m = try manifest(folder), dir = root.appendingPathComponent(folder)
        var sources: [String: AudioSource] = [:]
        for name in Set(m.regions.map(\.sample)) { sources[name] = try? AudioSource(dir.appendingPathComponent(name)) }
        return ZoneSet(m.regions.compactMap { r in sources[r.sample].map { (r, $0) } })
    }
}

import AVFoundation
enum AVRate {
    static func of(_ url: URL) throws -> Double {
        guard let f = try? AVAudioFile(forReading: url) else { throw AudioError.unreadable(url.lastPathComponent) }
        return f.fileFormat.sampleRate
    }
}

/// Sampler zones in engine form, together with the sample memory they point to.
public final class ZoneSet: @unchecked Sendable {   // immutable after init
    let zones: UnsafeMutableBufferPointer<OvZone>
    let sources: [AudioSource]
    public var count: Int { zones.count }
    public init(_ list: [(SFZRegion, AudioSource)], fetch: Bool = true) {
        sources = list.map(\.1)
        zones = .allocate(capacity: list.count)
        func u8(_ v: Int) -> UInt8 { UInt8(min(max(v, 0), 127)) }
        for (i, (r, s)) in list.enumerated() {
            zones.initializeElement(at: i, to: OvZone(
                source: s.raw, lowKey: u8(r.lokey), highKey: u8(r.hikey), lowVelocity: u8(r.lovel), highVelocity: u8(r.hivel),
                rootKey: Float(r.root), tuneCents: Float(r.tune), gain: Float(pow(10, r.volume / 20)), pan: Float(r.pan / 100),
                attack: Float(r.attack), hold: Float(r.hold), decay: Float(r.decay), sustain: Float(r.sustain / 100), release: Float(r.release),
                keyTrack: Float(r.keytrack / 100), velocityTrack: Float(r.veltrack / 100),
                offset: Int64(r.offset), end: Int64(r.end.map { $0 + 1 } ?? 0), loopStart: Int64(r.loopStart ?? 0), loopEnd: Int64(r.loopEnd ?? 0),
                oneShot: r.loopMode == "one_shot" ? 1 : 0, group: Int32(truncatingIfNeeded: r.group), offBy: Int32(truncatingIfNeeded: r.offBy),
                sequencePosition: Int32(r.seqPosition), sequenceLength: Int32(r.seqLength),
                randomLow: Float(r.lorand), randomHigh: r.hirand >= 1 ? 2 : Float(r.hirand), onRelease: r.trigger.hasPrefix("release") ? 1 : 0, reverse: r.reversed ? 1 : 0))
            if fetch { var raw = s.raw; ov_prefetch(&raw, Int64(r.offset), 24_000) }   // the first half second is always in memory
        }
    }
    deinit { zones.deallocate() }
}
