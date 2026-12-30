import Foundation

/// One recording in a stack of takes. Places are in frames of the stack, which all the takes share.
public struct Take: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String, file: String
    public var start: Int              // where it begins in the stack
    public var skip: Int               // the frame of its file heard there
    public var length: Int
    public var gain = 0.0              // dB
    public var tuning: [SungNote] = []
    public var end: Int { start + length }
    public init(name: String, file: String, start: Int, skip: Int = 0, length: Int) { self.name = name; self.file = file; self.start = start; self.skip = skip; self.length = length }
}
/// From here on, up to the next part, this take is heard.
public struct TakePart: Codable, Equatable, Sendable {
    public var from: Int, take: UUID
    public init(from: Int, take: UUID) { self.from = from; self.take = take }
}

/// A clip with takes plays one long imaginary recording: its offset counts frames of the stack, and the parts say which take is heard where.
/// So moving, trimming, splitting, looping and stretching treat it like any other clip.
extension AudioContent {
    public static let shortestPart = 1_200, takeFade = 480        // 25 ms, 10 ms
    public var files: [String] { takes.isEmpty ? [file] : takes.map(\.file) }
    /// How long the whole stack is.
    public var extent: Int { takes.map(\.end).max() ?? 0 }
    public func take(at frame: Int) -> Take? { let id = (parts.last { $0.from <= frame } ?? parts.first)?.take; return takes.first { $0.id == id } }
    /// The part around a frame.
    public func part(at frame: Int) -> Range<Int> {
        let i = parts.lastIndex { $0.from <= frame } ?? 0, a = parts.isEmpty ? 0 : parts[i].from
        return a..<max(i + 1 < parts.count ? parts[i + 1].from : extent, a)
    }
    /// What sounds between two frames. Where the chosen take has nothing, nothing sounds.
    func sounding(_ from: Int, _ to: Int) -> [(from: Int, to: Int, take: Take)] {
        parts.indices.compactMap { i in
            guard let t = takes.first(where: { $0.id == parts[i].take }) else { return nil }
            let a = max(parts[i].from, t.start, from), b = min(i + 1 < parts.count ? parts[i + 1].from : .max, t.end, to)
            return b > a ? (a, b, t) : nil
        }
    }

    /// Hears `id` between two frames, as far as it goes. Edges that nearly meet an earlier cut land on it.
    public mutating func choose(_ id: UUID, from: Int, to: Int, snapping: Bool = true) {
        guard let t = takes.first(where: { $0.id == id }) else { return }
        func near(_ x: Int) -> Int { snapping ? parts.map(\.from).filter { $0 >= t.start && $0 <= t.end && abs($0 - x) < Self.shortestPart }.min { abs($0 - x) < abs($1 - x) } ?? x : x }
        let a = near(max(from, t.start)), b = near(min(to, t.end)); guard b > a, !snapping || b - a >= Self.shortestPart else { return }
        let after = take(at: b)?.id
        var p = parts.filter { $0.from < a } + [TakePart(from: a, take: id)]
        if b < extent, let after { p.append(TakePart(from: b, take: after)) }
        parts = Self.joined(p + parts.filter { $0.from > b })
    }
    /// Moves the cut before part `i`, as far as both takes have something to play.
    public mutating func moveCut(_ i: Int, to frame: Int) {
        guard i > 0, i < parts.count, let l = takes.first(where: { $0.id == parts[i - 1].take }), let r = takes.first(where: { $0.id == parts[i].take }) else { return }
        let lo = max(parts[i - 1].from + Self.shortestPart, r.start), hi = min((i + 1 < parts.count ? parts[i + 1].from : extent) - Self.shortestPart, l.end)
        if lo <= hi { parts[i].from = min(max(frame, lo), hi) }
    }
    /// The parts it was heard in go to the newest other take that has them.
    mutating func removeTake(_ id: UUID, heard: Range<Int>) {
        guard takes.count > 1, let gone = takes.first(where: { $0.id == id }) else { return }
        let spans = sounding(0, extent).filter { $0.take.id == id }; takes.removeAll { $0.id == id }
        for i in parts.indices where parts[i].take == id { parts[i].take = takes.last { $0.start < gone.end && $0.end > gone.start }?.id ?? takes.last!.id }
        parts = Self.joined(parts)
        for s in spans { for t in takes { choose(t.id, from: s.from, to: s.to, snapping: false) } }
        if takes.count == 1, heard.lowerBound >= takes[0].start, heard.upperBound <= takes[0].end + Self.takeFade { self = plain(takes[0]) }
    }
    /// An ordinary clip’s content that plays one take.
    func plain(_ t: Take) -> AudioContent {
        var a = self; a.file = t.file; a.offset = max(0, offset - Int(warped(Double(t.start - t.skip)).rounded())); a.warp = warp(for: t); a.gain += t.gain; a.tuning = t.tuning; a.takes = []; a.parts = []; return a
    }
    private static func joined(_ p: [TakePart]) -> [TakePart] {
        var out: [TakePart] = []
        for x in p where out.last?.take != x.take { out.append(x) }
        if !out.isEmpty { out[0].from = 0 }
        return out
    }
    /// Makes sense of whatever a file holds.
    mutating func tidyTakes() {
        let limit = 1 << 40, r = 0...limit
        takes = takes.filter { r.contains($0.start) && r.contains($0.skip) && $0.length > 0 && $0.length <= limit && $0.gain.isFinite }
        parts = Self.joined(parts.filter { x in r.contains(x.from) && takes.contains { $0.id == x.take } }.sorted { $0.from < $1.from })
        if parts.isEmpty { if let t = takes.last { parts = [TakePart(from: 0, take: t.id)] } }
        for i in takes.indices { takes[i].tuning = Self.tidied(takes[i].tuning) }
    }
}

/// A stretch of a new recording and where it was played, in samples.
public struct Recorded: Equatable, Sendable {
    public var file: String, skip: Int, length: Int, position: Int64
    public init(file: String, skip: Int, length: Int, position: Int64) { self.file = file; self.skip = skip; self.length = length; self.position = position }
}

extension Project {
    /// Adds what was recorded to a track. Several passes, or a recording over a clip, are kept together as takes of one clip.
    /// The newest full pass is heard, and anything it doesn’t cover stays as it was. `frames` gives the length of a file.
    @discardableResult
    public mutating func addRecording(_ all: [Recorded], to id: UUID, name: String, frames: (String) -> Int?) -> UUID? {
        guard let first = all.map(\.position).min(), let last = all.map({ $0.position + Int64($0.length) }).max(), let track = channel(id) else { return nil }
        let over = track.clips.filter { $0.isAudio && !$0.muted && samples($0.start) < last && samples($0.end) > first }
        var c: Clip, a: AudioContent, begin: Int64, end: Int64
        if over.count == 1, let old = takable(over[0], frames), min(last, samples(over[0].end)) - max(first, samples(over[0].start)) >= min(last - first, samples(over[0].end) - samples(over[0].start)) / 2 {
            c = over[0]; a = old; begin = samples(c.start); end = max(samples(c.end), last)
        } else {
            c = Clip(name: name, start: 0, length: 1, content: .audio(AudioContent(file: all[0].file))); a = AudioContent(file: all[0].file, offset: 0); begin = first; end = last
            if all.count == 1 {
                a.offset = all[0].skip; c.start = ticks(first); c.length = max(ticks(last) - c.start, 1); c.content = .audio(a)
                withChannel(id) { $0.clips.append(c) }; return c.id
            }
        }
        // The stack may have to begin earlier than it did.
        let ahead = max(0, Int(begin - first) - a.offset)
        for i in a.takes.indices { a.takes[i].start += ahead }; for i in a.parts.indices.dropFirst() { a.parts[i].from += ahead }; a.offset += ahead
        var number = a.takes.count, made: [Take] = []
        for r in all {
            repeat { number += 1 } while a.takes.contains { $0.name == "Take \(number)" }
            made.append(Take(name: "Take \(number)", file: r.file, start: a.offset + Int(r.position - begin), skip: r.skip, length: r.length))
        }
        a.takes += made; if a.parts.isEmpty { a.parts = [TakePart(from: 0, take: made[0].id)] }
        // A last pass that was cut short is kept, but the one before it is heard.
        var best = made.count - 1
        if best > 0 { let l = made[best], full = made[best - 1].end - l.start; if Double(l.length) < Double(full) * 0.9 { best -= 1 } }
        for t in made[(best + 1)...] + made[...best] { a.choose(t.id, from: t.start, to: t.end, snapping: false) }
        if first < begin { a.offset -= Int(begin - first); begin = first; c.start = ticks(first) }
        c.length = max(ticks(end) - c.start, 1); c.content = .audio(a)
        let done = c; withChannel(id) { t in if let i = t.clips.firstIndex(where: { $0.id == done.id }) { t.clips[i] = done } else { t.clips.append(done) } }
        return c.id
    }
    /// The content of a clip as a stack that takes can be added to. Nil for clips that are looped, or changed in pitch or time.
    private func takable(_ c: Clip, _ frames: (String) -> Int?) -> AudioContent? {
        guard case .audio(var a) = c.content, c.loopLength == nil, a.transpose == 0, a.cents == 0, abs(a.stretch - 1) < 1e-6, !a.followsTempo, !a.isWarped else { return nil }
        a.warp = []
        guard a.takes.isEmpty else { return a }
        var t = Take(name: "Take 1", file: a.file, start: 0, length: max(frames(a.file) ?? 0, a.offset + Int(duration(c)))); t.gain = a.gain; t.tuning = a.tuning
        a.takes = [t]; a.parts = [TakePart(from: 0, take: t.id)]; a.gain = 0; a.tuning = []; return a
    }
    public mutating func editTakes(_ id: UUID, _ f: (inout AudioContent) -> Void) { withClip(id) { c in if case .audio(var a) = c.content, !a.takes.isEmpty { f(&a); c.content = .audio(a) } } }

    public mutating func removeTake(_ take: UUID, from id: UUID) {
        guard let c = clip(id), case .audio(let x) = c.content else { return }; let from = Int(x.unwarped(Double(x.offset))), end = Int(x.unwarped(Double(x.offset) + time(c).frames(c.loopLength ?? c.length) / x.stretch))
        editTakes(id) { $0.removeTake(take, heard: from..<max(end, from)) }
    }

    /// Replaces a clip with takes by one ordinary clip for each part. They overlap a little, so it sounds the same.
    @discardableResult
    public mutating func flattenTakes(_ id: UUID) -> Set<UUID> {
        guard cell(of: id) == nil, let c = clip(id), let t = track(ofClip: id), c.loopLength == nil, case .audio(let a) = c.content, !a.takes.isEmpty else { return [] }
        let clock = time(c), fade = Double(AudioContent.takeFade), first = Int(a.unwarped(Double(a.offset)).rounded()), stop = Int(a.unwarped(Double(a.offset) + clock.frames(c.length) / a.stretch).rounded()), all = a.sounding(first, stop)
        func tick(_ frame: Int) -> Int { min(max(c.start + clock.ticks((a.warped(Double(frame)) - Double(a.offset)) * a.stretch), c.start), c.end) }
        var made: [Clip] = []
        for (k, s) in all.enumerated() {
            let begins = s.from <= first, ends = k + 1 == all.count, on = min(s.take.end, s.to + (ends ? 0 : Int(fade / a.stretch)), stop)
            var n = reopened(c, at: tick(s.from)); n.id = UUID(); n.length = max((s.to >= stop ? c.end : tick(on)) - n.start, 1)
            guard case .audio(let x) = n.content else { continue }
            var b = x.plain(s.take); if !begins { b.fadeIn = fade / sampleRate }; if !ends || s.to < stop { b.fadeOut = fade / sampleRate }
            if all.count > 1 { n.name = c.name + " " + s.take.name.lowercased() }
            n.content = .audio(b); made.append(n)
        }
        withChannel(t.id) { t in t.clips.removeAll { $0.id == id }; t.clips += made }
        return Set(made.map(\.id))
    }

    /// Cuts stretches of the stack into stretches of the takes that are heard.
    func resolved(_ k: AudioPiece) -> [AudioPiece] {
        let a = k.content; guard !a.takes.isEmpty else { return [k] }
        let s = a.stretch, first = Int(a.unwarped(Double(k.offset) / s).rounded(.down)) - 1, last = Int(a.unwarped(Double(k.offset + k.length) / s).rounded(.up)) + 1
        func out(_ frame: Int) -> Int64 { Int64((a.warped(Double(frame)) * s).rounded()) }
        let all = a.sounding(first, last)
        return all.enumerated().compactMap { i, x in
            let from = max(out(x.from), k.offset), stop = k.offset + k.length, to = min(out(x.to), stop); guard to > from else { return nil }
            let fade = min(Int64(AudioContent.takeFade), (to - from) / 2), begins = from == k.offset, ends = to == stop
            var p = k; p.content = a.plain(x.take); p.content.offset = 0
            p.start = k.start + from - k.offset; p.into = k.into + from - k.offset; p.isRepeat = k.isRepeat && i == 0
            // Each part runs on a little under the next one, which fades in over it.
            p.length = min(to + (ends ? 0 : fade), stop) - from
            p.offset = from - out(x.take.start - x.take.skip)
            p.seamIn = begins ? k.seamIn : fade; p.seamOut = ends ? k.seamOut : fade
            return p
        }
    }
}
