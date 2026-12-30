import AVFoundation
import FaderwoodCore

/// Plays a loop before it is in the song: made by an engine of its own, then repeated beside whatever is playing.
@MainActor public final class LoopPreview {
    private let engine: AudioEngine
    private var output: AVAudioEngine?, player: AVAudioPlayerNode?, last: Task<AVAudioPCMBuffer, Error>?
    var volume: Float = 0.8
    var heard: Double? { guard let p = player, let t = p.lastRenderTime, let n = p.playerTime(forNodeTime: t) else { return nil }; return Double(n.sampleTime) / n.sampleRate }     // seconds since it began
    /// Where the sounds of the loop being made go.
    public let audio: URL
    public init(library: SoundLibrary, cache: URL?) {
        audio = FileManager.default.temporaryDirectory.appendingPathComponent("faderwood-loops-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        engine = AudioEngine(library: library, cache: cache); engine.playsAloud = false; engine.open(audioFolder: audio)
    }
    deinit { try? FileManager.default.removeItem(at: audio) }

    /// The sound of the first clip of a project. One that repeats is taken from its second time round, so it ends as it begins.
    public func make(_ p: Project, repeats: Bool) async throws -> AVAudioPCMBuffer {
        let before = last; before?.cancel()
        let job = Task { () -> AVAudioPCMBuffer in
            _ = await before?.result; try Task.checkCancellation()      // one at a time
            var p = p; guard let c = p.tracks.first?.clips.first else { throw AudioError.export("") }
            let url = audio.appendingPathComponent("." + UUID().uuidString + ".wav"); defer { try? FileManager.default.removeItem(at: url) }
            if repeats { p.loopClip(c.id, to: c.start + c.length * 2) }
            engine.update(p); for _ in 0..<1_000 where p.tracks.contains(where: { $0.instrument.map { engine.isLoading($0.id) } ?? false }) { try await Task.sleep(nanoseconds: 10_000_000) }
            try await engine.export(p, from: 0, to: p.contentEnd, format: .wav24, url: url) { _ in }
            let f = try AVAudioFile(forReading: url), from = repeats ? p.samples(c.length) : 0, n = repeats ? p.samples(c.length * 2) - from : f.length
            guard n > 0 else { throw AudioError.export("") }; return try Self.read(f, from: from, count: Int(n))
        }
        last = job
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }
    /// Starts at once, or at `host`, that many samples into it.
    public func play(_ b: AVAudioPCMBuffer, repeats: Bool, into phase: Int = 0, at host: UInt64? = nil, outputUID: String?, finished: @escaping @MainActor @Sendable () -> Void) {
        stop()
        let e = AVAudioEngine(), n = AVAudioPlayerNode()
        if let u = outputUID, var d = AudioDevices.all().first(where: { $0.uid == u && $0.outputs > 0 })?.id, d != AudioDevices.defaultOutput, let unit = e.outputNode.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &d, 4)
        }
        e.attach(n); e.connect(n, to: e.mainMixerNode, format: b.format); n.volume = volume
        guard (try? e.start()) != nil else { finished(); return }
        if repeats {
            if let rest = Self.tail(b, from: phase) { n.scheduleBuffer(rest) }
            n.scheduleBuffer(b, at: nil, options: .loops)
        } else { n.scheduleBuffer(b, at: nil, options: [], completionCallbackType: .dataPlayedBack) { _ in Task { @MainActor [weak self] in if self?.player === n { finished() } } } }
        n.play(at: host.map { AVAudioTime(hostTime: $0) }); output = e; player = n
    }
    public func stop() { player?.stop(); output?.stop(); player = nil; output = nil }

    /// Exactly the frames asked for. One read can bring fewer than there are, so it goes on until it has them; what the file lacks is silent.
    static func read(_ f: AVAudioFile, from: Int64, count: Int) throws -> AVAudioPCMBuffer {
        guard let all = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(count)), let part = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 32_768) else { throw AudioError.export("") }
        all.frameLength = AVAudioFrameCount(count); f.framePosition = from; var at = 0
        for c in 0..<Int(all.format.channelCount) { memset(all.floatChannelData![c], 0, count * 4) }
        while at < count, f.framePosition < f.length {
            try f.read(into: part, frameCount: AVAudioFrameCount(min(count - at, 32_768))); if part.frameLength == 0 { break }
            for c in 0..<Int(all.format.channelCount) { memcpy(all.floatChannelData![c] + at, part.floatChannelData![c], Int(part.frameLength) * 4) }; at += Int(part.frameLength)
        }
        return all
    }
    /// What is left of a loop from some way in. Nil at its start.
    static func tail(_ b: AVAudioPCMBuffer, from: Int) -> AVAudioPCMBuffer? {
        let n = Int(b.frameLength) - from; guard from > 0, n > 0, let o = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(n)) else { return nil }
        for c in 0..<Int(b.format.channelCount) { memcpy(o.floatChannelData![c], b.floatChannelData![c] + from, n * 4) }
        o.frameLength = AVAudioFrameCount(n); return o
    }
}
