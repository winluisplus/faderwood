import XCTest
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class StretchTests: XCTestCase {
    /// Middle of a short tone, found by its energy.
    private nonisolated static func centre(_ x: UnsafeBufferPointer<Float>, near c: Double, within h: Int = 14_000) -> Double {
        var a = 0.0, b = 0.0; for i in max(0, Int(c) - h)..<min(x.count, Int(c) + h) { let e = Double(x[i] * x[i]); a += e * Double(i); b += e }; return b > 0 ? a / b : .nan
    }
    private func together(_ cases: [(Double, Double)], _ check: @escaping @Sendable (Double, Double) throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { g in for (r, c) in cases { g.addTask { try check(r, c) } }; try await g.waitForAll() }
    }
    private nonisolated static func process(_ source: AudioSource, _ folder: URL, _ ratio: Double, _ cents: Double) throws -> AudioSource {
        let to = folder.appendingPathComponent(UUID().uuidString + ".wav")
        try Stretcher.render(source, ratio: ratio, cents: cents, to: to); return try AudioSource(to)
    }

    func testStretchedAudioNeverDriftsOffTheBeat() async throws {
        let rig = Rig(), at = [24_000, 480_000, 960_000, 1_410_000]
        rig.file("t.wav", frames: 1_440_000) { i in
            guard let c = at.first(where: { abs(i - $0) < 2_400 }) else { return 0 }
            return (0.5 + 0.5 * cosf(.pi * Float(i - c) / 2_400)) * sinf(Float(i - c) * 2 * .pi * 440 / 48_000) * 0.5
        }
        let source = try AudioSource(rig.folder.appendingPathComponent("t.wav")), folder = rig.folder
        try await together([(0.923, 0.0), (1.5, 0), (120.0 / 130, 300), (1.0317, 0), (0.61, -500), (1.777, 1200), (3.3, 0), (1, 700), (1.0004, 0)]) { ratio, cents in
            let s = try Self.process(source, folder, ratio, cents); XCTAssertEqual(s.frames, Int((1_440_000 * ratio).rounded()))
            let x = UnsafeBufferPointer(start: s.raw.f32, count: s.frames)
            for c in at { XCTAssertEqual(Self.centre(x, near: Double(c) * ratio), Double(c) * ratio, accuracy: 48, "×\(ratio) \(cents) cents: within a millisecond") }
        }
    }
    func testPitchIsExactAndClean() async throws {
        let rig = Rig(); rig.file("s.wav", frames: 480_000) { sinf(Float($0) * 2 * .pi * 440 / 48_000) * 0.5 }
        let source = try AudioSource(rig.folder.appendingPathComponent("s.wav")), folder = rig.folder
        try await together([(0.923, 0.0), (1.37, 0), (1, 700), (1, -1200), (1.5, 350), (1, -2400), (2, -2450), (1.1, 2450), (1, 2400)]) { ratio, cents in
            let s = try Self.process(source, folder, ratio, cents), wanted: Double = 440 * pow(2, cents / 1200)
            let x: [Float] = Array(UnsafeBufferPointer(start: s.raw.f32! + 48_000, count: 192_000))
            XCTAssertEqual(1200 * log2(x.pitch / wanted), 0, accuracy: 0.5, "×\(ratio) \(cents)")
            let left = Self.leftover(x, wanted), level: Double = 20 * log10(Double(x.peak) / 0.5)
            print("LOAD ×\(ratio) \(cents) cents: other sound \(Int(left)) dB, level \(String(format: "%.1f", level)) dB"); XCTAssertLessThan(left, abs(cents) <= 1200 ? -55 : -30, "Apple’s processor is rougher beyond an octave")
        }
    }
    /// Everything except the wanted tone, compared with the whole, in dB.
    private nonisolated static func leftover(_ x: [Float], _ hz: Double) -> Double {
        var a = 0.0, b = 0.0, all = 0.0; let n = Double(x.count), step = 2 * Double.pi * hz / 48_000
        for i in x.indices { let v = Double(x[i]), w = step * Double(i); a += v * cos(w); b += v * sin(w); all += v * v }
        a *= 2 / n; b *= 2 / n; all /= n
        return 10 * log10(max(all - (a * a + b * b) / 2, 1e-12) / all)
    }
    func testClipsPlayAndExportProcessedAudio() async throws {
        let rig = Rig(); rig.file("s.wav", frames: 96_000) { sinf(Float($0) * 2 * .pi * 440 / 48_000) * 0.5 }
        var p = Rig.dry(); let t = p.addTrack(.audio); var a = AudioContent(file: "s.wav"); a.transpose = 12
        p.withChannel(t) { $0.clips = [Clip(name: "a", start: 960, length: 1920, content: .audio(a))] }; let id = p.tracks[0].clips[0].id
        p.stretchClip(id, to: 1.5)
        rig.engine.update(p); XCTAssertTrue(rig.engine.isPreparing(content(p))); try await rig.engine.finishPreparing(p); XCTAssertFalse(rig.engine.isPreparing(content(p)))
        rig.engine.play(from: 0); let out = rig.render(200_000).l
        XCTAssertEqual(Double(out.onset(0.01)!), 24_000, accuracy: 100); XCTAssertEqual(Array(out[60_000..<120_000]).pitch, 880, accuracy: 1)
        XCTAssertGreaterThan(Array(out[90_000..<94_000]).peak, 0.3, "plays for its whole new length"); XCTAssertLessThan(Array(out[96_100...]).peak, 0.001)
        rig.engine.stop(); _ = rig.render(4_800)
        // An export asked for straight after a change waits for the new pitch.
        a.transpose = -12; p.withClip(id) { $0.content = .audio(a); $0.length = 1920 }
        let u = rig.folder.appendingPathComponent("out.wav"); try await rig.engine.export(p, from: 0, to: 3840, format: .wav16, url: u) { _ in }; rig.engine.shutDown()
        let s = try AudioSource(u); XCTAssertEqual((40_000..<64_000).map { Float(s.raw.i16![$0 * 2]) }.pitch, 220, accuracy: 1)
    }
    func testChangingYourMindAndReopening() async throws {
        let rig = Rig(); rig.file("s.wav", frames: 960_000) { sinf(Float($0) * 0.05) * 0.5 }
        var p = Rig.dry(); let t = p.addTrack(.audio); p.withChannel(t) { $0.clips = [Clip(name: "a", start: 0, length: 1920, content: .audio(AudioContent(file: "s.wav")))] }
        let id = p.tracks[0].clips[0].id
        for k in 1...12 { p.withClip(id) { var a = AudioContent(file: "s.wav"); a.transpose = k; $0.content = .audio(a) }; rig.engine.update(p); try await Task.sleep(nanoseconds: 40_000_000) }
        rig.engine.play(from: 0); XCTAssertGreaterThan(rig.render(4_800).l.peak, 0.3, "the clip stays audible while a new pitch is prepared"); rig.engine.stop()
        try await rig.engine.finishPreparing(p)
        let cache = rig.folder.appendingPathComponent("Stretched"), made = try FileManager.default.contentsOfDirectory(atPath: cache.path); XCTAssertEqual(made.count, 1, "steps on the way are not processed")
        let again = AudioEngine(library: SoundLibrary(root: rig.folder.appendingPathComponent("Library"))); again.open(audioFolder: rig.folder); again.update(p); XCTAssertFalse(again.isPreparing(content(p)), "ready at once from the last session")
        Stretcher.tidy(cache, limit: 10); XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty)
        p.withClip(id) { $0.content = .audio({ var a = AudioContent(file: "gone.wav"); a.transpose = 3; return a }()) }; rig.engine.update(p); XCTAssertFalse(rig.engine.isPreparing(content(p))); XCTAssertTrue(rig.engine.missingFiles.contains("gone.wav"))
    }
    private func content(_ p: Project) -> AudioContent { if case .audio(let a) = p.tracks[0].clips[0].content { return a }; fatalError() }
}
