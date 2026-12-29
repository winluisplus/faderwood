import FaderwoodDSP
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class TempoTests: XCTestCase {
    private func clicks(_ x: [Float], _ level: Float = 0.05, apart: Int = 2_000) -> [Int] { var out: [Int] = []; for (i, v) in x.enumerated() where abs(v) > level && (out.last.map { i - $0 > apart } ?? true) { out.append(i) }; return out }
    private func assertNear(_ a: [Int], _ b: [Int], _ within: Int, _ why: String = "", line: UInt = #line) { XCTAssertEqual(a.count, b.count, "\(a) \(b) \(why)", line: line); for (x, y) in zip(a, b) { XCTAssertLessThanOrEqual(abs(x - y), within, "\(x) \(y) \(why)", line: line) } }
    /// 120 for two bars of 4/4, then 60 in 3/4, then 240 from bar 5.
    private func song() -> Project {
        var p = Rig.dry(); p.placeChange(at: 7_680, bpm: 60, beats: 3, unit: 4); p.placeChange(at: p.barStart(4), bpm: 240, beats: 3, unit: 4); return p
    }
    private func audio(_ p: inout Project, _ file: String, start: Int, length: Int, follows: Bool = false, loop: Int? = nil) -> UUID {
        let t = p.addTrack(.audio); var a = AudioContent(file: file); a.followsTempo = follows
        var c = Clip(name: file, start: start, length: length, content: .audio(a)); c.loopLength = loop; p.withChannel(t) { $0.clips = [c] }; return c.id
    }

    func testTimeAndBars() {
        let p = song(); XCTAssertEqual(p.tempoChanges.map(\.tick), [7_680, 7_680 + 5_760]); XCTAssertEqual(p.signatureChanges.count, 1, "a signature that already applies is not a change")
        XCTAssertEqual(p.samples(7_680), 192_000); XCTAssertEqual(p.samples(8_640), 240_000); XCTAssertEqual(p.samples(13_440 + 960), 192_000 + 288_000 + 12_000); XCTAssertEqual(p.samples(-960), -24_000)
        for t in stride(from: -4_000, to: 30_000, by: 37) { XCTAssertEqual(p.ticks(p.samples(t)), t) }
        XCTAssertEqual(p.positionText(7_680), "3.1.1"); XCTAssertEqual(p.positionText(7_680 + 2_880 + 960 + 240), "4.2.2"); XCTAssertEqual(p.positionText(-960), "0.4.1")
        for i in -2..<12 { XCTAssertEqual(p.bar(at: p.barStart(i)).index, i); XCTAssertEqual(p.bar(at: p.barStart(i)).start, p.barStart(i)); XCTAssertEqual(p.bar(at: p.barStart(i) - 1).index, i - 1) }
        XCTAssertEqual(p.tick(position: "3.2"), 8_640); XCTAssertEqual(p.tick(position: "4"), 10_560); for bad in ["", "0", "x", "3.4", "3.1.1", "-1", "3."] { XCTAssertNil(p.tick(position: bad), bad) }
        XCTAssertEqual(p.snapped(10_500, to: -1), 10_560); XCTAssertEqual(p.snapped(8_000, to: 960), 7_680); XCTAssertEqual(p.quantized(10_550, grid: 1_920), 10_560, "the grid never runs past a bar line"); XCTAssertEqual(p.snapped(10_550, to: 1_920), 10_560); XCTAssertEqual(p.snapped(10_550, to: 1_920, down: true), 9_600)
    }
    func testSignaturesStayOnBarLines() {
        var p = song(); p.setSignature(7, 8); XCTAssertEqual(p.signatureChanges.map(\.tick), [6_720]); XCTAssertEqual(p.tempoChanges[0].tick, 7_680, "tempo belongs to the music")
        p.placeChange(at: 6_720 + 960, bpm: 60, beats: 5, unit: 4); XCTAssertEqual(p.signatureChanges.count, 1, "not in the middle of a bar")
        p = song(); p.moveChanges(from: 7_680, to: 3_000); XCTAssertEqual(p.signatureChanges.map(\.tick), [3_840]); XCTAssertEqual(p.tempoChanges[0], TempoChange(tick: 3_840, bpm: 60))
        p.moveChanges(from: 3_840, to: -50); XCTAssertEqual(p.signatureChanges.map(\.tick), [3_840]); p.removeChanges(at: 3_840); XCTAssertEqual(p.changeTicks, [13_440]); p.setTempo(9_999, at: 20_000); XCTAssertEqual(p.tempoChanges[0].bpm, 300); XCTAssertEqual(p.tempo, 120)
    }
    func testRecordingsKeepTheirLengthWhereverTheyAre() {
        var p = song(); let id = audio(&p, "f", start: 0, length: 1_920), other = audio(&p, "f", start: 0, length: 1_920, follows: true)
        func seconds(_ i: UUID) -> Double { p.duration(p.clip(i)!) / 48_000 }
        func stretch() -> Double { if case .audio(let a) = p.clip(other)!.content { return a.stretch }; return 0 }
        for to in [6_720, 7_680, 13_000, 20_000, 0] {
            let d = to - p.clip(id)!.start; p.moveClips([id, other], by: d); XCTAssertEqual(seconds(id), 1, accuracy: 0.001, "\(to)"); XCTAssertEqual(p.clip(other)!.length, 1_920)
            XCTAssertEqual(stretch(), 120 / p.tempo(at: to), accuracy: 1e-9)
        }
        p.setTempo(80); XCTAssertEqual(seconds(id), 1, accuracy: 0.001); p.setTempo(200, at: 8_000); p.setTempo(120); XCTAssertEqual(seconds(id), 1, accuracy: 0.001)
        p.moveClips([id], by: 6_720); p.setTempo(50, at: 8_000); XCTAssertEqual(seconds(id), 1, accuracy: 0.001, "also when it lies across the change"); p.removeChanges(at: 7_680); XCTAssertEqual(seconds(id), 1, accuracy: 0.001); XCTAssertEqual(p.clip(id)!.length, 1_920)
        p = song(); let long = audio(&p, "f", start: 5_760, length: 4_000); let d = seconds(long)
        p.setFollowsTempo(long, true); XCTAssertEqual(Double(p.clip(long)!.length) / 1_920, d, accuracy: 0.001, "as much of the recording as before"); p.setFollowsTempo(long, false); XCTAssertEqual(seconds(long), d, accuracy: 0.001); XCTAssertEqual(p.clip(long)!.length, 4_000, accuracy: 1)
        let copy = p.duplicateClips([long]).first!; XCTAssertEqual(seconds(copy), d, accuracy: 0.001)
    }
    func testMetronomeAndNotesFollow() {
        let rig = Rig(); var p = song(); p.metronome = true; let d = p.addTrack(.drums, instrument: Instrument(.drums, name: "Kit"))
        p.withChannel(d) { $0.pan = 1; $0.clips = [Clip(name: "n", start: 0, length: 20_000, content: .midi((0..<17).map { Note(start: $0 * 960, length: 100, pitch: 37) }))] }
        rig.engine.update(p); rig.engine.play(from: 0); let beats = (0..<17).map { Int(p.samples($0 * 960)) }, end = beats[16] + 6_000
        p.withChannel(d) { $0.muted = true }; rig.engine.update(p); let click = rig.render(end, chunk: 333).l
        assertNear(clicks(click, 0.01, apart: 6_000), beats, 3, "clicks")
        func loud(_ i: Int) -> Float { click[beats[i]..<(beats[i] + 200)].map(abs).max()! }
        for i in 0..<17 { XCTAssertEqual(loud(i) > 0.3, [0, 4, 8, 11, 14].contains(i), "accent on beat \(i)") }
        p.withChannel(d) { $0.muted = false }; p.metronome = false; rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); _ = rig.render(48_000); rig.engine.play(from: 0)
        assertNear(clicks(rig.render(end).r, 0.002, apart: 8_000), beats, 12, "notes")
        // The count-in is at the tempo of the bar it leads to.
        rig.engine.stop(); _ = rig.render(48_000); rig.engine.play(from: 7_680, countInBars: 1); assertNear(clicks(rig.render(144_000).l, 0.01, apart: 6_000), [0, 48_000, 96_000], 3, "count-in")
    }
    func testRecordingsPlayUntouchedAcrossAChange() {
        let rig = Rig(); rig.file("a.wav", frames: 200_000) { sinf(Float($0) * 0.03) * 0.5 }
        var plain = Rig.dry(), p = song(); _ = audio(&plain, "a.wav", start: 3_840, length: 7_680); let id = audio(&p, "a.wav", start: 3_840, length: 1)
        let long = p.ticks(p.samples(3_840) + 192_000) - 3_840; p.withClip(id) { $0.length = long }
        rig.engine.update(plain); rig.engine.play(from: 0); let a = rig.render(300_000).l; rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); rig.engine.play(from: 0); let b = rig.render(300_000).l
        XCTAssertGreaterThan(a.peak, 0.2); XCTAssertEqual(zip(a, b).map { abs($0 - $1) }.max()!, 0, accuracy: 1e-6)
        // Split and trimmed across the change, it still sounds the same.
        p.splitClips([id], at: 8_000); let right = p.tracks[0].clips[1].id; p.splitClips([p.tracks[0].clips[0].id], at: 5_000); XCTAssertEqual(p.tracks[0].clips.count, 3); p.trimClip(right, start: 9_000); p.trimClip(right, start: 8_000)
        rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); rig.engine.play(from: 0); let c = rig.render(300_000).l; XCTAssertEqual(zip(a, c).map { abs($0 - $1) }.max()!, 0, accuracy: 0.02, "ticks round to a fraction of a millisecond")
    }
    func testLoopedRecordingRepeatsInRealTime() {
        let rig = Rig(); rig.file("s.wav", frames: 48_000) { $0 == 100 ? 0.8 : 0 }; var p = song(); let id = audio(&p, "s.wav", start: 5_760, length: 5_000, loop: 960)
        rig.engine.update(p); rig.engine.play(from: 0); let end = Int(p.samples(p.clip(id)!.end)), want = Array(stride(from: 144_100, to: end, by: 24_000)); assertNear(clicks(rig.render(400_000).l), want, 1)
        p.splitClips([id], at: 8_500); rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); rig.engine.play(from: 0); assertNear(clicks(rig.render(400_000).l), want, 60)
        p.trimClip(p.tracks[0].clips[0].id, start: 6_500); rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); rig.engine.play(from: 0); assertNear(clicks(rig.render(400_000).l), Array(want.dropFirst()), 60)
    }
    func testClipsThatFollowStayOnTheBeatThroughEveryTempo() async throws {
        let rig = Rig(); rig.file("b.wav", frames: 420_000) { let k = $0 % 24_000; return k < 2_400 ? sinf(Float(k) * 0.2) * 0.6 : 0 }       // a beep on every beat at 120
        var p = Rig.dry(); p.placeChange(at: 3_840, bpm: 90, beats: 4, unit: 4); p.placeChange(at: 7_680 + 960, bpm: 150, beats: 4, unit: 4)
        let id = audio(&p, "b.wav", start: 0, length: 15 * 960, follows: true); rig.engine.update(p); try await rig.engine.finishPreparing(p); rig.engine.update(p)
        XCTAssertEqual(p.audioPieces(p.clip(id)!).count, 3)
        rig.engine.play(from: 0); let beats = (0..<15).map { Int(p.samples($0 * 960)) }, out = rig.render(beats[14] + 9_000).l
        assertNear(clicks(out, 0.25, apart: 9_000), beats, 720, "within 15 ms"); XCTAssertLessThan(out.peak, 0.8)
        // Looped, moved into another tempo and cut, it is still there.
        var q = p; q.withClip(id) { $0.length = 3_840 }; q.loopClip(id, to: 9_600); q.moveClips([id], by: 960); q.splitClips([id], at: 5_000); rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(q); try await rig.engine.finishPreparing(q); rig.engine.update(q)
        rig.engine.play(from: 0); assertNear(clicks(rig.render(beats[10] - 2_000).l, 0.25, apart: 9_000), Array(beats[1..<10]), 960, "within 20 ms")
        // Export covers exactly the same time.
        let u = rig.folder.appendingPathComponent("o.wav"); try await rig.engine.export(p, from: 3_840, to: 8_640, format: .wav16, url: u) { _ in }; let s = try AudioSource(u); XCTAssertGreaterThanOrEqual(s.frames, 160_000)
        assertNear(Array(clicks((0..<159_000).map { Float(s.raw.i16![$0 * 2]) / 32_768 }, 0.25, apart: 9_000)), (0..<5).map { $0 * 32_000 }, 720); rig.engine.shutDown()
    }
    func testFadesSpanTempoChanges() {
        let rig = Rig(); rig.file("one.wav", frames: 400_000) { _ in 0.5 }; var p = Rig.dry(); p.placeChange(at: 1_920, bpm: 119.9999999, beats: 4, unit: 4)
        let id = audio(&p, "one.wav", start: 0, length: 7_680, follows: true); p.withClip(id) { if case .audio(var a) = $0.content { a.fadeIn = 2; a.fadeOut = 1; $0.content = .audio(a) } }
        XCTAssertEqual(p.audioPieces(p.clip(id)!).count, 2); rig.engine.update(p); rig.engine.play(from: 0); let out = rig.render(192_000).l
        for (t, v) in [(24_000, 0.125), (47_000, 0.245), (48_050, 0.25), (72_000, 0.375), (120_000, 0.5), (168_000, 0.25)] as [(Int, Float)] { XCTAssertEqual(out[t] / out[120_000] * 0.5, v, accuracy: 0.003, "\(t)") }
    }
    func testRecordedNotesLandOnTheBeat() {
        let p = song(); var r = NoteRecorder(); let start = p.samples(3_840); for t in [6_720, 7_680, 8_640, 13_440] { r.on(60, 90, at: p.samples(t) - start); r.off(60, at: p.samples(t + 480) - start) }
        let n = r.notes(RecordClock(start: start, cycle: nil), project: p); XCTAssertEqual(n.map(\.start), [6_720, 7_680, 8_640, 13_440]); XCTAssertEqual(n.map(\.length), [480, 480, 480, 480])
    }
    func testChangesAreSavedAndDamageIsRepaired() throws {
        let f = ProjectFile(FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID()).faderwood")); defer { try? FileManager.default.removeItem(at: f.url) }
        func text() throws -> String { try String(contentsOf: f.main) }
        try f.save(Project()); XCTAssertTrue(try text().contains("\"formatVersion\":1")); let bare = try text().replacingOccurrences(of: "\"tempoChanges\":[],", with: "").replacingOccurrences(of: "\"tempoChanges\":[]", with: "").replacingOccurrences(of: "\"signatureChanges\":[],", with: "")
        XCTAssertFalse(bare.contains("Changes")); try bare.replacingOccurrences(of: ",}", with: "}").write(to: f.main, atomically: true, encoding: .utf8); XCTAssertEqual(try f.load().project.changeTicks, [])
        var p = song(); try f.save(p); XCTAssertTrue(try text().contains("\"formatVersion\":3")); p.formatVersion = 1; XCTAssertEqual(try f.load().project, p)
        try text().replacingOccurrences(of: "\"bpm\":60", with: "\"bpm\":0").replacingOccurrences(of: "\"tick\":13440", with: "\"tick\":-5").write(to: f.main, atomically: true, encoding: .utf8)
        let r = try f.load().project; XCTAssertEqual(r.tempoChanges, [TempoChange(tick: 7_680, bpm: 30)])
    }
    func testChangesInTheWindow() throws {
        let d = Desk(), s = d.studio; defer { d.close() }; let v = d.find(RulerView.self), t = s.timeline, before = s.project; XCTAssertEqual(v.frame.height, 34)
        s.edit("Add Change") { $0.placeChange(at: 3_840 * 2, bpm: 90, beats: 3, unit: 4); $0.placeChange(at: 3_840 * 2 + 2_880 * 3, bpm: 140.5, beats: 6, unit: 8) }; s.endEdit(); d.settle(); XCTAssertEqual(v.frame.height, 52)
        XCTAssertEqual(RulerView.text(s.project, 7_680), "90 BPM  3/4"); d.shot("tempo"); s.snap = 240; let was = s.project
        d.drag(v, (t.x(7_680) + 5, 42), (t.x(3_840) + 9, 42)); XCTAssertEqual(s.project.changeTicks.first, 3_840); XCTAssertEqual(s.project.bar(at: 3_840).beatsPerBar, 3); s.undo(); XCTAssertEqual(s.project, was, "one drag, one undo")
        // The tempo and signature shown belong to the playhead, and the arrows move by the bars that are there.
        s.seek(7_680); d.key("", code: 124); XCTAssertEqual(s.live.tick, 7_680 + 2_880); d.key("", code: 123); d.key("", code: 123); XCTAssertEqual(s.live.tick, 3_840)
        s.seek(8_000); d.settle(); s.open(s.project.tracks[1].clips[0].id); d.shot("tempo-roll")
        // While playing, a new tempo before the playhead does not move it.
        s.play(); s.edit("Tempo") { $0.setTempo(60) }; XCTAssertEqual(s.live.tick, 8_000, accuracy: 200); _ = { var l = [Float](repeating: 0, count: 512), r = l; ov_render(s.engine.raw, &l, &r, 512, mach_absolute_time()) }(); XCTAssertEqual(Double(s.engine.clock.position), Double(s.project.samples(8_000)), accuracy: 3_000); s.stop()
        while s.history.undoName != "Import Audio" { s.undo() }; d.settle(); XCTAssertEqual(s.project, before); XCTAssertEqual(v.frame.height, 34)
        // Copied in one tempo and pasted into another, a recording keeps its length.
        let c = s.project.tracks[2].clips[0]; s.selectedClips = [c.id]; s.copyClips(); s.edit("Tempo") { $0.setTempo(77) }; s.seek(20_000); s.pasteClips(); let made = s.project.clip(s.selectedClips.first!)!; XCTAssertEqual(s.project.duration(made), before.duration(c), accuracy: 40)
        let host = NSHostingView(rootView: ChangeEditor(existing: nil) {}.environmentObject(s).background(Theme.panel.ui).preferredColorScheme(.dark)); host.frame = NSRect(origin: .zero, size: host.fittingSize); let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua); w.contentView = host; w.setFrameOrigin(NSPoint(x: -4000, y: 0)); w.orderFront(nil); d.settle()
        if let dir = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] { let r = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: r); try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/tempo-editor.png")) }; w.close()
        let small = Desk(size: NSSize(width: 1080, height: 640)); small.studio.edit("x") { $0.placeChange(at: 3_840, bpm: 90, beats: 3, unit: 4) }; small.shot("tempo-small"); small.close()
    }
}
