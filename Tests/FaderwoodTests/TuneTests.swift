import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// A made-up singer whose notes are known exactly: harmonics shaped by the resonances of an “ah”, with glides, vibrato and breath.
enum Singer {
    static let melody: [(Double, Double, Double)] = [(0.2, 0.8, 57.2), (0.8, 1.3, 59), (1.3, 1.6, 60.3), (1.6, 2.6, 64.3), (2.8, 3.4, 63.8), (3.4, 4.4, 52), (4.4, 5.4, 69.6), (5.5, 6.5, 76)]
    static func ah(_ f: Double) -> Double { var s = 0.002; for (c, w, a) in [(700.0, 90.0, 1.0), (1_150, 110, 0.6), (2_800, 160, 0.25), (3_500, 220, 0.15)] { let q = (f - c) / w; s += a / (1 + q * q) }; return s }
    static func sing(_ notes: [(Double, Double, Double)], seconds: Double, vibrato: Double = 0.5, breath: Double = 0.0008) -> [Float] {
        let n = Int(seconds * 48_000); var out = [Float](repeating: 0, count: n), phase = 0.0, pitch = 0.0, level = 0.0, seed: UInt32 = 1
        var harmonics: [Double] = [], refresh = 0
        for i in 0..<n {
            let t = Double(i) / 48_000, note = notes.first { t >= $0.0 && t < $0.1 }
            if let note { let aim = note.2 + (note.1 - note.0 > 0.55 ? vibrato * sin(2 * .pi * 5.5 * (t - note.0)) : 0); pitch = level < 0.001 ? aim : pitch + (aim - pitch) * 0.002 }
            level += ((note == nil ? 0 : 1) - level) * 0.002; let f = 440 * pow(2, (pitch - 69) / 12); phase += 2 * .pi * f / 48_000
            if i >= refresh { refresh = i + 48; harmonics = (1...max(1, Int(9_000 / max(f, 60)))).map { ah(Double($0) * f) / Double($0).squareRoot() } }
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            var v = 0.0; if level > 0.0005 { for (h, a) in harmonics.enumerated() { let k = Double(h + 1); v += a * sin(k * phase + k * k * 0.1) } }
            out[i] = Float(0.12 * level * v + breath * (Double(seed) / 2_147_483_648 - 1))
        }
        return out
    }
}

@MainActor final class TuneTests: XCTestCase {
    private static let sung = Singer.sing(Singer.melody, seconds: 7)
    private func source(_ rig: Rig, _ x: [Float], _ name: String = "v.wav", channels: Int = 1) throws -> AudioSource {
        let u = rig.folder.appendingPathComponent(name), w = try WavWriter(u, rate: 48_000, channels: channels)
        try (channels == 1 ? x : x.flatMap { [$0, $0 * 0.5] }).withUnsafeBufferPointer { try w.write($0) }; try w.close(); return try AudioSource(u)
    }
    private func retuned(_ rig: Rig, _ s: AudioSource, _ v: VoiceTrack, _ n: [SungNote]) throws -> AudioSource { let u = rig.folder.appendingPathComponent(UUID().uuidString + ".wav"); try Stretcher.retune(s, v, n, to: u); return try AudioSource(u) }
    private func samples(_ s: AudioSource) -> [Float] { Array(UnsafeBufferPointer(start: s.raw.f32, count: s.frames * s.channels)) }
    /// Strength of one frequency over a stretch of sound.
    private func tone(_ x: ArraySlice<Float>, _ f: Double) -> Double { var a = 0.0, b = 0.0, w = 0.0; let n = Double(x.count); for (i, v) in x.enumerated() { let h = 0.5 - 0.5 * cos(2 * .pi * Double(i) / n), p = 2 * .pi * f * Double(i) / 48_000; a += h * Double(v) * cos(p); b += h * Double(v) * sin(p); w += h }; return 2 * (a * a + b * b).squareRoot() / w }

    func testFindsTheNotesThatWereSung() throws {
        let rig = Rig(), v = VoiceTrack(try source(rig, Self.sung)); XCTAssertEqual(v.notes.count, Singer.melody.count, "\(v.notes)")
        for (n, m) in zip(v.notes, Singer.melody) {
            XCTAssertEqual(n.pitch, m.2, accuracy: 0.08); XCTAssertEqual(Double(n.start) / 48_000, m.0, accuracy: 0.07); XCTAssertEqual(Double(n.end) / 48_000, m.1, accuracy: 0.09)
        }
        // The same note sung twice, with the voice dropping in between.
        let twice = VoiceTrack(try source(rig, Singer.sing([(0.2, 0.7, 60), (0.73, 1.2, 60)], seconds: 1.5), "twice.wav")); XCTAssertEqual(twice.notes.count, 2, "\(twice.notes)")
        // Nothing to find in silence, noise, or a file shorter than a note.
        var seed: UInt32 = 7; let noise = (0..<96_000).map { _ -> Float in seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return Float(Double(seed) / 4_294_967_296 - 0.5) * 0.3 }
        for (k, x) in [[Float](repeating: 0, count: 48_000), noise, Array(Self.sung[20_000..<20_300]), [0.1]].enumerated() { XCTAssertEqual(VoiceTrack(try source(rig, x, "none\(k).wav")).notes, [], "\(k)") }
    }
    func testNotesLandWhereTheyArePut() throws {
        let rig = Rig(), s = try source(rig, Self.sung), v = VoiceTrack(s)
        for (k, moves) in [[0.8, 0, -0.3, -0.3, 1.2, 0, -0.6, 2], [3, -3, 5, -4, 7, 4, -7, -12], [12, 12, 0, 0, -5, 5, 0, 0]].enumerated() {
            var n = v.notes; for i in n.indices { n[i].shift = moves[i] }
            let out = try retuned(rig, s, v, n), w = VoiceTrack(out); XCTAssertEqual(out.frames, s.frames)
            for i in n.indices { let mid = (n[i].start + n[i].end) / 2, h = (n[i].end - n[i].start) / 4; XCTAssertEqual(try XCTUnwrap(w.middle(mid - h, mid + h)), try XCTUnwrap(v.middle(mid - h, mid + h)) + moves[i], accuracy: 0.05, "case \(k) note \(i)") }
        }
        // Held steady, the vibrato is gone and the pitch is the one shown.
        var n = v.notes; n[3].steady = 1; n[3].shift = -0.3; let w = VoiceTrack(try retuned(rig, s, v, n))
        func wobble(_ t: VoiceTrack, _ i: Int) -> Double { let p = t.pitch[(n[i].start / 240 + 12)..<(n[i].end / 240 - 12)]; return Double(p.max()! - p.min()!) }
        XCTAssertGreaterThan(wobble(v, 3), 0.6); XCTAssertLessThan(wobble(w, 3), 0.12); XCTAssertGreaterThan(wobble(w, 5), 0.6, "other notes keep theirs")
    }
    /// The resonances that make a voice sound like that person stay where they are, and what is left between the harmonics is quiet.
    func testTheVoiceKeepsItsCharacter() throws {
        let rig = Rig(), x = Singer.sing([(0.1, 2.9, 57)], seconds: 3, vibrato: 0, breath: 0), s = try source(rig, x), v = VoiceTrack(s); XCTAssertEqual(v.notes.count, 1)
        for shift in [4.0, -4, 7] {
            var n = v.notes; n[0].shift = shift; let y = samples(try retuned(rig, s, v, n))[48_000..<96_000], f = 220 * pow(2, shift / 12)
            // Compared with a singer really singing the new note.
            let want = Singer.sing([(0.1, 2.9, 57 + shift)], seconds: 3, vibrato: 0, breath: 0)[48_000..<96_000]
            var worst = 0.0, off = 0.0; let level = (1...12).map { tone(y, f * Double($0)) }, real = (1...12).map { tone(want, f * Double($0)) }, scale = level.reduce(0, +) / real.reduce(0, +)
            for h in 0..<12 where real[h] > real.max()! * 0.05 { off = max(off, abs(20 * log10(level[h] / scale / real[h]))) }
            for h in 1...10 { worst = max(worst, tone(y, f * (Double(h) + 0.5))) }
            print("LOAD shift \(shift): harmonics within \(String(format: "%.1f", off)) dB of the real thing, between them \(String(format: "%.0f", 20 * log10(worst / level.max()!))) dB")
            XCTAssertLessThan(off, 8); XCTAssertLessThan(20 * log10(worst / level.max()!), -40)
        }
    }
    func testWhatIsNotMovedStaysTheSame() throws {
        let rig = Rig(), s = try source(rig, Self.sung, channels: 2), v = VoiceTrack(s); var n = v.notes; n[4].shift = 2
        let a = samples(s), b = samples(try retuned(rig, s, v, n)); XCTAssertEqual(a.count, b.count)
        XCTAssertEqual(Array(a[0..<Int(2.7 * 96_000)]), Array(b[0..<Int(2.7 * 96_000)]), "sample for sample"); XCTAssertEqual(Array(a[Int(5.47 * 96_000)...]), Array(b[Int(5.47 * 96_000)...]))
        for i in stride(from: 0, to: b.count, by: 2) where abs(b[i] * 0.5 - b[i + 1]) > 1e-5 { return XCTFail("left and right stay together, \(i)") }
        // No clicks where the moved part begins and ends.
        func jump(_ x: [Float]) -> Float { stride(from: 2, to: x.count, by: 2).map { abs(x[$0] - x[$0 - 2]) }.max()! }; XCTAssertLessThan(jump(b), jump(a) * 1.5)
    }

    func testEditsAreSavedAndLimited() throws {
        var p = Rig.dry(); let t = p.addTrack(.audio), c = Clip(name: "v", start: 0, length: 9_600, content: .audio(AudioContent(file: "v.wav"))); p.withChannel(t) { $0.clips = [c] }
        func audio() -> AudioContent { if case .audio(let a) = p.clip(c.id)!.content { return a }; fatalError() }
        let found = [SungNote(start: 0, end: 10_000, pitch: 60.4), SungNote(start: 10_000, end: 20_000, pitch: 62.9)]
        XCTAssertEqual(p.neededFormat, 1); p.editTuning(c.id, found: found) { $0[0].shift = 30; $0[1].steady = 4 }
        XCTAssertEqual(audio().tuning.map(\.shift), [12, 0]); XCTAssertEqual(audio().tuning[1].steady, 1); XCTAssertTrue(audio().isProcessed); XCTAssertEqual(p.neededFormat, 4)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)), p)
        var both = p; both.splitClips([c.id], at: 4_800); XCTAssertEqual(both.tracks[0].clips.count, 2); for k in both.tracks[0].clips { if case .audio(let a) = k.content { XCTAssertEqual(a.tuning, audio().tuning, "both halves keep their notes") } }
        p.editTuning(c.id, found: found) { $0[0].shift = 0; $0[1].steady = 0 }; XCTAssertEqual(audio().tuning, [], "back to the start leaves nothing behind"); XCTAssertEqual(p.neededFormat, 1)
        // A damaged file can't put notes on top of each other.
        XCTAssertEqual(AudioContent.tidied([SungNote(start: 50, end: 90, pitch: 60), SungNote(start: 0, end: 60, pitch: 60), SungNote(start: 5, end: 9, pitch: .nan), SungNote(start: 70, end: 80, pitch: 60)]).map { [$0.start, $0.end] }, [[0, 60], [60, 90]])
        XCTAssertEqual(Scale.nearest(61.4, in: nil), 61); XCTAssertEqual(Scale.nearest(61.4, in: Scale(root: 0, minor: false)), 62); XCTAssertEqual(Scale.nearest(63.6, in: Scale(root: 0, minor: true)), 63); XCTAssertEqual(Scale.nearest(-0.6, in: Scale(root: 11, minor: false)), -1)
    }
    /// Through the engine: tuned, then stretched and transposed as a clip, and exported.
    func testTunedClipsPlayStretchAndExport() async throws {
        let rig = Rig(), s = try source(rig, Self.sung); var p = Rig.dry(); let t = p.addTrack(.audio); var a = AudioContent(file: "v.wav"); a.transpose = 2; a.stretch = 1.5
        let v = VoiceTrack(s); a.tuning = v.notes; for i in a.tuning.indices { a.tuning[i].shift = (a.tuning[i].pitch.rounded() - a.tuning[i].pitch) }
        p.withChannel(t) { $0.clips = [Clip(name: "v", start: 0, length: 20_000, content: .audio(a))] }
        rig.engine.update(p); XCTAssertTrue(rig.engine.isPreparing(a)); let u = rig.folder.appendingPathComponent("out.wav"); try await rig.engine.export(p, from: 0, to: 20_160, format: .wav24, url: u) { _ in }
        let flat = rig.folder.appendingPathComponent("flat.wav"); _ = try AudioFiles.convert(u, to: flat); let w = VoiceTrack(try AudioSource(flat))
        for n in v.notes { let mid = (n.start + n.end) / 2, h = (n.end - n.start) / 4; XCTAssertEqual(try XCTUnwrap(w.middle((mid - h) * 3 / 2, (mid + h) * 3 / 2)), try XCTUnwrap(v.middle(mid - h, mid + h)) + n.pitch.rounded() - n.pitch + 2, accuracy: 0.06) }
        // A second key with the same notes doesn't confuse the two versions.
        var plain = a; plain.transpose = 0; plain.stretch = 1; XCTAssertNotEqual(StretchKey(plain), StretchKey(a)); XCTAssertEqual(StretchKey(a).onlyTuned, StretchKey(plain)); a.tuning[0].shift += 0.5; XCTAssertNotEqual(StretchKey(a).onlyTuned, StretchKey(plain))
        XCTAssertNil(rig.engine.voice("v.wav")); try await until("the notes") { rig.engine.voice("v.wav") != nil }; XCTAssertEqual(rig.engine.voice("v.wav")!.notes, v.notes)
    }
}
