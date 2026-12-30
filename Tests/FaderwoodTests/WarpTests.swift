import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// Stretching parts of a clip separately.
@MainActor final class WarpTests: XCTestCase {
    private func content(_ c: Clip?) -> AudioContent { if case .audio(let a)? = c?.content { return a }; XCTFail("no audio"); return AudioContent(file: "") }
    private func hits(_ x: [Float], _ level: Float, apart: Int = 6_000) -> [Int] { var out: [Int] = []; for (i, v) in x.enumerated() where abs(v) > level && (out.last.map { i - $0 > apart } ?? true) { out.append(i) }; return out }
    private func near(_ a: [Int], _ b: [Int], _ within: Int, _ why: String, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, "\(why) \(a) \(b)", line: line); for (x, y) in zip(a, b) { XCTAssertLessThanOrEqual(abs(x - y), within, "\(why) \(x) \(y)", line: line) }
    }
    /// A clip of 4 seconds that starts a beat in, `offset` frames into its file. At 120 BPM a tick is 25 samples.
    private func song(offset: Int = 0, follows: Bool = false) -> (Project, UUID) {
        var p = Rig.dry(); let t = p.addTrack(.audio); var a = AudioContent(file: "b.wav", offset: offset); a.followsTempo = follows
        let c = Clip(name: "b", start: 960, length: 7_680, content: .audio(a)); p.withChannel(t) { $0.clips = [c] }; return (p, c.id)
    }
    private func ready(_ rig: Rig, _ p: Project) async throws { rig.engine.stop(); _ = rig.render(9_600); rig.engine.update(p); try await rig.engine.finishPreparing(p); rig.engine.update(p); rig.engine.play(from: 0) }

    func testPointsMoveOnlyWhatIsBesideThem() {
        var (p, id) = song(offset: 10_000); let was = p
        p.addWarp(id, frame: 58_000); XCTAssertFalse(content(p.clip(id)).isWarped); XCTAssertFalse(content(p.clip(id)).isProcessed, "a pin alone changes no sound"); XCTAssertEqual(p.warpPoints(p.clip(id)!).map(\.frame), [58_000])
        p.addWarp(id, frame: 106_000); p.moveWarp(id, frame: 58_000, to: 70_000); let a = content(p.clip(id))
        XCTAssertEqual(a.warp.map(\.frame), [10_000, 58_000, 106_000, 202_000]); XCTAssertEqual(a.warp.map(\.at), [10_000, 70_000, 106_000, 202_000])
        XCTAssertEqual(a.warped(34_000), 40_000); XCTAssertEqual(a.warped(82_000), 88_000); XCTAssertEqual(a.warped(500), 500); XCTAssertEqual(a.warped(300_000), 300_000)
        for f in stride(from: 0.0, to: 300_000, by: 777) { XCTAssertEqual(a.unwarped(a.warped(f)), f, accuracy: 1e-6) }
        XCTAssertEqual(a.warpRatio(after: 0), 1.25); XCTAssertEqual(a.warpRatio(after: 1), 0.75); XCTAssertEqual(p.clip(id)!.length, 7_680, "the clip stays where it is")
        XCTAssertEqual(a.soundingWarp.map(\.frame), [10_000, 58_000, 106_000])
        p.moveWarp(id, frame: 58_000, to: 900_000); XCTAssertEqual(content(p.clip(id)).warp[1].at, 94_000, "no part shorter than a quarter"); p.moveWarp(id, frame: 58_000, to: 0); XCTAssertEqual(content(p.clip(id)).warp[1].at, 22_000)
        p.removeWarp(id, frame: 58_000); XCTAssertFalse(content(p.clip(id)).isWarped); p.straighten(id); XCTAssertEqual(p, was)
    }
    /// Whatever is done to a clip, each moment of the recording that is still there is heard at the same time.
    func testEditingKeepsTheTiming() {
        var (p, id) = song(offset: 10_000); p.addWarp(id, frame: 106_000); p.moveWarp(id, frame: 58_000, to: 70_000); let from = p
        func heard(_ p: Project, _ s: Double) -> Double? { for c in p.tracks[0].clips { for k in p.audioPieces(c) where Double(k.start) <= s && s < Double(k.start + k.length) { return k.recorded(at: s) } }; return nil }
        func same(_ q: Project, _ r: ClosedRange<Double>, _ why: String, line: UInt = #line) { for s in stride(from: r.lowerBound, through: r.upperBound, by: 1_999) { XCTAssertEqual(heard(q, s) ?? -1, heard(from, s)!, accuracy: 45, "\(why) \(s)", line: line) } }
        var q = p; q.trimClip(id, start: 2_000); same(q, 50_100...215_000, "trimmed"); q.trimClip(id, start: 960); same(q, 24_100...215_000, "and opened again")
        q = p; q.trimClip(id, end: 4_000); same(q, 24_100...99_000, "end"); q.trimClip(id, end: 90_000, audioFrames: 250_000); XCTAssertEqual(q.duration(q.clip(id)!), 240_000, accuracy: 30, "as far as the file goes")
        q = p; q.splitClips([id], at: 2_500); q.splitClips([id], at: 1_500); XCTAssertEqual(q.tracks[0].clips.count, 3); same(q, 24_100...215_000, "split")
        // A point in one half leaves the other as it was, and nothing at the cut moves.
        let half = q.tracks[0].clips.max { $0.start < $1.start }!; q.moveWarp(half.id, frame: 140_000, to: content(half).warped(140_000) + 9_000); same(q, 24_100...62_000, "the other half"); XCTAssertEqual(heard(q, 62_600)!, heard(from, 62_600)!, accuracy: 60)
        q.straighten(half.id); XCTAssertEqual(heard(q, 62_510)!, heard(from, 62_510)!, accuracy: 60, "starts with the same sound")
        q = p; q.stretchClip(id, to: 1.5); XCTAssertEqual(heard(q, 24_000 + 60_000 * 1.5)!, 58_000, accuracy: 30); q.moveClips([id], by: 960); XCTAssertEqual(heard(q, 48_000 + 60_000 * 1.5)!, 58_000, accuracy: 30)
        q = p; q.loopClip(id, to: 960 + 7_680 * 3); for n in 0..<3 { XCTAssertEqual(heard(q, 24_000 + 60_000 + Double(n) * 192_000)!, 58_000, accuracy: 30, "every time round") }
        q.moveWarp(id, frame: 106_000, to: 120_000); XCTAssertEqual(heard(q, 24_000 + 110_000 + 192_000)!, 106_000, accuracy: 30); q.straighten(id); XCTAssertEqual(q.clip(id)!.loopLength, 7_680)
    }
    func testPartsLandWhereTheyShould() async throws {
        let rig = Rig(), at = [24_000, 48_000, 72_000, 96_000, 120_000, 144_000, 216_000]
        rig.file("t.wav", frames: 240_000) { i in
            guard let c = at.first(where: { i >= $0 && i < $0 + 4_800 }) else { return 0 }
            return (0.5 - 0.5 * cosf(2 * .pi * Float(i - c) / 4_800)) * sinf(Float(i) * 2 * .pi * 440 / 48_000) * 0.5
        }
        let s = try AudioSource(rig.folder.appendingPathComponent("t.wav")), folder = rig.folder
        let warp = [WarpPoint(frame: 24_000, at: 24_000), WarpPoint(frame: 48_000, at: 60_000), WarpPoint(frame: 96_000, at: 90_000), WarpPoint(frame: 144_000, at: 144_000)]
        try await withThrowingTaskGroup(of: Void.self) { g in
            for (ratio, cents) in [(1.0, 0.0), (1.3, 0), (0.77, 400), (3.1, 0), (1, 2_450)] { g.addTask {
                var a = AudioContent(file: ""); a.warp = warp; let u = folder.appendingPathComponent(UUID().uuidString + ".wav")
                try Stretcher.render(s, warp: warp, ratio: ratio, cents: cents, to: u); let o = try AudioSource(u), x = UnsafeBufferPointer(start: o.raw.f32!, count: o.frames)
                XCTAssertEqual(o.frames, Int((240_000 * ratio).rounded()))
                for c in at {
                    let want = a.warped(Double(c + 2_400)) * ratio, h = 8_000 * max(ratio, 1); var m = 0.0, e = 0.0
                    for i in max(0, Int(want - h))..<min(x.count, Int(want + h)) { let v = Double(x[i] * x[i]); m += v * Double(i); e += v }
                    XCTAssertEqual(m / e, want, accuracy: 48, "×\(ratio) \(cents) cents, \(c): within a millisecond")
                }
            } }
            try await g.waitForAll()
        }
    }
    func testUntouchedPartsAreTheRecordingItself() async throws {
        let rig = Rig(); var seed: UInt32 = 7; let noise = (0..<240_000).map { _ -> Float in seed = seed &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.5 }
        rig.file("n.wav", frames: 240_000) { noise[$0] }
        let s = try AudioSource(rig.folder.appendingPathComponent("n.wav")), u = rig.folder.appendingPathComponent("o.wav")
        try Stretcher.render(s, warp: [WarpPoint(frame: 48_000, at: 48_000), WarpPoint(frame: 72_000, at: 84_000), WarpPoint(frame: 120_000, at: 132_000), WarpPoint(frame: 144_000, at: 144_000)], ratio: 1, cents: 0, to: u)
        let o = try AudioSource(u), x = o.raw.f32!
        for (r, shift) in [(0..<47_500, 0), (84_000..<131_500, -12_000), (144_000..<240_000, 0)] { XCTAssertEqual(r.map { abs(x[$0] - noise[$0 + shift]) }.max()!, 0, accuracy: 1e-4, "\(r)") }
        XCTAssertGreaterThan((50_000..<80_000).map { abs(x[$0] - noise[$0]) }.max()!, 0.1)
    }
    func testClipsPlayInTime() async throws {
        // Beeps that were played unevenly, put on the beat one by one.
        let rig = Rig(), played = [0, 26_000, 45_000, 73_500, 96_000, 117_000, 146_000, 168_000]
        rig.file("b.wav", frames: 240_000) { i in guard let k = played.last(where: { $0 <= i }), i - k < 2_400 else { return 0 }; return sinf(Float(i - k) * 0.2) * 0.6 }
        var (p, id) = song(); for f in played.dropFirst() { p.addWarp(id, frame: Double(f)) }; for (n, f) in played.enumerated().dropFirst() { p.moveWarp(id, frame: Double(f), to: Double(n * 24_000)) }
        let beats = (1...8).map { $0 * 24_000 }; try await ready(rig, p); near(hits(rig.render(230_000).l, 0.2), beats, 480, "within 10 ms")
        // With the song at another tempo and following it, and looped.
        var q = p; q.setFollowsTempo(id, true); q.placeChange(at: 3_840, bpm: 90, beats: 4, unit: 4); q.loopClip(id, to: 960 + 12_000); try await ready(rig, q)
        let slow = (1...13).map { Int(q.samples($0 * 960)) }; near(hits(rig.render(slow.last! + 9_000).l, 0.2), slow, 960, "within 20 ms")
        // Tuning a note and then moving a point still plays, and undoing it all gives the recording back untouched.
        p.straighten(id); XCTAssertFalse(content(p.clip(id)).isProcessed); try await ready(rig, p); near(hits(rig.render(230_000).l, 0.2), played.map { $0 + 24_000 }, 12, "as played"); rig.engine.shutDown()
    }
    func testTakesAreStretchedTogether() async throws {
        let rig = Rig(); rig.file("v.wav", frames: 288_000) { let k = $0 % 24_000; return k < 2_400 ? sinf(Float(k) * ($0 < 144_000 ? 0.2 : 0.35)) * 0.6 : 0 }
        var p = Rig.dry(); let t = p.addTrack(.audio); let id = p.addRecording((0..<2).map { Recorded(file: "v.wav", skip: $0 * 144_000, length: 144_000, position: 0) }, to: t, name: "v") { _ in 288_000 }!
        p.editTakes(id) { $0.choose($0.takes[0].id, from: 0, to: 60_000) }; p.addWarp(id, frame: 96_000); p.moveWarp(id, frame: 48_000, to: 60_000)
        let want = [0, 30_000, 60_000, 78_000, 96_000, 120_000]; try await ready(rig, p); near(hits(rig.render(140_000).l, 0.2), want, 480, "both takes")
        let q = { var q = p; q.flattenTakes(id); return q }(); XCTAssertEqual(q.tracks[0].clips.count, 2); try await ready(rig, q); near(hits(rig.render(140_000).l, 0.2), want, 480, "flattened")
        p.removeTake(content(p.clip(id)).takes[1].id, from: id); let a = content(p.clip(id)); XCTAssertTrue(a.takes.isEmpty); XCTAssertEqual(a.warped(48_000), 60_000)
        // Recording over a clip whose timing was changed makes a new clip instead of a take.
        p.addRecording([Recorded(file: "v.wav", skip: 0, length: 144_000, position: 0)], to: t, name: "x") { _ in 288_000 }; XCTAssertEqual(p.tracks[0].clips.count, 2); rig.engine.shutDown()
    }
    func testSaving() throws {
        var (p, id) = song(); XCTAssertEqual(p.neededFormat, 1); p.moveWarp(id, frame: 48_000, to: 51_234.567); XCTAssertEqual(p.neededFormat, 7)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)), p)
        var a = content(p.clip(id)); a.warp = [WarpPoint(frame: 9_000, at: 2), WarpPoint(frame: 500, at: 900), WarpPoint(frame: .nan, at: 0), WarpPoint(frame: 500, at: 4), WarpPoint(frame: -3, at: 0)]; a.tidyWarp()
        XCTAssertEqual(a.warp, [WarpPoint(frame: 500, at: 500), WarpPoint(frame: 9_000, at: 9_000)])
    }
    func testInTheEditor() throws {
        let d = Desk(), s = d.studio; defer { d.close() }; let id = s.project.tracks[2].clips[0].id; s.snap = 240; s.open(id); s.show(.timing); d.settle(0.6)
        let v = d.find(TimingView.self), was = s.project, c = was.clip(id)!, y: CGFloat = 60
        func k() -> AudioPiece { s.project.stackPieces(s.project.clip(id)!)[0] }; func points() -> [WarpPoint] { s.project.warpPoints(s.project.clip(id)!) }
        func px(_ tick: Int) -> CGFloat { s.editorSpan.x(tick) }
        d.click(v, px(c.start + 1_300), y); XCTAssertEqual(points().count, 1); XCTAssertFalse(content(s.project.clip(id)).isWarped); s.undo(); XCTAssertEqual(s.project, was)
        let f = k().recorded(at: s.project.exactSamples(Double(c.start + 1_300)))
        d.drag(v, (px(c.start + 1_300), y), (px(c.start + 1_690), y)); XCTAssertEqual(points().count, 1); XCTAssertEqual(points()[0].frame, f, accuracy: 6_000)
        XCTAssertEqual(s.project.exactTicks(k().sample(of: points()[0].frame)), Double(c.start + 1_680), accuracy: 1, "lands on the grid"); XCTAssertEqual(s.project.clip(id)!.end, c.end); s.undo(); XCTAssertEqual(s.project, was, "one drag, one undo"); s.redo()
        d.click(v, px(c.start + 3_000), y); d.drag(v, (px(c.start + 1_680), y), (px(c.start + 1_920), y)); XCTAssertEqual(points().count, 2); d.settle(0.4); d.shot("timing")
        s.show(.clip); d.shot("timing-clip"); s.show(.timing); d.settle()
        s.edit("x") { $0.straighten(id) }; XCTAssertEqual(s.project, was)
        // A click beside a hit pins the hit itself. Pinned neighbours keep everything else in place.
        let o = s.engine.source(content(c).file)!, found = Chop.hits(in: o, 0..<o.frames).map { Double(Chop.start(of: $0, in: o)) }.filter { let t = k().sample(of: $0); return t > Double(k().start) + 5_000 && t < Double(k().start + k().length) - 5_000 }; XCTAssertGreaterThan(found.count, 3); for h in found { XCTAssertEqual(h, (h / 24_000).rounded() * 24_000, accuracy: 100, "the demo has a hit every half second") }
        for h in found.prefix(3) { d.click(v, v.x(h, k()) + 5, y) }; XCTAssertEqual(points().count, 3); for (p, h) in zip(points(), found) { XCTAssertEqual(p.frame, h, accuracy: 100) }
        let tail = found[3], stays = k().sample(of: tail), x0 = v.x(found[1], k()), t0 = s.project.exactTicks(k().sample(of: found[1])); d.drag(v, (x0, y), (px(Int(t0) + 200), y)); XCTAssertTrue(content(s.project.clip(id)).isWarped); XCTAssertEqual(k().sample(of: tail), stays, accuracy: 1)
        for _ in 0..<100 where s.engine.isPreparing(s.project.clip(id)!, in: s.project) { d.settle(0.05) }; d.shot("timing-hits")
        d.window.setContentSize(NSSize(width: 1080, height: 640)); d.settle(); d.shot("timing-small")
    }
}
