import XCTest
import FaderwoodCore
import FaderwoodDSP
@testable import FaderwoodAudio

@MainActor final class GridTests: XCTestCase {
    private let bar = 96_000        // four beats at 120
    /// An audio track whose arrangement hums quietly and whose grid has two clicking clips, and an instrument with one part.
    private func song(_ r: Rig) -> (Project, UUID, UUID, UUID, UUID) {
        r.file("hum.wav", frames: bar * 8) { _ in 0.1 }
        r.file("one.wav", frames: bar) { $0 < 2_000 ? 0.5 : 0 }
        r.file("two.wav", frames: bar * 2) { $0 < 1_000 ? 0.8 : 0 }
        var p = Rig.dry(); let t = p.addTrack(.audio), k = p.addTrack(.instrument, instrument: Presets.synths[0].instrument)
        func clip(_ f: String, _ bars: Int) -> Clip { Clip(name: f, start: 0, length: 3840 * bars, content: .audio(AudioContent(file: f + ".wav"))) }
        p.withChannel(t) { $0.clips = [clip("hum", 8)] }
        p.put(clip("one", 1), in: Cell(t, 0)); p.put(clip("two", 2), in: Cell(t, 1))
        p.put(Clip(name: "part", start: 0, length: 3840, content: .midi([Note(start: 0, length: 400, pitch: 60), Note(start: 1920, length: 400, pitch: 64)])), in: Cell(k, 0))
        return (p, t, k, p[Cell(t, 0)]!.id, p[Cell(t, 1)]!.id)
    }
    private func hits(_ x: [Float], over v: Float, gap: Int = 4_000) -> [Int] { var out: [Int] = [], last = -gap - 1; for i in x.indices where x[i] > v { if i - last > gap { out.append(i) }; last = i }; return out }

    func testClipsStartOnTheBar() {
        let r = Rig(), (p, t, _, one, two) = song(r), e = r.engine
        e.update(p); e.play(from: 0); _ = r.render(30_000)
        e.launch(one, on: t, every: -1); _ = r.render(512); XCTAssertEqual(e.live(t).next, one); XCTAssertEqual(e.live(t).now, Project.arrangement)
        var x = r.render(bar * 3 - 30_512).l                                    // up to the end of bar 3
        XCTAssertEqual(hits(x, over: 0.3), [bar - 30_512, bar * 2 - 30_512]); XCTAssertEqual(e.live(t).now, one)
        XCTAssertEqual(x[100], 0.1, accuracy: 0.001, "the arrangement is heard until then"); XCTAssertEqual(x[bar - 30_512 + 3_000], 0, "and not after it")
        _ = r.render(100); e.launch(two, on: t, every: 1)
        x = r.render(bar * 4 - 100).l; XCTAssertEqual(hits(x, over: 0.7), [23_900, 23_900 + bar * 2], "the next beat, then every two bars")
        e.launch(Project.silence, on: t, every: 0); x = r.render(20_000).l; XCTAssertEqual(x.suffix(15_000).map(abs).max(), 0); XCTAssertEqual(e.live(t).now, Project.silence)
        e.launch(Project.arrangement, on: t, every: 0); x = r.render(5_000).l; XCTAssertEqual(x[4_000], 0.1, accuracy: 0.001, "back in the arrangement")
        XCTAssertEqual(e.takeLaunched().map(\.clip), [one, two, Project.silence, Project.arrangement])
    }

    func testClipsKeepTheirOwnTime() {
        let r = Rig(); var (p, t, k, one, two) = song(r); let e = r.engine
        // Waiting while the song stands still: starts with it, at once, wherever it starts.
        p.cycle = Cycle(on: true, start: 0, end: 3840); e.update(p)
        e.launch(two, on: t, every: -1); e.launch(p[Cell(k, 0)]!.id, on: k, every: -1); _ = r.render(5_000); XCTAssertEqual(e.live(t).now, Project.arrangement)
        e.play(from: 960); var x = r.render(bar * 5, chunk: 333).l
        XCTAssertEqual(hits(x, over: 0.75), [0, bar * 2, bar * 4], "the cycle going round doesn’t disturb a clip")
        e.stop(); _ = r.render(3_000); e.play(from: 0); x = r.render(bar).l; XCTAssertEqual(hits(x, over: 0.75), [0], "stopping and playing starts it over"); _ = one
        // Tempo: a clip of notes follows it, and stays on the beat.
        let r2 = Rig(); (p, t, k, one, two) = song(r2); p.placeChange(at: 3840, bpm: 90, beats: 4, unit: 4); p.tracks[0].clips = []; r2.engine.update(p)
        r2.engine.launch(p[Cell(k, 0)]!.id, on: k, every: -1); r2.engine.play(from: 0); x = r2.render(bar + 128_000 * 2).l
        for at in [0, 48_000, bar, bar + 64_000, bar + 128_000, bar + 192_000] { XCTAssertGreaterThan(Array(x[at + 200..<at + 3_000]).rms, 0.005, "\(at)"); if at > 0 { XCTAssertLessThan(Array(x[at - 3_000..<at - 10]).rms, 0.004, "\(at)") } }
        // Playing once ends in silence.
        p.withClip(two) { $0.once = true }; r2.engine.stop(); _ = r2.render(1_000); r2.engine.update(p); r2.engine.launch(two, on: t, every: 0); r2.engine.play(from: 0); _ = r2.render(300_000); XCTAssertEqual(r2.engine.live(t).now, Project.silence)
    }

    func testWhatWasLaunchedIsWrittenDown() {
        let r = Rig(), (p, t, k, one, two) = song(r), e = r.engine, part = p[Cell(k, 0)]!.id
        e.update(p); _ = e.takeLaunched(); e.launch(part, on: k, every: -1); e.play(from: 0); var live: [Float] = []
        func go(_ n: Int) { live += r.render(n).l }
        go(20_000); e.launch(one, on: t, every: -1); go(bar * 2); e.launch(two, on: t, every: 1); go(bar * 3); e.launch(Project.silence, on: k, every: -1); e.launch(Project.silence, on: t, every: -1); go(bar); e.launch(Project.arrangement, on: t, every: -1); go(bar)
        var q = p; let made = q.write(e.takeLaunched(), from: 0, length: Int64(live.count)); XCTAssertEqual(made.count, 3)
        e.launch(Project.arrangement, on: t, every: 0); e.launch(Project.arrangement, on: k, every: 0); e.stop(); _ = r.render(200_000); e.update(q)
        e.play(from: 0); let again = r.render(live.count).l
        // The synth is never in quite the same state twice, so the recordings are compared without it.
        for (a, b) in [(20_000, bar - 10), (bar + 1_000, bar * 2 - 10), (bar * 2 + 1_000, bar * 2 + 20_000), (bar * 6 + 50_000, bar * 7)] { let d = zip(live[a..<b], again[a..<b]).map { abs($0 - $1) }.max()!; XCTAssertLessThan(d, 0.3, "\(a)") }
        // The arrangement softens the first 2 ms of each repeat.
        let a = hits(live, over: 0.4).filter { $0 >= bar }, b = hits(again, over: 0.4).filter { $0 >= bar }; XCTAssertEqual(a.count, b.count); for (x, y) in zip(a, b) { XCTAssertLessThan(abs(x - y), 97) }
        XCTAssertTrue(q.channel(k)!.clips.allSatisfy { !$0.isAudio && $0.loopLength == 3840 }); XCTAssertEqual(q.channel(k)!.clips.map(\.end), [3840 * 6])
    }

    func testScenesAndCells() throws {
        var p = Project(); let a = p.addTrack(.instrument, instrument: Presets.synths[0].instrument), d = p.addTrack(.drums, instrument: Presets.drums[0].instrument), w = p.addTrack(.audio)
        XCTAssertEqual(p.sceneCount, 8); let old = try JSONEncoder().encode(p); XCTAssertFalse(String(data: old, encoding: .utf8)!.contains("grid"), "songs that don’t use it stay as they were")
        var c = Clip(name: "Riff", start: 960, length: 3840 * 4, content: .midi([Note(start: 0, length: 100, pitch: 60)])); c.loopLength = 3840
        XCTAssertTrue(p.put(c, in: Cell(a, 2))); XCTAssertFalse(p.put(c, in: Cell(w, 2))); let g = p[Cell(a, 2)]!
        XCTAssertEqual([g.start, g.length], [0, 3840]); XCTAssertNotEqual(g.id, c.id); XCTAssertEqual(p.clip(g.id), g); XCTAssertEqual(p.track(ofClip: g.id)?.id, a)
        p.renameScene(2, "Drop"); p.insertScene(at: 0); XCTAssertEqual(p.sceneName(3), "Drop"); XCTAssertEqual(p[Cell(a, 3)]?.id, g.id); XCTAssertEqual(p.sceneCount, 9)
        p.duplicateScene(3); XCTAssertEqual(p.sceneName(4), "Drop copy"); XCTAssertEqual(p[Cell(a, 4)]?.name, "Riff"); XCTAssertNotEqual(p[Cell(a, 4)]?.id, g.id)
        XCTAssertTrue(p.move(Cell(a, 3), to: Cell(d, 0))); XCTAssertNil(p[Cell(a, 3)]); XCTAssertEqual(p[Cell(d, 0)]?.id, g.id); XCTAssertFalse(p.move(Cell(d, 0), to: Cell(w, 0)))
        p.deleteScene(0); XCTAssertNil(p[Cell(d, 0)]); XCTAssertEqual(p[Cell(a, 3)]?.name, "Riff")
        p.withClip(p[Cell(a, 3)]!.id) { $0.editNotes { $0.append(Note(start: 960, length: 60, pitch: 62)) } }
        let copy = p.duplicateTrack(a)!; XCTAssertNotEqual(p[Cell(copy, 3)]!.id, p[Cell(a, 3)]!.id)
        let f = ProjectFile(FileManager.default.temporaryDirectory.appendingPathComponent("grid-\(UUID().uuidString).faderwood")); defer { try? FileManager.default.removeItem(at: f.url) }
        try f.save(p); XCTAssertEqual(try f.load().project, p); XCTAssertTrue(try String(contentsOf: f.url.appendingPathComponent("project.json")).contains("\"formatVersion\":9"))
    }
}
