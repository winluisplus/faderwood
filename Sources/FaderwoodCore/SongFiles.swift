import Foundation

/// Songs from other programs: MIDI files, both ways, and FL Studio projects.
public enum SongFileError: LocalizedError, Equatable {
    case notMidi, damagedMidi, frames, notFL, damagedFL, tooBig, empty
    public var errorDescription: String? {
        switch self {
        case .notMidi: "This isn’t a MIDI file."
        case .damagedMidi: "This MIDI file is damaged, so it can’t be read."
        case .frames: "This MIDI file counts film frames instead of beats. Faderwood can’t open those."
        case .notFL: "This isn’t an FL Studio project."
        case .damagedFL: "This FL Studio project can’t be read. It may be damaged, or from a version Faderwood doesn’t know. In FL Studio, export it as a MIDI file and open that instead."
        case .tooBig: "This file has more notes than Faderwood can open."
        case .empty: "There are no notes or sounds in this file."
        }
    }
}

/// A song read from another program’s file. Sound files stay names here: finding them is up to the app.
public struct ReadSong: Sendable {
    public struct Sound: Equatable, Sendable {
        public var path: String
        public var track: UUID          // the track it belongs to
        public var clips: [Span]        // where it plays; empty when the track’s notes play it
        public struct Span: Equatable, Sendable { public var start, length: Int; public var muted: Bool }
    }
    public var project: Project
    public var sounds: [Sound] = []
    /// What the file has and the project doesn’t, in words.
    public var missing: [String] = []
    static let limit = 400_000
    public static let types = ["mid", "midi", "flp"]

    public init(_ d: Data, type: String) throws { self = try type.lowercased() == "flp" ? FLFile.read(d) : MidiFile.read(d) }
    init(_ p: Project) { project = p }
}

struct Bytes {
    let d: [UInt8]; var at = 0; let end: Int
    init(_ d: [UInt8], _ r: Range<Int>? = nil) { self.d = d; at = r?.lowerBound ?? 0; end = r?.upperBound ?? d.count }
    var left: Int { end - at }
    mutating func byte() -> Int? { guard at < end else { return nil }; at += 1; return Int(d[at - 1]) }
    mutating func big(_ n: Int) -> Int? { guard n <= left else { return nil }; var v = 0; for _ in 0..<n { v = v << 8 | Int(d[at]); at += 1 }; return v }
    mutating func little(_ n: Int) -> Int? { guard n <= left else { return nil }; var v = 0; for k in 0..<n { v |= Int(d[at + k]) << (8 * k) }; at += n; return v }
    mutating func take(_ n: Int) -> Range<Int>? { guard n >= 0, n <= left else { return nil }; at += n; return at - n..<at }
    func little(_ n: Int, at k: Int) -> Int { (0..<n).reduce(0) { $0 | Int(d[k + $1]) << (8 * $1) } }
}

enum StandIn {
    static func system(_ program: Int, bank: Int = 0) -> Instrument? {
        let all = Presets.system.map(\.instrument)
        func find(_ b: Int) -> Instrument? { all.first { if case .soundBank(_, _, let p, let k)? = $0.source { return p == program && k == b } else { return false } } }
        guard var i = find(bank) ?? (bank == 128 ? nil : find(0)) else { return nil }; i.id = UUID(); return i
    }
    static func synth(_ name: String) -> Instrument { var i = Presets.synths.first { $0.instrument.name == name }!.instrument; i.id = UUID(); return i }
    static func kit() -> Instrument { var i = Presets.drums[0].instrument; i.id = UUID(); return i }
    static var piano: Instrument { system(0) ?? synth("Tine Piano") }

    /// The sound closest to what a part is called.
    static func named(_ text: String) -> Instrument {
        let t = text.lowercased(); func has(_ w: String...) -> Bool { w.contains(where: t.contains) }
        if has("piano", "keys", "keyz") { return piano }
        if has("bass", "808", "sub") { return synth("Round Sub") }
        if has("string", "violin", "cello") { return synth("Air Strings") }
        if has("pad", "choir", "atmos") { return synth("Warm Pad") }
        if has("pluck", "arp") { return synth("Short Pluck") }
        if has("bell", "glock") { return synth("Glass Bells") }
        if has("organ") { return synth("Drawbar Organ") }
        if has("lead", "synth", "saw", "osc") { return synth("Saw Lead") }
        if has("guitar") { return system(25) ?? piano }
        if has("flute") { return system(73) ?? piano }
        if has("brass", "trumpet", "horn") { return system(61) ?? piano }
        return piano
    }
    /// The drum a sound is called after, as a pitch of the drum kits.
    static func drum(_ text: String) -> Int? {
        let t = text.lowercased()
        let words: [(String, Int)] = [("kick", 36), ("snare", 38), ("snr", 38), ("clap", 39), ("open hat", 46), ("openhat", 46), ("open_hat", 46), ("ohat", 46), ("hihat", 42), ("hi-hat", 42), ("hat", 42), ("crash", 49), ("cymbal", 49),
                                      ("ride", 51), ("rim", 37), ("cowbell", 56), ("tom", 45), ("perc", 37), ("shaker", 42)]
        return words.first { t.contains($0.0) }?.1
    }
}

// MARK: MIDI files

public enum MidiFile {
    static func read(_ data: Data) throws -> ReadSong {
        var b = Bytes([UInt8](data))
        guard let head = b.take(4), b.d[head].elementsEqual("MThd".utf8) else { throw SongFileError.notMidi }
        guard let size = b.big(4), size >= 6, b.big(2) != nil, b.big(2) != nil, let division = b.big(2), b.take(size - 6) != nil else { throw SongFileError.damagedMidi }
        guard division & 0x8000 == 0 else { throw SongFileError.frames }
        guard division > 0 else { throw SongFileError.damagedMidi }
        func tick(_ t: Int) -> Int { Int((Double(t) * Double(ticksPerQuarter) / Double(division)).rounded()) }

        struct Part { var name = "", channel = 0, program = 0, volume = 100, pan = 64, notes: [Note] = [] }
        var parts: [Part] = [], tempos: [Int: Double] = [:], signatures: [Int: (Int, Int)] = [:], title: String?, total = 0, bends = false
        while b.left >= 8 {
            guard let kind = b.take(4), let n = b.big(4) else { break }
            // Some programs write a last track that is a little short; read what is there.
            let r = b.at..<min(b.at + n, b.end); b.at = r.upperBound
            guard b.d[kind].elementsEqual("MTrk".utf8) else { continue }
            var t = Bytes(b.d, r), now = 0, status = 0, name = "", mine: [Int: Part] = [:], order: [Int] = []
            var open: [Int: [(Int, Int)]] = [:], held: [Int: Set<Int>] = [:], waiting: [Int: [(Int, Int, Int)]] = [:]    // by channel and pitch; pedals; notes a pedal keeps sounding
            func variable() -> Int? { var v = 0; for _ in 0..<4 { guard let c = t.byte() else { return nil }; v = v << 7 | c & 127; if c < 128 { return v } }; return nil }
            func use(_ ch: Int) { if mine[ch] == nil { mine[ch] = Part(channel: ch); order.append(ch) } }
            func add(_ ch: Int, _ start: Int, _ end: Int, _ pitch: Int, _ velocity: Int) {
                use(ch); let s = tick(start); mine[ch]!.notes.append(Note(start: s, length: max(tick(end) - s, 10), pitch: pitch, velocity: velocity)); total += 1
            }
            func off(_ ch: Int, _ p: Int) {
                guard var o = open[ch << 7 | p], !o.isEmpty else { return }
                let (s, v) = o.removeFirst(); open[ch << 7 | p] = o
                if held[ch] != nil { waiting[ch, default: []].append((s, p, v)) } else { add(ch, s, now, p, v) }
            }
            func lift(_ ch: Int) { held[ch] = nil; for (s, p, v) in waiting.removeValue(forKey: ch) ?? [] { add(ch, s, now, p, v) } }
            reading: while t.left > 0 {
                guard let wait = variable(), let c = t.byte() else { break }
                now += wait; guard now < 1 << 40, total < ReadSong.limit else { throw SongFileError.tooBig }
                if c == 0xFF {
                    guard let k = t.byte(), let n = variable(), let r = t.take(n) else { break }
                    let v = r.map { Int(b.d[$0]) }
                    switch k {
                    case 0x03 where name.isEmpty: name = text(Array(b.d[r]))
                    case 0x51 where v.count == 3: let us = v[0] << 16 | v[1] << 8 | v[2]; if us > 0 { tempos[tick(now)] = tidy(us) }
                    case 0x58 where v.count >= 2 && v[1] < 5: signatures[tick(now)] = (v[0], 1 << v[1])
                    case 0x2F: break reading
                    default: break
                    }
                    status = 0; continue
                }
                if c == 0xF0 || c == 0xF7 { guard let n = variable(), t.take(n) != nil else { break }; status = 0; continue }
                var first = c; if c >= 0x80 { status = c; guard let x = t.byte() else { break }; first = x }
                guard status >= 0x80, status < 0xF0, first < 0x80 else { throw SongFileError.damagedMidi }
                let type = status >> 4, ch = status & 15
                if type == 12 { use(ch); if mine[ch]!.notes.isEmpty { mine[ch]!.program = first }; continue }
                if type == 13 { continue }
                guard let second = t.byte(), second < 128 else { break }
                switch type {
                case 9 where second > 0: if held[ch] != nil, let i = waiting[ch]?.firstIndex(where: { $0.1 == first }) { let w = waiting[ch]!.remove(at: i); add(ch, w.0, now, w.1, w.2) }; open[ch << 7 | first, default: []].append((now, second))
                case 8, 9: off(ch, first)
                case 11 where first == 64: if second >= 64 { held[ch] = held[ch] ?? [] } else { lift(ch) }
                case 11 where first == 7: use(ch); if mine[ch]!.notes.isEmpty { mine[ch]!.volume = second }
                case 11 where first == 10: use(ch); if mine[ch]!.notes.isEmpty { mine[ch]!.pan = second }
                case 14: if first != 0 || second != 64 { bends = true }
                default: break
                }
            }
            for (k, o) in open { for (s, v) in o { add(k >> 7, s, now, k & 127, v) } }
            for ch in Array(waiting.keys) { lift(ch) }
            let played = order.compactMap { mine[$0] }.filter { !$0.notes.isEmpty }
            if played.isEmpty { if title == nil, !name.isEmpty { title = name } }
            for var p in played { p.name = played.count == 1 ? name : ""; parts.append(p) }
        }
        guard !parts.isEmpty else { throw SongFileError.empty }

        var p = Project(); p.metronome = false
        set(&p, tempos, signatures)
        for part in parts {
            let drums = part.channel == 9, i = drums ? StandIn.system(part.program, bank: 128) ?? StandIn.system(0, bank: 128) ?? StandIn.kit() : StandIn.system(part.program) ?? StandIn.piano
            let id = p.addTrack(drums ? .drums : .instrument, name: part.name.isEmpty ? i.name : part.name, instrument: i)
            p.withChannel(id) { t in
                t.volume = min(Track.unity * pow(Double(part.volume) / 100, 2.0 / 3), 1); t.pan = part.pan == 64 ? 0 : max(-1, Double(part.pan - 64) / 63)
            }
            let c = p.wholeBars(part.notes, name: p.channel(id)!.name); p.withChannel(id) { $0.clips = [c] }
        }
        var s = ReadSong(p); if bends { s.missing.append("Pitch bends") }; return s
    }
    static func set(_ p: inout Project, _ tempos: [Int: Double], _ signatures: [Int: (Int, Int)]) {
        // Signatures first: each starts on a bar line, which depends on those before it.
        for (t, s) in signatures.sorted(by: { $0.key < $1.key }) where (1...32).contains(s.0) { p.placeChange(at: t, bpm: p.tempo(at: t), beats: s.0, unit: s.1) }
        for (t, bpm) in tempos.sorted(by: { $0.key < $1.key }) { let b = p.bar(at: t); p.placeChange(at: t, bpm: bpm, beats: b.beatsPerBar, unit: b.beatUnit) }
    }
    /// The file holds microseconds for each beat, so 123 comes back as 122.99997. Takes the roundest tempo that gives the same number.
    static func tidy(_ us: Int) -> Double {
        let bpm = 60_000_000 / Double(us)
        for k in [1.0, 10, 100, 1000] { let r = (bpm * k).rounded() / k; if r > 0, abs(60_000_000 / r - Double(us)) < 1 { return r } }
        return bpm
    }
    static func text(_ b: [UInt8]) -> String {
        (String(bytes: b, encoding: .utf8) ?? String(bytes: b, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .controlCharacters.union(.whitespaces))
    }

    // MARK: Writing

    /// Every part with its notes, name, volume and place, and the song’s tempo. Any music program can open it, FL Studio and Logic included.
    public static func write(_ p: Project) -> Data {
        var tracks: [[(Int, Int, [UInt8])]] = [], first: [(Int, Int, [UInt8])] = []       // time, order at that time, message
        func tempo(_ at: Int, _ bpm: Double) { let us = min(Int((60_000_000 / bpm).rounded()), 0xFF_FFFF); first.append((at, 1, [0xFF, 0x51, 3, UInt8(us >> 16), UInt8(us >> 8 & 255), UInt8(us & 255)])) }
        func signature(_ at: Int, _ n: Int, _ unit: Int) { first.append((at, 0, [0xFF, 0x58, 4, UInt8(clamping: n), UInt8(unit.trailingZeroBitCount), 24, 8])) }
        signature(0, p.beatsPerBar, p.beatUnit); for c in p.signatureChanges { signature(c.tick, c.beatsPerBar, c.beatUnit) }
        tempo(0, p.tempo)
        for (k, c) in p.tempoChanges.enumerated() {
            // MIDI files only know steps, so a gradual change becomes one every sixteenth.
            let next = k + 1 < p.tempoChanges.count ? p.tempoChanges[k + 1].tick : .max
            if c.length > 0 { for t in stride(from: c.tick, to: min(c.tick + c.length, next), by: ticksPerQuarter / 4) { tempo(t, p.tempo(at: t)) } }
            if c.tick + c.length < next { tempo(c.tick + c.length, c.bpm) }
        }
        tracks.append(first)
        var channel = -1
        for t in p.tracks where t.playsNotes {
            let notes = t.clips.filter { !$0.muted }.flatMap { c in c.soundingNotes.map { n in var n = n; n.start += c.start; return n } }
            guard !notes.isEmpty else { continue }
            var ch = 9
            if t.kind != .drums { channel = (channel + 1) % 15; ch = channel < 9 ? channel : channel + 1 }
            let name = Array(t.name.utf8.prefix(120)); var e: [(Int, Int, [UInt8])] = [(0, 0, [0xFF, 0x03, UInt8(name.count)] + name)]
            if case .soundBank(_, _, let program, let bank)? = t.instrument?.source, t.kind != .drums || bank == 128 { e.append((0, 1, [0xC0 | UInt8(ch), UInt8(program & 127)])) }
            e.append((0, 1, [0xB0 | UInt8(ch), 7, UInt8(min(max((100 * pow(t.volume / Track.unity, 1.5)).rounded(), 0), 127))]))
            e.append((0, 1, [0xB0 | UInt8(ch), 10, UInt8(min(max((64 + t.pan * 63).rounded(), 0), 127))]))
            for n in notes where (0...127).contains(n.pitch) {
                e.append((n.start, 3, [0x90 | UInt8(ch), UInt8(n.pitch), UInt8(min(max(n.velocity, 1), 127))])); e.append((n.start + max(n.length, 1), 2, [0x80 | UInt8(ch), UInt8(n.pitch), 64]))
            }
            tracks.append(e)
        }
        func big(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8(v >> (8 * $0) & 255) } }
        func variable(_ v: Int) -> [UInt8] { var out = [UInt8(v & 127)], v = v >> 7; while v > 0 { out.insert(UInt8(v & 127) | 128, at: 0); v >>= 7 }; return out }
        var out = Array("MThd".utf8) + big(6, 4) + big(1, 2) + big(tracks.count, 2) + big(ticksPerQuarter, 2)
        for t in tracks {
            var body: [UInt8] = [], now = 0
            for (at, _, m) in t.enumerated().sorted(by: { ($0.element.0, $0.element.1, $0.offset) < ($1.element.0, $1.element.1, $1.offset) }).map(\.element) { body += variable(at - now) + m; now = at }
            body += [0, 0xFF, 0x2F, 0]; out += Array("MTrk".utf8) + big(body.count, 4) + body
        }
        return Data(out)
    }
}

extension Project {
    /// A clip that starts and ends on bar lines around these notes, whose times count from the start of the song.
    func wholeBars(_ notes: [Note], name: String) -> Clip {
        let from = bar(at: notes.map(\.start).min() ?? 0).start, last = notes.map { $0.start + $0.length }.max() ?? 0, b = bar(at: max(last - 1, from)), to = b.start + b.length
        return Clip(name: name, start: from, length: to - from, content: .midi(notes.map { n in var n = n; n.start -= from; return n }.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }))
    }
}

// MARK: FL Studio projects

/// FL Studio doesn’t publish its format. What is read here follows what the PyFLP project found out: github.com/demberto/PyFLP.
enum FLFile {
    private struct Channel { var kind = 0, on = true, generator = "", name = "", path = "", volume = 10_000, pan = 6_400 }
    private struct Item { var start, source, length, track, offset: Int; var muted: Bool }
    private struct FLNote { var start, length, pitch, velocity: Int }

    static func read(_ data: Data) throws -> ReadSong {
        var b = Bytes([UInt8](data))
        guard let head = b.take(4), b.d[head].elementsEqual("FLhd".utf8) else { throw SongFileError.notFL }
        guard let size = b.little(4), size >= 6, b.take(4) != nil, let ppq = b.little(2), b.take(size - 6) != nil, ppq > 0,
              let mark = b.take(4), b.d[mark].elementsEqual("FLdt".utf8), let length = b.little(4), length <= b.left else { throw SongFileError.damagedFL }
        b = Bytes(b.d, b.at..<b.at + length)

        var version = [0, 0, 0], tempo = 0.0, coarse = 0, fine = 0, beats = 4, unit = 4, cut = false
        var channels: [Int: Channel] = [:], order: [Int] = [], ch: Int?, pattern = 0, notes: [Int: [Int: [FLNote]]] = [:], patternNames: [Int: String] = [:], slides = 0, total = 0
        var arrangement = 0, current: Int?, playlists: [Int: [Item]] = [:], lists: [Int] = [], offTracks: [Int: Set<Int>] = [:], strange = false
        var markers: [(at: Int, beats: Int, unit: Int)] = [], inMixer = false
        func string(_ r: Range<Int>) -> String {
            let raw = Array(b.d[r]), wide = version.lexicographicallyPrecedes([11, 5]) == false
            let s = wide ? String(bytes: raw, encoding: .utf16LittleEndian) : String(bytes: raw, encoding: .utf8) ?? String(bytes: raw, encoding: .windowsCP1252)
            return (s ?? "").trimmingCharacters(in: .controlCharacters.union(.whitespaces))
        }
        while b.left > 0 {
            let id = b.byte()!
            if id < 192 {
                guard let v = b.little(id < 64 ? 1 : id < 128 ? 2 : 4) else { throw SongFileError.damagedFL }
                switch id {
                case 64: ch = v; inMixer = false; if channels[v] == nil { channels[v] = Channel(); order.append(v) }
                case 21: if let c = ch, !inMixer { channels[c]!.kind = v }
                case 0: if let c = ch, !inMixer { channels[c]!.on = v != 0 }
                case 65: pattern = v
                case 156: tempo = Double(v) / 1000
                case 66: coarse = v
                case 93: fine = v
                case 17: beats = v
                case 18: unit = v
                case 30: cut = v != 0
                case 99: arrangement = v; ch = nil; inMixer = true; if !lists.contains(v) { lists.append(v) }
                case 100: current = v
                case 98: ch = nil; inMixer = true
                case 148: markers.append((v, 0, 0))
                case 33: if !markers.isEmpty { markers[markers.count - 1].beats = v }
                case 34: if !markers.isEmpty { markers[markers.count - 1].unit = v }
                default: break
                }
                continue
            }
            var n = 0, shift = 0
            while true { guard let c = b.byte(), shift < 35 else { throw SongFileError.damagedFL }; n |= (c & 127) << shift; shift += 7; if c < 128 { break } }
            guard let r = b.take(n) else { throw SongFileError.damagedFL }
            switch id {
            case 199: version = String(bytes: b.d[r], encoding: .ascii)?.split(separator: ".").prefix(3).map { Int($0.filter(\.isNumber)) ?? 0 } ?? version
            case 193: patternNames[pattern] = string(r)
            case 196: if let c = ch, !inMixer { channels[c]!.path = string(r) }
            case 201: if let c = ch, !inMixer { channels[c]!.generator = string(r) }
            case 192, 203: if let c = ch, !inMixer { channels[c]!.name = string(r) }
            case 219 where n >= 8: if let c = ch, !inMixer { channels[c]!.pan = b.little(4, at: r.lowerBound); channels[c]!.volume = b.little(4, at: r.lowerBound + 4) }
            case 224:
                guard n % 24 == 0 else { throw SongFileError.damagedFL }
                total += n / 24; guard total <= ReadSong.limit else { throw SongFileError.tooBig }
                for k in stride(from: r.lowerBound, to: r.upperBound, by: 24) {
                    if b.little(2, at: k + 4) & 8 != 0 { slides += 1; continue }      // a slide bends another note and makes no sound itself
                    let pitch = b.little(2, at: k + 12); guard pitch < 128 else { continue }
                    notes[pattern, default: [:]][b.little(2, at: k + 6), default: []].append(FLNote(start: b.little(4, at: k), length: b.little(4, at: k + 8), pitch: pitch, velocity: min(max(Int(b.d[k + 21]), 1), 127)))
                }
            case 233:
                if !lists.contains(arrangement) { lists.append(arrangement) }
                if n == 0 { continue }
                // Later versions add to the end of each item. The right size is the one that makes sense of them all.
                guard let step = [32, 60, 80, 88].first(where: { s in n % s == 0 && stride(from: r.lowerBound, to: r.upperBound, by: s).allSatisfy { b.little(2, at: $0 + 4) == 20_480 && b.little(2, at: $0 + 16) == 120 } }) else { strange = true; continue }
                let top = version.lexicographicallyPrecedes([12, 9, 1]) ? 199 : 500
                playlists[arrangement, default: []] += stride(from: r.lowerBound, to: r.upperBound, by: step).map { k in
                    let from = Int(Int32(truncatingIfNeeded: b.little(4, at: k + 24)))
                    return Item(start: b.little(4, at: k), source: b.little(2, at: k + 6), length: b.little(4, at: k + 8), track: top - b.little(2, at: k + 12), offset: from, muted: b.little(2, at: k + 18) & 0x2000 != 0)
                }
            case 238 where n >= 13: ch = nil; inMixer = true; if b.d[r.lowerBound + 12] == 0 { offTracks[arrangement, default: []].insert(b.little(4, at: r.lowerBound)) }
            default: break
            }
        }
        guard total > 0 || channels.values.contains(where: { !$0.path.isEmpty }) else { throw SongFileError.empty }

        func tick(_ t: Int) -> Int { Int((Double(t) * Double(ticksPerQuarter) / Double(ppq)).rounded()) }
        var p = Project(); p.metronome = false
        if tempo == 0, coarse > 0 { tempo = Double(coarse) + Double(fine) / 1000 }
        var signatures = [0: (beats, unit)]; for m in markers where m.at >= 1 << 27 && m.beats > 0 { signatures[tick(m.at - 1 << 27)] = (m.beats, m.unit) }
        MidiFile.set(&p, tempo > 0 ? [0: tempo] : [:], signatures.filter { [1, 2, 4, 8, 16].contains($0.value.1) })

        let list = current.flatMap { lists.indices.contains($0) ? lists[$0] : nil } ?? lists.first ?? 0, off = offTracks[list] ?? []
        var items = (playlists[list] ?? []).map { i in var i = i; i.muted = i.muted || off.contains(i.track); return i }, unplaced = false
        if items.isEmpty {
            // Nothing in the playlist: the patterns one after another, each in whole bars.
            var at = 0; unplaced = true
            for n in notes.keys.sorted() {
                let end = notes[n]!.values.joined().map { $0.start + max($0.length, ppq / 4) }.max() ?? 0, bar = max(ppq * 4 * beats / max(unit, 1), 1), length = max((end + bar - 1) / bar, 1) * bar
                items.append(Item(start: at, source: 20_480 + n, length: length, track: 0, offset: -1, muted: false)); at += length
            }
        }
        items.sort { ($0.start, $0.track) < ($1.start, $1.track) }

        var s = ReadSong(p), clips: [Int: [[Clip]]] = [:], spans: [Int: [ReadSong.Sound.Span]] = [:], automation = false, trimmed = false, made = 0
        for i in items {
            // FL writes −1 when nothing is cut off, as a whole number or as a fraction.
            let offset = i.offset > 0 ? i.offset : 0
            guard i.length > 0, i.length < 1 << 28, i.start < 1 << 28 else { continue }
            if i.source <= 20_480 {
                guard let c = channels[i.source] else { continue }
                if c.kind == 5 || c.path.isEmpty { automation = true; continue }
                if offset > 0 { trimmed = true }
                spans[i.source, default: []].append(.init(start: tick(i.start), length: tick(i.length), muted: i.muted)); continue
            }
            let n = i.source - 20_480
            for (c, all) in notes[n] ?? [:] {
                let heard: [Note] = all.compactMap { x in
                    var from = x.start - offset, length = x.length > 0 ? x.length : max(ppq / 4, 1)      // no length: placed in the step sequencer
                    if from < 0 { guard cut, from + length > 0 else { return nil }; length += from; from = 0 }
                    guard from < i.length else { return nil }
                    return Note(start: tick(from), length: max(tick(min(length, i.length - from)), 10), pitch: x.pitch, velocity: x.velocity)
                }
                guard !heard.isEmpty else { continue }
                made += heard.count; guard made <= ReadSong.limit else { throw SongFileError.tooBig }
                var clip = Clip(name: patternNames[n].flatMap { $0.isEmpty ? nil : $0 } ?? "Pattern \(n)", start: tick(i.start), length: tick(i.length), content: .midi(heard.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }))
                clip.muted = i.muted
                // Two at once need a track each.
                var lanes = clips[c] ?? []
                if let free = lanes.firstIndex(where: { $0.last!.end <= clip.start }) { lanes[free].append(clip) } else { lanes.append([clip]) }
                clips[c] = lanes
            }
        }
        for c in order where channels[c]!.kind != 5 {
            let k = channels[c]!, file = k.path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map { ($0 as NSString).deletingPathExtension } ?? ""
            let name = !k.name.isEmpty ? k.name : !file.isEmpty ? file : !k.generator.isEmpty ? k.generator : "Channel \(c + 1)"
            func place(_ t: inout Track) {
                // FL’s knob rests at 10,000 of 12,800.
                t.volume = min(Track.unity * Double(min(max(k.volume, 0), 12_800)) / 10_000, 1); t.pan = min(max((Double(k.pan) - 6_400) / 6_400, -1), 1); t.muted = !k.on
            }
            for lane in clips[c] ?? [] {
                let drum = k.generator.isEmpty || !k.path.isEmpty ? StandIn.drum(name) ?? StandIn.drum(file) : StandIn.drum(name)
                let id = s.project.addTrack(drum == nil ? .instrument : .drums, name: name, instrument: drum != nil ? StandIn.kit() : k.generator == "FL Keys" ? StandIn.piano : StandIn.named(name + " " + k.generator))
                s.project.withChannel(id) { t in
                    place(&t); t.clips = lane
                    // Without the sound itself, a drum of the kit plays it.
                    if let drum, k.path.isEmpty { t.play(on: drum) }
                }
                if !k.path.isEmpty { s.sounds.append(.init(path: k.path, track: id, clips: [])) }
            }
            if let at = spans[c] { let id = s.project.addTrack(.audio, name: name); s.project.withChannel(id) { place(&$0) }; s.sounds.append(.init(path: k.path, track: id, clips: at)) }
        }
        guard !s.project.tracks.isEmpty else { throw SongFileError.empty }
        if strange { s.missing.append("The playlist’s arrangement") } else if unplaced { s.missing.append("An arrangement (the playlist is empty, so the patterns follow each other)") }
        if automation { s.missing.append("Automation") }
        if slides > 0 { s.missing.append("Slide notes") }
        if trimmed { s.missing.append("Where trimmed audio clips start") }
        return s
    }
}
extension Track {
    /// Moves every note to one drum.
    public mutating func play(on pitch: Int) {
        for i in clips.indices { if case .midi(let n) = clips[i].content { clips[i].content = .midi(n.map { var n = $0; n.pitch = pitch; return n }) } }
    }
    /// When a sampled sound can’t be found: the drum it is called after, if any.
    public mutating func standIn(for path: String) { if kind == .drums { play(on: StandIn.drum(name) ?? StandIn.drum(path) ?? 36) } }
}
