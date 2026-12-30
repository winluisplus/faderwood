import AVFoundation
import FaderwoodCore

/// Reads movies, takes the sound out of them and puts a song in.
public enum MovieFile {
    public struct Info: Sendable { public var seconds: Double, fps: Double, hasSound: Bool }
    public enum Failure: LocalizedError {
        case unreadable(String), export(String)
        public var errorDescription: String? { switch self { case .unreadable(let n): "“\(n)” can’t be played by macOS. Convert it to MP4 or MOV first."; case .export(let why): "The movie couldn’t be made. \(why)" } }
    }
    /// Nil when there is no picture in it.
    public static func info(_ url: URL) async throws -> Info? {
        let a = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let tracks = try? await a.load(.tracks) else { throw Failure.unreadable(url.lastPathComponent) }
        guard let v = tracks.first(where: { $0.mediaType == .video }) else { return nil }
        let (range, rate, fine) = try await v.load(.timeRange, .nominalFrameRate, .isDecodable), s = range.end.seconds
        guard fine, s.isFinite, s > 0 else { throw Failure.unreadable(url.lastPathComponent) }
        return Info(seconds: s, fps: rate > 0 ? Double(rate) : 25, hasSound: tracks.contains { $0.mediaType == .audio })
    }

    /// Writes the movie’s sound so that its first sample belongs to the movie’s first moment. Returns the length in samples.
    public static func takeSound(_ url: URL, to: URL) async throws -> Int {
        let a = AVURLAsset(url: url), tracks = try await a.loadTracks(withMediaType: .audio); guard !tracks.isEmpty else { return 0 }
        let reader = try AVAssetReader(asset: a)
        let out = AVAssetReaderAudioMixOutput(audioTracks: [tracks[0]], audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        guard reader.canAdd(out) else { throw Failure.unreadable(url.lastPathComponent) }; reader.add(out)
        guard reader.startReading() else { throw Failure.unreadable(url.lastPathComponent) }
        let w = try WavWriter(to, rate: sampleRate, channels: 2), quiet = [Float](repeating: 0, count: 8192)
        while let b = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(b) else { continue }
            var gap = Int((CMSampleBufferGetPresentationTimeStamp(b).seconds * sampleRate).rounded()) - w.frames     // sound that begins late, or has holes
            while gap > 4 { let n = min(gap, 4096); try quiet.withUnsafeBufferPointer { try w.write(UnsafeBufferPointer(rebasing: $0[..<(n * 2)])) }; gap -= n }
            var x = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            let status = x.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            guard status == noErr else { throw Failure.unreadable(url.lastPathComponent) }
            let skip = min(max(-gap, 0) > 4 ? -gap * 2 : 0, x.count)
            try x.withUnsafeBufferPointer { try w.write(UnsafeBufferPointer(rebasing: $0[skip...])) }
        }
        try w.close()
        guard reader.status == .completed else { throw Failure.unreadable(url.lastPathComponent) }
        return w.frames
    }

    /// The picture, with `sound` in place of its own. An uncut beginning keeps the picture exactly as it is; otherwise it is encoded again.
    public static func join(_ movie: URL, from: Double, seconds: Double, sound: URL, to: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let picture = AVURLAsset(url: movie, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]), song = AVURLAsset(url: sound, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]), mix = AVMutableComposition()
        guard let v = try await picture.loadTracks(withMediaType: .video).first, let s = try await song.loadTracks(withMediaType: .audio).first,
              let vt = mix.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid), let at = mix.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.export("Its picture can’t be read.") }
        let (range, turn) = try await v.load(.timeRange, .preferredTransform)
        let asked = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), duration: CMTime(seconds: seconds, preferredTimescale: 48_000)).intersection(range)
        guard asked.duration > .zero else { throw Failure.export("There’s no picture in it.") }
        try vt.insertTimeRange(asked, of: v, at: asked.start - CMTime(seconds: from, preferredTimescale: 48_000)); vt.preferredTransform = turn
        let long = try await s.load(.timeRange).duration
        try at.insertTimeRange(CMTimeRange(start: .zero, duration: min(long, CMTime(seconds: seconds, preferredTimescale: 48_000))), of: s, at: .zero)
        let type: AVFileType = to.pathExtension.lowercased() == "mov" ? .mov : .mp4
        let part = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + to.pathExtension); defer { try? FileManager.default.removeItem(at: part) }
        let same = AVAssetExportPresetPassthrough, whole = from == 0 ? await AVAssetExportSession.compatibility(ofExportPreset: same, with: mix, outputFileType: type) : false
        guard let e = AVAssetExportSession(asset: mix, presetName: whole ? same : AVAssetExportPresetHighestQuality) else { throw Failure.export("macOS can’t write this kind of movie.") }
        e.outputURL = part; e.outputFileType = type; e.shouldOptimizeForNetworkUse = true
        let box = Box(e), watch = Task { while !Task.isCancelled { progress(Double(box.e.progress)); try? await Task.sleep(nanoseconds: 100_000_000) } }
        await withTaskCancellationHandler { await e.export() } onCancel: { box.e.cancelExport() }
        watch.cancel()
        guard e.status == .completed else { try Task.checkCancellation(); throw Failure.export(e.error?.localizedDescription ?? "") }
        if FileManager.default.fileExists(atPath: to.path) { _ = try FileManager.default.replaceItemAt(to, withItemAt: part) } else { try FileManager.default.moveItem(at: part, to: to) }
        progress(1)
    }
    private struct Box: @unchecked Sendable { let e: AVAssetExportSession; init(_ e: AVAssetExportSession) { self.e = e } }
}

extension AudioEngine {
    /// The movie, from its first shown picture to its last, with the song as its sound.
    public func exportMovie(_ p: Project, movie url: URL, to: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> LoudnessMeter {
        guard let m = p.movie else { throw MovieFile.Failure.export("This project has no movie.") }
        let sound = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a"); defer { try? FileManager.default.removeItem(at: sound) }
        let loud = try await export(p, from: m.start, to: p.movieEnd + 1, format: .m4a, url: sound) { progress($0 * 0.6) }
        try await MovieFile.join(url, from: m.from, seconds: m.shown, sound: sound, to: to) { progress(0.6 + $0 * 0.4) }
        return loud
    }
}
