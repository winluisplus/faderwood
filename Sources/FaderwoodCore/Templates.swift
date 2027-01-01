import Foundation

/// A song to begin from: a tempo, sounds that suit a style, and eight bars to build on. The parts are ordinary clips, and the beat is written by the drummer.
public struct SongTemplate: Identifiable, Equatable, Sendable {
    public let name: String, style: Drummer.Style?, tempo: Double, key: Scale
    /// Where the faders of the welcome window stand for it, 0 to 1: drums, bass, chords, lead, voice, and the whole mix.
    public let mix: [Double]
    let chords: Part, bass: Part, lead: String, steps: [Int], colour: Colour
    public var id: String { name }

    /// A sound and its rhythm, one character for each sixteenth: x plays, o plays an octave higher, - holds and . is silent.
    struct Part: Equatable, Sendable { let sound, rhythm: String }
    enum Colour: Sendable { case triads, sevenths, power }

    /// The steps of the scale its chords stand on, from 0, a bar for each.
    private init(_ name: String, _ style: Drummer.Style?, _ tempo: Double, _ root: Int, minor: Bool = true, _ steps: [Int], _ colour: Colour = .triads, chords: (String, String), bass: (String, String), lead: String, mix: [Double]) {
        self.name = name; self.style = style; self.tempo = tempo; key = Scale(root: root, minor: minor); self.steps = steps; self.colour = colour
        self.chords = Part(sound: chords.0, rhythm: chords.1); self.bass = Part(sound: bass.0, rhythm: bass.1); self.lead = lead; self.mix = mix
    }
    public static let all: [SongTemplate] = [
        .init("House", .house, 124, 9, [0, 5, 2, 6], chords: ("House Piano", "x--x--x---x--x--"), bass: ("Deep House Bass", "..x-..x-..x-..o-"), lead: "Poly Pluck", mix: [0.78, 0.66, 0.58, 0.36, 0.48, 0.7]),
        .init("Techno", .techno, 132, 5, [0, 0, 5, 0], chords: ("Dub Chord", "...x......x....."), bass: ("Analog Bass", ".xxx.xxx.xxx.xxo"), lead: "Tech Stab", mix: [0.9, 0.74, 0.34, 0.5, 0.16, 0.8]),
        .init("Pop", .pop, 116, 0, minor: false, [0, 4, 5, 3], chords: ("Grand Piano", "x-------x---x---"), bass: ("Finger Bass", "x-----x-x-----x-"), lead: "Soft Square", mix: [0.58, 0.5, 0.62, 0.52, 0.86, 0.7]),
        .init("Hip-hop", .hipHop, 90, 2, [0, 3, 5, 4], .sevenths, chords: ("Dusty Tines", "x---------x-----"), bass: ("Round Sub", "x-----..x.x-...."), lead: "G Funk Lead", mix: [0.76, 0.7, 0.46, 0.32, 0.8, 0.66]),
        .init("Trap", .trap, 140, 1, [0, 0, 5, 4], chords: ("Night Drive", "x---------------"), bass: ("Classic 808", "x-----....x--..."), lead: "Frost Bell", mix: [0.72, 0.92, 0.3, 0.48, 0.76, 0.74]),
        .init("Reggaeton", .reggaeton, 94, 11, [0, 5, 2, 6], chords: ("Tropical Pluck", "x..x..x.x..x..x."), bass: ("Clean 808", "x-----x-x-----x-"), lead: "Steel Drum Synth", mix: [0.84, 0.68, 0.52, 0.4, 0.74, 0.7]),
        .init("Drum and bass", .drumAndBass, 174, 4, [0, 5, 3, 6], chords: ("Glass Pad", "x---------------"), bass: ("Wide Reese", "x---------x-x---"), lead: "Super Pluck", mix: [0.88, 0.82, 0.38, 0.44, 0.28, 0.78]),
        .init("Rock", .rock, 130, 4, [0, 2, 6, 3], .power, chords: ("Overdriven Guitar", "x-x-x-x-x-x-x-x-"), bass: ("Picked Bass", "x-x-x-x-x-x-x-x-"), lead: "Distortion Guitar", mix: [0.72, 0.56, 0.8, 0.6, 0.7, 0.76]),
        .init("Funk", .funk, 106, 2, [0, 0, 3, 0], .sevenths, chords: ("Funky Clav", "x..x.x....x..x.."), bass: ("Slap Bass", "x..x..o...x.x.o."), lead: "Eighties Brass", mix: [0.64, 0.82, 0.56, 0.46, 0.5, 0.68]),
        .init("Lo-fi", .hipHop, 78, 5, minor: false, [3, 2, 1, 0], .sevenths, chords: ("Tape Keys", "x-----------x---"), bass: ("Upright Bass", "x-------x---x---"), lead: "Music Box Synth", mix: [0.46, 0.5, 0.66, 0.34, 0.24, 0.54]),
        .init("Ambient", nil, 80, 2, minor: false, [0, 4, 1, 3], .sevenths, chords: ("Seaside Pad", "x---------------"), bass: ("Pedal Bass", "x---------------"), lead: "Glass Bells", mix: [0.1, 0.34, 0.8, 0.58, 0.4, 0.5]),
    ]

    public static let bars = 8
    /// When the kick and the snare or clap play in its first bar, to draw it.
    public var beat: (kick: [Bool], snare: [Bool]) {
        func hits(_ roles: [Drummer.Role]) -> [Bool] {
            let lines = style.flatMap { Drummer.grooves[$0] }?.filter { roles.contains($0.0) }.map { Array($0.1) } ?? []
            return (0..<16).map { s in lines.contains { $0[s] >= "0" && $0[s] <= "3" } }
        }
        return (hits([.kick]), hits([.snare, .clap]))
    }

    /// `kit` is what the drummer plays. The click and the count-in stay as the song has them.
    public func project(kit: Instrument?, from start: Project = Project()) -> Project {
        var p = start; p.tracks = []; p.setTempo(tempo, at: 0); p.setSignature(4, 4, at: 0); p.key = key
        let bar = p.ticksPerBar, end = bar * Self.bars
        func level(_ id: UUID, _ dB: Double, _ sound: String, sends a: Double = 0, _ b: Double = 0) { p.withChannel(id) { $0.volume = Loop.volume(of: sound) * pow(10, dB / 60); $0.sendA = a; $0.sendB = b } }
        if let style {
            let id = p.addTrack(.drums, name: "Drums", instrument: kit); level(id, style == .hipHop ? -2 : 0, style.pack)
            var c = Clip(name: "Beat", start: 0, length: end, content: .midi([])); c.drummer = Drummer(style); p.withChannel(id) { $0.clips = [c] }; p.metronome = false
        }
        func part(_ track: String, _ sound: String, _ notes: [Note]) -> UUID {
            let id = p.addTrack(.instrument, name: track, instrument: Self.sound(sound))
            if !notes.isEmpty { var c = Clip(name: track, start: 0, length: end, content: .midi(notes)); c.loopLength = bar * steps.count; p.withChannel(id) { $0.clips = [c] } }
            return id
        }
        level(part("Bass", bass.sound, write(bass, bar) { [self.low($0)] }), Self.trim[bass.sound] ?? -3, bass.sound)
        level(part("Chords", chords.sound, write(chords, bar, velocity: 84, voicing)), Self.trim[chords.sound] ?? -6, chords.sound, sends: 0.35, style == .techno ? 0.4 : 0)
        level(part("Lead", lead, []), -5, lead, sends: 0.3, 0.2)
        p.addTrack(.audio, name: "Voice")
        p.cycle = Cycle(on: true, start: 0, end: end); p.playDrummers()
        return p
    }
    /// What balances each part with the drums, in dB, as measured.
    static let trim: [String: Double] = ["Deep House Bass": 1, "Round Sub": -1, "Slap Bass": 0, "Clean 808": -0.5, "Picked Bass": 0.5, "Classic 808": -0.5, "Upright Bass": -1.5,
        "Grand Piano": -1, "Overdriven Guitar": -1.5, "Dub Chord": -2.5, "Dusty Tines": -4, "Funky Clav": -4, "Tape Keys": -4, "Night Drive": -8, "Wide Reese": -2.5]
    static func sound(_ name: String) -> Instrument? { var i = (Presets.synths + Presets.system).first { $0.instrument.name == name }?.instrument; i?.id = UUID(); return i }
    var sounds: [String] { [chords.sound, bass.sound, lead] }

    private func write(_ part: Part, _ bar: Int, velocity: Int = 96, _ pitches: (Int) -> [Int]) -> [Note] {
        let six = bar / 16, marks = Array(part.rhythm); var out: [Note] = []
        for (b, step) in steps.enumerated() { for s in marks.indices where marks[s] == "x" || marks[s] == "o" {
            var n = 1; while s + n < 16, marks[s + n] == "-" { n += 1 }
            for q in pitches(step) { out.append(Note(start: b * bar + s * six, length: n * six - six / 8, pitch: q + (marks[s] == "o" ? 12 : 0), velocity: velocity + (s % 8 == 0 ? 8 : s % 4 == 0 ? 2 : -6))) }
        } }
        return out
    }
    /// The note a number of scale steps above the key’s, as semitones above it.
    private func semitones(_ step: Int) -> Int { (key.minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11])[step % 7] + step / 7 * 12 }
    private func lifted(_ step: Int, over floor: Int) -> Int { let c = key.root + semitones(step); return floor + ((c - floor) % 12 + 12) % 12 }
    private func low(_ step: Int) -> Int { lifted(step, over: 28) }
    /// Chords stay close together: each note is put in the same octave, whatever the chord.
    private func voicing(_ step: Int) -> [Int] {
        if colour == .power { let r = lifted(step, over: 40); return [r, r + 7, r + 12] }
        return (colour == .sevenths ? [0, 2, 4, 6] : [0, 2, 4]).map { lifted(step + $0, over: 55) }.sorted()
    }
}
