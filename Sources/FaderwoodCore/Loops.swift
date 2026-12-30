import Foundation

/// A short part that repeats, written as notes, so it follows any tempo and can be edited like everything else.
public struct Loop: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case drums = "Drums", percussion = "Percussion", bass = "Bass", chords = "Chords", melody = "Melody" }
    public let name: String, kind: Kind, style: String
    public let sound: String            // a sample pack for drums and percussion, otherwise an instrument
    public let bars: Int, notes: [Note], swing: Double
    public let minor: Bool, send: Double        // how much reverb a new track gets
    let steps: Int                      // per bar; only sixteenths can be shown as a step pattern
    public var id: String { "loop:" + name }
    public var isDrums: Bool { kind == .drums || kind == .percussion }
    public var length: Int { bars * 4 * ticksPerQuarter }
    public var instrument: Instrument? { isDrums ? nil : (Presets.synths + Presets.system).first { $0.instrument.name == sound }?.instrument }

    /// Where the fader of a new track starts, so that loops are about as loud beside each other as they should be.
    public var volume: Double { Self.volume(of: sound) }
    public static func volume(of sound: String) -> Double { Track.unity * pow(10, (LoopCatalog.levels[sound] ?? 0) / 60) }

    public static let all: [Loop] = read(LoopCatalog.text)
    /// What it becomes on a track. Drums turn into steps, with a row for each pad or drum that track has.
    public func clip(at start: Int, on instrument: Instrument?, key: Scale?) -> Clip {
        let step = DrumPattern.stepTicks
        guard isDrums, steps == 16 else {
            let shift = isDrums ? 0 : Scale(root: 0, minor: false).shift(to: key)
            return Clip(name: name, start: start, length: length, content: .midi(notes.map { Note(start: $0.start, length: $0.length, pitch: $0.pitch + shift, velocity: $0.velocity) }))
        }
        var p = instrument?.pads.map { DrumPattern(steps: bars * 16, pads: $0) } ?? DrumPattern(steps: bars * 16); p.swing = swing
        for n in notes {
            let i = p.lanes.firstIndex { $0.pitch == n.pitch } ?? { p.lanes.append(DrumLane(name: "Note \(n.pitch)", pitch: n.pitch, steps: Array(repeating: 0, count: bars * 16))); return p.lanes.count - 1 }()
            p.lanes[i].steps[n.start / step] = n.velocity
        }
        return Clip(name: name, start: start, length: length, content: .pattern(p))
    }

    // MARK: Reading the catalogue

    static func read(_ text: String) -> [Loop] {
        var out: [Loop] = [], head: [String] = [], body: [String] = []
        func finish() { if let l = parse(head, body) { out.append(l) }; body = [] }
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if let c = line.first, c == ">" || c == "=" || c.isNumber { body.append(line) } else { finish(); head = line.components(separatedBy: " | ") }
        }
        finish(); return out
    }
    private static func parse(_ head: [String], _ body: [String]) -> Loop? {
        guard head.count >= 4, let kind = Kind(rawValue: head[1]), !body.isEmpty else { return nil }
        let words = (head.count > 4 ? head[4] : "").split(separator: " ").map(String.init)
        func option(_ n: String) -> Double? { words.firstIndex(of: n).flatMap { $0 + 1 < words.count ? Double(words[$0 + 1]) : nil } }
        let steps = Int(option("steps") ?? 16), bar = 4 * ticksPerQuarter
        var notes: [Note] = [], bars = 0
        if kind == .drums || kind == .percussion {
            for line in body {
                let w = line.split(separator: " ", maxSplits: 1); guard w.count == 2, let pitch = Int(w[0]) else { return nil }
                let marks = w[1].filter { $0 != "|" && $0 != " " }; guard marks.count % steps == 0 else { return nil }
                bars = max(bars, marks.count / steps)
                for (i, c) in marks.enumerated() { if let v = ["X": 116, "x": 92, "o": 60][String(c)] { notes.append(Note(start: i * bar / steps, length: bar / steps / 2, pitch: pitch, velocity: v)) } }
            }
        } else {
            func split(_ s: String) -> [String] { s.dropFirst().split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
            func token(_ t: Substring) -> (numbers: [Int], velocity: Int)? {
                let n = t.trimmingCharacters(in: CharacterSet(charactersIn: "!-")).split(separator: ":").compactMap { Int($0) }
                return n.count >= 2 ? (n, t.hasSuffix("!") ? 110 : t.hasSuffix("-") ? 72 : 92) : nil
            }
            let rhythm = body.first { $0.hasPrefix(">") }?.dropFirst().split(separator: " ").compactMap(token), step = bar / 16
            guard let line = body.first(where: { $0.hasPrefix("=") }) else { return nil }
            for (b, s) in split(line).enumerated() {
                bars = b + 1
                if let rhythm {
                    let chord = s.split(separator: ",").compactMap { Int($0) }
                    for r in rhythm { for p in r.numbers.count > 2 ? [chord[r.numbers[2]]] : chord { notes.append(Note(start: b * bar + r.numbers[0] * step, length: r.numbers[1] * step - 20, pitch: p, velocity: r.velocity)) } }
                } else { for t in s.split(separator: " ").compactMap(token) where t.numbers.count == 3 { notes.append(Note(start: b * bar + t.numbers[0] * step, length: t.numbers[1] * step - 20, pitch: t.numbers[2], velocity: t.velocity)) } }
            }
        }
        return Loop(name: head[0], kind: kind, style: head[2], sound: head[3], bars: bars, notes: notes, swing: option("swing") ?? 0, minor: words.contains("minor"), send: option("send") ?? 0, steps: steps)
    }
}

extension Scale {
    /// The major scale with the same notes.
    var relative: Int { minor ? (root + 3) % 12 : root }
    /// The fewest semitones that bring music in this key onto the notes of another. A and C share theirs, so A minor to C major is none.
    public func shift(to key: Scale?) -> Int { guard let key else { return 0 }; let d = (key.relative - relative + 12) % 12; return d > 6 ? d - 12 : d }
}

/// What is known about a recorded loop.
public struct LoopInfo: Equatable, Sendable {
    public var seconds: Double
    public var bpm: Double?             // nil: it has no beat to follow, like a single hit
    public var key: Scale?
    public var guessed = false          // nothing said how fast it is, so its length decided
    public init(seconds: Double, bpm: Double? = nil, key: Scale? = nil, guessed: Bool = false) { self.seconds = seconds; self.bpm = bpm; self.key = key; self.guessed = guessed }
    /// Whole beats when the recording is close to that; most loops are a few samples off.
    public var beats: Double? { bpm.map { let b = seconds * $0 / 60, r = b.rounded(); return r >= 1 && abs(b - r) <= min(0.02 * r, 0.125) ? r : b } }
    public static let speeds = 40.0...300.0
}

extension Project {
    /// A recorded loop as a clip that fills whole beats and follows the song, in the song’s key when both are known.
    public func loopClip(name: String, file: String, frames: Int, info: LoopInfo, at start: Int) -> Clip {
        var a = AudioContent(file: file); let real = Double(frames)
        if let k = info.key, key != nil { a.transpose = k.shift(to: key) }
        guard let beats = info.beats, frames > 0 else { return Clip(name: name, start: start, length: max(1, ticks(samples(start) + Int64(frames)) - start), content: .audio(a)) }
        let per = samplesPerTick(at: start), wanted = beats * Double(ticksPerQuarter)
        a.followsTempo = true; a.stretch = min(max(wanted * per / real, AudioContent.stretchRange.lowerBound), AudioContent.stretchRange.upperBound)
        return Clip(name: name, start: start, length: max(1, Int((real * a.stretch / per).rounded())), content: .audio(a))
    }
    /// The first bar from `tick` on where a track has room for a clip.
    public func room(on track: UUID, for length: Int, from tick: Int) -> Int {
        let clips = channel(track)?.clips ?? []; var at = bar(at: tick).start
        while let c = clips.filter({ $0.start < at + length && $0.end > at }).max(by: { $0.end < $1.end }) { let b = bar(at: c.end); at = b.start >= c.end ? b.start : barStart(b.index + 1) }
        return at
    }
}
