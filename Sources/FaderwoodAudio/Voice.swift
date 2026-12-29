import FaderwoodCore
import FaderwoodDSP
import Foundation

/// The pitch and level of one voice, read every 5 ms, and the notes in it.
public final class VoiceTrack: Sendable {
    public static let hop = Int(OV_VOICE_HOP)
    public let pitch: [Float], notes: [SungNote]      // pitch is 0 where there is none

    public init(_ s: AudioSource) {
        let n = s.frames / Self.hop + 1; var raw = s.raw, p = [Float](repeating: 0, count: n), level = p
        guard ov_voice_track(&raw, &p, &level, Int32(n)) != 0 else { pitch = []; notes = []; return }
        var out = [OvSungNote](repeating: OvSungNote(), count: n / 8 + 1)
        let k = ov_voice_notes(p, level, Int32(n), &out, Int32(out.count)), frames = s.frames
        pitch = p; notes = out.prefix(Int(k)).map { SungNote(start: Int($0.start), end: min(Int($0.end), frames), pitch: (Double($0.pitch) * 1000).rounded() / 1000) }.filter { $0.end > $0.start }
    }
    /// The pitch of a part of a note, for splitting one.
    public func middle(_ from: Int, _ to: Int) -> Double? {
        let a = max(0, from / Self.hop), b = min(pitch.count, (to + Self.hop - 1) / Self.hop); guard b > a else { return nil }
        let m = ov_voice_middle(pitch, Int32(a), Int32(b)); return m > 0 ? (Double(m) * 1000).rounded() / 1000 : nil
    }
    /// How far each reading is moved by these notes, in semitones.
    public func shifts(_ notes: [SungNote]) -> [Float] {
        var out = [Float](repeating: 0, count: pitch.count); let n = notes.map(OvSungNote.init)
        ov_voice_shifts(pitch, Int32(pitch.count), n, Int32(n.count), &out); return out
    }
}
private extension OvSungNote {
    init(_ n: SungNote) { self.init(start: Int64(n.start), end: Int64(n.end), pitch: Float(n.pitch), shift: Float(n.shift), steady: Float(n.steady)) }
}

extension Stretcher {
    /// Makes one processed version: first the notes, then the pitch and length of the whole clip.
    static func prepare(_ k: StretchKey, from s: AudioSource, voice: VoiceTrack?, in folder: URL, to: URL) throws {
        guard !k.tuning.isEmpty else { return try render(s, ratio: k.ratio, cents: Double(k.cents), to: to) }
        let plain = k.onlyTuned, tuned = location(plain, of: s.url, in: folder)
        if (try? AudioSource(tuned)) == nil { try retune(s, voice ?? VoiceTrack(s), k.tuning, to: tuned) }
        try Task.checkCancellation()
        if k != plain { try render(try AudioSource(tuned), ratio: k.ratio, cents: Double(k.cents), to: to) }
    }
    static func retune(_ s: AudioSource, _ voice: VoiceTrack, _ notes: [SungNote], to url: URL) throws {
        let failed = AudioError.unreadable(s.url.lastPathComponent), n = notes.map(OvSungNote.init), size = s.frames * s.channels
        guard !voice.pitch.isEmpty else { throw failed }
        let out = UnsafeMutableBufferPointer<Float>.allocate(capacity: size); defer { out.deallocate() }
        var raw = s.raw; guard ov_voice_retune(&raw, voice.pitch, Int32(voice.pitch.count), n, Int32(n.count), out.baseAddress!) != 0 else { throw failed }
        try Task.checkCancellation()
        let part = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".part"); var done = false; defer { if !done { try? FileManager.default.removeItem(at: part) } }
        let w = try WavWriter(part, rate: sampleRate, channels: s.channels); try w.write(UnsafeBufferPointer(out)); try w.close()
        try? FileManager.default.removeItem(at: url); try FileManager.default.moveItem(at: part, to: url); done = true
    }
}
