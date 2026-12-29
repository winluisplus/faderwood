import AVFoundation
import CryptoKit
import FaderwoodCore

/// One processed version of a recording. The original file is never changed.
struct StretchKey: Hashable, Sendable {
    let file: String, cents: Int, stretch: Int          // stretch in ten-millionths, so rounding never causes a second version
    var tuning: [SungNote] = []                         // only the notes that were changed
    init(_ a: AudioContent) { file = a.file; cents = a.transpose * 100 + a.cents; stretch = Int((a.stretch * 1e7).rounded()); tuning = a.tuning.filter(\.isChanged) }
    /// The same recording with its notes moved and nothing else.
    var onlyTuned: StretchKey { var a = AudioContent(file: file); a.tuning = tuning; return StretchKey(a) }
    var ratio: Double { Double(stretch) / 1e7 }
}

enum Stretcher {
    /// Where the processed version of this exact file is kept. Moving or copying a project keeps its versions valid.
    static func location(_ k: StretchKey, of original: URL, in folder: URL) -> URL {
        let a = try? FileManager.default.attributesOfItem(atPath: original.path)
        let id = "2|\(k.file)|\(a?[.size] ?? 0)|\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(k.cents)|\(k.stretch)" + (k.tuning.isEmpty ? "" : "|v1|" + k.tuning.map { "\($0.start),\($0.end),\($0.pitch),\($0.shift),\($0.steady)" }.joined(separator: ";"))
        return folder.appendingPathComponent(SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined() + ".wav")
    }

    /// Writes `source` played `ratio` times as long and `cents` higher.
    ///
    /// Apple's processor moves through its input in whole samples for every 256 it puts out, so most ratios drift, by up to
    /// a sixth of a second a minute. We ask only for ratios it can keep, and make up the difference (under 1%) by resampling,
    /// with the pitch corrected to match.
    static func render(_ source: AudioSource, ratio: Double, cents: Double, to url: URL) throws {
        let failed = AudioError.unreadable(source.url.lastPathComponent)
        func plan(_ extra: Double) -> (kept: Double, trim: Double, pitch: Double) {
            let kept = 256 / max(8, (256 / (ratio * extra)).rounded()), trim = kept / ratio; return (kept, trim, cents - 1200 * log2(trim))
        }
        var chosen = plan(1)
        if abs(chosen.pitch) > 2400 { chosen = plan(pow(2, (cents - min(max(cents, -2300), 2300)) / 1200)) }     // it stops at two octaves; resampling carries the rest
        let (kept, trim, shift) = chosen, ch = source.channels
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(ch), interleaved: false),
              let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate * trim, channels: AVAudioChannelCount(ch), interleaved: false),
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(ch), interleaved: true),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096), let feed = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: 4096),
              let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 16384) else { throw failed }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue; converter.primeMethod = .normal

        let engine = AVAudioEngine(), pitch = AVAudioUnitTimePitch(), raw = source.raw, total = source.frames
        var at = 0
        let reader = AVAudioSourceNode(format: format) { _, _, frames, list in
            let b = UnsafeMutableAudioBufferListPointer(list), n = max(0, min(Int(frames), total - at))
            for c in 0..<b.count {
                guard let p = b[c].mData?.assumingMemoryBound(to: Float.self) else { continue }
                if let f = raw.f32 { for i in 0..<n { p[i] = f[(at + i) * ch + min(c, ch - 1)] } } else if let s = raw.i16 { for i in 0..<n { p[i] = Float(s[(at + i) * ch + min(c, ch - 1)]) / 32768 } }
                for i in n..<Int(frames) { p[i] = 0 }
            }
            at += Int(frames); return noErr
        }
        pitch.rate = Float(1 / kept); pitch.pitch = Float(shift)
        engine.attach(reader); engine.attach(pitch)
        engine.connect(reader, to: pitch, format: format); engine.connect(pitch, to: engine.outputNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start(); defer { engine.stop() }

        let part = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".part")
        var done = false; defer { if !done { try? FileManager.default.removeItem(at: part) } }
        let expected = max(1, Int((Double(total) * ratio).rounded())), writer = try WavWriter(part, rate: sampleRate, channels: ch)
        var broken = false
        while writer.frames < expected {
            try Task.checkCancellation()
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { _, state in
                guard (try? engine.renderOffline(4096, to: block)) == .success else { broken = true; state.pointee = .endOfStream; return nil }
                for c in 0..<ch { memcpy(feed.floatChannelData![c], block.floatChannelData![c], Int(block.frameLength) * 4) }
                feed.frameLength = block.frameLength; state.pointee = .haveData; return feed
            }
            guard !broken, status != .error, out.frameLength > 0 else { throw failed }
            try writer.write(UnsafeBufferPointer(start: out.floatChannelData![0], count: min(Int(out.frameLength), expected - writer.frames) * ch))
        }
        try writer.close()
        try? FileManager.default.removeItem(at: url); try FileManager.default.moveItem(at: part, to: url); done = true
    }

    /// Processed versions can always be made again, so only the most recently used ones are kept.
    static func tidy(_ folder: URL, limit: Int = 2_000_000_000) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []).compactMap { u in
            (try? u.resourceValues(forKeys: keys)).map { (u, $0.contentModificationDate ?? .distantPast, $0.fileSize ?? 0) } }
        var sum = 0
        for (u, date, size) in files.sorted(by: { $0.1 > $1.1 }) {
            sum += size
            if sum > limit && u.pathExtension == "wav" || u.pathExtension == "part" && date < Date().addingTimeInterval(-3600) { try? FileManager.default.removeItem(at: u) }
        }
    }
}
