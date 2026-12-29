import Foundation

/// Every change to a project's musical content. Pure value changes, so each one can be undone.
extension Project {
    public func trackIndex(_ id: UUID) -> Int? { tracks.firstIndex { $0.id == id } }

    /// Reaches tracks, buses and the master alike.
    public mutating func withChannel(_ id: UUID, _ body: (inout Track) -> Void) {
        if let i = trackIndex(id) { body(&tracks[i]) }
        else if let i = buses.firstIndex(where: { $0.id == id }) { body(&buses[i]) }
        else if master.id == id { body(&master) }
    }
    public func channel(_ id: UUID) -> Track? { channels.first { $0.id == id } }

    public func clip(_ id: UUID) -> Clip? { for t in tracks { if let c = t.clips.first(where: { $0.id == id }) { return c } }; return nil }
    public func track(ofClip id: UUID) -> Track? { tracks.first { $0.clips.contains { $0.id == id } } }
    public mutating func withClip(_ id: UUID, _ body: (inout Clip) -> Void) {
        for t in tracks.indices { if let c = tracks[t].clips.firstIndex(where: { $0.id == id }) { body(&tracks[t].clips[c]); return } }
    }

    @discardableResult
    public mutating func addTrack(_ kind: TrackKind, name: String? = nil, instrument: Instrument? = nil, after: UUID? = nil) -> UUID {
        let base = name ?? instrument?.name ?? (kind == .audio ? "Audio" : kind == .drums ? "Drums" : "Instrument")
        var unique = base, n = 2
        while tracks.contains(where: { $0.name == unique }) { unique = "\(base) \(n)"; n += 1 }
        let used = tracks.map(\.color)
        let color = (0..<8).min { a, b in used.filter { $0 == a }.count < used.filter { $0 == b }.count } ?? 0
        let t = Track(name: unique, kind: kind, color: color, instrument: instrument)
        let at = after.flatMap(trackIndex).map { $0 + 1 } ?? tracks.count
        tracks.insert(t, at: at)
        return t.id
    }
    @discardableResult
    public mutating func duplicateTrack(_ id: UUID) -> UUID? {
        guard let i = trackIndex(id) else { return nil }
        var t = tracks[i]
        t.id = UUID(); t.name += " copy"; t.armed = false
        t.instrument?.id = UUID()
        for k in t.effects.indices { t.effects[k].id = UUID() }
        for k in t.clips.indices { t.clips[k] = t.clips[k].copy(at: t.clips[k].start) }
        tracks.insert(t, at: i + 1)
        return t.id
    }
    public mutating func moveTrack(_ id: UUID, to index: Int) {
        guard let i = trackIndex(id) else { return }
        let t = tracks.remove(at: i)
        tracks.insert(t, at: min(max(index, 0), tracks.count))
    }

    /// Moves clips together; the group stops at the start of the timeline and only lands on tracks of the same kind.
    public mutating func moveClips(_ ids: Set<UUID>, by delta: Int, trackDelta: Int = 0) {
        var moving: [(Int, Clip)] = []
        for (i, t) in tracks.enumerated() { for c in t.clips where ids.contains(c.id) { moving.append((i, c)) } }
        guard let first = moving.map(\.1.start).min() else { return }
        let delta = max(delta, -first)
        let fits = moving.allSatisfy { i, c in
            tracks.indices.contains(i + trackDelta) && tracks[i + trackDelta].accepts(c)
        }
        for i in tracks.indices { tracks[i].clips.removeAll { ids.contains($0.id) } }
        for (i, var c) in moving { c.start += delta; tracks[i + (fits ? trackDelta : 0)].clips.append(c) }
    }
    @discardableResult
    public mutating func duplicateClips(_ ids: Set<UUID>) -> Set<UUID> {
        let chosen = tracks.flatMap(\.clips).filter { ids.contains($0.id) }
        guard let a = chosen.map(\.start).min(), let b = chosen.map(\.end).max() else { return [] }
        var made: Set<UUID> = []
        for i in tracks.indices {
            for c in tracks[i].clips where ids.contains(c.id) {
                let n = c.copy(at: c.start + b - a); made.insert(n.id); tracks[i].clips.append(n)
            }
        }
        return made
    }
    public mutating func deleteClips(_ ids: Set<UUID>) {
        for i in tracks.indices { tracks[i].clips.removeAll { ids.contains($0.id) } }
    }

    public mutating func trimClip(_ id: UUID, start newStart: Int, audioFrames: Int? = nil) {
        let perTick = samplesPerTick
        withClip(id) { c in
            var start = min(max(newStart, 0), c.end - 60)
            var d = start - c.start
            if let loop = c.loopLength {
                c.loopPhase = ((c.loopPhase + d) % loop + loop) % loop
            } else {
                switch c.content {
                case .audio(var a):
                    let perTick = perTick / a.stretch
                    let least = -Int(Double(a.offset) / perTick)   // cannot reveal audio before the file starts
                    d = max(d, least); start = c.start + d
                    a.offset = max(0, a.offset + Int((Double(d) * perTick).rounded())); c.content = .audio(a)
                case .midi(var n): for i in n.indices { n[i].start -= d }; c.content = .midi(n)
                case .pattern: break
                }
            }
            c.length = c.end - start; c.start = start
        }
    }
    public mutating func trimClip(_ id: UUID, end newEnd: Int, audioFrames: Int? = nil) {
        let perTick = samplesPerTick
        withClip(id) { c in
            var end = max(newEnd, c.start + 60)
            if c.loopLength == nil, case .audio(let a) = c.content, let total = audioFrames {
                end = min(end, c.start + max(60, Int(Double(total - a.offset) * a.stretch / perTick)))
            }
            c.length = end - c.start
        }
    }
    /// Turns looping on by fixing the current length as one pass, then extends to `end`.
    public mutating func loopClip(_ id: UUID, to end: Int) {
        withClip(id) { c in
            if c.loopLength == nil { c.loopLength = c.length; c.loopPhase = 0 }
            c.length = max(end - c.start, 60)
        }
    }
    public mutating func unloopClip(_ id: UUID) {
        withClip(id) { c in
            guard let loop = c.loopLength, !c.isPattern else { return }
            c.length = min(c.length, loop); c.loopLength = nil; c.loopPhase = 0
        }
    }

    @discardableResult
    public mutating func splitClips(_ ids: Set<UUID>, at tick: Int) -> Set<UUID> {
        var made: Set<UUID> = []
        let perTick = samplesPerTick
        for t in tracks.indices {
            for i in tracks[t].clips.indices where ids.contains(tracks[t].clips[i].id) {
                let whole = tracks[t].clips[i], cut = tick - whole.start
                guard cut > 0, cut < whole.length else { continue }
                var left = whole, right = whole.copy(at: tick)
                left.length = cut; right.length = whole.length - cut
                if let loop = whole.loopLength { right.loopPhase = (whole.loopPhase + cut) % loop }
                switch whole.content {
                case .midi(let notes) where whole.loopLength == nil:
                    left.content = .midi(notes.filter { $0.start < cut }.map { n in
                        var m = n; m.length = min(n.length, cut - n.start); return m })
                    right.content = .midi(notes.filter { $0.start >= cut }.map { n in var m = n; m.id = UUID(); m.start -= cut; return m })
                case .audio(let a):
                    var l = a, r = a
                    if whole.loopLength == nil { r.offset += Int((Double(cut) * perTick / a.stretch).rounded()) }
                    l.fadeOut = 0; r.fadeIn = 0
                    left.content = .audio(l); right.content = .audio(r)
                default: break
                }
                tracks[t].clips[i] = left; tracks[t].clips.append(right); made.insert(right.id)
            }
        }
        return made
    }

    /// Changes how long an audio clip lasts without changing its pitch. The clip keeps its start and what it contains.
    public mutating func stretchClip(_ id: UUID, to stretch: Double) {
        withClip(id) { c in
            guard case .audio(var a) = c.content, stretch.isFinite else { return }
            let s = min(max(stretch, AudioContent.stretchRange.lowerBound), AudioContent.stretchRange.upperBound), k = s / a.stretch
            func scaled(_ t: Int) -> Int { Int((Double(t) * k).rounded()) }
            c.length = max(1, scaled(c.length)); c.loopLength = c.loopLength.map { max(1, scaled($0)) }; c.loopPhase = scaled(c.loopPhase)
            a.stretch = s; c.content = .audio(a)
        }
    }

    /// Notes and automation follow the beat; recorded audio keeps its real duration unless the clip follows the tempo.
    public mutating func setTempo(_ bpm: Double) {
        let bpm = min(max(bpm, 30), 300), ratio = bpm / tempo
        for t in tracks.indices { for c in tracks[t].clips.indices where tracks[t].clips[c].isAudio {
            if case .audio(var a) = tracks[t].clips[c].content, a.followsTempo { a.stretch = min(max(a.stretch / ratio, 1 / 32), 32); tracks[t].clips[c].content = .audio(a); continue }
            tracks[t].clips[c].length = max(1, Int((Double(tracks[t].clips[c].length) * ratio).rounded()))
            if let l = tracks[t].clips[c].loopLength { tracks[t].clips[c].loopLength = max(1, Int((Double(l) * ratio).rounded())) }
        } }
        tempo = bpm
    }

    public mutating func setAutomation(_ track: UUID, _ target: AutomationTarget, _ edit: (inout [AutomationPoint]) -> Void) {
        withChannel(track) { t in
            var p = t.automation[target.rawValue] ?? []
            edit(&p)
            for i in p.indices { p[i].tick = max(0, p[i].tick); p[i].value = min(max(p[i].value, 0), 1) }
            p.sort { $0.tick < $1.tick }
            t.automation[target.rawValue] = p.isEmpty ? nil : p
        }
    }
    /// Replaces what was there over the recorded span and drops points that change nothing.
    public mutating func writeAutomation(_ track: UUID, _ target: AutomationTarget, recorded: [AutomationPoint]) {
        guard let a = recorded.map(\.tick).min(), let b = recorded.map(\.tick).max() else { return }
        var thin: [AutomationPoint] = []
        for p in recorded.sorted(by: { $0.tick < $1.tick }) {
            if let l = thin.last, p.tick - l.tick < 30, p.tick != b { continue }
            thin.append(p)
        }
        setAutomation(track, target) { $0.removeAll { $0.tick >= a && $0.tick <= b }; $0 += thin }
    }
}

extension Track {
    public func accepts(_ c: Clip) -> Bool { c.isAudio ? kind == .audio : playsNotes }
}
extension Clip {
    public func copy(at start: Int) -> Clip {
        var c = self; c.id = UUID(); c.start = start
        if case .midi(var n) = c.content { for i in n.indices { n[i].id = UUID() }; c.content = .midi(n) }
        return c
    }
    public mutating func editNotes(_ body: (inout [Note]) -> Void) {
        guard case .midi(var n) = content else { return }
        body(&n)
        for i in n.indices {
            n[i].pitch = min(max(n[i].pitch, 0), 127); n[i].velocity = min(max(n[i].velocity, 1), 127); n[i].length = max(n[i].length, 15)
        }
        content = .midi(n)
    }
    public mutating func editPattern(_ body: (inout DrumPattern) -> Void) {
        guard case .pattern(var p) = content else { return }
        let was = p.ticks; body(&p); content = .pattern(p)
        if p.ticks != was { loopLength = p.ticks; length = max(length, p.ticks); loopPhase = 0 }
    }
}

public enum Quantize {
    /// strength 0...1; swing 0...1 delays every second grid line, up to a triplet feel.
    public static func apply(_ tick: Int, grid: Int, strength: Double = 1, swing: Double = 0) -> Int {
        guard grid > 0 else { return tick }
        func line(_ i: Int) -> Int { i * grid + (i % 2 != 0 ? Int(Double(grid) * swing / 3) : 0) }
        let near = Int((Double(tick) / Double(grid)).rounded(.down))
        let best = [near, near + 1].map(line).min { abs($0 - tick) < abs($1 - tick) }!
        return tick + Int((Double(best - tick) * strength).rounded())
    }
}

public struct History {
    private var past: [(String, Project)] = [], future: [(String, Project)] = []
    private var key: String?
    public init() {}
    public var undoName: String? { past.last?.0 }
    public var redoName: String? { future.last?.0 }
    /// Consecutive changes that share a key (one drag, one knob turn) undo together.
    public mutating func record(_ before: Project, name: String, key: String? = nil) {
        if let key, key == self.key, future.isEmpty { return }
        self.key = key
        past.append((name, before)); future = []
        if past.count > 500 { past.removeFirst() }
    }
    public mutating func endGroup() { key = nil }
    public mutating func undo(_ now: Project) -> Project? {
        guard let (n, p) = past.popLast() else { return nil }
        future.append((n, now)); key = nil; return p
    }
    public mutating func redo(_ now: Project) -> Project? {
        guard let (n, p) = future.popLast() else { return nil }
        past.append((n, now)); key = nil; return p
    }
}
