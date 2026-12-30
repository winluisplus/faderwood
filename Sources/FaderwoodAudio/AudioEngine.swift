import AVFoundation
import FaderwoodCore
import FaderwoodDSP

/// Connects the project, the C engine and the output device. Everything here runs on the main thread
/// except the render callback, which only calls into C.
@MainActor public final class AudioEngine {
    let raw: OpaquePointer = ov_engine_create()
    var output = AVAudioEngine()
    private var slots: [UUID: Int] = [:]
    private var nodes: [UUID: RuntimeNode] = [:]
    private var loading: Set<UUID> = []
    private var loadedSource: [UUID: SampleSource] = [:], loadedPads: [UUID: [Pad]] = [:]
    private var sources: [String: AudioSource] = [:]
    public private(set) var missingFiles: Set<String> = []
    private var stretched: [StretchKey: AudioSource] = [:], failedStretch: Set<StretchKey> = []
    private var voices: [String: VoiceTrack] = [:], chordTracks: [String: ChordTrack] = [:], listening: Set<String> = []
    private var queue: [StretchKey] = [], working: [StretchKey: Task<Void, Error>] = [:], settle: Task<Void, Never>?
    public let cache: URL
    /// How loud the metronome is. Heard from the next change to the song on.
    public var clickLevel: Float = 0.35
    /// Problems by instrument or effect id, for the UI to show in place.
    public private(set) var failures: [UUID: String] = [:]
    private var project = Project()
    private var delays = DelayPlan(), lines: [String: DelayLine] = [:], playedFrom: Int64 = 0, countIn: Int64 = 0
    private var audioFolder: URL?
    private let library: SoundLibrary
    /// Called while the old clock is still valid, so a running take can be finished properly.
    public var onOutputChange: (() -> Void)?
    public var onChange: (() -> Void)?          // something finished loading or failed
    public private(set) var outputError: String?
    public private(set) var isRunning = false
    private var outputLatency = 0.0
    private var chosenOutput: String?
    private var observer: NSObjectProtocol?
    private var exporting = false
    /// Off for an engine that only makes files.
    public var playsAloud = true
    private let monitor = SpatialMonitor()
    /// A spatial mix is made for headphones unless this is on. Speakers get as many channels as the output has, up to 7.1.4.
    public private(set) var spatialSpeakers = false
    /// The speakers in use for a spatial mix. Nil on headphones and on ordinary stereo speakers.
    public private(set) var surround: OvSpatialLayout?
    public func listen(onSpeakers on: Bool) {
        guard on != spatialSpeakers else { return }
        spatialSpeakers = on; monitor.headphones = !on
        if isRunning, on || surround != nil { start(outputUID: chosenOutput) }
        if !exporting { publish(snapshot(project, .init(clickLevel: clickLevel))) }
    }

    /// `cache` keeps processed versions of recordings; it can be emptied at any time.
    public init(library: SoundLibrary, cache: URL? = nil) {
        self.library = library; let c = cache ?? library.root.deletingLastPathComponent().appendingPathComponent("Stretched"); self.cache = c
        Task.detached(priority: .background) { Stretcher.tidy(c) }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    // MARK: Output

    public func start(outputUID: String? = nil) {
        chosenOutput = outputUID
        if let observer { NotificationCenter.default.removeObserver(observer) }
        output.stop(); output = AVAudioEngine(); isRunning = false
        let device = outputUID.flatMap { u in AudioDevices.all().first { $0.uid == u && $0.outputs > 0 }?.id } ?? AudioDevices.defaultOutput
        if device != 0 {
            AudioDevices.setBuffer(device, frames: 256)
            var d = device
            if device != AudioDevices.defaultOutput, let u = output.outputNode.audioUnit {
                AudioUnitSetProperty(u, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &d, 4)
            }
        }
        surround = spatialSpeakers ? AudioDevices.all().first { $0.id == device }.flatMap { $0.outputs >= 12 ? OV_SPATIAL_7_1_4 : $0.outputs >= 8 ? OV_SPATIAL_7_1 : $0.outputs >= 6 ? OV_SPATIAL_5_1 : nil } : nil
        let tag = surround == OV_SPATIAL_7_1_4 ? kAudioChannelLayoutTag_Atmos_7_1_4 : surround == OV_SPATIAL_7_1 ? kAudioChannelLayoutTag_MPEG_7_1_C : surround == OV_SPATIAL_5_1 ? kAudioChannelLayoutTag_MPEG_5_1_A : kAudioChannelLayoutTag_Stereo
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: AVAudioChannelLayout(layoutTag: tag)!)
        let node = surround == nil ? Self.makeSource(raw, monitor, format) : Self.makeSurround(raw, format)
        output.attach(node); output.connect(node, to: surround == nil ? output.mainMixerNode : output.outputNode, format: format)
        do { try output.start(); isRunning = true; outputError = nil }
        catch { outputError = "Faderwood can’t use the sound output. Choose another one in Settings." }
        outputLatency = AudioDevices.latency(device, kAudioObjectPropertyScopeOutput)
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: output, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.exporting else { return }
                // The device changed or disappeared: stop at the current position and carry on with whatever is there now.
                self.onOutputChange?()
                let at = self.position; ov_stop(self.raw); self.start(outputUID: self.chosenOutput); self.playedFrom = at; self.countIn = 0; ov_seek(self.raw, at); self.onChange?()
            }
        }
    }
    private nonisolated static func makeSource(_ raw: OpaquePointer, _ monitor: SpatialMonitor, _ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, stamp, frames, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            guard b.count == 2, let l = b[0].mData, let r = b[1].mData else { return noErr }
            monitor.render(raw, l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), Int(frames), stamp.pointee.mHostTime)
            return noErr
        }
    }
    private nonisolated static func makeSurround(_ raw: OpaquePointer, _ format: AVAudioFormat) -> AVAudioSourceNode {
        let out = Planes(channels: Int(format.channelCount), frames: 0)
        return AVAudioSourceNode(format: format) { _, stamp, frames, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            guard b.count == out.channels else { return noErr }
            for (i, x) in b.enumerated() { out.pointers[i] = x.mData!.assumingMemoryBound(to: Float.self) }
            ov_render_many(raw, out.pointers, Int32(out.channels), Int32(frames), stamp.pointee.mHostTime)
            return noErr
        }
    }
    public func shutDown() { output.stop(); isRunning = false }

    // MARK: Transport

    public func play(from tick: Int, countInBars: Int = 0) {
        playedFrom = project.samples(tick); countIn = project.countIn(to: tick, bars: countInBars)
        ov_play(raw, playedFrom, countIn)
    }
    public func stop() { ov_stop(raw) }
    public func seek(_ tick: Int) { playedFrom = project.samples(tick); countIn = 0; ov_seek(raw, playedFrom) }
    public func panic() { ov_panic(raw) }

    /// Samples since play that the listener is hearing at a host time. Negative during a count-in.
    public nonisolated func elapsed(at host: UInt64, latency: Double) -> Int64 {
        let c = ov_clock(raw)
        return c.elapsed + Int64((seconds(from: c.hostTime, to: host) - latency) * sampleRate)
    }
    public func elapsedNow(at host: UInt64) -> Int64 { elapsed(at: host, latency: listeningLatency) }
    /// Seconds between the engine playing something and the listener hearing it.
    public var listeningLatency: Double { outputLatency + Double(delays.total + headphoneDelay) / sampleRate }
    private var headphoneDelay: Int { project.spatial && !spatialSpeakers ? monitor.delay : 0 }
    public var clock: OvClock { ov_clock(raw) }
    /// Where the listener is on the timeline right now, in samples.
    public var position: Int64 {
        let c = ov_clock(raw)
        guard c.playing != 0 else { return c.position }
        var p = c.position + Int64(max(-0.2, min(seconds(from: c.hostTime, to: mach_absolute_time()) - outputLatency, 0.2)) * sampleRate) - Int64(delays.total + headphoneDelay)
        let a = project.samples(project.cycle.start), b = project.samples(project.cycle.end)
        let round = project.cycle.on && b > a && c.position < b && c.elapsed > c.position - playedFrom     // the cycle has come round at least once
        if round { while p < a { p += b - a } } else { p = max(p, playedFrom - countIn) }
        if project.cycle.on, c.position < b, p >= b { p = a + (p - b) % max(b - a, 1) }
        return p
    }
    /// When something has to reach the sound output to be heard together with a place in the song that is still to come.
    public func hostTime(of tick: Int) -> UInt64 {
        mach_absolute_time() + AVAudioTime.hostTime(forSeconds: max(Double(project.samples(tick) - position) / sampleRate - outputLatency, 0))
    }
    public func peak(_ id: UUID) -> (Float, Float) {
        guard let s = slots[id] else { return (0, 0) }
        return (ov_take_peak(raw, Int32(s), 0), ov_take_peak(raw, Int32(s), 1))
    }
    public var load: Float { ov_take_load(raw) }
    public func slot(_ id: UUID?) -> Int { id.flatMap { slots[$0] } ?? 1000 }     // 1000 matches no track
    public func send(_ m: MidiMessage, to track: UUID?) { let b = m.bytes; ov_midi(raw, Int32(slot(track)), b.0, b.1, b.2) }

    // MARK: The clip grid

    private var numbers: [UUID: Int64] = [:], names: [UUID] = []       // the engine knows clips by number, counted from 1
    /// What a track plays: a clip of the grid, `Project.silence`, or `Project.arrangement`.
    public struct Live: Equatable { public var now = Project.arrangement, next: UUID?, beat = 0.0
        public init(now: UUID = Project.arrangement, next: UUID? = nil, beat: Double = 0) { self.now = now; self.next = next; self.beat = beat } }
    private func number(_ id: UUID) -> Int64 { id == Project.arrangement ? 0 : id == Project.silence ? -1 : numbers[id] ?? -1 }
    private func name(_ n: Int64) -> UUID { n == 0 ? Project.arrangement : n > 0 && n <= names.count ? names[Int(n) - 1] : Project.silence }
    /// `every` is in quarter notes, or in bars when it is under 0; 0 is at once. Call `update` first when the clip is new.
    public func launch(_ clip: UUID, on track: UUID, every: Double) { if let s = slots[track] { ov_launch(raw, Int32(s), number(clip), every) } }
    public func live(_ track: UUID) -> Live {
        guard let s = slots[track] else { return Live() }
        let l = ov_live(raw, Int32(s)); return Live(now: name(l.now), next: l.next == -2 ? nil : name(l.next), beat: l.beat)
    }
    public func takeLaunched() -> [Launched] {
        var out: [Launched] = [], b = [OvLaunched](repeating: OvLaunched(), count: 64), n = 64
        while n == 64 {
            n = Int(ov_take_launched(raw, &b, 64))
            for l in b[0..<n] { if let t = slots.first(where: { $0.value == Int(l.slot) })?.key { out.append(Launched(samples: l.elapsed, track: t, clip: name(l.id), beat: l.beat)) } }
        }
        return out
    }

    // MARK: Project

    public func open(audioFolder: URL) {
        if audioFolder != self.audioFolder { loadedPads = [:]; sources = [:]; missingFiles = []; voices = [:]; chordTracks = [:]; listening = []; stretched = [:]; failedStretch = []; queue = []; for t in working.values { t.cancel() } }
        self.audioFolder = audioFolder
    }
    public func forget(file: String) {
        loadedPads = [:]; sources[file] = nil; missingFiles.remove(file); voices[file] = nil; chordTracks[file] = nil; listening.remove(file); listening.remove("chords " + file); stretched = stretched.filter { $0.key.file != file }; failedStretch = failedStretch.filter { $0.file != file }
        for (k, t) in working where k.file == file { t.cancel() }
    }
    public func source(_ file: String) -> AudioSource? {
        if let s = sources[file] { return s }
        guard !missingFiles.contains(file), let u = audioFolder?.appendingPathComponent(file) else { return nil }
        if let s = try? AudioSource(u) { sources[file] = s; return s }
        missingFiles.insert(file); return nil
    }

    /// The notes sung in a recording. Nil while it is still being listened to; `onChange` tells when it is done.
    public func voice(_ file: String) -> VoiceTrack? {
        if let v = voices[file] { return v }
        guard !listening.contains(file), let s = source(file) else { return nil }
        listening.insert(file)
        Task { [weak self] in
            let v = await Task.detached(priority: .userInitiated) { VoiceTrack(s) }.value
            guard let self, self.sources[file] === s else { return }
            self.voices[file] = v; self.listening.remove(file); self.onChange?()
        }
        return nil
    }
    /// The notes inside chords. Nil while they are still being looked for.
    public func chords(_ file: String) -> ChordTrack? {
        if let v = chordTracks[file] { return v }
        guard !listening.contains("chords " + file), let s = source(file) else { return nil }
        listening.insert("chords " + file)
        Task { [weak self] in
            let v = await Task.detached(priority: .userInitiated) { ChordTrack(s) }.value
            guard let self, self.sources[file] === s else { return }
            self.chordTracks[file] = v; self.listening.remove("chords " + file); self.onChange?()
        }
        return nil
    }

    // MARK: Pitch and time

    /// What a clip plays from. While a new pitch is being prepared the last one with the same timing carries on.
    private func heard(_ a: AudioContent) -> AudioSource? {
        guard a.isProcessed else { return sources[a.file] }
        let k = StretchKey(a)
        return stretched[k] ?? stretched.first { $0.key.file == k.file && $0.key.stretch == k.stretch && $0.key.warp == k.warp }?.value ?? (k.stretch == 10_000_000 && k.warp.isEmpty ? sources[a.file] : nil)
    }
    public func isPreparing(_ a: AudioContent) -> Bool { a.isProcessed && !missingFiles.contains(a.file) && stretched[StretchKey(a)] == nil && !hasFailed(a) }
    public func isPreparing(_ c: Clip, in p: Project) -> Bool { p.audioPieces(c).contains { isPreparing($0.content) } }
    public func hasFailed(_ c: Clip, in p: Project) -> Bool { p.audioPieces(c).contains { hasFailed($0.content) } }
    public func hasFailed(_ a: AudioContent) -> Bool { a.isProcessed && failedStretch.contains(StretchKey(a)) }

    private func prepareAudio(_ p: Project) {
        var wanted: Set<StretchKey> = []
        let steady = p.steady
        for t in p.tracks {
            for c in t.clips where c.isAudio { for k in p.audioPieces(c) where k.content.isProcessed { wanted.insert(StretchKey(k.content)) } }
            for c in t.slots.values where c.isAudio { for k in steady.audioPieces(c) where k.content.isProcessed { wanted.insert(StretchKey(k.content)) } }
        }
        for k in wanted where stretched[k] == nil && !failedStretch.contains(k) {
            guard let o = source(k.file) else { continue }
            let u = Stretcher.location(k, of: o.url, in: cache)
            if let s = try? AudioSource(u) { stretched[k] = s; try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: u.path) }
        }
        // Versions no longer used stay until their replacement is ready.
        let settled = wanted.allSatisfy { stretched[$0] != nil || failedStretch.contains($0) }
        if settled { stretched = stretched.filter { wanted.contains($0.key) } }
        for (k, t) in working where !wanted.contains(k) { t.cancel() }
        let next = wanted.filter { stretched[$0] == nil && !failedStretch.contains($0) && working[$0] == nil && !missingFiles.contains($0.file) }
        guard Set(queue) != next else { return }
        queue = Array(next); settle?.cancel()
        // Wait for a knob to come to rest before doing the work.
        settle = Task { [weak self] in try? await Task.sleep(nanoseconds: 200_000_000); if !Task.isCancelled { self?.work() } }
    }
    private func work() {
        while working.count < 2, let k = queue.popLast() {
            guard let s = source(k.file) else { continue }
            let folder = cache, to = Stretcher.location(k, of: s.url, in: folder), opened = audioFolder, voice = voices[k.file]
            let job = Task.detached(priority: .userInitiated) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Stretcher.prepare(k, from: s, voice: voice, in: folder, to: to)
            }
            working[k] = job
            Task { [weak self] in
                let result = await job.result
                guard let self else { return }
                self.working[k] = nil
                if self.audioFolder == opened, self.sources[k.file] === s, !job.isCancelled {
                    do { try result.get(); self.stretched[k] = try AudioSource(to) } catch { self.failedStretch.insert(k) }
                }
                self.update(self.project); self.onChange?(); self.work()
            }
        }
    }
    /// Waits until every clip in the project has its processed audio.
    func finishPreparing(_ p: Project) async throws {
        let all = p.tracks.flatMap(\.clips).flatMap { p.audioPieces($0).map(\.content) }
        while all.contains(where: isPreparing) { try await Task.sleep(nanoseconds: 30_000_000) }
        if all.contains(where: hasFailed) { throw AudioError.export("The pitch or time of a clip couldn’t be changed. Check that the disk has free space.") }
    }

    public func update(_ p: Project) {
        collect()
        project = p
        let live = Set(p.channels.map(\.id))
        for id in slots.keys where !live.contains(id) { slots[id] = nil }
        for id in p.channels.map(\.id) where slots[id] == nil {
            slots[id] = (0..<Int(OV_MAX_SLOTS)).first { !Set(slots.values).contains($0) }
        }
        var wanted: Set<UUID> = []
        for t in p.channels {
            if let i = t.instrument { wanted.insert(i.id); prepare(i) }
            for e in t.effects { wanted.insert(e.id); prepare(e) }
            for case .audio(let a) in (t.clips + t.slots.values).map(\.content) { for f in a.files { _ = source(f) } }
        }
        prepareAudio(p)
        for id in nodes.keys where !wanted.contains(id) { nodes[id] = nil; loadedSource[id] = nil; loadedPads[id] = nil }
        for id in failures.keys where !wanted.contains(id) { failures[id] = nil }
        guard !exporting else { return }
        publish(snapshot(p, .init(clickLevel: clickLevel)))
    }

    // MARK: Plug-in delay

    /// Samples by which plug-ins hold back the whole mix.
    public var plugInDelay: Int { delays.total }
    /// Samples one effect or instrument adds.
    public func delay(of id: UUID) -> Int { nodes[id]?.delay ?? 0 }
    /// Asks every plug-in again, because some change their delay when a setting changes.
    public func checkDelays() {
        guard !exporting else { return }
        if nodes.values.reduce(false, { $1.refreshDelay() || $0 }) { update(project); onChange?() }
    }
    private func snapshot(_ p: Project, _ options: SnapshotBox.Options = .init()) -> SnapshotBox {
        delays = DelayPlan(p, nodes: nodes)
        let live = Set(p.channels.flatMap { [$0.id.uuidString, "place" + $0.id.uuidString] } + ["direct", "click", "low"]); lines = lines.filter { live.contains($0.key) }
        var options = options; if !exporting, let surround { options.layout = surround }
        return SnapshotBox(p, slots: slots, nodes: nodes, audio: heard, delays: delays, line: { name, wait in
            if self.lines[name] == nil, wait > 0 { self.lines[name] = DelayLine() }
            return self.lines[name]
        }, options: options, number: { id in
            if let n = self.numbers[id] { return n }
            self.names.append(id); self.numbers[id] = Int64(self.names.count); return Int64(self.names.count)
        })
    }
    private func publish(_ box: SnapshotBox) {
        let owner = Unmanaged.passRetained(box).toOpaque()
        box.raw.pointee.owner = owner
        if let unused = ov_publish(raw, box.raw) { Unmanaged<SnapshotBox>.fromOpaque(unused).release() }
    }
    /// Frees what the engine has finished with. Called regularly by the UI timer.
    public func collect() { while let o = ov_collect(raw) { Unmanaged<SnapshotBox>.fromOpaque(o).release() } }

    /// Reads the next seconds of audio into memory so the audio thread never waits for the disk.
    public func prefetch() {
        let now = max(position, ov_clock(raw).position), ahead = Int64(sampleRate * 2)
        var jobs: [(AudioSource, Int64, Int64)] = []
        func want(_ from: Int64, _ to: Int64) {
            for t in project.tracks { for c in t.clips {
                for k in project.audioPieces(c) where k.start < to && k.start + k.length > from {
                    if let s = heard(k.content) { jobs.append((s, k.offset + max(from - k.start, 0), min(to, k.start + k.length) - max(from, k.start))) }
                }
            } }
        }
        want(now, now + ahead)
        for t in project.tracks where t.kind == .audio && !t.slots.isEmpty {
            let l = live(t.id), base = project.steady
            for c in t.slots.values where c.isAudio && (c.id == l.now || c.id == l.next) {
                let at = c.id == l.now ? Int64(l.beat * base.samplesPerTick(at: 0) * Double(ticksPerQuarter)) : 0
                for k in base.audioPieces(c) { if let s = heard(k.content) { for (a, n) in [(at, ahead), (0, ahead / 2)] where k.start < a + n && k.start + k.length > a { jobs.append((s, k.offset + max(a - k.start, 0), n)) } } }
            }
        }
        if project.cycle.on { let a = project.samples(project.cycle.start); want(a, a + ahead) }
        guard !jobs.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [jobs] in for (s, f, n) in jobs { var r = s.raw; ov_prefetch(&r, f, n) } }
    }

    // MARK: Instruments and effects

    private func prepare(_ i: Instrument) {
        if i.kind == .pads {
            let n = nodes[i.id] ?? RuntimeNode(ov_node_create(OV_NODE_SAMPLER)); nodes[i.id] = n
            // Names don't change the sound.
            let p = (i.pads ?? []).map { var q = $0; q.name = ""; return q }
            if loadedPads[i.id] != p { loadedPads[i.id] = p; n.zones = ZoneSet(pads: p, source: source) }
            return
        }
        if i.kind == .sampler, loadedSource[i.id] != i.source { nodes[i.id] = i.source.map { if case .soundBank = $0 { return nil } else { return nodes[i.id] } } ?? nil; failures[i.id] = nil }
        guard nodes[i.id] == nil || (i.kind == .sampler && loadedSource[i.id] != i.source), !loading.contains(i.id), failures[i.id] == nil else { return }
        switch i.kind {
        case .synth: nodes[i.id] = RuntimeNode(ov_node_create(OV_NODE_SYNTH))
        case .drums: nodes[i.id] = RuntimeNode(ov_node_create(OV_NODE_DRUMS))
        case .audioUnit: if let r = i.audioUnit { load(i.id, r, i.state) }
        case .sampler: loadSampler(i)
        case .pads: break
        }
    }
    private func prepare(_ e: Effect) {
        guard nodes[e.id] == nil, !loading.contains(e.id), failures[e.id] == nil else { return }
        let types: [EffectKind: OvNodeType] = [.eq: OV_NODE_EQ, .compressor: OV_NODE_COMPRESSOR, .drive: OV_NODE_DRIVE, .chorus: OV_NODE_CHORUS, .delay: OV_NODE_DELAY, .reverb: OV_NODE_REVERB, .limiter: OV_NODE_LIMITER, .multiband: OV_NODE_MULTIBAND, .width: OV_NODE_WIDTH, .maximizer: OV_NODE_MAXIMIZER]
        if let t = types[e.kind] { nodes[e.id] = RuntimeNode(ov_node_create(t), delay: e.kind == .limiter ? Int(OV_LIMITER_DELAY) : e.kind == .maximizer ? Int(OV_MAXIMIZER_DELAY) : 0) } else if let r = e.audioUnit { load(e.id, r, e.state) }
    }
    private func load(_ id: UUID, _ ref: AudioUnitRef, _ state: Data?) {
        loading.insert(id)
        Task {
            do { nodes[id] = try await PlugIns.load(ref, state: state) } catch { failures[id] = error.localizedDescription }
            loading.remove(id); update(project); onChange?()
        }
    }
    private func loadSampler(_ i: Instrument) {
        guard let source = i.source else { return }
        loadedSource[i.id] = source
        if case .soundBank(let lib, let path, let program, let bank) = source {
            let url = lib == "system" ? URL(fileURLWithPath: path) : library.root.appendingPathComponent(lib).appendingPathComponent(path)
            do { nodes[i.id] = try PlugIns.soundBank(url, program: program, bank: bank) } catch { failures[i.id] = error.localizedDescription }
            return
        }
        let node = nodes[i.id] ?? RuntimeNode(ov_node_create(OV_NODE_SAMPLER)); nodes[i.id] = node
        loading.insert(i.id)
        let library = library, folder = audioFolder
        Task {
            let result = await Task.detached { () -> Result<ZoneSet, Error> in
                Result {
                    switch source {
                    case .sfz(let lib, _): return try library.loadZones(lib)
                    case .file(let name):
                        guard let folder else { throw AudioError.unreadable(name) }
                        var r = SFZRegion(); r.release = 0.08
                        return ZoneSet([(r, try AudioSource(folder.appendingPathComponent(name)))])
                    case .soundBank: throw AudioError.unreadable("")
                    }
                }
            }.value
            loading.remove(i.id)
            switch result {
            case .success(let z): node.zones = z
            case .failure: failures[i.id] = "“\(i.name)” isn’t installed. Download it again from the Library."
            }
            update(project); onChange?()
        }
    }
    public func retry(_ id: UUID) { failures[id] = nil; nodes[id] = nil; loadedSource[id] = nil; update(project) }
    public func isLoading(_ id: UUID) -> Bool { loading.contains(id) }
    public func audioUnit(_ id: UUID) -> AUAudioUnit? { nodes[id]?.unit }

    /// Copies hosted plug-ins' current settings into the project so they are saved with it.
    public func capturePlugInState(_ p: inout Project) {
        for id in p.channels.map(\.id) {
            p.withChannel(id) { t in
                if let i = t.instrument, i.kind == .audioUnit, let s = nodes[i.id]?.state { t.instrument!.state = s }
                for k in t.effects.indices where t.effects[k].kind == .audioUnit { if let s = nodes[t.effects[k].id]?.state { t.effects[k].state = s } }
            }
        }
    }

    // MARK: Export

    public enum ExportFormat: String, CaseIterable, Sendable { case wav24 = "WAV, 24-bit", wav16 = "WAV, 16-bit", wav32 = "WAV, 32-bit", flac24 = "FLAC, 24-bit", flac16 = "FLAC, 16-bit", m4a = "M4A (AAC, 256 kbps)", movie = "Movie with your song"
        case master = "Atmos master (ADM BWF)", headphones = "3D for headphones (WAV)", surround714 = "7.1.4 surround (WAV)", surround71 = "7.1 surround (WAV)", surround51 = "5.1 surround (WAV)"
        public static let stereo: [Self] = [.wav16, .wav24, .wav32, .flac16, .flac24, .m4a], spatial: [Self] = [.master, .headphones, .surround714, .surround71, .surround51]
        public var isSpatial: Bool { Self.spatial.contains(self) }
        public var fileExtension: String { self == .m4a ? "m4a" : isFLAC ? "flac" : "wav" }
        public var isFLAC: Bool { self == .flac16 || self == .flac24 }
        /// The same kind of file with another number of bits; kinds with no choice stay as they are.
        public var bits: Int? { switch self { case .wav16, .flac16: 16; case .wav24, .flac24: 24; case .wav32: 32; default: nil } }
        public var choices: [Self] { switch self { case .wav16, .wav24, .wav32: [.wav16, .wav24, .wav32]; case .flac16, .flac24: [.flac16, .flac24]; default: [self] } }
        public func with(bits b: Int) -> Self { choices.first { $0.bits == b } ?? self }
        var layout: OvSpatialLayout { switch self { case .master: OV_SPATIAL_OBJECTS; case .headphones, .surround714: OV_SPATIAL_7_1_4; case .surround71: OV_SPATIAL_7_1; case .surround51: OV_SPATIAL_5_1; default: OV_SPATIAL_OFF } } }

    /// Renders through the same engine that plays live, as fast as the Mac allows. Tells how loud it came out.
    @discardableResult public func export(_ p: Project, from: Int, to: Int, format: ExportFormat, url: URL, only: UUID? = nil, progress: @escaping @Sendable (Double) -> Void) async throws -> LoudnessMeter {
        if format.isSpatial { return try await exportSpatial(p, from: from, to: to, format: format, url: url, progress: progress) }
        return try await offline(p, from: from, to: to, only: only) { raw, start, length, late in try Self.render(raw, start: start, length: length, late: late, format: format, url: url, progress: progress) }
    }
    private func offline<T: Sendable>(_ p: Project, from: Int, to: Int, only: UUID? = nil, layout: OvSpatialLayout = OV_SPATIAL_OFF, _ work: @escaping @Sendable (OpaquePointer, Int64, Int64, Int) throws -> T) async throws -> T {
        guard to > from else { throw AudioError.export("There’s nothing to export yet.") }
        guard loading.isEmpty else { throw AudioError.export("Sounds are still loading. Try again in a moment.") }
        update(p); try await finishPreparing(p)
        ov_stop(raw); update(p); exporting = true
        output.stop()
        for n in nodes.values { n.unit?.isRenderingOffline = true }
        for n in nodes.values { _ = n.refreshDelay() }     // some take longer when rendering offline
        // The stereo mix and the spatial one are separate: a song in three dimensions still exports in stereo as it always did.
        var heard = p; heard.spatial = layout != OV_SPATIAL_OFF
        publish(snapshot(heard, .init(metronome: false, monitoring: false, cycle: false, audibleOnly: only, layout: layout)))
        let start = p.samples(from), length = p.samples(to) - start, late = delays.total
        let raw = UncheckedPointer(raw)
        let job = Task.detached(priority: .userInitiated) { try work(raw.pointer, start, length, late) }
        let result = await withTaskCancellationHandler { await job.result } onCancel: { job.cancel() }
        ov_reset(self.raw)
        for n in nodes.values { n.unit?.isRenderingOffline = false; _ = n.refreshDelay() }
        exporting = false; if playsAloud { start_() }; update(project)
        return try result.get()
    }
    private func start_() { start(outputUID: chosenOutput) }
    private struct UncheckedPointer: @unchecked Sendable { let pointer: OpaquePointer; init(_ p: OpaquePointer) { pointer = p } }

    nonisolated static func render(_ raw: OpaquePointer, start: Int64, length: Int64, late: Int = 0, format: ExportFormat, url: URL, progress: @Sendable (Double) -> Void) throws -> LoudnessMeter {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: temp) }
        let writer = try WavWriter(temp, rate: sampleRate, channels: 2, format: format.bits == 16 ? .int16 : format.bits == 24 ? .int24 : .float32)
        let meter = try play(raw, start: start, length: length, late: late, progress: progress) { try writer.write($0) }
        try writer.close()
        if format == .m4a {
            let input = try AVAudioFile(forReading: temp)
            let encoded = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            defer { try? FileManager.default.removeItem(at: encoded) }
            try autoreleasepool {
                let file = try AVAudioFile(forWriting: encoded, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
                let b = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 16384)!
                while input.framePosition < input.length { try input.read(into: b); if b.frameLength == 0 { break }; try file.write(from: b) }
            }
            try replace(url, with: encoded)
        } else if format.isFLAC {
            let encoded = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".flac")
            defer { try? FileManager.default.removeItem(at: encoded) }
            // Whole numbers all the way, so every sample is the one the WAV would have had.
            try autoreleasepool {
                let kind: AVAudioCommonFormat = format == .flac16 ? .pcmFormatInt16 : .pcmFormatInt32
                let input = try AVAudioFile(forReading: temp, commonFormat: kind, interleaved: true)
                let file = try AVAudioFile(forWriting: encoded, settings: [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitDepthHintKey: format.bits!], commonFormat: kind, interleaved: true)
                let b = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 16384)!
                while input.framePosition < input.length { try input.read(into: b); if b.frameLength == 0 { break }; try file.write(from: b) }
            }
            try replace(url, with: encoded)
        } else { try replace(url, with: temp) }
        progress(1); return meter
    }
    /// Plays a stretch of the song into `each`, interleaved, 512 frames at a time.
    private nonisolated static func play(_ raw: OpaquePointer, start: Int64, length: Int64, late: Int, channels: Int = 2, headphones: Binaural? = nil, progress: @Sendable (Double) -> Void, each: (UnsafeBufferPointer<Float>) throws -> Void) throws -> LoudnessMeter {
        ov_reset(raw)
        var meter = LoudnessMeter(); let level = ov_engine_loudness(raw)!; drain(level)
        ov_play(raw, start, 0)
        let n = 512, made = Planes(channels: channels, frames: n), ears = Planes(channels: 2, frames: n), out = headphones == nil ? made : ears, wide = out.channels
        var mixed = [Float](repeating: 0, count: n * wide)
        var at: Int64 = 0, quiet = 0, blocks = 0, skip = late + (headphones?.delay ?? 0)      // the first samples are only plug-ins filling up
        // After the end, keep going until the reverb has died away (at most fifteen seconds).
        while at < length || (quiet < 48_000 / 4 && at < length + 48_000 * 15) {
            try Task.checkCancellation()
            ov_render_many(raw, made.pointers, Int32(channels), Int32(n), 0); read(level, into: &meter)
            headphones?.render(made, ears.channel(0), ears.channel(1), n)
            var top: Float = 0
            let from = min(skip, n); skip -= from; guard from < n else { continue }
            mixed.withUnsafeMutableBufferPointer { m in for c in 0..<wide { let x = out.channel(c); for i in from..<n { m[i * wide + c] = x[i]; top = max(top, abs(x[i])) } } }
            quiet = top < 0.0001 ? quiet + n - from : 0
            try mixed.withUnsafeBufferPointer { try each(UnsafeBufferPointer(rebasing: $0[(from * wide)...])) }
            at += Int64(n - from); blocks += 1
            if blocks % 64 == 0 { progress(min(Double(at) / Double(length), 1)) }
        }
        return meter
    }

    // MARK: Spatial

    private func exportSpatial(_ p: Project, from: Int, to: Int, format: ExportFormat, url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> LoudnessMeter {
        let objects = p.spatialObjects
        if format == .master, objects.count > Project.mostObjects { throw AudioError.export("An Atmos master has room for \(Project.mostObjects) sounds with a place of their own, and this song has \(objects.count). Set Spread to 0 on some tracks, or turn off their place.") }
        let name = url.deletingPathExtension().lastPathComponent, version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        return try await offline(p, from: from, to: to, layout: format.layout) { raw, start, length, late in
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            defer { try? FileManager.default.removeItem(at: temp) }
            let meter: LoudnessMeter
            if format == .master {
                let file = try SpatialMaster(temp, objects: objects.count)
                meter = try Self.play(raw, start: start, length: length, late: late, channels: Int(OV_BED) + objects.count, progress: progress) { try file.write($0) }
                try file.close(name: name, objects: objects.map(\.name), version: version) { p.movement(objects[$0], from: start, frames: $1) }
            } else {
                let headphones = format == .headphones ? Binaural() : nil, channels = Int(ov_spatial_channels(Int32(format.layout.rawValue)))
                if format == .headphones, headphones == nil { throw AudioError.export("macOS couldn’t start its 3D sound.") }
                // Wave files keep the rear speakers before the side ones.
                let speakers = format == .headphones ? nil : format == .surround51 ? 0x3F : format == .surround71 ? 0x63F : 0x2D63F, swap = channels >= 8 && headphones == nil
                let writer = try WavWriter(temp, rate: sampleRate, channels: headphones == nil ? channels : 2, format: .int24, speakers: speakers)
                var turned: [Float] = []
                meter = try Self.play(raw, start: start, length: length, late: late, channels: channels, headphones: headphones, progress: progress) { s in
                    guard swap else { try writer.write(s); return }
                    turned = Array(s); for i in stride(from: 0, to: turned.count, by: channels) { turned.swapAt(i + 4, i + 6); turned.swapAt(i + 5, i + 7) }
                    try turned.withUnsafeBufferPointer { try writer.write($0) }
                }
                try writer.close()
            }
            try Self.replace(url, with: temp); progress(1); return meter
        }
    }
    /// How loud the spatial mix is, measured as 5.1, which is how Atmos music is judged.
    public func measureSpatial(_ p: Project, from: Int, to: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> LoudnessMeter {
        try await offline(p, from: from, to: to, layout: OV_SPATIAL_5_1) { raw, start, length, late in try Self.play(raw, start: start, length: length, late: late, channels: 6, progress: progress) { _ in } }
    }
    private nonisolated static func read(_ m: OpaquePointer, into meter: inout LoudnessMeter) {
        var b = [OvLoudnessBlock](repeating: OvLoudnessBlock(), count: 64), k = 64
        while k == 64 { k = Int(ov_loudness_take(m, &b, 64)); for x in b[0..<k] { meter.add(energy: x.energy, peak: x.peak) } }
    }
    private nonisolated static func drain(_ m: OpaquePointer) { var unused = LoudnessMeter(); read(m, into: &unused) }

    // MARK: Mastering

    /// Adds what has been played since the last call.
    public func readLoudness(into meter: inout LoudnessMeter) { if !exporting { Self.read(ov_engine_loudness(raw)!, into: &meter) } }

    /// The maximizer gain that brings the song to `target` LUFS, and how it then measures. `p` must end its master with a maximizer.
    /// The song is rendered once up to there; the maximizer alone is then tried at several settings.
    public func matchLoudness(_ p: Project, to target: Double, from: Int, to end: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> (gain: Double, result: LoudnessMeter) {
        var before = p; guard let m = before.master.effects.lastIndex(where: { !$0.bypassed && $0.kind == .maximizer }) else { throw AudioError.export("Add a Maximizer to the master first.") }
        let range = EffectKind.maximizer.params[0].range, values = before.master.effects[m].values, fader = ov_fader_gain(Float(p.master.volume))
        before.master.effects[m].bypassed = true; before.master.volume = Track.unity
        let found: Matched = try await offline(before, from: from, to: end) { (raw, start, length, late) throws -> Matched in
            var mix: [Float] = []; mix.reserveCapacity(Int(length + 48_000) * 2)
            _ = try Self.play(raw, start: start, length: length, late: late, progress: { progress($0 * 0.8) }) { mix.append(contentsOf: $0) }
            func measure(_ gain: Double) throws -> LoudnessMeter {
                let node = ov_node_create(OV_NODE_MAXIMIZER)!, level = ov_loudness_create()!; defer { ov_node_destroy(node); ov_loudness_destroy(level) }
                var params = [Float](repeating: 0, count: Int(OV_PARAMS)); for (i, v) in values.enumerated() { params[i] = Float(i == 0 ? gain : v) }
                var meter = LoudnessMeter(), l = [Float](repeating: 0, count: 4096), r = l, at = 0
                while at < mix.count / 2 {
                    try Task.checkCancellation()
                    let n = min(4096, mix.count / 2 - at); for i in 0..<n { l[i] = mix[(at + i) * 2]; r[i] = mix[(at + i) * 2 + 1] }
                    ov_node_run(node, params, &l, &r, Int32(n)); for i in 0..<n { l[i] *= fader; r[i] *= fader }
                    ov_loudness_process(level, l, r, Int32(n)); Self.read(level, into: &meter); at += n
                }
                return meter
            }
            var gain = min(max(values[0], range.lowerBound), range.upperBound), result = try measure(gain), low = range.lowerBound, high = range.upperBound
            guard result.integrated != nil else { throw AudioError.export("There’s no sound to measure yet.") }
            var before: (gain: Double, loud: Double)?
            for k in 0..<9 {
                progress(0.8 + Double(k) * 0.02)
                guard let now = result.integrated, abs(now - target) > 0.05 else { break }
                if now < target { low = max(low, gain) } else { high = min(high, gain) }
                // Limiting eats part of every step: the last two tries tell how much.
                let slope = before.map { abs(gain - $0.gain) > 0.001 ? min(max((now - $0.loud) / (gain - $0.gain), 0.1), 1) : 1 } ?? 1; before = (gain, now)
                var next = gain + (target - now) / slope; if next <= low || next >= high { next = now < target && high == range.upperBound || now > target && low == range.lowerBound ? min(max(next, low), high) : (low + high) / 2 }
                guard abs(next - gain) > 0.005 else { break }
                gain = next; result = try measure(gain)
            }
            progress(1); return Matched(gain: (gain * 100).rounded() / 100, result: result)
        }
        return (found.gain, found.result)
    }
    private struct Matched: Sendable { let gain: Double, result: LoudnessMeter; var pair: (gain: Double, result: LoudnessMeter) { (gain, result) } }
    private nonisolated static func replace(_ url: URL, with new: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: new) } else { try FileManager.default.moveItem(at: new, to: url) }
    }
}
