import Foundation

/// The clip grid: tracks side by side, and one row of clips for each scene. Its clips begin at 0 and are as long as one time round.
public struct Cell: Hashable, Sendable {
    public var track: UUID, scene: Int
    public init(_ track: UUID, _ scene: Int) { self.track = track; self.scene = scene }
}

extension Track {
    /// Its clips in the grid, by scene.
    public internal(set) var slots: [Int: Clip] { get { grid ?? [:] } set { grid = newValue.isEmpty ? nil : newValue } }
}

/// A moment when a track began something else: `samples` into the recording, and how far into the clip it already was.
public struct Launched: Equatable, Sendable {
    public var samples: Int64, track: UUID, clip: UUID?, beat: Double
    public init(samples: Int64, track: UUID, clip: UUID?, beat: Double = 0) { self.samples = samples; self.track = track; self.clip = clip; self.beat = beat }
}

extension Project {
    public static let mostScenes = 64
    public var sceneCount: Int { min(max(scenes?.count ?? 8, (tracks.flatMap { $0.slots.keys }.max() ?? -1) + 1), Self.mostScenes) }
    public func sceneName(_ i: Int) -> String { let n = scenes.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? ""; return n.isEmpty ? "Scene \(i + 1)" : n }
    public subscript(cell: Cell) -> Clip? { trackIndex(cell.track).flatMap { tracks[$0].slots[cell.scene] } }
    public func cell(of clip: UUID) -> Cell? { for t in tracks { if let k = t.slots.first(where: { $0.value.id == clip })?.key { return Cell(t.id, k) } }; return nil }

    private mutating func nameAll() { var s = scenes ?? []; while s.count < sceneCount { s.append("") }; scenes = s }
    public mutating func renameScene(_ i: Int, _ name: String) { guard i < sceneCount else { return }; nameAll(); scenes![i] = name == "Scene \(i + 1)" ? "" : name }
    /// Makes room for a row at `i`; the ones from there on move down.
    public mutating func insertScene(at i: Int, name: String = "") {
        guard sceneCount < Self.mostScenes else { return }
        nameAll(); scenes!.insert(name, at: min(max(i, 0), scenes!.count))
        for t in tracks.indices where tracks[t].grid != nil { tracks[t].slots = Dictionary(uniqueKeysWithValues: tracks[t].slots.map { ($0 >= i ? $0 + 1 : $0, $1) }) }
    }
    public mutating func deleteScene(_ i: Int) {
        guard i < sceneCount, sceneCount > 1 else { return }
        nameAll(); scenes!.remove(at: i)
        for t in tracks.indices where tracks[t].grid != nil { tracks[t].slots = Dictionary(uniqueKeysWithValues: tracks[t].slots.filter { $0.key != i }.map { ($0 > i ? $0 - 1 : $0, $1) }) }
    }
    public mutating func duplicateScene(_ i: Int) {
        guard i < sceneCount, sceneCount < Self.mostScenes else { return }
        let name = scenes.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? ""
        insertScene(at: i + 1, name: name.isEmpty ? "" : name + " copy")
        for t in tracks.indices { if let c = tracks[t].slots[i] { tracks[t].slots[i + 1] = c.copy(at: 0) } }
    }

    /// One time round of a clip from anywhere, as it goes into the grid. A drummer’s part becomes notes.
    public func forGrid(_ c: Clip, from old: Project? = nil) -> Clip {
        var n = placed(c, at: 0, from: old ?? self).copy(at: 0)
        if let l = n.loopLength { n.length = l } else { n.loopPhase = 0 }
        if n.drummer != nil { n.drummer = nil }
        return n
    }
    /// Puts a clip in a cell, over what was there. Returns false when that track can’t play it.
    @discardableResult public mutating func put(_ c: Clip, in cell: Cell, from old: Project? = nil) -> Bool {
        guard let t = trackIndex(cell.track), (0..<Self.mostScenes).contains(cell.scene), tracks[t].accepts(c) else { return false }
        tracks[t].slots[cell.scene] = forGrid(c, from: old); return true
    }
    public mutating func clear(_ cell: Cell) { if let t = trackIndex(cell.track) { tracks[t].slots[cell.scene] = nil } }
    /// Moves a clip, which changes places with one that is there.
    @discardableResult public mutating func move(_ a: Cell, to b: Cell) -> Bool {
        guard a != b, let c = self[a], let i = trackIndex(a.track), let j = trackIndex(b.track), tracks[j].accepts(c), (0..<Self.mostScenes).contains(b.scene) else { return false }
        let there = self[b]; if let there, !tracks[i].accepts(there) { return false }
        tracks[i].slots[a.scene] = there; tracks[j].slots[b.scene] = c; return true
    }
    /// How long a grid clip is once round, in quarter notes at the song’s first tempo.
    public func beats(_ c: Clip) -> Double { Double(max(c.length, 1)) / Double(ticksPerQuarter) }

    /// The song with nothing but its first tempo, which recordings in the grid are fitted to.
    public var steady: Project {
        guard !tempoChanges.isEmpty || !signatureChanges.isEmpty else { return self }
        var p = Project(); p.tempo = tempo; p.beatsPerBar = beatsPerBar; p.beatUnit = beatUnit; return p
    }

    // MARK: From the grid to the arrangement

    /// A grid clip going round from one place in the song to another, beginning `phase` ticks in.
    public func unrolled(_ c: Clip, from start: Int, to end: Int, phase: Int = 0) -> [Clip] {
        guard end > start, c.length > 0 else { return [] }
        let base = steady
        func piece(_ at: Int, _ length: Int, _ skip: Int) -> Clip {
            var n = c.copy(at: 0); n.length = c.length
            if skip > 0 { var one = base; one.tracks = [Track(name: "", kind: c.isAudio ? .audio : .instrument)]; one.tracks[0].clips = [n]; one.trimClip(n.id, start: skip); n = one.tracks[0].clips[0] }
            n.once = nil; n = placed(n, at: at, from: base); n.length = min(c.isAudio && !follows(c) ? n.length : length, length); return n
        }
        if c.once == true { return phase >= c.length ? [] : [piece(start, min(c.length - phase, end - start), phase)] }
        // One clip that repeats, when it is the content that goes round evenly.
        let turns = c.loopLength ?? c.length
        let even = !c.isAudio || follows(c) || !tempoChanges.contains { $0.tick < end && $0.tick + $0.length > 0 }      // a recording that keeps its own time drifts from the beat when the tempo changes
        if even, c.length % turns == 0 {
            var n = placed(c.copy(at: 0), at: start, from: base); n.once = nil; n.length = end - start
            n.loopLength = turns; n.loopPhase = (c.loopPhase + phase) % turns
            if n.length <= turns, phase == 0, c.loopLength == nil { n.loopLength = nil }
            return [n]
        }
        var out: [Clip] = [], at = start, skip = phase % c.length
        while at < end { let l = min(c.length - skip, end - at); if l > 30 { out.append(piece(at, l, skip)) }; at += l; skip = 0 }
        return out
    }
    private func follows(_ c: Clip) -> Bool { if case .audio(let a) = c.content { return a.followsTempo } else { return true } }

    /// Writes down what was launched while recording from `start`, for `length` samples. Clips of the arrangement make room where the grid was heard instead.
    @discardableResult public mutating func write(_ events: [Launched], from start: Int, length: Int64) -> Set<UUID> {
        let zero = samples(start), stop = ticks(zero + length); var made: Set<UUID> = []
        for id in Set(events.map(\.track)) {
            guard let t = trackIndex(id) else { continue }
            let mine = events.filter { $0.track == id && $0.samples < length }.sorted { $0.samples < $1.samples }
            guard mine.contains(where: { e in tracks[t].slots.values.contains { $0.id == e.clip } }) else { continue }      // it was only kept quiet
            for (i, e) in mine.enumerated() {
                let a = ticks(zero + max(e.samples, 0)), b = i + 1 < mine.count ? ticks(zero + mine[i + 1].samples) : stop
                guard b - a > 30, let clip = e.clip else { continue }
                if clip == Self.arrangement { continue }
                carve(t, a, b)
                guard let c = tracks[t].slots.values.first(where: { $0.id == clip }) else { continue }
                let new = unrolled(c, from: a, to: b, phase: Int((e.beat * Double(ticksPerQuarter)).rounded())); tracks[t].clips += new; made.formUnion(new.map(\.id))
            }
        }
        return made
    }
    /// Stand-ins for a track that goes back to the arrangement, and one that stops.
    public static let arrangement = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, silence = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    /// Empties part of a track.
    private mutating func carve(_ t: Int, _ a: Int, _ b: Int) {
        var one = self; one.tracks = [tracks[t]]
        for at in [a, b] { one.splitClips(Set(one.tracks[0].clips.filter { $0.start < at && $0.end > at }.map(\.id)), at: at) }
        one.tracks[0].clips.removeAll { $0.start >= a - 1 && $0.end <= b + 1 }
        tracks[t].clips = one.tracks[0].clips
    }
}
