import Foundation

/// From `tick` on, the song runs at `bpm`, until the next change. With a length it gets there gradually: the tempo
/// moves evenly, beat by beat, from what it was to `bpm`. A change that begins before then cuts it short.
public struct TempoChange: Codable, Equatable, Sendable {
    public var tick: Int, bpm: Double, length = 0
    public init(tick: Int, bpm: Double, length: Int = 0) { self.tick = tick; self.bpm = bpm; self.length = length }
    private enum CodingKeys: String, CodingKey { case tick, bpm, length }
    public init(from d: Decoder) throws { let c = try d.container(keyedBy: CodingKeys.self); self.init(tick: try c.decode(Int.self, forKey: .tick), bpm: try c.decode(Double.self, forKey: .bpm), length: try c.decodeIfPresent(Int.self, forKey: .length) ?? 0) }
    public func encode(to e: Encoder) throws { var c = e.container(keyedBy: CodingKeys.self); try c.encode(tick, forKey: .tick); try c.encode(bpm, forKey: .bpm); if length > 0 { try c.encode(length, forKey: .length) } }
}
/// The tempo between one change and the next: from `a` to `b` over `length` ticks, then `b`. Everything counts from its start.
struct TempoCurve {
    static let minute = sampleRate * 60 / Double(ticksPerQuarter)      // samples in a tick at 1 BPM
    var a: Double, b: Double, length: Double
    var isGliding: Bool { length > 0 && a != b }
    func bpm(_ tick: Double) -> Double { isGliding && tick < length ? a + (b - a) * max(tick, 0) / length : b }
    func samples(_ tick: Double) -> Double {
        guard isGliding else { return tick * Self.minute / b }
        guard tick > 0 else { return tick * Self.minute / a }
        return Self.minute * length / (b - a) * log1p(min(tick, length) * (b - a) / (length * a)) + max(tick - length, 0) * Self.minute / b
    }
    func ticks(_ samples: Double) -> Double {
        guard isGliding else { return samples * b / Self.minute }
        guard samples > 0 else { return samples * a / Self.minute }
        let whole = self.samples(length)
        return samples >= whole ? length + (samples - whole) * b / Self.minute : length * a / (b - a) * expm1(samples * (b - a) / (Self.minute * length))
    }
}
/// From `tick` on, bars have this length. Always on a bar line.
public struct SignatureChange: Codable, Equatable, Sendable {
    public var tick: Int, beatsPerBar: Int, beatUnit: Int
    public init(tick: Int, beatsPerBar: Int, beatUnit: Int) { self.tick = tick; self.beatsPerBar = beatsPerBar; self.beatUnit = beatUnit }
    var barTicks: Int { ticksPerQuarter * 4 / beatUnit * beatsPerBar }
}
public struct Bar: Equatable, Sendable {
    public var index: Int, start: Int, beatsPerBar: Int, beatUnit: Int     // index counts from 0
    public var beat: Int { ticksPerQuarter * 4 / beatUnit }
    public var length: Int { beat * beatsPerBar }
    public var end: Int { start + length }
}
/// A stretch of the song with one tempo and one time signature, as the metronome needs it.
public struct TempoSection: Equatable, Sendable {
    public var from: Int64          // sample where it begins
    public var anchor: Double       // where a bar line falls, counted back or forward at this tempo
    public var quarters: Double     // how many quarter notes into the song that bar line is
    public var beat: Double, quarter: Double, beatsPerBar: Int, beatUnit: Int
}

// MARK: Time

extension Project {
    /// Goes through the tempo curves in order until `stop` says that the next one, beginning at a tick and a sample, is too late.
    private func curve(_ stop: (Double, Double) -> Bool) -> (from: Double, at: Double, curve: TempoCurve) {
        var from = 0.0, at = 0.0, k = TempoCurve(a: tempo, b: tempo, length: 0)
        for c in tempoChanges {
            let t = Double(c.tick), next = at + k.samples(t - from); if stop(t, next) { break }
            k = TempoCurve(a: k.bpm(t - from), b: c.bpm, length: Double(c.length)); from = t; at = next
        }
        return (from, at, k)
    }
    public func exactSamples(_ tick: Double) -> Double { let c = curve { t, _ in t >= tick }; return c.at + c.curve.samples(tick - c.from) }
    public func exactTicks(_ samples: Double) -> Double { let c = curve { _, s in s >= samples }; return c.from + c.curve.ticks(samples - c.at) }
    public func samples(_ tick: Int) -> Int64 { Int64(exactSamples(Double(tick)).rounded()) }
    public func ticks(_ samples: Int64) -> Int { Int(exactTicks(Double(samples)).rounded()) }
    /// The tempo at one moment, also halfway through a gradual change.
    public func tempo(at tick: Int) -> Double { let c = curve { t, _ in t > Double(tick) }; return c.curve.bpm(Double(tick) - c.from) }
    public func samplesPerTick(at tick: Int) -> Double { TempoCurve.minute / tempo(at: tick) }
    /// Whether the tempo is on its way from one value to another.
    public func isGliding(at tick: Int) -> Bool { let c = curve { t, _ in t > Double(tick) }; return c.curve.isGliding && Double(tick) - c.from < c.curve.length }
    /// The tempo a change leads to, or simply the tempo where nothing changes.
    public func tempoSet(at tick: Int) -> Double { tempoChanges.first { $0.tick == tick }?.bpm ?? tempo(at: tick) }
    /// Where each gradual change really begins and ends.
    public var glides: [Range<Int>] {
        tempoChanges.indices.compactMap { i in let c = tempoChanges[i], end = min(c.tick + c.length, i + 1 < tempoChanges.count ? tempoChanges[i + 1].tick : .max); return isGliding(at: c.tick) ? c.tick..<end : nil }
    }
    /// Constant speeds that stand in for the tempo when recordings are stretched along with it: samples in a tick, from each tick on.
    /// Every one means processing a recording again, so gradual changes get as few as keep it within 8 ms of the beat.
    var tempoSteps: [(tick: Int, per: Double)] {
        var out = [(tick: Int.min, per: TempoCurve.minute / tempo)]; let glides = glides
        for c in tempoChanges {
            guard let g = glides.first(where: { $0.lowerBound == c.tick }) else { out.append((c.tick, samplesPerTick(at: c.tick))); continue }
            let a = exactSamples(Double(g.lowerBound)), seconds = (exactSamples(Double(g.upperBound)) - a) / sampleRate, ratio = abs(log(tempo(at: g.upperBound - 1) / tempo(at: g.lowerBound)))
            let n = min(max(Int((seconds * ratio / (8 * 0.008)).squareRoot().rounded(.up)), 1), 48, g.count)
            let cuts = (0...n).map { g.lowerBound + g.count * $0 / n }
            for (x, y) in zip(cuts, cuts.dropFirst()) { out.append((x, (exactSamples(Double(y)) - exactSamples(Double(x))) / Double(y - x))) }
            if !tempoChanges.contains(where: { $0.tick == g.upperBound }) { out.append((g.upperBound, samplesPerTick(at: g.upperBound))) }
        }
        return out
    }

    // MARK: Bars

    private var firstSignature: SignatureChange { SignatureChange(tick: 0, beatsPerBar: beatsPerBar, beatUnit: beatUnit) }
    public func bar(at tick: Int) -> Bar {
        var s = firstSignature, index = 0
        for c in signatureChanges where c.tick <= tick { index += (c.tick - s.tick + s.barTicks - 1) / s.barTicks; s = c }
        let n = Int((Double(tick - s.tick) / Double(s.barTicks)).rounded(.down))
        return Bar(index: index + n, start: s.tick + n * s.barTicks, beatsPerBar: s.beatsPerBar, beatUnit: s.beatUnit)
    }
    public func barStart(_ index: Int) -> Int {
        var s = firstSignature, first = 0
        for c in signatureChanges { let n = (c.tick - s.tick + s.barTicks - 1) / s.barTicks; if first + n > index { break }; first += n; s = c }
        return s.tick + (index - first) * s.barTicks
    }
    public var shortestBar: Int { ([firstSignature] + signatureChanges).map(\.barTicks).min()! }

    /// "bar.beat.sixteenth", counted from 1. Bar 0 and below appear during a count-in.
    public func positionText(_ tick: Int) -> String {
        let b = bar(at: tick), rest = tick - b.start
        return "\(b.index + 1).\(rest / b.beat + 1).\(rest % b.beat / (ticksPerQuarter / 4) + 1)"
    }
    /// Reads "5" or "5.3", a bar and a beat counted from 1.
    public func tick(position text: String) -> Int? {
        let p = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...2).contains(p.count), let n = p[0], (1...9_999).contains(n) else { return nil }
        let b = bar(at: barStart(n - 1))
        guard p.count == 2 else { return b.start }
        guard let k = p[1], (1...b.beatsPerBar).contains(k) else { return nil }
        return b.start + (k - 1) * b.beat
    }
    /// The nearest grid line. The grid starts afresh at every bar; a negative step means whole bars.
    public func snapped(_ tick: Int, to step: Int, down: Bool = false) -> Int {
        guard step != 0 else { return tick }
        let b = bar(at: tick), step = step < 0 ? b.length : min(step, b.length), k = Double(tick - b.start) / Double(step)
        let line = min(b.start + Int(k.rounded(down ? .down : .toNearestOrAwayFromZero)) * step, b.end)
        return !down && b.end - tick < abs(line - tick) ? b.end : line     // the last step of a bar may be short
    }
    public func quantized(_ tick: Int, grid: Int, strength: Double = 1, swing: Double = 0) -> Int {
        guard grid > 0 else { return tick }
        let b = bar(at: tick); var line = min(b.start + Quantize.apply(tick - b.start, grid: grid, swing: swing), b.end)
        if b.end - tick < abs(line - tick) { line = b.end }
        return tick + Int((Double(line - tick) * strength).rounded())
    }
    /// Gradual changes become steps short enough to stay within a tenth of a millisecond, and on every beat exactly.
    public var tempoSections: [TempoSection] {
        var cuts = Set([0] + tempoChanges.map(\.tick) + signatureChanges.map(\.tick)), gliding: Set<Int> = []
        for g in glides {
            // A straight line strays most where the song is slowest: by its length squared, times how fast ticks grow there, over 8.
            let a = tempo(at: g.lowerBound), z = tempo(at: g.upperBound - 1), low = min(a, z), growth = TempoCurve.minute * abs(z - a) / Double(g.count) / (low * low)
            let want = (8 * 4.8 / max(growth, 1e-9)).squareRoot(), step = [480, 240, 120, 60, 30, 15].first { Double($0) <= want } ?? 5
            var b = bar(at: g.lowerBound); cuts.insert(g.upperBound); var here: Set<Int> = [g.lowerBound]
            while b.start < g.upperBound { for t in stride(from: b.start, to: min(b.end, g.upperBound), by: step) where t > g.lowerBound { here.insert(t) }; b = bar(at: b.end) }
            here.formUnion(signatureChanges.map(\.tick).filter(g.contains)); cuts.formUnion(here); gliding.formUnion(here)
        }
        let all = cuts.sorted()
        return all.enumerated().map { i, t in
            let b = bar(at: t), per = gliding.contains(t) ? (exactSamples(Double(all[i + 1])) - exactSamples(Double(t))) / Double(all[i + 1] - t) : samplesPerTick(at: t)
            return TempoSection(from: samples(t), anchor: exactSamples(Double(t)) - Double(t - b.start) * per, quarters: Double(b.start) / Double(ticksPerQuarter), beat: Double(b.beat) * per, quarter: Double(ticksPerQuarter) * per, beatsPerBar: b.beatsPerBar, beatUnit: b.beatUnit)
        }
    }
    /// How long a count-in to this place takes. It runs at the speed the engine begins with there.
    public func countIn(to tick: Int, bars: Int) -> Int64 {
        let at = samples(tick), s = tempoSections.last { $0.from <= at }!
        return Int64((Double(bars * bar(at: tick).length) * s.quarter / Double(ticksPerQuarter)).rounded())
    }

    // MARK: Changing it

    public static let tempoRange = 30.0...300.0
    /// Every place where something changes, not counting the start.
    public var changeTicks: [Int] { Set(tempoChanges.map(\.tick) + signatureChanges.map(\.tick)).sorted() }

    /// Notes and automation follow the beat; recorded audio keeps its real duration unless the clip follows the tempo.
    private mutating func changeTime(_ body: (inout Project) -> Void) {
        let old = self; body(&self); tidyChanges()
        guard tempo != old.tempo || tempoChanges != old.tempoChanges else { return }
        let new = self
        for t in tracks.indices { for c in tracks[t].clips.indices where tracks[t].clips[c].isAudio { let k = tracks[t].clips[c]; tracks[t].clips[c] = new.placed(k, at: k.start, from: old) } }
        for t in tracks.indices { for (k, c) in tracks[t].grid ?? [:] where c.isAudio { tracks[t].grid![k] = new.placed(c, at: 0, from: old) } }
    }
    mutating func tidyChanges() {
        func limited(_ v: Double) -> Double { v.isFinite ? min(max(v, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) : 120 }
        tempo = limited(tempo)
        var tempos: [Int: TempoChange] = [:], signatures: [Int: SignatureChange] = [:]
        for var c in tempoChanges where c.tick > 0 { c.bpm = limited(c.bpm); c.length = min(max(c.length, 0), 1 << 26); tempos[c.tick] = c }
        for c in signatureChanges where c.tick > 0 && (1...32).contains(c.beatsPerBar) && [1, 2, 4, 8, 16].contains(c.beatUnit) { signatures[c.tick] = c }
        tempoChanges = tempos.values.sorted { $0.tick < $1.tick }
        // Bars before it may have a new length: keep each change on the nearest bar line.
        var last = firstSignature
        signatureChanges = signatures.values.sorted { $0.tick < $1.tick }.map { c in
            var c = c; c.tick = last.tick + max(1, Int((Double(c.tick - last.tick) / Double(last.barTicks)).rounded())) * last.barTicks; last = c; return c
        }
    }
    /// Sets the tempo of the part of the song that contains `tick`.
    public mutating func setTempo(_ bpm: Double, at tick: Int = 0) {
        changeTime { p in if let i = p.tempoChanges.lastIndex(where: { $0.tick <= tick }) { p.tempoChanges[i].bpm = bpm } else { p.tempo = bpm } }
    }
    public mutating func setSignature(_ beats: Int, _ unit: Int, at tick: Int = 0) {
        changeTime { p in
            if let i = p.signatureChanges.lastIndex(where: { $0.tick <= tick }) { p.signatureChanges[i].beatsPerBar = beats; p.signatureChanges[i].beatUnit = unit } else { p.beatsPerBar = beats; p.beatUnit = unit }
        }
    }
    /// Makes this tempo and signature start at `tick`, the tempo gradually when `over` some ticks. Whatever already applies there adds no change. Signatures only start on bar lines.
    public mutating func placeChange(at tick: Int, bpm: Double, over length: Int = 0, beats: Int, unit: Int) {
        changeTime { p in
            let b = p.bar(at: tick)
            if tick <= 0 { p.tempo = bpm; p.beatsPerBar = beats; p.beatUnit = unit; return }
            if let i = p.tempoChanges.firstIndex(where: { $0.tick == tick }) { p.tempoChanges[i].bpm = bpm; p.tempoChanges[i].length = length } else if p.tempo(at: tick) != bpm { p.tempoChanges.append(TempoChange(tick: tick, bpm: bpm, length: length)) }
            if let i = p.signatureChanges.firstIndex(where: { $0.tick == tick }) { p.signatureChanges[i].beatsPerBar = beats; p.signatureChanges[i].beatUnit = unit }
            else if tick == b.start, (b.beatsPerBar, b.beatUnit) != (beats, unit) { p.signatureChanges.append(SignatureChange(tick: tick, beatsPerBar: beats, beatUnit: unit)) }
        }
    }
    public mutating func removeChanges(at tick: Int) { changeTime { p in p.tempoChanges.removeAll { $0.tick == tick }; p.signatureChanges.removeAll { $0.tick == tick } } }
    /// Moves what changes at one place to another. A change already there gives way.
    public mutating func moveChanges(from tick: Int, to other: Int) {
        changeTime { p in
            let tempo = p.tempoChanges.first { $0.tick == tick }, signature = p.signatureChanges.first { $0.tick == tick }
            p.tempoChanges.removeAll { $0.tick == tick }; p.signatureChanges.removeAll { $0.tick == tick }
            let to = signature == nil ? max(other, 1) : max(p.snapped(other, to: -1), p.barStart(1))
            if var c = tempo { p.tempoChanges.removeAll { $0.tick == to }; c.tick = to; p.tempoChanges.append(c) }
            if var s = signature { p.signatureChanges.removeAll { $0.tick == to }; s.tick = to; p.signatureChanges.append(s) }
        }
    }
}

// MARK: Audio clips

/// Converts between ticks from a clip’s start and the frames its audio takes when played as fast as at that start.
/// Recordings run in real time; clips that follow the tempo run with the beat.
struct ClipTime {
    let project: Project, start: Int, follows: Bool
    func frames(_ ticks: Int) -> Double {
        follows ? Double(ticks) * project.samplesPerTick(at: start) : project.exactSamples(Double(start + ticks)) - project.exactSamples(Double(start))
    }
    func exactTicks(_ frames: Double) -> Double {
        follows ? frames / project.samplesPerTick(at: start) : project.exactTicks(project.exactSamples(Double(start)) + frames) - Double(start)
    }
    func ticks(_ frames: Double) -> Int { Int(exactTicks(frames).rounded()) }
}

/// One uninterrupted stretch of sound: a pass of a loop, or the part of a clip that lies in one tempo.
public struct AudioPiece: Equatable, Sendable {
    public var start: Int64, length: Int64          // on the timeline, in samples
    public var content: AudioContent                // with the stretch that applies here
    public var offset: Int64                        // first frame, in the processed version of the recording
    public var into: Int64, whole: Int64            // its place in the clip, for the clip’s fades
    public var seamIn: Int64 = 0, seamOut: Int64 = 0  // short fades that keep joins from clicking
    public var isRepeat = false                     // a loop starts over here
    /// The frame of the original recording heard at a timeline sample.
    public func recorded(at sample: Double) -> Double { content.unwarped((sample - Double(start) + Double(offset)) / content.stretch) }
    /// The timeline sample at which a frame of it is heard, or would be if the piece went on that far.
    public func sample(of frame: Double) -> Double { Double(start) - Double(offset) + content.warped(frame) * content.stretch }
}

extension Project {
    func time(_ c: Clip) -> ClipTime { var f = false; if case .audio(let a) = c.content { f = a.followsTempo }; return ClipTime(project: self, start: c.start, follows: f) }
    /// How long a clip lasts, in samples.
    public func duration(_ c: Clip) -> Double { exactSamples(Double(c.end)) - exactSamples(Double(c.start)) }

    /// A clip taken from a place (or a project) with another tempo. Audio keeps its real duration, or its beats if it follows the tempo.
    public func placed(_ c: Clip, at start: Int, from old: Project) -> Clip {
        guard case .audio(var a) = c.content else { var m = c; m.start = start; return m }
        let was = old.time(c); var n = c; n.start = start
        if a.followsTempo { a.stretch = min(max(a.stretch * samplesPerTick(at: start) / old.samplesPerTick(at: c.start), 1 / 32), 32); n.content = .audio(a); return n }
        n.measure(was, time(n)); return n
    }
    /// The same sound, beginning later or earlier than it did. The end stays.
    func reopened(_ c: Clip, at wanted: Int) -> Clip {
        guard case .audio(var a) = c.content else { return c }
        let t = time(c); var n = c, start = wanted
        if c.loopLength == nil {
            start = max(start, c.start + Int((t.exactTicks(-Double(a.offset) * a.stretch) - 1e-6).rounded(.up)))     // cannot reveal audio before the file starts
            a.offset = max(0, a.offset + Int((t.frames(start - c.start) / a.stretch).rounded()))
        }
        n.start = start; n.length = c.end - start
        if a.followsTempo { a.stretch = min(max(a.stretch * samplesPerTick(at: start) / samplesPerTick(at: c.start), 1 / 32), 32) }
        n.content = .audio(a)
        if let loop = c.loopLength {
            if a.followsTempo { n.loopPhase = ((c.loopPhase + start - c.start) % loop + loop) % loop } else {
                let whole = t.frames(loop), at = (t.frames(c.loopPhase) + t.frames(start - c.start)).truncatingRemainder(dividingBy: whole), k = time(n), l = max(1, k.ticks(whole))
                n.loopLength = l; n.loopPhase = k.ticks(at < 0 ? at + whole : at) % l
            }
        }
        return n
    }
    /// Turning this on or off changes nothing about what is heard at the clip’s start, or how much of the recording it contains.
    public mutating func setFollowsTempo(_ id: UUID, _ on: Bool) {
        let now = self
        withClip(id) { c in
            guard case .audio(var a) = c.content, a.followsTempo != on else { return }
            let was = now.time(c); a.followsTempo = on; c.content = .audio(a); c.measure(was, now.time(c))
        }
    }
    /// The stretch that makes a clip end at `tick`.
    public func stretch(of c: Clip, endingAt tick: Int) -> Double {
        guard case .audio(let a) = c.content else { return 1 }
        let t = time(c); return a.stretch * t.frames(max(tick - c.start, 1)) / t.frames(c.length)
    }
    /// Where a clip would end if it were heard `n` times.
    public func end(of c: Clip, times n: Int) -> Int {
        guard c.isAudio else { return c.start + c.length * n }
        let t = time(c); return c.start + t.ticks(t.frames(c.length) * Double(n))
    }

    /// What a clip plays: one stretch of a recording after another.
    public func audioPieces(_ c: Clip) -> [AudioPiece] { stackPieces(c).flatMap(resolved) }
    /// The same for a clip with takes, before the takes are told apart.
    public func stackPieces(_ c: Clip) -> [AudioPiece] {
        guard case .audio(let a) = c.content, c.length > 0 else { return [] }
        let seam: Int64 = 96, base = exactSamples(Double(c.start)), first = Int64(base.rounded()), whole = samples(c.end) - first
        var out: [AudioPiece] = []
        func add(_ from: Double, _ to: Double, _ content: AudioContent, _ skipped: Double, joins: (Int64, Int64), more: Int64 = 0, isRepeat: Bool) {
            let s = Int64((base + from).rounded()), e = Int64((base + to).rounded()); guard e > s else { return }
            out.append(AudioPiece(start: s, length: e - s + more, content: content, offset: Int64((Double(a.offset) * content.stretch).rounded()) + Int64(skipped.rounded()), into: s - first, whole: whole, seamIn: joins.0, seamOut: joins.1, isRepeat: isRepeat))
        }
        if !a.followsTempo {
            let t = time(c), length = duration(c), pass = c.loopLength.map { max(t.frames($0), 1) } ?? length
            var k = 0.0; let phase = c.loopLength == nil ? 0 : t.frames(c.loopPhase).truncatingRemainder(dividingBy: pass)
            while k * pass - phase < length - 0.5 {
                let at = k * pass - phase, from = max(at, 0), to = min(at + pass, length)
                add(from, to, a, from - at, joins: (from > 0 ? seam : 0, to < length - 0.5 ? seam : 0), isRepeat: from > 0); k += 1
            }
            return out
        }
        let per = samplesPerTick(at: c.start), steps = tempoSteps, soft: Int64 = 480
        for pass in c.passes {
            let from = max(pass, 0), to = min(pass + (c.loopLength ?? c.length), c.length); guard to > from else { continue }
            let cuts = [from] + steps.dropFirst().map { $0.tick - c.start }.filter { $0 > from && $0 < to } + [to]
            for (x, y) in zip(cuts, cuts.dropFirst()) {
                let here = steps.last { $0.tick <= c.start + x }!.per; var b = a; b.stretch = min(max(a.stretch * here / per, 1 / 32), 32)
                let ends = (exactSamples(Double(c.start + x)) - base, exactSamples(Double(c.start + y)) - base)
                // Where the tempo changes, one piece fades into the next.
                add(ends.0, ends.1, b, Double(x - pass) * here, joins: (x > from ? soft : x > 0 ? seam : 0, y < to ? soft : y < c.length ? seam : 0), more: y < to ? soft : 0, isRepeat: x == from && x > 0)
            }
        }
        return out
    }
}
extension Clip {
    /// Rewrites its lengths so that they last as long as they did.
    mutating func measure(_ was: ClipTime, _ now: ClipTime) {
        length = max(1, now.ticks(was.frames(length)))
        if let l = loopLength { let n = max(1, now.ticks(was.frames(l))); loopLength = n; loopPhase = now.ticks(was.frames(loopPhase)) % n }
    }
}
