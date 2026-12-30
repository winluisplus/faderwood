import AppKit
import FaderwoodAudio
import FaderwoodCore

/// Playing and arranging clips in the grid of Pro.
extension Studio {
    var isPro: Bool { options.workspace == .pro }
    var showsGrid: Bool { isPro && showGrid }

    // MARK: Launching

    private func arrive(_ clip: UUID, on track: UUID, every: Double? = nil) {
        if engineDirty { flush() }
        engine.launch(clip, on: track, every: every ?? launchEvery)
    }
    /// Starts the song when it stands still. What isn’t launched stays quiet then, so that only the grid is heard.
    private func begin(_ tracks: Set<UUID>) {
        if !isPlaying {
            if !isLaunched { for t in project.tracks where !tracks.contains(t.id) { arrive(Project.silence, on: t.id) } }
            play()
        }
        engine.prefetch()
    }
    func launch(_ c: Cell) {
        guard let clip = project[c], !clip.muted else { return }
        arrive(clip.id, on: c.track); begin([c.track]); followGrid()
    }
    /// A click or a pad: starts a clip, or stops the one that is playing. An empty cell stops its track.
    func press(_ c: Cell) {
        guard project.trackIndex(c.track) != nil else { return }
        guard let clip = project[c] else { if live(c.track).now != Project.arrangement { stopTrack(c.track) }; return }
        let l = live(c.track), on = l.next ?? l.now
        if isPlaying, on == clip.id { stopTrack(c.track) } else { launch(c) }
    }
    /// Every clip of a row at once. Tracks without one there stop.
    func launchScene(_ i: Int) {
        let there = project.tracks.filter { t in t.slots[i].map { !$0.muted } ?? false }; guard !there.isEmpty else { return }
        for t in project.tracks { if let c = t.slots[i], !c.muted { arrive(c.id, on: t.id) } else if live(t.id).now != Project.arrangement || !isPlaying { arrive(Project.silence, on: t.id) } }
        begin(Set(there.map(\.id))); selectedScene = i; followGrid()
    }
    func stopTrack(_ id: UUID) { arrive(Project.silence, on: id); followGrid() }
    func stopAllClips() { for t in project.tracks where live(t.id).now != Project.arrangement || live(t.id).next != nil { arrive(Project.silence, on: t.id) }; followGrid() }
    /// Every track plays what is on the timeline again.
    func backToArrangement() {
        for t in project.tracks where live(t.id).now != Project.arrangement || live(t.id).next != nil { arrive(Project.arrangement, on: t.id, every: isPlaying ? launchEvery : 0) }
        // Nothing starts while the song stands still, so nothing waits then either.
        followGrid()
    }
    func live(_ track: UUID) -> AudioEngine.Live { lives[track] ?? AudioEngine.Live() }

    /// Many times a second: what plays now, and what was launched while recording.
    func followGrid() {
        let launched = engine.takeLaunched(); launches?.append(contentsOf: launched)
        var now: [UUID: AudioEngine.Live] = [:]; for t in project.tracks { now[t.id] = engine.live(t.id) }
        lives = now
        let on = now.values.contains { l in let n = isPlaying ? l.now : l.next ?? l.now; return n != Project.arrangement || (isPlaying && l.next != nil) }
        if on != isLaunched { isLaunched = on }
        if let p = launchpad { light(p) }
    }
    func resetGrid() {
        for t in project.tracks { engine.launch(Project.arrangement, on: t.id, every: 0) }
        selectedCell = nil; selectedScene = nil; padCorner = Cell(project.tracks.first?.id ?? UUID(), 0); gridSpan.scroll = 0; followGrid()
    }

    // MARK: Pads

    func padsLaunchChanged() {
        if padsLaunch, !isPro { padsLaunch = false; return }
        midi.launchPads(padsLaunch)
        if padsLaunch { launchpad = isLive ? Launchpad.find() : nil; showGrid = true; keepCorner() } else { launchpad?.close(); launchpad = nil }
    }
    /// How the pads of the connected controller are arranged; two rows of four with two banks when it isn’t known, as on small keyboards.
    var padShape: (rows: Int, columns: Int, banks: Int) {
        if launchpad != nil { return (8, 8, 1) }
        if let s = gear.lazy.compactMap({ g in self.padGrid(of: g) }).first { return s.rows * s.columns >= 16 ? (s.rows, s.columns, 1) : (s.rows, s.columns, 2) }
        return (2, 4, 2)
    }
    private func padGrid(of g: Gear) -> (rows: Int, columns: Int)? { model(of: g).padGrid }
    /// Tracks and scenes the pads reach.
    var padReach: (columns: Int, rows: Int) { let s = padShape; return (s.columns, s.rows * s.banks) }
    func padCell(column: Int, row: Int) -> Cell? {
        let first = project.trackIndex(padCorner.track) ?? 0, r = padCorner.scene + row
        return project.tracks.indices.contains(first + column) && r < project.sceneCount ? Cell(project.tracks[first + column].id, r) : nil
    }
    /// A pad’s note. The top row of pads is the top row of clips; the second bank carries on below.
    func padLaunched(_ pitch: Int) {
        let s = padShape, size = s.rows * s.columns, n = pitch - 36; guard n >= 0 else { return }
        let bank = min(n / size, s.banks - 1), place = gear.lazy.compactMap { g in self.model(of: g).pad(for: pitch) }.first ?? (s.rows - 1 - (n % size) / s.columns) * s.columns + n % s.columns
        if let c = padCell(column: place % s.columns, row: bank * s.rows + place / s.columns) { press(c) }
    }
    func pressed(_ p: Launchpad.Press) {
        switch p {
        case .pad(let c, let r): if let c = padCell(column: c, row: r) { press(c) }
        case .scene(let r): launchScene(padCorner.scene + r)
        case .move(let x, let y): movePads(x, y)
        case .stopAll: stopAllClips()
        }
    }
    func movePads(_ x: Int, _ y: Int) {
        let i = min(max((project.trackIndex(padCorner.track) ?? 0) + x, 0), max(project.tracks.count - 1, 0)); guard project.tracks.indices.contains(i) else { return }
        padCorner = Cell(project.tracks[i].id, min(max(padCorner.scene + y, 0), project.sceneCount - 1))
    }
    /// Moves the pads just far enough to reach what is selected.
    func keepCorner() {
        guard !project.tracks.isEmpty else { return }
        let r = padReach; var i = project.trackIndex(padCorner.track) ?? 0, s = min(padCorner.scene, project.sceneCount - 1)
        if let c = selectedCell, let t = project.trackIndex(c.track) { i = min(max(i, t - r.columns + 1), t); s = min(max(s, c.scene - r.rows + 1), c.scene) }
        let to = Cell(project.tracks[i].id, s); if to != padCorner { padCorner = to }
    }
    private func light(_ p: Launchpad) {
        let tracks = project.tracks, first = project.trackIndex(padCorner.track) ?? 0, corner = padCorner.scene
        p.show({ c, r in
            guard tracks.indices.contains(first + c) else { return .off }
            let t = tracks[first + c], l = live(t.id); guard let clip = t.slots[corner + r] else { return .off }
            if l.next == clip.id { return .waiting }; if l.now == clip.id, isPlaying { return .playing }
            let k = Theme.track(t.color); return .color(Int(k.redComponent * 90), Int(k.greenComponent * 90), Int(k.blueComponent * 90))
        }, scenes: { r in tracks.contains { $0.slots[corner + r] != nil } ? .color(60, 60, 60) : .off })
    }

    // MARK: Editing

    func select(_ c: Cell) {
        selectedCell = c; selectedScene = nil; selectedTrack = c.track
        if let clip = project[c] { selectedClips = [clip.id]; if openClip != nil { openClip = clip.id } } else { selectedClips = [] }
        if padsLaunch { keepCorner() }
    }
    func newCell(_ c: Cell) {
        guard let t = project.channel(c.track), t.playsNotes else { return }
        var clip = freshClip(on: t, at: 0); if t.kind != .drums { clip.length = project.bar(at: 0).length }
        edit("New Clip") { $0.put(clip, in: c) }; select(c); if let made = project[c] { open(made.id) }
    }
    /// The clip a loop makes, in the first free row from `scene` on, or right there when it was dropped.
    func place(_ clip: Clip, on track: UUID, _ scene: Int, _ exactly: Bool, _ p: inout Project) {
        var s = scene; if !exactly { while p[Cell(track, s)] != nil, s < Project.mostScenes - 1 { s += 1 } }
        p.put(clip, in: Cell(track, s)); selectedTrack = track; selectedCell = Cell(track, s); if let c = p[Cell(track, s)] { selectedClips = [c.id] }
    }
    func clearCell() { if let c = selectedCell, project[c] != nil { edit("Delete Clip") { $0.clear(c) } } else if let s = selectedScene { edit("Delete Scene") { $0.deleteScene(s) }; selectedScene = nil } }
    var clipboardIsEmpty: Bool { clipboard.isEmpty }
    func copyCell() { if let c = selectedCell, let clip = project[c], let i = project.trackIndex(c.track) { clipboardFrom = project.steady; clipboard = [(i, clip)] } }
    func pasteCell() {
        guard let c = selectedCell ?? selectedTrack.map({ Cell($0, selectedScene ?? 0) }) else { return }
        var row = c.scene
        edit("Paste") { p in for (_, clip) in clipboard.sorted(by: { $0.1.start < $1.1.start }) where p.put(clip, in: Cell(c.track, row), from: clipboardFrom) { row += 1 } }
        if row == c.scene, !clipboard.isEmpty { notice = Notice(text: "That clip can’t play on this kind of track.") } else { select(c) }
    }
    func duplicateCell() {
        if let s = selectedScene { edit("Duplicate Scene") { $0.duplicateScene(s) }; selectedScene = min(s + 1, project.sceneCount - 1); return }
        guard let c = selectedCell, let clip = project[c] else { return }
        var s = c.scene + 1; while project[Cell(c.track, s)] != nil { s += 1 }; guard s < Project.mostScenes else { return }
        edit("Duplicate") { $0.put(clip, in: Cell(c.track, s)) }; select(Cell(c.track, s))
    }
    /// Clips of the timeline go into the grid, each in the first free row of its track.
    func copyToGrid(_ ids: Set<UUID>) {
        var n = 0
        edit("Copy to Clip Grid") { p in
            for t in p.tracks { for c in t.clips.filter({ ids.contains($0.id) }).sorted(by: { $0.start < $1.start }) {
                var s = 0; while p[Cell(t.id, s)] != nil { s += 1 }
                if s < Project.mostScenes, p.put(c, in: Cell(t.id, s)) { n += 1 }
            } }
        }
        if n > 0 { notice = Notice(text: n == 1 ? "The clip is in the clip grid now." : "\(n) clips are in the clip grid now.", action: "Show Clip Grid") { [weak self] in self?.showGrid = true; self?.notice = nil } }
    }
    /// The other way: at the playhead.
    func copyToArrangement(_ c: Cell) {
        guard let clip = project[c] else { return }; let at = project.bar(at: max(live.tick, 0)).start; var made: [Clip] = []
        edit("Copy to Arrangement") { p in made = p.unrolled(clip, from: at, to: at + clip.length); p.withChannel(c.track) { $0.clips += made } }
        if !made.isEmpty { selectedClips = Set(made.map(\.id)); notice = Notice(text: "The clip is in the arrangement now, at bar \(project.bar(at: at).index + 1).", action: "Show Arrangement") { [weak self] in self?.showGrid = false; self?.notice = nil } }
    }
    /// A new row with everything that is playing.
    func sceneFromPlaying() {
        let on = project.tracks.compactMap { t in t.slots.values.first { $0.id == live(t.id).now }.map { (t.id, $0) } }; guard !on.isEmpty else { return }
        let at = (on.compactMap { project.cell(of: $0.1.id)?.scene }.max() ?? 0) + 1
        edit("New Scene") { p in p.insertScene(at: at); for (t, c) in on { p.put(c, in: Cell(t, at)) } }; selectedCell = nil; selectedScene = at
    }

    /// Keys that mean something else in the grid. Returns false for the ones that don’t.
    func gridKey(_ code: UInt16, shift: Bool) -> Bool {
        switch code {
        case 36: if let s = selectedScene { launchScene(s) } else if let c = selectedCell { press(c) } else { return false }
        case 51, 117: clearCell()
        case 53: stopAllClips()
        case 123, 124, 125, 126:
            guard !project.tracks.isEmpty else { return true }
            let x = code == 123 ? -1 : code == 124 ? 1 : 0, y = code == 126 ? -1 : code == 125 ? 1 : 0, last = project.sceneCount - 1
            if let s = selectedScene { if x < 0 { select(Cell(project.tracks.last!.id, s)) } else { selectedScene = min(max(s + y, 0), last) }; return true }
            guard let c = selectedCell, let i = project.trackIndex(c.track) else { select(Cell(selectedTrack.flatMap(project.trackIndex) != nil ? selectedTrack! : project.tracks[0].id, 0)); return true }
            if i + x >= project.tracks.count { selectedCell = nil; selectedScene = c.scene; return true }
            select(Cell(project.tracks[max(i + x, 0)].id, min(max(c.scene + y, 0), last)))
        default: return false
        }
        return true
    }
}
