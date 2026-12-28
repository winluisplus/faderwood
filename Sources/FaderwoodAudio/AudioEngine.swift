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
    private var loadedSource: [UUID: SampleSource] = [:]
    private var sources: [String: AudioSource] = [:]
    public private(set) var missingFiles: Set<String> = []
    /// Problems by instrument or effect id, for the UI to show in place.
    public private(set) var failures: [UUID: String] = [:]
    private var project = Project()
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

    public init(library: SoundLibrary) { self.library = library }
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
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        output.attach(Self.makeSource(raw, format))
        output.connect(output.attachedNodes.first { $0 is AVAudioSourceNode }!, to: output.mainMixerNode, format: format)
        do { try output.start(); isRunning = true; outputError = nil }
        catch { outputError = "Faderwood can’t use the sound output. Choose another one in Settings." }
        outputLatency = AudioDevices.latency(device, kAudioObjectPropertyScopeOutput)
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: output, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.exporting else { return }
                // The device changed or disappeared: stop at the current position and carry on with whatever is there now.
                self.onOutputChange?()
                let at = self.position; ov_stop(self.raw); self.start(outputUID: self.chosenOutput); ov_seek(self.raw, at); self.onChange?()
            }
        }
    }
    private nonisolated static func makeSource(_ raw: OpaquePointer, _ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, stamp, frames, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            guard b.count == 2, let l = b[0].mData, let r = b[1].mData else { return noErr }
            ov_render(raw, l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), Int32(frames), stamp.pointee.mHostTime)
            return noErr
        }
    }
    public func shutDown() { output.stop(); isRunning = false }

    // MARK: Transport

    public func play(from tick: Int, countInBars: Int = 0) {
        ov_play(raw, project.samples(tick), project.samples(countInBars * project.ticksPerBar))
    }
    public func stop() { ov_stop(raw) }
    public func seek(_ tick: Int) { ov_seek(raw, project.samples(tick)) }
    public func panic() { ov_panic(raw) }

    /// Samples since play that the listener is hearing at a host time. Negative during a count-in.
    public nonisolated func elapsed(at host: UInt64, latency: Double) -> Int64 {
        let c = ov_clock(raw)
        return c.elapsed + Int64((seconds(from: c.hostTime, to: host) - latency) * sampleRate)
    }
    public func elapsedNow(at host: UInt64) -> Int64 { elapsed(at: host, latency: outputLatency) }
    public var listeningLatency: Double { outputLatency }
    public var clock: OvClock { ov_clock(raw) }
    /// Where the listener is on the timeline right now, in samples.
    public var position: Int64 {
        let c = ov_clock(raw)
        guard c.playing != 0 else { return c.position }
        var p = c.position + Int64(max(-0.2, min(seconds(from: c.hostTime, to: mach_absolute_time()) - outputLatency, 0.2)) * sampleRate)
        let a = project.samples(project.cycle.start), b = project.samples(project.cycle.end)
        if project.cycle.on, c.position < b, p >= b { p = a + (p - b) % max(b - a, 1) }
        return p
    }
    public func peak(_ id: UUID) -> (Float, Float) {
        guard let s = slots[id] else { return (0, 0) }
        return (ov_take_peak(raw, Int32(s), 0), ov_take_peak(raw, Int32(s), 1))
    }
    public var load: Float { ov_take_load(raw) }
    public func slot(_ id: UUID?) -> Int { id.flatMap { slots[$0] } ?? 1000 }     // 1000 matches no track
    public func send(_ m: MidiMessage, to track: UUID?) { let b = m.bytes; ov_midi(raw, Int32(slot(track)), b.0, b.1, b.2) }

    // MARK: Project

    public func open(audioFolder: URL) {
        if audioFolder != self.audioFolder { sources = [:]; missingFiles = [] }
        self.audioFolder = audioFolder
    }
    public func forget(file: String) { sources[file] = nil; missingFiles.remove(file) }
    public func source(_ file: String) -> AudioSource? {
        if let s = sources[file] { return s }
        guard !missingFiles.contains(file), let u = audioFolder?.appendingPathComponent(file) else { return nil }
        if let s = try? AudioSource(u) { sources[file] = s; return s }
        missingFiles.insert(file); return nil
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
            for case .audio(let a) in t.clips.map(\.content) { _ = source(a.file) }
        }
        for id in nodes.keys where !wanted.contains(id) { nodes[id] = nil; loadedSource[id] = nil }
        for id in failures.keys where !wanted.contains(id) { failures[id] = nil }
        guard !exporting else { return }
        publish(SnapshotBox(p, slots: slots, nodes: nodes, sources: sources))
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
        let now = position, ahead = Int64(sampleRate * 2)
        var jobs: [(AudioSource, Int64, Int64)] = []
        func want(_ from: Int64, _ to: Int64) {
            for t in project.tracks { for c in t.clips {
                guard case .audio(let a) = c.content, let s = sources[a.file] else { continue }
                let start = project.samples(c.start), end = project.samples(c.end)
                guard start < to, end > from else { continue }
                if c.loopLength != nil { jobs.append((s, Int64(a.offset), min(Int64(s.frames), project.samples(c.loopLength!)))) }
                else { jobs.append((s, Int64(a.offset) + max(from - start, 0), min(to, end) - max(from, start))) }
            } }
        }
        want(now, now + ahead)
        if project.cycle.on { let a = project.samples(project.cycle.start); want(a, a + ahead) }
        guard !jobs.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [jobs] in for (s, f, n) in jobs { var r = s.raw; ov_prefetch(&r, f, n) } }
    }

    // MARK: Instruments and effects

    private func prepare(_ i: Instrument) {
        if i.kind == .sampler, loadedSource[i.id] != i.source { nodes[i.id] = i.source.map { if case .soundBank = $0 { return nil } else { return nodes[i.id] } } ?? nil; failures[i.id] = nil }
        guard nodes[i.id] == nil || (i.kind == .sampler && loadedSource[i.id] != i.source), !loading.contains(i.id), failures[i.id] == nil else { return }
        switch i.kind {
        case .synth: nodes[i.id] = RuntimeNode(ov_node_create(OV_NODE_SYNTH))
        case .drums: nodes[i.id] = RuntimeNode(ov_node_create(OV_NODE_DRUMS))
        case .audioUnit: if let r = i.audioUnit { load(i.id, r, i.state) }
        case .sampler: loadSampler(i)
        }
    }
    private func prepare(_ e: Effect) {
        guard nodes[e.id] == nil, !loading.contains(e.id), failures[e.id] == nil else { return }
        let types: [EffectKind: OvNodeType] = [.eq: OV_NODE_EQ, .compressor: OV_NODE_COMPRESSOR, .drive: OV_NODE_DRIVE, .chorus: OV_NODE_CHORUS, .delay: OV_NODE_DELAY, .reverb: OV_NODE_REVERB, .limiter: OV_NODE_LIMITER]
        if let t = types[e.kind] { nodes[e.id] = RuntimeNode(ov_node_create(t)) } else if let r = e.audioUnit { load(e.id, r, e.state) }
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

    public enum ExportFormat: String, CaseIterable, Sendable { case wav24 = "WAV, 24-bit", wav16 = "WAV, 16-bit", m4a = "M4A (AAC, 256 kbps)"
        public var fileExtension: String { self == .m4a ? "m4a" : "wav" } }

    /// Renders through the same engine that plays live, as fast as the Mac allows.
    public func export(_ p: Project, from: Int, to: Int, format: ExportFormat, url: URL, only: UUID? = nil, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard to > from else { throw AudioError.export("There’s nothing to export yet.") }
        guard loading.isEmpty else { throw AudioError.export("Sounds are still loading. Try again in a moment.") }
        ov_stop(raw); update(p); exporting = true
        output.stop()
        for n in nodes.values { n.unit?.isRenderingOffline = true }
        publish(SnapshotBox(p, slots: slots, nodes: nodes, sources: sources, options: .init(metronome: false, monitoring: false, cycle: false, audibleOnly: only)))
        let start = p.samples(from), length = p.samples(to) - start
        let raw = UncheckedPointer(raw)
        let result = await Task.detached(priority: .userInitiated) { Result { try Self.render(raw.pointer, start: start, length: length, format: format, url: url, progress: progress) } }.value
        ov_reset(self.raw)
        for n in nodes.values { n.unit?.isRenderingOffline = false }
        exporting = false; start_(); update(project)
        try result.get()
    }
    private func start_() { start(outputUID: chosenOutput) }
    private struct UncheckedPointer: @unchecked Sendable { let pointer: OpaquePointer; init(_ p: OpaquePointer) { pointer = p } }

    nonisolated static func render(_ raw: OpaquePointer, start: Int64, length: Int64, format: ExportFormat, url: URL, progress: @Sendable (Double) -> Void) throws {
        ov_reset(raw)
        ov_play(raw, start, 0)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: temp) }
        let writer = try WavWriter(temp, rate: sampleRate, channels: 2, format: format == .wav16 ? .int16 : format == .wav24 ? .int24 : .float32)
        let n = 512
        var l = [Float](repeating: 0, count: n), r = l, both = [Float](repeating: 0, count: n * 2)
        var at: Int64 = 0, quiet = 0
        // After the end, keep going until the reverb has died away (at most fifteen seconds).
        while at < length || (quiet < 48_000 / 4 && at < length + 48_000 * 15) {
            try Task.checkCancellation()
            ov_render(raw, &l, &r, Int32(n), 0)
            var top: Float = 0
            for i in 0..<n { both[i * 2] = l[i]; both[i * 2 + 1] = r[i]; top = max(top, abs(l[i]), abs(r[i])) }
            quiet = top < 0.0001 ? quiet + n : 0
            try both.withUnsafeBufferPointer { try writer.write($0) }
            at += Int64(n)
            if at % (512 * 64) == 0 { progress(min(Double(at) / Double(length), 1)) }
        }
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
        } else { try replace(url, with: temp) }
        progress(1)
    }
    private nonisolated static func replace(_ url: URL, with new: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: new) } else { try FileManager.default.moveItem(at: new, to: url) }
    }
}
