import Foundation

/// Written music, made from played notes. It never changes them: loose playing is only read as the nearest rhythm.
public struct Score: Equatable, Sendable {
    public enum Clef: String, Codable, CaseIterable, Sendable { case automatic = "Automatic", treble = "Treble", bass = "Bass", both = "Both" }
    public enum Sign: Sendable { case treble, bass, drums
        /// The note on the lowest line, counted in letters: C4 is 28.
        public var bottom: Int { self == .bass ? 18 : 30 } }
    /// 0 is a whole note, 1 a half, up to 5 for a thirty-second.
    public struct Value: Equatable, Sendable {
        public var level: Int, dotted = false, triplet = false
        public var ticks: Int { let t = 3_840 >> level; return triplet ? (dotted ? t : t * 2 / 3) : dotted ? t * 3 / 2 : t }
    }
    public struct Head: Equatable, Sendable {
        public var ids: [UUID], pitch: Int
        public var place: Int, alter = 0                 // its line or space, in letters; sharps up, flats down
        public var accidental: Int?                      // shown in front of it: -2…2
        public var tieIn = false, tieOut = false, cross = false
    }
    public struct Event: Equatable, Sendable {
        public var start: Int, value: Value, heads: [Head] = []
        public var length: Int                           // a rest for a whole bar is as long as the bar
        public var wholeBar = false
        public var triplet: Int?                         // where its group of three begins
        public var beam: Int?                            // events with the same number share a beam
        public var end: Int { start + length }
        public var isRest: Bool { heads.isEmpty }
    }
    public struct Measure: Equatable, Sendable { public var staves: [[[Event]]] }            // staff, voice (one or two), events
    public struct Part: Equatable, Sendable { public var name: String, signs: [Sign], measures: [Measure] }

    public var bars: [Bar] = [], fifths = 0, tempos: [Int: Double] = [:], parts: [Part] = []       // tempos by where they begin

    public struct Source { public var name: String, notes: [Note], clef: Clef, drums: ((Int) -> String)?
        public init(name: String, notes: [Note], clef: Clef = .automatic, drums: ((Int) -> String)? = nil) { self.name = name; self.notes = notes; self.clef = clef; self.drums = drums } }

    /// `notes` count from the start of the song. `step` is the shortest note to write: 480, 240 or 120.
    public init(_ sources: [Source], in p: Project, from: Int, to: Int, step: Int = 240) {
        var b = p.bar(at: max(from, 0)); repeat { bars.append(b); b = p.bar(at: b.end) } while b.start < to && bars.count < 5_000
        let pitched = sources.filter { $0.drums == nil }.flatMap(\.notes)
        fifths = (p.key ?? Self.likelyKey(pitched)).fifths
        tempos = [bars[0].start: p.tempo(at: bars[0].start)]; for c in p.tempoChanges where c.tick > bars[0].start && c.tick < bars.last!.end { tempos[c.tick] = c.bpm }
        parts = sources.map { part($0, step) }
    }

    /// The key most of the notes are in; the simplest one when several fit.
    public static func likelyKey(_ notes: [Note]) -> Scale {
        var w = [Double](repeating: 0, count: 12); for n in notes { w[((n.pitch % 12) + 12) % 12] += Double(min(n.length, 3_840)) }
        func fit(_ s: Scale) -> Double {
            var sum = 0.0; for k in 0..<12 where s.contains(k) { sum += w[k] }
            let far = Double(abs(s.fifths)) * 0.001; return sum * (1 - 2 * far) - far
        }
        var best = Scale(root: 0, minor: false); for k in 1..<12 { let s = Scale(root: k, minor: false); if fit(s) > fit(best) { best = s } }
        return best
    }
    /// How a pitch is spelled in a key: its letter place and how many half steps it is raised.
    public static func spell(_ pitch: Int, fifths: Int) -> (place: Int, alter: Int) {
        let k = (fifths - 3...fifths + 8).first { (($0 * 7 - pitch) % 12 + 12) % 12 == 0 }!, alter = Int((Double(k + 1) / 7).rounded(.down)), letter = [3, 0, 4, 1, 5, 2, 6][k + 1 - alter * 7]
        return (Int((Double(pitch - alter) / 12).rounded(.down) - 1) * 7 + letter, alter)
    }
    /// The sharps or flats a letter gets from the key.
    public static func alter(of place: Int, fifths: Int) -> Int {
        let k = [1, 3, 5, 0, 2, 4, 6][((place % 7) + 7) % 7]          // F C G D A E B
        return fifths > k ? 1 : -fifths > 6 - k ? -1 : 0
    }
    public static func pitch(of place: Int, fifths: Int) -> Int {
        let octave = Int((Double(place) / 7).rounded(.down)); return (octave + 1) * 12 + [0, 2, 4, 5, 7, 9, 11][place - octave * 7] + alter(of: place, fifths: fifths)
    }
    /// Where drummers expect to find each drum, and whether it has a cross for a head.
    static func drum(_ name: String) -> (Int, Bool) {
        let n = name.lowercased(); func has(_ w: String...) -> Bool { w.contains { n.contains($0) } }
        if has("kick", "bass", "808") { return (31, false) }; if has("snare") { return (35, false) }; if has("hat") { return (n.contains("pedal") ? 29 : 39, true) }
        if has("crash", "splash", "china") { return (41, true) }; if has("ride", "cymbal") { return (38, true) }; if has("clap", "rim", "stick", "snap") { return (36, true) }
        if has("tom") { return (has("low", "floor") ? 33 : has("high") ? 37 : 36, false) }; if has("cowbell", "block", "bell", "clave") { return (37, true) }
        return has("shaker", "tamb", "perc") ? (40, true) : (34, false)
    }

    public static func drumPlace(_ name: String) -> Int { drum(name).0 }

    // MARK: From playing to writing

    private struct Chord { var start: Int, end: Int, notes: [(ids: [UUID], pitch: Int)]; var middle: Double { Double(notes.map(\.pitch).reduce(0, +)) / Double(notes.count) } }
    private struct Window { var start: Int, end: Int, step: Int, triplet = false
        func snap(_ t: Int) -> Int { min(start + Int((Double(t - start) / Double(step)).rounded()) * step, end) } }

    private func part(_ s: Source, _ step: Int) -> Part {
        let first = bars[0].start, last = bars.last!.end, all = s.notes.filter { $0.start >= first && $0.start < last }.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        var signs: [Sign]
        if s.drums != nil { signs = [.drums] } else {
            switch s.clef {
            case .treble: signs = [.treble]; case .bass: signs = [.bass]; case .both: signs = [.treble, .bass]
            case .automatic:
                let p = all.map(\.pitch).sorted(); guard !p.isEmpty else { signs = [.treble]; break }
                let low = p[p.count / 20], high = p[p.count - 1 - p.count / 20]; signs = low < 55 && high > 64 ? [.treble, .bass] : p[p.count / 2] >= 58 ? [.treble] : [.bass]
            }
        }
        var hands = [all]; if signs.count > 1 { hands = [all.filter { $0.pitch >= 60 }, all.filter { $0.pitch < 60 }] }
        let staves = hands.map { voices($0, step, drums: s.drums != nil) }
        var measures: [Measure] = []
        for b in bars {
            var staff: [[[Event]]] = []
            for (i, v) in staves.enumerated() {
                var out: [[Event]] = []
                for line in v.chords { let here = line.filter { $0.start < b.end && $0.end > b.start }; if !here.isEmpty { out.append(events(here, b, v.windows, s)) } }
                if out.isEmpty { out = [[Event(start: b.start, value: Value(level: 0), length: b.length, wholeBar: true)]] }
                if signs[i] != .drums { accidentals(&out) }
                staff.append(out)
            }
            measures.append(Measure(staves: staff))
        }
        return Part(name: s.name, signs: signs, measures: measures)
    }

    /// Every beat is read as halves and quarters, or as three, whichever is closer to what was played.
    private func windows(_ notes: [Note], _ step: Int) -> [Window] {
        var out: [Window] = [], i = 0
        for b in bars {
            let threes = b.beatUnit >= 8 && b.beatsPerBar % 3 == 0
            for s in stride(from: b.start, to: b.end, by: 960) {
                var w = Window(start: s, end: min(s + 960, b.end), step: min(step, b.beat)); var at: [Int] = []
                while i < notes.count, notes[i].start < w.end { at.append(notes[i].start - s); i += 1 }
                if !threes, w.end - s == 960, !at.isEmpty {
                    func off(_ g: Int) -> Double { Double(at.map { let r = $0 % g; return min(r, g - r) }.reduce(0, +)) / Double(at.count) }
                    let two = off(step)
                    if two > 25 || off(480) > 100, off(320) < two * 0.5, off(320) < off(120) || step > 120 { w.step = 320; w.triplet = true }
                    else if step <= 240, two > 25, Set(at.map { ($0 + 80) / 160 }).count >= 4, off(160) < two * 0.35, off(160) < off(120) { w.step = 160; w.triplet = true }
                }
                out.append(w)
            }
        }
        return out
    }
    private static func window(_ w: [Window], _ t: Int) -> Window {
        var a = 0, b = w.count - 1; while a < b { let m = (a + b + 1) / 2; if w[m].start <= t { a = m } else { b = m - 1 } }; return w[a]
    }

    private func voices(_ notes: [Note], _ step: Int, drums: Bool) -> (chords: [[Chord]], windows: [Window]) {
        let w = windows(notes, step), last = bars.last!.end; var chords: [Chord] = [], open: [Int: Int] = [:]         // the last chord each pitch was in
        struct Read { var ids: [UUID], pitch: Int, start: Int, end: Int, exact: Bool }
        var read: [Read] = []
        for n in notes {
            let s = Self.window(w, n.start).snap(n.start); guard s < last else { continue }
            let e = min(n.start + n.length, last), we = Self.window(w, max(e - 1, 0)), end = we.snap(e), here = Self.window(w, s)
            read.append(Read(ids: [n.id], pitch: n.pitch, start: s, end: max(end, s + here.step), exact: abs(end - e) <= 10 && n.start == s))
        }
        read.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        var once: [Read] = []       // the same key twice at the same moment is written once
        for r in read { if let l = once.last, l.start == r.start, l.pitch == r.pitch { once[once.count - 1].ids += r.ids; once[once.count - 1].end = max(l.end, r.end) } else { once.append(r) } }
        read = once
        for i in read.indices { if let j = open[read[i].pitch], read[j].start < read[i].start { read[j].end = min(read[j].end, read[i].start) }; open[read[i].pitch] = i }     // the same key again
        let starts = Array(Set(read.map(\.start))).sorted()
        func next(_ t: Int) -> Int { var a = 0, b = starts.count; while a < b { let m = (a + b) / 2; if starts[m] < t { a = m + 1 } else { b = m } }; return a < starts.count ? starts[a] : last }
        for i in read.indices {
            let here = Self.window(w, read[i].start)
            if drums { read[i].end = min(next(read[i].start + 1), here.end); continue }
            let n = next(read[i].end), late = Self.window(w, read[i].end - 1)
            if !read[i].exact { if n - read[i].end <= late.step { read[i].end = n } else if late.end - read[i].end <= late.step { read[i].end = late.end } }
        }
        for r in read {
            // Played together and let go nearly together: one chord.
            let near = max(240, (r.end - r.start) / 4); var k = chords.count - 1
            while k >= 0, chords[k].start == r.start, !drums, abs(chords[k].end - r.end) > near { k -= 1 }
            if k >= 0, chords[k].start == r.start {
                if let same = chords[k].notes.firstIndex(where: { $0.pitch == r.pitch }) { chords[k].notes[same].ids += r.ids } else { chords[k].notes.append((r.ids, r.pitch)) }
                chords[k].end = max(chords[k].end, r.end)
            } else { chords.append(Chord(start: r.start, end: r.end, notes: [(r.ids, r.pitch)])) }
        }
        chords.sort { ($0.start, -$0.middle) < ($1.start, -$1.middle) }
        // Two lines at once at most; a third takes over from the one that would end first.
        var v: [[Chord]] = [[], []], from = [0, 0]
        func settle() {     // the higher line on top, for every stretch where both are busy
            let a = v[0][from[0]...], b = v[1][from[1]...]; defer { from = [v[0].count, v[1].count] }
            func height(_ c: ArraySlice<Chord>) -> Double { var sum = 0.0; for x in c { sum += x.middle }; return sum / Double(c.count) }
            guard !a.isEmpty, !b.isEmpty, height(a) < height(b) else { return }
            let x = Array(a), y = Array(b); v[0].replaceSubrange(from[0]..., with: y); v[1].replaceSubrange(from[1]..., with: x)
        }
        for c in chords {
            let ends = v.map { $0.last?.end ?? 0 }
            if ends.allSatisfy({ $0 <= c.start }) { settle(); v[0].append(c) }
            else if ends[0] <= c.start { v[0].append(c) } else if ends[1] <= c.start { v[1].append(c) }
            else {
                let k = ends[0] <= ends[1] ? 0 : 1, l = v[k].count - 1
                if v[k][l].start == c.start { v[k][l].notes += c.notes.filter { n in !v[k][l].notes.contains { $0.pitch == n.pitch } }; v[k][l].end = max(v[k][l].end, c.end) } else { v[k][l].end = c.start; v[k].append(c) }
            }
        }
        settle(); return (v, w)
    }

    /// One voice in one bar, without holes.
    private func events(_ chords: [Chord], _ b: Bar, _ windows: [Window], _ s: Source) -> [Event] {
        var out: [Event] = [], at = b.start
        func add(_ from: Int, _ to: Int, _ c: Chord?) {
            for (v, t, l, group) in split(from, to, b, windows, rest: c == nil) {
                let heads = (c?.notes ?? []).map { n -> Head in
                    var h = Head(ids: n.ids, pitch: n.pitch, place: 0, tieIn: t > c!.start, tieOut: t + l < c!.end)
                    if let name = s.drums?(n.pitch) { (h.place, h.cross) = Self.drum(name); h.tieIn = false; h.tieOut = false } else { let x = Self.spell(n.pitch, fifths: fifths); h.place = x.place; h.alter = x.alter }
                    return h
                }.sorted { ($0.place, $0.alter) < ($1.place, $1.alter) }
                out.append(Event(start: t, value: v, heads: heads, length: l, triplet: group))
            }
        }
        for c in chords where c.start < b.end && c.end > b.start {
            let from = max(c.start, b.start), to = min(c.end, b.end); if from > at { add(at, from, nil) }; add(from, to, c); at = to
        }
        if at < b.end { add(at, b.end, nil) }
        beam(&out, b); return out
    }
    private func split(_ from: Int, _ to: Int, _ b: Bar, _ windows: [Window], rest: Bool) -> [(Value, Int, Int, Int?)] {
        var out: [(Value, Int, Int, Int?)] = [], t = from
        let compound = b.beatUnit >= 8 && b.beatsPerBar % 3 == 0 && b.beatsPerBar > 3, group = compound ? b.beat * 3 : max(b.beat, 960), middle = b.beatUnit == 4 && b.beatsPerBar == 4 ? 1_920 : 0
        while t < to {
            let w = Self.window(windows, t), inside = w.triplet && !(t == w.start && to >= w.end)
            if inside {
                let end = min(to, w.end), v = [Value(level: 2, triplet: true), Value(level: 3, dotted: true, triplet: true), Value(level: 3, triplet: true), Value(level: 4, triplet: true), Value(level: 5, triplet: true)].first { $0.ticks <= end - t } ?? Value(level: 5, triplet: true)
                let l = min(v.ticks, end - t); out.append((v, t, l, w.start)); t += l; continue
            }
            // Up to the next beat read in threes, unless that beat is covered whole.
            var end = to; if let x = windows.first(where: { $0.triplet && $0.start > t && $0.start < to && $0.end > to }) { end = x.start }
            let p = t - b.start, left = end - t
            func fits(_ v: Value) -> Bool {
                let n = v.ticks; guard n <= left else { return false }
                if t + n < b.end { let next = Self.window(windows, t + n); if next.triplet, next.start != t + n { return false } }       // never into a group of three
                let oneBeat = p / group == (p + n - 1) / group, onBeat = p % group == 0
                if rest {
                    if n == b.length && p == 0 { return true }
                    if v.dotted { return compound && onBeat && n == group }
                    return p % n == 0 && (oneBeat || onBeat && (middle == 0 || n <= middle))
                }
                if oneBeat { return compound || p % (v.dotted ? n / 3 : n / 2) == 0 }
                if onBeat { return !compound || n % group == 0 }
                return !compound && !v.dotted && p % (n / 2) == 0 && (middle == 0 || p / middle == (p + n - 1) / middle)       // off the beat, but never hiding the middle of the bar
            }
            var v = Value(level: 5); search: for l in 0...5 { for d in [true, false] { let x = Value(level: l, dotted: d); if x.ticks >= 120, fits(x) { v = x; break search } } }
            let l = min(v.ticks, left); out.append((v, t, l, nil)); t += l
        }
        return out
    }
    private func beam(_ e: inout [Event], _ b: Bar) {
        let compound = b.beatUnit >= 8 && b.beatsPerBar % 3 == 0, group = compound ? b.beat * 3 : 960
        func halfOfEighths(_ t: Int) -> Bool {      // four plain eighths in a row go together
            guard b.beatUnit == 4, b.beatsPerBar == 4 else { return false }; let s = b.start + (t - b.start) / 1_920 * 1_920, x = e.filter { $0.start >= s && $0.start < s + 1_920 }
            return x.count == 4 && x.allSatisfy { $0.value == Value(level: 3) && !$0.isRest }
        }
        var last: (key: Int, index: Int)?, number = b.start
        for i in e.indices {
            guard !e[i].isRest, e[i].value.level >= 3 else { last = nil; continue }
            let size = halfOfEighths(e[i].start) ? 1_920 : group, key = (e[i].start - b.start) / size * size
            if let l = last, l.key == key { e[l.index].beam = number; e[i].beam = number } else { number += 1 }
            last = (key, i)
        }
    }
    /// Sharps, flats and naturals last until the end of the bar.
    private func accidentals(_ v: inout [[Event]]) {
        var now: [Int: Int] = [:]
        let order = v.indices.flatMap { a in v[a].indices.map { (a, $0) } }.sorted { (v[$0.0][$0.1].start, $0.0) < (v[$1.0][$1.1].start, $1.0) }
        for (a, i) in order { for h in v[a][i].heads.indices {
            let x = v[a][i].heads[h]; guard !x.tieIn else { continue }
            if (now[x.place] ?? Self.alter(of: x.place, fifths: fifths)) != x.alter { v[a][i].heads[h].accidental = x.alter }
            now[x.place] = x.alter
        } }
    }
}

extension Scale {
    /// Sharps when positive, flats when negative.
    public var fifths: Int { let major = minor ? (root + 3) % 12 : root; return [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5][major] }
}
