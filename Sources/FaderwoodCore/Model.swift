import Foundation

public let ticksPerQuarter = 960
public let sampleRate = 48_000.0

public struct Note: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Int          // ticks from the start of the clip's content; negative = trimmed away
    public var length: Int
    public var pitch: Int
    public var velocity: Int
    public init(start: Int, length: Int, pitch: Int, velocity: Int = 100) {
        self.start = start; self.length = length; self.pitch = pitch; self.velocity = velocity
    }
}

public struct DrumLane: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var pitch: Int
    public var steps: [Int]        // velocity per step, 0 = off
    public init(name: String, pitch: Int, steps: [Int]) { self.name = name; self.pitch = pitch; self.steps = steps }
}

public struct DrumPattern: Codable, Equatable, Sendable {
    public static let stepTicks = ticksPerQuarter / 4
    public var lanes: [DrumLane]
    public var swing = 0.0         // 0 straight ... 1 full triplet
    public var stepCount: Int { lanes.first?.steps.count ?? 16 }
    public var ticks: Int { stepCount * Self.stepTicks }

    public static let standardLanes: [(String, Int)] = [
        ("Kick", 36), ("Snare", 38), ("Clap", 39), ("Closed hat", 42), ("Open hat", 46),
        ("Low tom", 41), ("Mid tom", 45), ("High tom", 48), ("Rim", 37), ("Cowbell", 56), ("Crash", 49), ("Ride", 51),
    ]
    public init(steps: Int = 16) {
        lanes = Self.standardLanes.map { DrumLane(name: $0.0, pitch: $0.1, steps: Array(repeating: 0, count: steps)) }
    }
    public mutating func setStepCount(_ n: Int) {
        for i in lanes.indices {
            let old = lanes[i].steps
            // Growing repeats the pattern, so 16 to 32 keeps the groove going.
            lanes[i].steps = (0..<n).map { old.isEmpty ? 0 : old[$0 % old.count] }
        }
    }
    public var notes: [Note] {
        lanes.flatMap { lane in
            lane.steps.enumerated().compactMap { i, v in
                guard v > 0 else { return nil }
                let late = i % 2 == 1 ? Int(Double(Self.stepTicks) * swing / 3) : 0
                return Note(start: i * Self.stepTicks + late, length: Self.stepTicks / 2, pitch: lane.pitch, velocity: v)
            }
        }
    }
}

public struct AudioContent: Codable, Equatable, Sendable {
    public var file: String        // name inside the project's Audio folder
    public var offset: Int         // frames of the original recording at 48 kHz
    public var gain = 0.0          // dB
    public var fadeIn = 0.0        // seconds
    public var fadeOut = 0.0
    public var transpose = 0       // semitones
    public var cents = 0
    public var stretch = 1.0       // how long it lasts compared with the recording: 2 = twice as long
    public var followsTempo = false
    public var tuning: [SungNote] = []  // empty until a note is changed
    public var chords: Bool?            // whether to look for chords or one voice; nil lets the recording decide
    public var takes: [Take] = []       // when there are any, they are heard instead of `file`, and `offset` counts frames of their stack
    public var parts: [TakePart] = []   // which take is heard where; sorted, the first from 0
    public var warp: [WarpPoint] = []   // moments that were pinned in time; sorted. When there are any, `offset` counts frames after they are applied
    public init(file: String, offset: Int = 0) { self.file = file; self.offset = offset }
    public static let stretchRange = 0.25...4.0
    /// False when the recording is heard exactly as it was made.
    public var isProcessed: Bool { transpose != 0 || cents != 0 || abs(stretch - 1) > 1e-6 || isTuned || isWarped }
}
extension AudioContent {
    /// Projects from before format 2 have no pitch or time settings.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(file: try c.decode(String.self, forKey: .file), offset: try c.decode(Int.self, forKey: .offset))
        gain = try c.decode(Double.self, forKey: .gain); fadeIn = try c.decode(Double.self, forKey: .fadeIn); fadeOut = try c.decode(Double.self, forKey: .fadeOut)
        transpose = try c.decodeIfPresent(Int.self, forKey: .transpose) ?? 0; cents = try c.decodeIfPresent(Int.self, forKey: .cents) ?? 0
        let s = try c.decodeIfPresent(Double.self, forKey: .stretch) ?? 1; stretch = s.isFinite ? min(max(s, 1 / 32), 32) : 1
        followsTempo = try c.decodeIfPresent(Bool.self, forKey: .followsTempo) ?? false
        tuning = Self.tidied(try c.decodeIfPresent([SungNote].self, forKey: .tuning) ?? [])
        chords = try c.decodeIfPresent(Bool.self, forKey: .chords)
        takes = try c.decodeIfPresent([Take].self, forKey: .takes) ?? []; parts = try c.decodeIfPresent([TakePart].self, forKey: .parts) ?? []; tidyTakes()
        warp = try c.decodeIfPresent([WarpPoint].self, forKey: .warp) ?? []; tidyWarp()
    }
}

public enum ClipContent: Codable, Equatable, Sendable {
    case midi([Note]), pattern(DrumPattern), audio(AudioContent)
}

public struct Clip: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var start: Int
    public var length: Int
    /// When set, content repeats every `loopLength` ticks, starting `loopPhase` ticks in.
    public var loopLength: Int?
    public var loopPhase = 0
    public var muted = false
    public var once: Bool?              // in the clip grid: plays through one time instead of going round
    public var drummer: Drummer?        // when there is one, it writes the notes
    public var content: ClipContent
    public var end: Int { start + length }

    public init(name: String, start: Int, length: Int, content: ClipContent) {
        self.name = name; self.start = start; self.length = length; self.content = content
        if case .pattern(let p) = content { loopLength = p.ticks }
    }
    public var isAudio: Bool { if case .audio = content { return true } else { return false } }
    public var isPattern: Bool { if case .pattern = content { return true } else { return false } }

    /// The start of each pass through the content, relative to the clip. Not looped: one pass at 0.
    public var passes: [Int] {
        guard let loop = loopLength, loop > 0 else { return [0] }
        return Array(stride(from: -(loopPhase % loop), to: length, by: loop))
    }
    /// Notes as heard: loops unrolled, trimmed to the clip, relative to the clip start.
    public var soundingNotes: [Note] {
        let source: [Note]
        switch content {
        case .midi(let n): source = n
        case .pattern(let p): source = p.notes
        case .audio: return []
        }
        var out: [Note] = []
        for pass in passes {
            for n in source where n.start >= 0 && (loopLength == nil || n.start < loopLength!) {
                var m = n; m.start += pass
                guard m.start >= 0, m.start < length else { continue }
                m.length = min(m.length, length - m.start)
                out.append(m)
            }
        }
        return out.sorted { $0.start < $1.start }
    }
}

public enum AutomationTarget: String, Codable, CaseIterable, Sendable {
    case volume, pan, sendA, sendB, placeX, placeY, placeZ
    public static let room: [AutomationTarget] = [.placeX, .placeY, .placeZ]
    public var title: String {
        switch self { case .volume: "Volume"; case .pan: "Pan"; case .sendA: "Reverb send"; case .sendB: "Delay send"
        case .placeX: "Left and right"; case .placeY: "Front and back"; case .placeZ: "Height" }
    }
}
public struct AutomationPoint: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var tick: Int
    public var value: Double       // 0...1; pan is stored as 0 left, 0.5 centre, 1 right, and front and back as 0 back, 1 front
    public init(tick: Int, value: Double) { self.tick = tick; self.value = value }
}

public enum TrackKind: String, Codable, Sendable { case instrument, drums, audio, bus, master }

public struct Track: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var kind: TrackKind
    public var color = 0
    public var volume = Track.unity     // fader position 0...1
    public var pan = 0.0                // -1...1
    public var sendA = 0.0, sendB = 0.0
    public var place: Place?            // in a spatial mix; without one the sound comes from the front left and right
    public var low: Double?             // what the bass speaker of a spatial mix gets, as a fader position
    public var muted = false, soloed = false, armed = false, monitoring = false
    public var instrument: Instrument?
    public var clef: Score.Clef?            // how its score is written; nil chooses by its notes
    public var effects: [Effect] = []
    public var clips: [Clip] = []
    var grid: [Int: Clip]?              // the clip grid, by scene; see `slots`
    public var automation: [String: [AutomationPoint]] = [:]

    /// Fader position for 0 dB (gain = 2 * position cubed).
    public static let unity = pow(0.5, 1.0 / 3.0)
    public init(name: String, kind: TrackKind, color: Int = 0, instrument: Instrument? = nil) {
        self.name = name; self.kind = kind; self.color = color; self.instrument = instrument
    }
    public var playsNotes: Bool { kind == .instrument || kind == .drums }

    public func value(_ t: AutomationTarget) -> Double {
        switch t { case .volume: volume; case .pan: (pan + 1) / 2; case .sendA: sendA; case .sendB: sendB
        case .placeX: ((place?.x ?? pan) + 1) / 2; case .placeY: ((place?.y ?? 1) + 1) / 2; case .placeZ: place?.z ?? 0 }
    }
    public mutating func set(_ t: AutomationTarget, _ v: Double) {
        let v = min(max(v, 0), 1)
        switch t { case .volume: volume = v; case .pan: pan = v * 2 - 1; case .sendA: sendA = v; case .sendB: sendB = v
        case .placeX: place?.x = v * 2 - 1; case .placeY: place?.y = v * 2 - 1; case .placeZ: place?.z = v }
    }
    public static func decibels(_ position: Double) -> Double {
        position <= 0.001 ? -.infinity : 20 * log10(2 * pow(position, 3))
    }
    public static func faderText(_ position: Double) -> String {
        let d = decibels(position)
        return d < -80 ? "-∞" : String(format: "%.1f", abs(d) < 0.05 ? 0 : d)
    }
}

public struct Cycle: Codable, Equatable, Sendable {
    public var on = false, start = 0, end = ticksPerQuarter * 16
    public init(on: Bool = false, start: Int = 0, end: Int = ticksPerQuarter * 16) { self.on = on; self.start = start; self.end = end }
}

public struct Project: Codable, Equatable, Sendable {
    /// 2 added pitch and time on audio clips, 3 tempo and time signature changes, 4 tuned notes, 5 pads and mastering effects, 6 the spatial mix, 7 takes, gradual tempo changes, clips stretched in parts, notes tuned inside chords and a movie. A project is saved with the lowest that fits, so older versions can open it.
    public static let newestFormat = 9
    public var formatVersion = 1
    var neededFormat: Int {
        if scenes != nil || tracks.contains(where: { $0.grid != nil }) { return 9 }
        if channels.contains(where: { $0.instrument?.isNewest == true }) { return 8 }
        if movie != nil || tempoChanges.contains(where: { $0.length > 0 }) { return 7 }
        if tracks.contains(where: { $0.clips.contains { if case .audio(let a) = $0.content { return !a.takes.isEmpty || !a.warp.isEmpty || a.isChordTuned } else { return false } } }) { return 7 }
        if channels.contains(where: { $0.instrument?.isNewer == true }) { return 7 }
        if spatial || channels.contains(where: { $0.place != nil || $0.low != nil }) { return 6 }
        if channels.contains(where: { $0.instrument?.kind == .pads || $0.effects.contains { [.multiband, .width, .maximizer].contains($0.kind) } }) { return 5 }
        if tracks.contains(where: { $0.clips.contains { if case .audio(let a) = $0.content { return !a.tuning.isEmpty } else { return false } } }) { return 4 }
        return !tempoChanges.isEmpty || !signatureChanges.isEmpty ? 3 : tracks.contains { $0.clips.contains { if case .audio(let a) = $0.content { return a.isProcessed || a.followsTempo } else { return false } } } ? 2 : 1
    }
    public var tempo = 120.0                          // at the start
    public var beatsPerBar = 4, beatUnit = 4
    public internal(set) var tempoChanges: [TempoChange] = []            // sorted, all after the start
    public internal(set) var signatureChanges: [SignatureChange] = []
    public var tracks: [Track] = []
    public var buses: [Track]
    public var master: Track
    public var cycle = Cycle()
    public var metronome = true
    public var countInBars = 1
    public var key: Scale?                            // what loops are moved to; older versions leave it out
    public var spatial = false                        // heard and mastered in three dimensions; the stereo mix stays as it is

    public var movie: Movie?
    public internal(set) var scenes: [String]?         // names of the clip grid’s rows; empty ones go by their number

    public init() {
        var reverb = Track(name: "Reverb", kind: .bus), delay = Track(name: "Delay", kind: .bus)
        reverb.effects = [Effect(.reverb, overrides: ["Mix": 1])]
        delay.effects = [Effect(.delay, overrides: ["Mix": 1])]
        buses = [reverb, delay]
        master = Track(name: "Master", kind: .master)
        master.effects = [Effect(.limiter)]
    }

    /// The length of the first bar. See `bar(at:)` for the others.
    public var ticksPerBar: Int { bar(at: 0).length }
    public var contentEnd: Int { tracks.flatMap(\.clips).map(\.end).max() ?? 0 }
    public var channels: [Track] { tracks + buses + [master] }

    public func isAudible(_ t: Track) -> Bool {
        if t.kind == .bus || t.kind == .master { return !t.muted }
        return !t.muted && (t.soloed || !tracks.contains { $0.soloed })
    }
}

extension Project {
    /// Projects from before format 3 have one tempo and one time signature.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init()
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        tempo = try c.decode(Double.self, forKey: .tempo); beatsPerBar = try c.decode(Int.self, forKey: .beatsPerBar); beatUnit = try c.decode(Int.self, forKey: .beatUnit)
        tracks = try c.decode([Track].self, forKey: .tracks); buses = try c.decode([Track].self, forKey: .buses); master = try c.decode(Track.self, forKey: .master)
        cycle = try c.decode(Cycle.self, forKey: .cycle); metronome = try c.decode(Bool.self, forKey: .metronome); countInBars = try c.decode(Int.self, forKey: .countInBars)
        tempoChanges = try c.decodeIfPresent([TempoChange].self, forKey: .tempoChanges) ?? []
        signatureChanges = try c.decodeIfPresent([SignatureChange].self, forKey: .signatureChanges) ?? []
        spatial = try c.decodeIfPresent(Bool.self, forKey: .spatial) ?? false
        movie = try? c.decodeIfPresent(Movie.self, forKey: .movie); if let m = movie, !m.isSound { movie = nil }
        scenes = try c.decodeIfPresent([String].self, forKey: .scenes)
        key = try? c.decodeIfPresent(Scale.self, forKey: .key); if let k = key, !(0..<12).contains(k.root) { key = nil }
        if !tempoChanges.isEmpty || !signatureChanges.isEmpty { tidyChanges() }
    }
}
