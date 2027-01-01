import AppKit
import AVFoundation
import Combine
import FaderwoodAudio
import FaderwoodCore
import SwiftUI

/// Position and meters change thirty times a second, so they live apart from the project.
@MainActor final class Live: ObservableObject {
    @Published var tick = 0
    @Published var load: Float = 0
    @Published var input: Float = 0
    var peaks: [UUID: (Float, Float)] = [:]
    let frame = PassthroughSubject<Void, Never>()
}

/// Horizontal view of the timeline, shared by ruler, tracks and playhead.
@MainActor final class TimelineView_State: ObservableObject {
    @Published var scroll: CGFloat = 0
    @Published var pointsPerTick: CGFloat = 0.03
    var width: CGFloat = 800
    func x(_ tick: Int) -> CGFloat { CGFloat(tick) * pointsPerTick - scroll }
    func tick(_ x: CGFloat) -> Int { max(0, Int((x + scroll) / pointsPerTick)) }
    func zoom(_ factor: CGFloat, at x: CGFloat) {
        let t = (x + scroll) / pointsPerTick
        pointsPerTick = min(max(pointsPerTick * factor, 0.002), 0.6); scroll = max(0, t * pointsPerTick - x)
    }
}

enum BottomPanel: String, CaseIterable { case editor = "Editor", sound = "Sound", pads = "Pads", mixer = "Mixer", master = "Master", spatial = "Spatial"
    var icon: String { switch self { case .editor: "pianokeys"; case .sound: "dial.medium"; case .pads: "square.grid.2x2.fill"; case .mixer: "slider.vertical.3"; case .master: "gauge.medium"; case .spatial: "move.3d" } }
    var shortcut: Shortcut { switch self { case .editor: .editor; case .sound: .sound; case .pads: .pads; case .mixer: .mixer; case .master: .master; case .spatial: .spatial } }
}

struct Notice: Identifiable, Equatable { let id = UUID(); var text: String; var isError = false; var action: String?; var perform: (() -> Void)?
    static func == (a: Notice, b: Notice) -> Bool { a.id == b.id } }

struct Preferences: Codable {
    var outputUID: String?, inputUID: String?, inputLeft = 0, inputStereo = false
    var recordingOffset = 0.0            // milliseconds; positive moves takes later
    var controls: [ControlID: ControlTarget] = [:]
    var knobsAreSetUp = false
    var lastProject: String?
    var spatialSpeakers: Bool?           // optional: settings from before 0.7 don’t have it
    var loopFolders: [String]?, loopTempos: [String: Double]?      // tempos the user corrected; 0 = none
    var controllerModels: [String: String]?      // by `Gear.key`, the model it was set up as
    var controllerControls: [String: [ControlID]]?      // the knobs and faders each one was set up with, so two can be used together
    var tourSeen: Bool?
    var recentSongs: [String]?            // paths, the latest first
    static var store = UserDefaults.standard
    static func load() -> Preferences { store.data(forKey: "preferences").flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences() }
    func save() { Self.store.set(try? JSONEncoder().encode(self), forKey: "preferences") }
}

@MainActor final class Studio: ObservableObject {
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Faderwood")

    @Published private(set) var project = Project()
    @Published var selectedTrack: UUID? { didSet { if selectedTrack != oldValue { route() } } }
    @Published var selectedClips: Set<UUID> = []
    @Published var openClip: UUID? { didSet { if openClip != oldValue { selectedSung = [] } } }
    @Published var automationShown: [UUID: AutomationTarget] = [:]
    @Published var panel: BottomPanel? = .editor { didSet { if panel != oldValue { if panel != .pads { cancelSampling() }; route() } } }
    @Published var showLibrary = true
    // Pro: the clip grid
    @Published var showGrid = false
    @Published var selectedCell: Cell?
    @Published var selectedScene: Int?
    @Published var launchEvery = -1.0             // quarter notes; under 0 = bars, 0 = at once
    @Published var padsLaunch = false { didSet { if padsLaunch != oldValue { padsLaunchChanged() } } }
    @Published var padCorner = Cell(UUID(), 0)    // where the top left pad is in the grid
    let gridSpan = TimelineView_State()
    var lives: [UUID: AudioEngine.Live] = [:], launches: [Launched]?      // written down while recording
    var launchpad: Launchpad?
    @Published var isLaunched = false             // something plays from the grid, or waits to
    @Published var showLoops = false              // instead of sounds, in the Library
    @Published var previewing: LoopItem?
    @Published var loopFolders: [LoopFolder] = []
    var previewer: LoopPreview?, previewTurn = UUID(), heardLoops: [(String, AVAudioPCMBuffer, Bool)] = [], loopInfos: [URL: LoopInfo] = [:]
    var placedLoops: [URL: String] = [:]          // recordings already copied into this project
    let isLive: Bool
    @Published var snap = 240                     // ticks; 0 = off, -1 = bars
    @Published var isPlaying = false
    @Published var isRecording = false
    @Published var isSaving = false
    @Published var notice: Notice?
    @Published var controllers: [String] = []
    @Published var learning: ControlTarget?
    @Published var showTour = false
    @Published var showWelcome = false
    var wantsWelcome = false                                 // comes when nothing else is open
    @Published var waiting: Gear?                            // plugged in while the tour is on
    @Published var gear: [Gear] = []
    @Published var settingUp: Gear?               // its window is open
    @Published var showExport = false
    @Published var addingChange = false           // the tempo and signature editor is open
    @Published var exportProgress: Double?
    @Published var typing = false                 // computer keyboard plays notes
    @Published var typingOctave = 4
    @Published private(set) var file: ProjectFile
    @Published private(set) var isUntitled = true
    @Published private(set) var isDirty = false
    @Published var preferences = Preferences.load() { didSet { preferences.save(); route() } }
    @Published var options = Options.load() { didSet { optionsChanged(from: oldValue) } }
    var lookTurn = 0                              // bumped when colours or sizes change, so everything is drawn again
    @Published var devices: [AudioDevice] = AudioDevices.all()
    @Published var downloads: [String: Double] = [:]
    @Published var installed: [InstalledInstrument] = []
    @Published var soundsRevision = 0             // bumped when something finishes loading

    @Published var selectedPad = 0
    @Published var sampling = Sampling.off
    var packTurn = UUID()
    @Published var padRepeat = false { didSet { midi.repeatPads(padRepeat ? repeatRate : nil) } }
    @Published var repeatRate = RepeatRate.sixteenth { didSet { midi.repeatPads(padRepeat ? repeatRate : nil) } }
    var sampledTrack: UUID?, closeInput = false, listeningSince = Date()
    @Published var loudness = LoudnessMeter()           // of what has played since the start
    @Published var loudnessTarget = -14.0
    @Published var mastering: Task<Void, Never>?
    @Published var masteringProgress = 0.0
    private var heardLoudness = LoudnessMeter()
    @Published var recordingMoves = false              // dragging a sound in the room writes its movement
    var drawnMoves: [String: [AutomationPoint]] = [:]
    @Published var readingSong = false                 // a file from another program is being read
    var openedName: String?                            // what such a file was called, for saving
    @Published var showScore = false                   // a clip’s notes are shown as sheet music
    @Published var scoreStep = 240                     // the shortest note a score writes
    @Published var scoreLength = 960
    @Published var showMovie = false { didSet { if showMovie != oldValue { movieWindowChanged() } } }
    @Published var importingMovie = false
    let moviePlayer = MoviePlayer(), movieFrames = MovieFrames()
    var movieWindow: MovieWindow?

    @Published var selectedNotes: Set<UUID> = []
    @Published var comping = true                      // a clip with takes shows them
    @Published var timing = false                      // an audio clip’s timing is shown
    @Published var tuning = false                      // an audio clip’s notes are shown instead of its sound
    @Published var tuneScale: Scale?
    @Published var selectedSung: Set<Int> = []
    @Published var grid = 240
    @Published var strength = 1.0
    @Published var noteSwing = 0.0
    @Published var held: Set<Int> = []            // keys sounding right now, for the piano roll

    let live = Live(), timeline = TimelineView_State(), editorSpan = TimelineView_State()
    let library: SoundLibrary, engine: AudioEngine, midi: MidiInput, input: AudioInput
    var history = History()
    private var timer: Timer?, autosave: DispatchWorkItem?, frames = 0
    var engineDirty = false
    private var knobValues: [ControlID: Int] = [:], heardControls: [Int] = []
    var recordedAutomation: [String: (UUID, AutomationTarget, [AutomationPoint])] = [:]
    var clipboard: [(Int, Clip)] = [], clipboardFrom = Project()     // the tempo they were copied at
    var recordStart = 0, recordClock: RecordClock?, takeTracks: [UUID] = []
    private var waveforms: [String: [Float]] = [:], drawing: Set<String> = []
    var onKnobHeard: ((ControlID) -> Void)?
    let reveal = PassthroughSubject<UUID, Never>()     // a track chosen without the mouse, which may be out of sight
    private var noTrack: Notice?

    /// Counts what happened to the song and the window, leaving out steps of a knob or fader.
    private(set) var changes = 0
    private var turning = false, counting: AnyCancellable?
    private var turned: [ControlTarget: (value: Double, key: String)] = [:], lastTurn: [ControlTarget: TimeInterval] = [:]

    init(root: URL = Studio.support, live start: Bool = true) {
        isLive = start
        library = SoundLibrary(root: root.appendingPathComponent("Sounds"))
        engine = AudioEngine(library: library, cache: root == Studio.support ? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Faderwood/Stretched") : nil); midi = MidiInput(engine: engine); input = AudioInput(engine: engine)
        file = ProjectFile(root.appendingPathComponent("Untitled/Untitled.faderwood"))
        self.root = root
        counting = objectWillChange.sink { [weak self] _ in if let self, !self.turning { self.changes += 1 } }
        installed = library.installed()
        engine.onChange = { [weak self] in self?.soundsRevision += 1 }
        engine.onOutputChange = { [weak self] in self?.outputChanged() }
        midi.onGear = { [weak self] g in self?.plugged(g) }
        midi.onDevices = { [weak self] names in
            guard let self else { return }
            self.controllers = names
        }
        midi.onNote = { [weak self] p, on in if on { self?.held.insert(p) } else { self?.held.remove(p) } }
        midi.onControl = { [weak self] c, v in self?.control(c, v) }
        midi.onSample = { [weak self] i, on, host in self?.sampled(pad: i, on, at: host) }
        midi.onLaunch = { [weak self] p in self?.padLaunched(p) }; midi.onLaunchpad = { [weak self] p in self?.pressed(p) }
        midi.onProgram = { [weak self] n in self?.selectTrack(at: n) }
        snap = options.newSnap; repeatRate = RepeatRate(rawValue: options.repeatRate) ?? .sixteenth; applyOptions()
        engine.listen(onSpeakers: preferences.spatialSpeakers ?? false)
        if start {
            showTour = preferences.tourSeen != true
            engine.start(outputUID: preferences.outputUID); midi.start()
            if let e = engine.outputError { notice = Notice(text: e, isError: true) }
            AudioDevices.observe { [weak self] in Task { @MainActor [weak self] in self?.devicesChanged() } }
        }
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in Task { @MainActor [weak self] in self?.frame() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    let root: URL

    // MARK: Editing

    /// Every change goes through here. Changes that share a key undo as one.
    func edit(_ name: String, key: String? = nil, _ body: (inout Project) -> Void) {
        let before = project; var p = project; body(&p); p.playDrummers()
        guard p != before else { return }
        history.record(before, name: name, key: key); set(p)
    }
    func endEdit() { history.endGroup(); stretchFrom = nil; drawnMoves = [:] }
    private var stretchFrom: Clip?                // as it was when the drag began, so rounding never adds up
    /// How long an audio clip lasts, as a multiple of its recording.
    func stretch(_ id: UUID, to s: Double) {
        if stretchFrom?.id != id { stretchFrom = project.clip(id) }
        guard let from = stretchFrom else { return }
        edit("Stretch", key: "stretch\(id)") { p in p.withClip(id) { $0 = from }; p.stretchClip(id, to: s) }
    }
    /// Drags the end of a clip, stretching what is inside.
    func stretch(_ id: UUID, endingAt tick: Int) {
        if stretchFrom?.id != id { stretchFrom = project.clip(id) }
        guard let from = stretchFrom, from.isAudio else { return }
        stretch(id, to: project.stretch(of: from, endingAt: tick))
        // Land on the grid line itself when the limits allow it.
        edit("Stretch", key: "stretch\(id)") { $0.withClip(id) { if abs($0.end - tick) <= 2 { $0.length = tick - $0.start } } }
    }
    private func set(_ p: Project) {
        let moved = isPlaying && !isRecording && p.samples(live.tick) != project.samples(live.tick)
        let faster = p.tempo(at: max(live.tick, 0)) != project.tempo(at: max(live.tick, 0)) || p.key != project.key
        project = p; isDirty = true; engineDirty = true
        if moved { flush(); engine.seek(live.tick) }     // a new tempo before the playhead: carry on from the same beat
        if faster { startPreview() }
        let ids = Set(p.tracks.flatMap(\.clips).map(\.id) + p.tracks.flatMap { $0.slots.values.map(\.id) })
        if !selectedClips.isSubset(of: ids) { selectedClips.formIntersection(ids) }
        if let o = openClip, !ids.contains(o) { openClip = nil }
        if selectedTrack == nil || p.channel(selectedTrack!) == nil { selectedTrack = p.tracks.first?.id }
        // Right after a change is finished; or every so often, however long the changes go on.
        if options.autosaveEvery == 0 { autosave?.cancel() } else if let a = autosave, !a.isCancelled { return }
        let w = DispatchWorkItem { [weak self] in self?.autosave = nil; self?.writeAutosave() }; autosave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (options.autosaveEvery == 0 ? 1.5 : Double(options.autosaveEvery)), execute: w)
    }
    func undo() { guard !isRecording, let p = history.undo(project) else { return }; set(p) }
    func redo() { guard !isRecording, let p = history.redo(project) else { return }; set(p) }
    func flush() { engineDirty = false; engine.update(heardProject); route() }

    var track: Track? { selectedTrack.flatMap(project.channel) }
    /// Where new notes go: the selected track, or the first instrument when an audio track is selected.
    var playedTrack: Track? {
        if let t = track, t.playsNotes { return t }
        return project.tracks.first { $0.kind == .instrument } ?? project.tracks.first { $0.kind == .drums }
    }
    var padTrack: Track? { if panel == .pads, let k = kitTrack { return k }; if let t = track, t.kind == .drums { return t }; return project.tracks.first { $0.kind == .drums } }
    private func route() {
        midi.route(melodic: engine.slot(playedTrack?.id), drums: engine.slot(padTrack?.id), kits: Set(project.tracks.filter(\.isKit).map { engine.slot($0.id) }), repeats: Set(project.tracks.filter { $0.kind == .drums }.map { engine.slot($0.id) }), mapped: Set(preferences.controls.keys))
        midi.sample(sampling == .off ? nil : engine.slot(sampledTrack))
    }

    // MARK: Transport

    func togglePlay() { if isRecording { stopRecording() } else if isPlaying { stop() } else { play() } }
    func play(countIn: Int = 0) {
        if engineDirty { flush() }
        engine.readLoudness(into: &heardLoudness); heardLoudness = LoudnessMeter(); loudness = heardLoudness
        engine.prefetch(); engine.play(from: live.tick, countInBars: countIn); isPlaying = true; startPreview()
    }
    func stop() {
        if isRecording { stopRecording(); return }
        if !isPlaying { seek(project.cycle.on ? project.cycle.start : 0); return }     // stopping twice returns to the start
        engine.stop(); isPlaying = false; stopPreview()
    }
    func seek(_ tick: Int) { guard !isRecording else { return }; live.tick = max(0, tick); engine.seek(live.tick); live.frame.send(); if isPlaying { engine.prefetch(); startPreview() } }

    private func frame() {
        frames += 1; turnKnobs()
        if engineDirty { flush() }
        engine.collect(); midi.collectRepeats()
        if isPlaying {
            let t = project.ticks(engine.position)
            if t != live.tick { live.tick = t; if options.followsPlayhead { follow() } }
            if frames % 10 == 0 { engine.prefetch() }
            if !isRecording, !project.cycle.on, !isLaunched, t > project.songEnd + project.bar(at: project.songEnd).length * 2, project.songEnd > 0 { stop() }
        }
        followGrid(); followMovie()
        for t in project.channels {
            let (l, r) = engine.peak(t.id), old = live.peaks[t.id] ?? (0, 0)
            live.peaks[t.id] = (max(l, old.0 * 0.86), max(r, old.1 * 0.86))       // falls about 40 dB a second
        }
        if isPlaying { engine.readLoudness(into: &heardLoudness); if panel == .master || panel == .spatial, frames % 5 == 0 { loudness = heardLoudness } }
        if sampling != .off, frames % 30 == 0 { refreshSampling() }
        if input.isOpen { live.input = max(input.peak, live.input * 0.86) }
        if frames % 15 == 0 { live.load = engine.load; engine.checkDelays() }
        live.frame.send()
    }
    private func follow() {
        let x = timeline.x(live.tick)
        if x > timeline.width * 0.9 || x < 0 { timeline.scroll = max(0, CGFloat(live.tick) * timeline.pointsPerTick - timeline.width * 0.1) }
    }

    // MARK: Controllers

    /// Pads in program change mode, and the arrow keys. Notes already held still end on the track where they began.
    func selectTrack(at index: Int) {
        guard project.tracks.indices.contains(index) else { noTrack = Notice(text: "There’s no track \(index + 1) yet."); notice = noTrack; return }
        if notice != nil, notice == noTrack { notice = nil }
        selectedTrack = project.tracks[index].id; reveal.send(project.tracks[index].id)
    }

    func control(_ id: ControlID, _ v: Int) {
        if let f = onKnobHeard { f(id); knobValues[id] = v; return }
        if let l = learning {
            preferences.controls = preferences.controls.filter { $0.value != l }; preferences.controls[id] = l
            learning = nil; knobValues[id] = v; notice = Notice(text: "\(name(l)) now follows that control."); return
        }
        guard let target = preferences.controls[id] else { return }
        let old = knobValues[id]; knobValues[id] = v
        guard let old, old != v, let now = turned[target]?.value ?? value(target) else { return }              // the first message only tells us where the knob is
        // A knob can send hundreds of steps a second. The window follows as fast as it can be seen, and nothing piles up.
        turned[target] = (KnobScaling.move(now, from: old, to: v), "knob\(id.channel).\(id.number)")
        if ProcessInfo.processInfo.systemUptime - (lastTurn[target] ?? 0) > 0.03 { turnKnobs() }
    }
    private func turnKnobs() {
        guard !turned.isEmpty else { return }
        let all = turned; turned = [:]; for (t, k) in all { lastTurn[t] = ProcessInfo.processInfo.systemUptime; apply(t, k.value, key: k.key) }
    }
    func value(_ t: ControlTarget) -> Double? {
        switch t {
        case .selected(let a): return track.map { $0.value(meant($0.id, a)) }
        case .track(let id, let a): return project.channel(id)?.value(meant(id, a))
        case .strip(let n, let a): return project.tracks.indices.contains(n) ? project.tracks[n].value(meant(project.tracks[n].id, a)) : nil
        case .master(let a): return project.master.value(a)
        case .macro(let n): guard let i = playedTrack?.instrument, i.macros.indices.contains(n) else { return nil }; return i.params[i.macros[n]].normalized(i.values[i.macros[n]])
        case .instrument(let id, let n): guard let i = project.tracks.lazy.compactMap(\.instrument).first(where: { $0.id == id }), i.params.indices.contains(n) else { return nil }; return i.params[n].normalized(i.values[n])
        case .effect(let id, let n): guard let e = project.channels.lazy.flatMap(\.effects).first(where: { $0.id == id }), e.values.indices.contains(n) else { return nil }; return e.kind.params[n].normalized(e.values[n])
        }
    }
    func apply(_ t: ControlTarget, _ v: Double, key: String) {
        turning = true; defer { turning = false }
        switch t {
        case .selected(let a): if let id = selectedTrack { move(id, a, v, key: key) }
        case .track(let id, let a): move(id, a, v, key: key)
        case .strip(let n, let a): if project.tracks.indices.contains(n) { move(project.tracks[n].id, a, v, key: key) }
        case .master(let a): move(project.master.id, a, v, key: key)
        case .macro(let n): if let p = playedTrack, let i = p.instrument, i.macros.indices.contains(n) { apply(.instrument(i.id, i.macros[n]), v, key: key) }
        case .instrument(let id, let n): edit("Sound", key: key) { p in for k in p.tracks.indices where p.tracks[k].instrument?.id == id { let q = p.tracks[k].instrument!.params[n]; p.tracks[k].instrument!.values[n] = q.value(v) } }
        case .effect(let id, let n): edit("Effect", key: key) { p in for c in p.channels.map(\.id) { p.withChannel(c) { t in if let e = t.effects.firstIndex(where: { $0.id == id }) { t.effects[e].values[n] = t.effects[e].kind.params[n].value(v) } } } }
        }
    }
    private func move(_ id: UUID, _ a: AutomationTarget, _ v: Double, key: String) {
        let a = meant(id, a); if AutomationTarget.room.contains(a), !isRecording { place(id, [a: v]); return }
        edit(a.title, key: key) { $0.withChannel(id) { $0.set(a, v) } }
        if isRecording, live.tick >= 0 { recordedAutomation["\(id)\(a.rawValue)", default: (id, a, [])].2.append(AutomationPoint(tick: live.tick, value: v)) }
    }
    func name(_ t: ControlTarget) -> String {
        switch t {
        case .selected(let a): return "\(a.title) of the selected track"
        case .track(let id, let a): return "\(project.channel(id)?.name ?? "Track"): \(a.title.lowercased())"
        case .strip(let n, let a): return "\(a.title) of track \(n + 1)"
        case .master(let a): return "Master \(a.title.lowercased())"
        case .macro(let n): return "Sound control \(n + 1)"
        case .instrument(let id, let n): let i = project.tracks.lazy.compactMap(\.instrument).first { $0.id == id }; return i.map { "\($0.name): \($0.params[n].name)" } ?? "Sound control"
        case .effect(let id, let n): let e = project.channels.lazy.flatMap(\.effects).first { $0.id == id }; return e.map { "\($0.title): \($0.kind.params[n].name)" } ?? "Effect control"
        }
    }

    // MARK: Tracks and sounds

    func addTrack(_ kind: TrackKind) {
        let i: Instrument? = kind == .drums ? Presets.drums[0].instrument : kind == .instrument ? Presets.synths[0].instrument : nil
        edit("Add Track") { p in selectedTrack = p.addTrack(kind, name: kind == .instrument ? i?.name : nil, instrument: i, after: selectedTrack) }
        flush()
    }
    func deleteTrack(_ id: UUID) { edit("Delete Track") { $0.tracks.removeAll { $0.id == id } } }
    /// Gives the selected track a new sound; creates a track when the selected one can't hold it.
    func choose(_ preset: Instrument) {
        var i = preset; i.id = UUID()
        let drums = i.kind == .drums
        if let t = track, t.playsNotes, !t.isKit || holdsPack(t) && t.instrument?.name != "Pads", (t.kind == .drums) == drums || i.kind == .sampler || i.kind == .audioUnit {
            edit("Change Sound") { $0.withChannel(t.id) { t in if t.name == t.instrument?.name { t.name = i.name }; t.instrument = i } }
        } else { edit("Add Track") { p in selectedTrack = p.addTrack(drums ? .drums : .instrument, instrument: i, after: selectedTrack) } }
        flush()
    }
    func download(_ r: RemoteInstrument) {
        guard downloads[r.id] == nil else { return }
        downloads[r.id] = 0
        Task {
            do {
                try await library.install(r) { f in Task { @MainActor in if self.downloads[r.id] != nil { self.downloads[r.id] = f } } }
                installed = library.installed()
            } catch { notice = Notice(text: "“\(r.name)” couldn’t be downloaded. Check your connection and try again.", isError: true) }
            downloads[r.id] = nil
        }
    }
    func addSound(_ url: URL) {
        Task {
            do { let i = try await library.add(url); installed = library.installed(); choose(instrument(i)) }
            catch { notice = Notice(text: "“\(url.lastPathComponent)” couldn’t be added. \(error.localizedDescription)", isError: true) }
        }
    }
    func instrument(_ i: InstalledInstrument) -> Instrument {
        var n = Instrument(.sampler, name: i.name)
        n.source = i.soundBank.map { .soundBank(library: i.folder, path: $0, program: 0, bank: 0) } ?? .sfz(library: i.folder, path: "")
        return n
    }

    // MARK: Clips

    func freshClip(on t: Track, at tick: Int) -> Clip {
        let first = project.bar(at: tick), start = first.start, bar = first.length
        return t.kind == .drums ? Clip(name: "Pattern", start: start, length: bar, content: .pattern(t.isKit ? DrumPattern(pads: t.instrument!.pads!) : DrumPattern(steps: 16))) : Clip(name: t.name, start: start, length: project.barStart(first.index + 4) - start, content: .midi([]))
    }
    func newClip(on id: UUID, at tick: Int) {
        guard let t = project.channel(id), t.playsNotes else { return }; let c = freshClip(on: t, at: tick)
        edit("New Clip") { $0.withChannel(id) { $0.clips.append(c) } }
        selectedTrack = id; selectedClips = [c.id]; open(c.id)
    }
    func open(_ clip: UUID) {
        openClip = clip; selectedNotes = []; panel = .editor
        if let c = project.clip(clip) { editorSpan.pointsPerTick = min(max(900 / CGFloat(max(c.loopLength ?? c.length, 960)), 0.01), 0.4); editorSpan.scroll = max(0, CGFloat(c.start) * editorSpan.pointsPerTick - 12) }
    }
    func quantize() {
        guard let id = openClip, project.clip(id)?.drummer == nil else { return }
        let only = selectedNotes, g = grid, s = strength, w = noteSwing
        let p = project; edit("Quantize") { $0.withClip(id) { c in let base = c.start; c.editNotes { n in for i in n.indices where only.isEmpty || only.contains(n[i].id) { n[i].start = p.quantized(n[i].start + base, grid: g, strength: s, swing: w) - base } } } }
    }
    func splitAtPlayhead() {
        let t = live.tick; var ids = selectedClips
        if ids.isEmpty, let k = track { ids = Set(k.clips.filter { $0.start < t && $0.end > t }.map(\.id)) }
        edit("Split") { $0.splitClips(ids, at: t) }
    }
    func duplicateClips() { if showsGrid { duplicateCell(); return }; edit("Duplicate") { p in selectedClips = p.duplicateClips(selectedClips) } }
    func deleteClips() { let s = selectedClips; edit("Delete") { $0.deleteClips(s) } }
    func copyClips() { if showsGrid { copyCell(); return }; clipboardFrom = project; clipboard = project.tracks.enumerated().flatMap { i, t in t.clips.filter { selectedClips.contains($0.id) }.map { (i, $0) } } }
    func pasteClips() {
        if showsGrid { pasteCell(); return }
        guard let first = clipboard.map(\.1.start).min(), let top = clipboard.map(\.0).min() else { return }
        let base = selectedTrack.flatMap(project.trackIndex) ?? top; var made: Set<UUID> = []
        edit("Paste") { p in
            for (i, c) in clipboard {
                let want = base + i - top
                guard let k = [want, i].first(where: { p.tracks.indices.contains($0) && p.tracks[$0].accepts(c) }) ?? p.tracks.firstIndex(where: { $0.accepts(c) }) else { continue }
                let to = live.tick + c.start - first, n = p.placed(c, at: to, from: clipboardFrom).copy(at: to); p.tracks[k].clips.append(n); made.insert(n.id)
            }
        }
        selectedClips = made
    }

    func importAudio(_ urls: [URL], track id: UUID? = nil, at tick: Int? = nil, scene: Int? = nil) {
        if let s = urls.first(where: Self.isSong) { addSong(s, at: tick) }; let urls = urls.filter { !Self.isSong($0) }; guard !urls.isEmpty else { return }
        if let m = urls.first(where: Self.isMovie) { importMovie(m, at: tick ?? 0) }
        importSound(urls.filter { !Self.isMovie($0) }, track: id, at: tick, scene: scene)
    }
    func importSound(_ urls: [URL], track id: UUID? = nil, at tick: Int? = nil, scene: Int? = nil) {
        let start = scene != nil ? 0 : tick ?? live.tick, folder = file; var row = scene
        Task {
            var at = start, target = id.flatMap { i in project.channel(i)?.kind == .audio ? i : nil }
            for u in urls {
                let base = u.deletingPathExtension().lastPathComponent
                do {
                    try folder.create(); let name = folder.freshAudioName(base), to = folder.audio.appendingPathComponent(name)
                    let frames = try await Task.detached { try AudioFiles.convert(u, to: to) }.value
                    let c = Clip(name: base, start: at, length: project.ticks(project.samples(at) + Int64(frames)) - at, content: .audio(AudioContent(file: name)))
                    edit("Import Audio") { p in
                        let t = target ?? p.addTrack(.audio, name: base); target = t
                        if let s = row { p.put(c, in: Cell(t, s)); row = s + 1 } else { p.withChannel(t) { $0.clips.append(c) } }
                    }
                    if row != nil { selectedTrack = target; continue }
                    at = c.end; selectedClips = [c.id]; selectedTrack = target
                } catch { notice = Notice(text: error.localizedDescription, isError: true) }
            }
        }
    }
    /// Turns an audio clip or file into a playable sampler instrument.
    func makeSampler(from clip: Clip) {
        guard case .audio(let a) = clip.content else { return }
        var i = Instrument(.sampler, name: clip.name); i.source = .file(a.file)
        edit("Make Instrument") { p in selectedTrack = p.addTrack(.instrument, name: clip.name + " keys", instrument: i, after: selectedTrack) }; flush()
    }
    func waveform(_ name: String) -> [Float]? {
        if let w = waveforms[name] { return w }
        guard !drawing.contains(name), let s = engine.source(name) else { return nil }
        drawing.insert(name)
        Task { let w = await Task.detached { s.peaks() }.value; waveforms[name] = w; soundsRevision += 1 }
        return nil
    }
    func forgetWaveform(_ name: String) { waveforms[name] = nil; drawing.remove(name) }

    // MARK: Devices

    func outputChanged() {
        stopPreview()
        guard isPlaying else { return }
        let recording = isRecording; if recording { stopRecording() } else { engine.stop(); isPlaying = false }
        notice = Notice(text: recording ? "The sound output changed, so recording stopped. Everything recorded up to then is kept." : "The sound output changed. Press Play to carry on from here.")
    }
    private func devicesChanged() {
        devices = AudioDevices.all()
        if input.isOpen, let d = input.device, !devices.contains(where: { $0.uid == d.uid }) {
            if isRecording { stopRecording(); notice = Notice(text: "“\(d.name)” was disconnected. Everything recorded up to then is kept.", isError: true) }
            cancelSampling(); input.close()
        }
    }
    func openInput() async -> Bool {
        guard await AudioInput.permission() else {
            notice = Notice(text: "Faderwood needs microphone access to record.", isError: true, action: "Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }
            return false
        }
        do {
            let l = preferences.inputLeft
            try input.open(uid: preferences.inputUID, left: l, right: preferences.inputStereo ? l + 1 : nil); return true
        } catch { notice = Notice(text: error.localizedDescription, isError: true); return false }
    }
    func reopenInput() { cancelSampling(); if input.isOpen { Task { _ = await openInput() } } }
    func setMonitoring(_ id: UUID, _ on: Bool) {
        edit("Input Monitoring") { $0.withChannel(id) { $0.monitoring = on } }
        if on, !input.isOpen { Task { if !(await openInput()) { edit("Input Monitoring") { $0.withChannel(id) { $0.monitoring = false } } } } }
    }
    func setArmed(_ id: UUID, _ on: Bool) {
        edit("Record Enable") { $0.withChannel(id) { $0.armed = on } }
        if on, project.channel(id)?.kind == .audio, !input.isOpen { Task { _ = await openInput() } }
    }

    // MARK: Files

    static func starter(_ o: Options = Options()) -> Project {
        var p = Project(); p.setTempo(o.newTempo, at: 0); p.setSignature(o.newSignature[0], o.newSignature[1], at: 0); p.countInBars = o.newCountIn; p.metronome = o.newClick
        if o.newTracks == .none { return p }
        if o.newTracks == .pads { p.addTrack(.drums, name: "Pads", instrument: .kit()); p.addTrack(.instrument, name: Presets.synths[0].instrument.name, instrument: Presets.synths[0].instrument); return p }
        p.addTrack(.drums, name: "Drums", instrument: Presets.drums[0].instrument)
        p.addTrack(.instrument, name: "Piano", instrument: Presets.system.first?.instrument ?? Presets.synths[0].instrument)
        p.addTrack(.audio, name: "Audio")
        return p
    }
    func adopt(_ f: ProjectFile, _ p: Project, untitled: Bool, dirty: Bool) {
        if isPlaying { stop() }; stopPreview(); placedLoops = [:]; cancelSampling(); mastering?.cancel(); selectedPad = 0; heardLoudness = LoudnessMeter(); loudness = heardLoudness
        engine.open(audioFolder: f.audio); file = f; isUntitled = untitled; waveforms = [:]; drawing = []
        history = History(); project = p; isDirty = dirty; openedName = nil; showMovie = p.movie != nil; movieWindowChanged(); openClip = nil; selectedClips = []; automationShown = [:]
        selectedTrack = p.tracks.first { $0.kind == .instrument }?.id ?? p.tracks.first?.id
        live.tick = 0; engine.seek(0); timeline.scroll = 0; flush(); resetGrid()
        if !untitled { preferences.lastProject = f.url.path; remember(song: f.url); NSDocumentController.shared.noteNewRecentDocumentURL(f.url) } else { preferences.lastProject = nil }
        if !engine.missingFiles.isEmpty { notice = Notice(text: "Some audio files are missing: \(engine.missingFiles.sorted().joined(separator: ", ")). Those clips stay silent until you locate them.", isError: true) }
        recoverTakes(); if !dirty { clearOldMovies() }
    }
    func newProject() {
        guard confirmLeaving() else { return }
        let f = ProjectFile(root.appendingPathComponent("Untitled/\(UUID().uuidString)/Untitled.faderwood"))
        try? f.create(); adopt(f, Self.starter(options), untitled: true, dirty: false)
    }
    /// At launch: carry on with unsaved work, else the last project, else start fresh.
    func restore() {
        let dir = root.appendingPathComponent("Untitled")
        let left = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).map { ProjectFile($0.appendingPathComponent("Untitled.faderwood")) }
        for f in left { if let r = try? f.load(), r.recovered { adopt(f, r.project, untitled: true, dirty: true); return } }
        if options.opensLastSong, let last = preferences.lastProject, FileManager.default.fileExists(atPath: last), openProject(URL(fileURLWithPath: last)) { return }
        newProject()
    }
    /// Work from another program’s file becomes a new song that hasn’t been saved.
    func adopt(read p: Project, in f: ProjectFile, name: String) { adopt(f, p, untitled: true, dirty: true); openedName = name; writeAutosave() }
    @discardableResult func openProject(_ url: URL) -> Bool {
        guard confirmLeaving() else { return false }
        do {
            let f = ProjectFile(url), r = try f.load(); adopt(f, r.project, untitled: false, dirty: r.recovered)
            if r.recovered { notice = Notice(text: "Restored changes that weren’t saved last time.") }
            return true
        } catch { notice = Notice(text: error.localizedDescription, isError: true); return false }
    }
    private func recoverTakes() {
        for u in file.interruptedTakes() {
            let name = file.freshAudioName("Recovered take"), to = file.audio.appendingPathComponent(name)
            guard let n = try? AudioFiles.convert(u, to: to) else { continue }
            try? FileManager.default.removeItem(at: u)
            edit("Recover Take") { p in let t = p.addTrack(.audio, name: "Recovered take"), length = p.ticks(Int64(n)); p.withChannel(t) { $0.clips = [Clip(name: "Recovered take", start: 0, length: length, content: .audio(AudioContent(file: name)))] } }
            notice = Notice(text: "Faderwood closed during a recording. The take is on a new track.")
        }
    }
    private func withPlugIns() -> Project { var p = project; engine.capturePlugInState(&p); return p }
    private func writeAutosave() { guard isDirty else { return }; do { try file.autosave(withPlugIns()) } catch { notice = Notice(text: "Faderwood can’t autosave: \(error.localizedDescription)", isError: true) } }

    @discardableResult func save() -> Bool {
        if isUntitled { return saveAs() }
        do { project = withPlugIns(); try file.save(project, keeping: options.keptVersions); autosave?.cancel(); autosave = nil; isDirty = false; return true }
        catch { notice = Notice(text: "The project couldn’t be saved. \(error.localizedDescription)", isError: true); return false }
    }
    @discardableResult func saveAs() -> Bool {
        let panel = NSSavePanel(); panel.title = "Save Project"; panel.nameFieldStringValue = isUntitled ? openedName ?? "My Song" : file.name + " copy"; panel.allowedContentTypes = [.faderwood]
        if isUntitled, let d = options.songsFolder { panel.directoryURL = URL(fileURLWithPath: d) }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return save(to: url)
    }
    func save(to url: URL) -> Bool {
        if url.standardizedFileURL == file.url.standardizedFileURL { return save() }
        do {
            let p = withPlugIns(), old = file, wasUntitled = isUntitled
            try old.create()
            // Build the copy beside the target first, so a failure never costs the file being replaced.
            let part = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).faderwood")
            defer { try? FileManager.default.removeItem(at: part) }
            try FileManager.default.copyItem(at: old.url, to: part); try ProjectFile(part).save(p)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }   // the save panel already asked
            try FileManager.default.moveItem(at: part, to: url)
            let f = ProjectFile(url); autosave?.cancel(); autosave = nil
            file = f; isUntitled = false; project = p; isDirty = false; engine.open(audioFolder: f.audio); flush()
            preferences.lastProject = url.path; remember(song: url); NSDocumentController.shared.noteNewRecentDocumentURL(url)
            if wasUntitled { try? FileManager.default.removeItem(at: old.url.deletingLastPathComponent()) } else { old.discardAutosave() }
            return true
        } catch { notice = Notice(text: "The project couldn’t be saved. \(error.localizedDescription)", isError: true); return false }
    }
    func confirmLeaving() -> Bool {
        if isRecording { stopRecording() }; cancelSampling()
        guard !isSaving else { notice = Notice(text: "Faderwood is still processing a recording. Try again in a moment."); return false }
        guard isDirty else { return true }
        let a = NSAlert(); a.messageText = "Save changes to “\(isUntitled ? "Untitled" : file.name)”?"; a.informativeText = "Unsaved changes will be lost."
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Don’t Save")
        switch a.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: autosave?.cancel(); autosave = nil; file.discardAutosave(); isDirty = false; return true
        default: return false
        }
    }
    func locate(_ name: String) {
        let o = NSOpenPanel(); o.message = "Locate “\(name)”"; o.allowedContentTypes = [.audio]
        guard o.runModal() == .OK, let u = o.url else { return }
        do { try AudioFiles.convert(u, to: file.audio.appendingPathComponent(name)); engine.forget(file: name); forgetWaveform(name); flush(); soundsRevision += 1 }
        catch { notice = Notice(text: error.localizedDescription, isError: true) }
    }
    func export(_ format: AudioEngine.ExportFormat, cycleOnly: Bool, stems: Bool, to url: URL) {
        guard mastering == nil else { notice = Notice(text: "Wait until the loudness has been measured, or cancel it first."); return }
        stop(); if isPlaying { stop() }; cancelSampling()
        let from = cycleOnly ? project.cycle.start : 0, to = cycleOnly ? project.cycle.end : project.contentEnd, p = project
        exportProgress = 0
        Task {
            do {
                let jobs: [(UUID?, URL)] = stems ? p.tracks.enumerated().map { ($1.id, url.appendingPathComponent(String(format: "%02d ", $0 + 1) + $1.name.replacingOccurrences(of: "/", with: "-") + "." + format.fileExtension)) } : [(nil, url)]
                if stems { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
                var loud = LoudnessMeter()
                for (k, j) in jobs.enumerated() { loud = try await engine.export(p, from: from, to: to, format: format, url: j.1, only: j.0) { f in Task { @MainActor in if self.exportProgress != nil { self.exportProgress = (Double(k) + f) / Double(jobs.count) } } } }
                notice = Notice(text: "Exported “\(url.lastPathComponent)”." + (stems || loud.integrated == nil ? "" : " It measures \(lufsText(loud.integrated)) LUFS, with peaks at \(String(format: "%.1f", loud.truePeak ?? 0)) dB." + (format == .master && ((loud.integrated ?? -99) > Self.spatialTarget + 0.05 || (loud.truePeak ?? -99) > Self.spatialCeiling + 0.05) ? " Apple Music asks for −18 LUFS or lower and peaks no higher than −1 dB. Match −18 LUFS in the Spatial panel does that." : "")), action: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                if options.showsExport { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch { notice = Notice(text: "Export failed. \(error.localizedDescription)", isError: true) }
            exportProgress = nil; showExport = false
        }
    }
}

import UniformTypeIdentifiers
extension UTType {
    static let faderwood = UTType(exportedAs: "org.faderwood.project", conformingTo: .package)
    static let earlier = UTType(importedAs: "org.overdub.project", conformingTo: .package)     // projects from before the app was renamed
}

/// The app was first called Overdub. Its settings and unsaved work are copied once; the originals stay where they are.
enum EarlierName {
    static func bringOver(from old: URL, to new: URL, settings: Data?, store: UserDefaults) {
        if store.data(forKey: "preferences") == nil, let settings { store.set(settings, forKey: "preferences") }
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        let part = new.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        do {
            try fm.copyItem(at: old, to: part)
            let untitled = part.appendingPathComponent("Untitled")
            for d in (try? fm.contentsOfDirectory(at: untitled, includingPropertiesForKeys: nil)) ?? [] {
                let p = d.appendingPathComponent("Untitled.overdub")
                if fm.fileExists(atPath: p.path) { try fm.moveItem(at: p, to: d.appendingPathComponent("Untitled.faderwood")) }
            }
            try fm.moveItem(at: part, to: new)
        } catch { try? fm.removeItem(at: part) }
    }
}
