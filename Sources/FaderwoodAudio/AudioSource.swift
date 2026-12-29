import AVFoundation
import FaderwoodCore
import FaderwoodDSP

public enum AudioError: LocalizedError {
    case unreadable(String), device(String), plugIn(String), export(String)
    public var errorDescription: String? {
        switch self {
        case .unreadable(let n): "“\(n)” isn’t an audio file Faderwood can read."
        case .device(let m), .plugIn(let m), .export(let m): m
        }
    }
}

/// A 48 kHz WAV mapped into memory. The engine reads it directly; the system pages it in as needed.
public final class AudioSource: @unchecked Sendable {   // immutable after init
    public let raw: OvSource
    public let url: URL
    private let map: UnsafeMutableRawPointer, size: Int
    public var frames: Int { Int(raw.frames) }
    public var channels: Int { Int(raw.channels) }

    public init(_ url: URL) throws {
        let bad = AudioError.unreadable(url.lastPathComponent)
        let fd = open(url.path, O_RDONLY); guard fd >= 0 else { throw bad }
        defer { close(fd) }
        var st = stat(); guard fstat(fd, &st) == 0, st.st_size > 44 else { throw bad }
        size = Int(st.st_size)
        guard let m = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0), m != MAP_FAILED else { throw bad }
        map = m; self.url = url
        let wav = WavInfo(UnsafeRawBufferPointer(start: m, count: size))
        guard let w = wav, w.rate == 48_000, (w.format == 3 && w.bits == 32) || (w.format == 1 && w.bits == 16), (1...2).contains(w.channels),
              w.dataOffset % (w.bits / 8) == 0 else { munmap(m, size); throw bad }
        let base = m.advanced(by: w.dataOffset)
        raw = OvSource(f32: w.bits == 32 ? UnsafePointer(base.assumingMemoryBound(to: Float.self)) : nil,
                       i16: w.bits == 16 ? UnsafePointer(base.assumingMemoryBound(to: Int16.self)) : nil,
                       channels: Int32(w.channels), frames: Int64(w.dataSize / (w.channels * w.bits / 8)))
    }
    deinit { munmap(map, size) }

    /// Loudest sample in each block of `per` frames, for drawing.
    public func peaks(per: Int = 256) -> [Float] {
        let n = frames, c = channels
        return (0..<(n + per - 1) / per).map { b in
            var top: Float = 0
            for i in stride(from: b * per * c, to: min((b + 1) * per, n) * c, by: 1) {
                let x = raw.f32.map { abs($0[i]) } ?? abs(Float(raw.i16[i]) / 32768)
                if x > top { top = x }
            }
            return top
        }
    }
}

public struct WavInfo {
    public var format = 0, channels = 0, rate = 0, bits = 0, dataOffset = 0, dataSize = 0
    public var loop: (Int, Int)?
    public init?(_ b: UnsafeRawBufferPointer) {
        func u32(_ o: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
        func u16(_ o: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: o, as: UInt16.self)) }
        guard b.count >= 12, u32(0) == 0x4646_4952, u32(8) == 0x4556_4157 else { return nil }
        var at = 12
        while at + 8 <= b.count {
            let id = u32(at), len = u32(at + 4), body = at + 8
            if id == 0x2074_6D66, body + 16 <= b.count {
                format = u16(body); channels = u16(body + 2); rate = u32(body + 4); bits = u16(body + 14)
                if format == 0xFFFE, body + 26 <= b.count { format = u16(body + 24) }
            } else if id == 0x6174_6164 {
                dataOffset = body; dataSize = min(len, b.count - body)
            } else if id == 0x6C70_6D73, body + 60 <= b.count, u32(body + 28) > 0 {
                loop = (u32(body + 44), u32(body + 48) + 1)
            }
            at = body + len + (len & 1)
        }
        guard channels > 0, bits > 0, dataOffset > 0 else { return nil }
    }
}

public enum AudioFiles {
    /// Decodes anything macOS can read into a 48 kHz mono or stereo WAV. `sourceRate` overrides the file's own rate; `part` takes only those frames of it.
    @discardableResult
    public static func convert(_ from: URL, to: URL, format: WavWriter.Format = .float32, sourceRate: Double? = nil, part: Range<Int>? = nil) throws -> Int {
        guard let file = try? AVAudioFile(forReading: from), file.length > 0 else { throw AudioError.unreadable(from.lastPathComponent) }
        let part = (part ?? 0..<Int(file.length)).clamped(to: 0..<Int(file.length)); guard !part.isEmpty else { throw AudioError.unreadable(from.lastPathComponent) }
        file.framePosition = AVAudioFramePosition(part.lowerBound)
        let ch = min(file.processingFormat.channelCount, 2)
        guard let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceRate ?? file.processingFormat.sampleRate, channels: ch, interleaved: false),
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: ch, interleaved: true),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let read = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16384),
              let feed = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: 16384),
              let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: 16384) else { throw AudioError.unreadable(from.lastPathComponent) }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.primeMethod = .normal      // no delay: takes must not shift in time
        let expected = Int((Double(part.count) * sampleRate / inFormat.sampleRate).rounded())
        let writer = try WavWriter(to, rate: sampleRate, channels: Int(ch), format: format)
        var failure: Error?
        while true {
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { _, state in
                do {
                    let left = part.upperBound - Int(file.framePosition); if left <= 0 { state.pointee = .endOfStream; return nil }
                    read.frameLength = 0
                    try file.read(into: read, frameCount: min(AVAudioFrameCount(left), read.frameCapacity))
                    if read.frameLength == 0 { state.pointee = .endOfStream; return nil }
                    for c in 0..<Int(ch) { memcpy(feed.floatChannelData![c], read.floatChannelData![c], Int(read.frameLength) * 4) }
                    feed.frameLength = read.frameLength
                    state.pointee = .haveData; return feed
                } catch let e { failure = e; state.pointee = .endOfStream; return nil }
            }
            let n = min(Int(out.frameLength), expected - writer.frames)
            if n > 0 { try writer.write(UnsafeBufferPointer(start: out.floatChannelData![0], count: n * Int(ch))) }
            if status == .error || failure != nil { try? writer.close(); try? FileManager.default.removeItem(at: to); throw AudioError.unreadable(from.lastPathComponent) }
            if status == .endOfStream { break }
        }
        try writer.close()
        return writer.frames
    }
}
