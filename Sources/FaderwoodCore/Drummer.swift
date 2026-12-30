import Foundation

/// How the drummer of a clip plays. Its notes are written from this, so the same settings always give the same beat.
public struct Drummer: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case pop = "Pop", rock = "Rock", funk = "Funk", hipHop = "Hip-hop", house = "House", techno = "Techno", trap = "Trap", drumAndBass = "Drum and bass", reggaeton = "Reggaeton"
        /// The sample pack it plays unless the track has other drums.
        public var pack: String {
            switch self { case .pop, .rock, .drumAndBass: "Studio Drums"; case .funk: "Garage Kit"; case .hipHop: "Boom Bap"; case .house: "Club House"; case .techno: "Warehouse Techno"; case .trap, .reggaeton: "Trap" }
        }
        public var isElectronic: Bool { [.house, .techno, .trap, .reggaeton].contains(self) }
        var swing: Double { switch self { case .hipHop: 0.5; case .funk: 0.2; case .house: 0.15; default: 0 } }
    }
    public enum Cymbal: String, Codable, CaseIterable, Sendable { case hat = "Hi-hat", ride = "Ride", none = "None" }
    public var style: Style
    public var complexity = 0.4, loudness = 0.6         // 0 to 1, like everything here
    public var fills = 0.5, swing = 0.0, feel = 0.35    // feel: 0 is a machine, 1 is loose
    public var cymbal = Cymbal.hat
    public var kick = true, snare = true, extras = true
    public var follows: UUID?                           // a track whose notes the kick plays along with
    public var take = 0                                 // another number is another performance of the same settings
    public var phase = 0                                // bars it had played before the clip starts, after a cut
    public init(_ s: Style = .pop) { style = s; swing = s.swing; feel = s.isElectronic ? 0.08 : 0.35 }
    /// Another style keeps how busy and loud it plays, but not the timing, which belongs to the style.
    public mutating func change(to s: Style) { let d = Drummer(s); style = s; swing = d.swing; feel = d.feel }
    mutating func tidy() {
        func fit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0.5 }
        complexity = fit(complexity); loudness = fit(loudness); fills = fit(fills); swing = fit(swing); feel = fit(feel); take = min(max(take, 0), 1 << 30); phase = min(max(phase, -(1 << 30)), 1 << 30)
    }
    /// Bars between fills. Nil: only where the clip ends. Zero: none at all.
    var phrase: Int? { fills < 0.05 ? 0 : fills < 0.35 ? nil : fills < 0.7 ? 8 : 4 }

    enum Role: String { case kick, snare, ghost, side, clap, hat, open, ride, shaker, crash, high, mid, low }

    /// Two bars of sixteenths. A digit is how busy the drummer has to be before the hit is played: 0 always, 9 hardly ever.
    static let grooves: [Style: [(Role, String)]] = [
        .pop: [(.kick, "0.....3.0.5.....0.....3.0..4..6."), (.snare, "....0.......0.......0.......0..."), (.clap, "....5.......5.......5.......5..."), (.ghost, "...............8.......7.......8"), (.hat, "0828082808280828082808280828082."), (.open, "..............................6.")],
        .rock: [(.kick, "0.....7.0.2.....0..6..5.0.2...8."), (.snare, "....0.......0.......0.......0..."), (.ghost, ".......7.......8.......7.8......"), (.hat, "08280828082808280828082808280828"), (.open, "..............7...............5.")],
        .funk: [(.kick, "0.3...5...0..6..0..5..3...0.4..7"), (.snare, "....0.......0.......0.......0..."), (.ghost, ".5...6.3.2...6.5.5...6.3.2.4...6"), (.hat, "05150515051505150515051505150515"), (.open, "..............7.......5.......7.")],
        .hipHop: [(.kick, "0......4..0....60..5......0.3..."), (.snare, "....0.......0.......0.......0..."), (.ghost, ".......7.........6.....7.8......"), (.hat, "07170717071707170717071707170717"), (.open, "..............................5.")],
        .house: [(.kick, "0...0...0...0...0...0...0...0.7."), (.clap, "....0.......0.......0.......0..."), (.open, "..1...1...1...1...1...1...1...1."), (.hat, "4.544.544.544.544.544.544.544.54"), (.shaker, "77777777777777777777777777777777"), (.side, "...6..7....6.......6..7....6..8.")],
        .techno: [(.kick, "0...0...0...0...0...0...0...0..8"), (.clap, "....3.......3.......3.......3..."), (.hat, "..0...0...0...0...0...0...0...0."), (.shaker, "45454545454545454545454545454545"), (.low, "...6..7....6..8....6..7....6..75"), (.side, "..........7..5............7..5..")],
        .trap: [(.kick, "0......3..0...6.0..5......0..4.."), (.clap, "........0...............0......."), (.hat, "05050505050505050505050505050505"), (.open, "..............6................."), (.side, "...7......8........7......8..6..")],
        .drumAndBass: [(.kick, "0.........0.....0.5.......0..6.."), (.snare, "....0.......0.......0.......0..."), (.ghost, ".......3.5.....6.......3.5...7.."), (.hat, "07170717071707170717071707170717"), (.open, "..............................5.")],
        .reggaeton: [(.kick, "0...0...0...0...0...0...0...0..."), (.snare, "...0..0....0..0....0..0....0..0."), (.hat, "2.1.2.1.2.1.2.1.2.1.2.1.2.1.2.1."), (.shaker, "66666666666666666666666666666666"), (.side, "..............7..........6....7.")],
    ]
    /// One bar of 6/8, for every signature that counts in threes.
    static let threes: [(Role, String)] = [(.kick, "0...6.....4."), (.snare, "......0....."), (.ghost, "...7.....8.6"), (.hat, "0.1.1.0.1.1."), (.open, "..........7.")]
    /// What the hands do in a fill: s snare, h m l toms, k kick, c clap, o open hat. A capital is louder.
    static let played = [4: ["ssss", "S.sS", "shml", "Shls", "s.hl"], 8: ["s.sshhll", "S..S..S.", "hhmmllSS", "k.S.k.SS", "ssmmllkS", "Shm.Shml", "sssshmlS"]]
    static let programmed = [4: ["cccc", "s.ss", "..Ss", "c.cC"], 8: ["c..c..cC", "ssssssss", "..s.s.sS", "S..S..S.", "k..s..ss", "c.c.cccc"]]
}

/// Which note of a kit plays each part of the drummer's.
struct DrumMap {
    private var notes: [Drummer.Role: Int] = [:]
    init(_ i: Instrument?) {
        let general: [Drummer.Role: Int] = [.kick: 36, .snare: 38, .side: 37, .clap: 39, .hat: 42, .open: 46, .ride: 51, .crash: 49, .high: 48, .mid: 45, .low: 41]
        guard let pads = i?.pads, pads.count == Pad.count else { notes = general; notes[.shaker] = 42; return }
        func find(_ words: [String]) -> Int? { for w in words { if let k = pads.firstIndex(where: { $0.file != nil && $0.name.localizedCaseInsensitiveContains(w) }) { return k + Pad.firstPitch } }; return nil }
        let names: [(Drummer.Role, [String])] = [(.kick, ["kick", "bass drum", "tumba", "ghe"]), (.snare, ["snare", "conga"]), (.clap, ["clap", "snap", "rimshot"]), (.side, ["rim", "cross stick", "click", "clave", "tick"]), (.hat, ["hat"]), (.open, ["open hat", "cabasa"]),
            (.ride, ["ride"]), (.shaker, ["shaker"]), (.crash, ["crash", "splash"]), (.high, ["high tom"]), (.mid, ["mid tom", "muted tom"]), (.low, ["low tom", "fuzz tom"])]
        // The names of its pads say most; pads the user filled are taken to be laid out like any other kit.
        let named = names.contains { find($0.1) != nil }
        for (r, w) in names { if let n = find(w) { notes[r] = n } else if !named, let g = general[r], pads[g - Pad.firstPitch].file != nil { notes[r] = g } }
        // What a kit lacks is played on what comes nearest.
        for (r, others) in [(Drummer.Role.kick, [Drummer.Role.low]), (.snare, [.clap]), (.clap, [.snare]), (.side, [.snare]), (.hat, [.shaker, .ride]), (.shaker, [.hat]), (.ride, [.hat]), (.open, [.hat]), (.mid, [.low, .high, .snare]), (.high, [.mid, .snare]), (.low, [.mid, .snare])] where notes[r] == nil { notes[r] = others.lazy.compactMap { [n = notes] in n[$0] }.first }
    }
    subscript(_ r: Drummer.Role) -> Int? { notes[r == .ghost ? .snare : r] }
}

extension Project {
    /// Writes the notes of every drummer again, for changes to its settings, its clip, its kit, the time signature or the track it follows.
    public mutating func playDrummers() {
        for t in tracks.indices { for c in tracks[t].clips.indices {
            guard tracks[t].clips[c].drummer != nil else { continue }
            guard tracks[t].playsNotes, case .midi(let had) = tracks[t].clips[c].content else { tracks[t].clips[c].drummer = nil; continue }
            let now = performance(tracks[t].clips[c], on: tracks[t].instrument)
            if now.count != had.count || zip(now, had).contains(where: { $0.start != $1.start || $0.pitch != $1.pitch || $0.velocity != $1.velocity || $0.length != $1.length }) { tracks[t].clips[c].content = .midi(now) }
        } }
    }
    func performance(_ c: Clip, on instrument: Instrument?) -> [Note] {
        guard var d = c.drummer else { return [] }; d.tidy()
        let map = DrumMap(instrument), origin = c.start - (c.loopLength == nil ? 0 : c.loopPhase), length = c.loopLength ?? c.length, step = DrumPattern.stepTicks, first = bar(at: max(origin, 0)).index
        var bars: [Bar] = []; while bars.count < 10_000 { let b = bar(at: barStart(first + bars.count)); if b.start >= origin + length { break }; bars.append(b) }
        let heard = d.follows.flatMap(channel).map { followed($0, origin, origin + length) }, busy = d.complexity * 9
        /// The same number for the same place, whatever else changes.
        func chance(_ bar: Int, _ step: Int, _ what: Int) -> Double {
            var x = UInt64(bitPattern: Int64(d.take &* 1_000_003 &+ bar &* 8_191 &+ step &* 131 &+ what)) &+ 0x9E37_79B9_7F4A_7C15
            x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9; x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB; return Double((x ^ (x >> 31)) >> 11) / Double(1 << 53)
        }
        func isFill(_ i: Int) -> Bool {
            guard let n = d.phrase else { return i == bars.count - 1 && i > 0 }
            return n > 0 && ((d.phase + i + 1) % n == 0 || i == bars.count - 1 && i > 0)
        }
        var out: [Note] = []
        func hit(_ r: Drummer.Role, _ i: Int, _ s: Int, _ velocity: Double, late: Int = 0) {
            let part = [Drummer.Role.kick: d.kick, .snare: d.snare, .clap: d.snare, .ghost: d.snare, .side: d.extras, .shaker: d.extras, .low: d.extras, .mid: d.extras, .high: d.extras][r] ?? true
            guard part, let pitch = map[r] else { return }
            let bar = d.phase + i, k = [Drummer.Role.kick: 1, .snare: 2, .ghost: 3, .side: 4, .clap: 5, .hat: 6, .open: 7, .ride: 8, .shaker: 9, .crash: 10, .high: 11, .mid: 12, .low: 13][r]!
            let swung = s % 2 == 1 ? Double(step) * d.swing / 3 : 0, loose = (chance(bar, s, k + 20) - 0.5) * 2 * d.feel
            let at = max(bars[i].start + s * step + late + Int((swung + loose * (r == .kick || r == .snare ? 14 : 22)).rounded()), bars[i].start) - origin
            guard at >= 0, at < length, !out.contains(where: { $0.pitch == pitch && abs($0.start - at) < 50 }) else { return }
            let v = velocity * (0.5 + 0.62 * d.loudness) * (1 + (chance(bar, s, k + 40) - 0.5) * (0.06 + 0.3 * d.feel))
            out.append(Note(start: at, length: min(r == .crash || r == .open ? step : step / 2, length - at), pitch: pitch, velocity: min(max(Int(v.rounded()), 1), 127)))
        }
        for (i, b) in bars.enumerated() {
            let steps = b.length / step, turn = d.phase + i, half = ((turn % 2) + 2) % 2, round = ((turn % 4) + 4) % 4, inThrees = b.beatUnit >= 8 && b.beatsPerBar % 3 == 0 && b.beatsPerBar > 3
            // The last beats of the bar go to a fill: more of them the busier it plays, but never more than half of it.
            let wanted = d.complexity < 0.35 || chance(turn, 0, 70) < 0.3 ? 4 : 8, fill = isFill(i) ? (steps >= wanted * 2 ? wanted : steps >= 8 ? 4 : 0) : 0, before = steps - fill
            let crash = d.cymbal != .none && (i == 0 && d.phase == 0 ? d.loudness > 0.7 : (i > 0 ? isFill(i - 1) : d.phrase.map { $0 > 0 && d.phase % $0 == 0 } ?? false) && d.loudness > 0.25)
            if crash { hit(.crash, i, 0, 108) }
            let along = heard.map { h in Set((0..<steps).filter { h.contains(b.start + $0 * step) }) }
            for (role, line) in inThrees ? Drummer.threes : Drummer.grooves[d.style]! {
                let marks = Array(line.utf8), offset = inThrees ? 0 : half * 16
                for s in 0..<before {
                    if role == .kick, let a = along, !a.isEmpty {
                        // Along with another track: all of its beats, and the notes between them if it plays busily enough.
                        if a.contains(s), busy >= (s % 4 == 0 ? 0 : s % 2 == 0 ? 2.5 : 5) { hit(.kick, i, s, s % 4 == 0 ? 112 : 98) }; continue
                    }
                    let mark = marks[offset + s % (inThrees ? 12 : 16)]; guard mark >= 48, mark < 58 else { continue }
                    let need = Double(mark - 48); guard busy + (need > 0 ? (chance(round, s, Int(role.rawValue.utf8.first!) + 100) - 0.5) * 1.6 : 0) >= need else { continue }
                    let beat = s % 4 == 0, eighth = s % 2 == 0
                    switch role {
                    case .kick: hit(.kick, i, s, beat ? 112 : 98)
                    case .snare:
                        // Played softly, the stick only taps the rim.
                        if d.loudness < 0.2, !d.style.isElectronic, let p = map[.side], p != map[.snare] { hit(.side, i, s, 104) } else { hit(.snare, i, s, 114) }
                    case .clap: hit(.clap, i, s, 106)
                    case .ghost: hit(.ghost, i, s, 46)
                    case .side: hit(.side, i, s, 62)
                    case .low: hit(.low, i, s, 74)
                    case .shaker: if d.cymbal != .none { hit(.shaker, i, s, eighth ? 60 : 44) }
                    case .open: if d.cymbal == .hat, !(crash && s == 0) { hit(.open, i, s, d.style == .house ? 92 : 84) }
                    case .hat:
                        guard d.cymbal != .none, !(crash && s == 0) else { continue }
                        let v = beat ? 90.0 : eighth ? 72 : 50
                        if d.cymbal == .ride { hit(.ride, i, s, v) } else { hit(d.loudness > 0.88 && beat && !d.style.isElectronic ? .open : .hat, i, s, v) }
                        // Rolls: a few hits come twice, or three times.
                        if d.style == .trap, d.cymbal == .hat, busy > 3.5, chance(round, s, 60) < d.complexity * 0.28 { let n = chance(round, s, 61) < 0.4 ? 3 : 2; for k in 1..<n { hit(.hat, i, s, 64, late: k * step / n) } }
                    default: break
                    }
                }
            }
            if fill > 0 {
                let list = (d.style.isElectronic ? Drummer.programmed : Drummer.played)[fill]!, letters = Array(list[Int(chance(turn, 1, 71) * Double(list.count))])
                for (n, c) in letters.enumerated() where c != "." {
                    let role = ["s": Drummer.Role.snare, "h": .high, "m": .mid, "l": .low, "k": .kick, "c": .clap, "o": .open][String(c).lowercased()]!
                    let tom = [.high, .mid, .low].contains(role) && !d.extras ? Drummer.Role.snare : role
                    hit(tom, i, before + n, (c.isUppercase ? 116 : 84) + Double(n) / Double(fill) * 14)
                }
            }
        }
        return out.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
    }
    /// The sixteenths on which a track plays a note.
    private func followed(_ t: Track, _ from: Int, _ to: Int) -> Set<Int> {
        var out: Set<Int> = []; let step = DrumPattern.stepTicks
        for c in t.clips where !c.muted && c.start < to && c.end > from {
            for n in c.soundingNotes { let at = c.start + n.start, b = bar(at: at + step / 2); out.insert(b.start + ((at - b.start) + step / 2) / step * step) }
        }
        return out
    }
}
