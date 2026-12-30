import AudioToolbox
import FaderwoodDSP
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// Tempo changes that happen gradually.
@MainActor final class GlideTests: XCTestCase {
    private func hits(_ x: [Float], _ level: Float, apart: Int) -> [Int] { var out: [Int] = []; for (i, v) in x.enumerated() where abs(v) > level && (out.last.map { i - $0 > apart } ?? true) { out.append(i) }; return out }
    private func near(_ a: [Int], _ b: [Int], _ within: Int, _ why: String, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, "\(why) \(a) \(b)", line: line); for (x, y) in zip(a, b) { XCTAssertLessThanOrEqual(abs(x - y), within, "\(why) \(x) \(y)", line: line) }
    }
    /// 120, then from bar 2 to bar 4 up to 180, and from bar 5 down to 70 within a bar.
    private func song() -> Project {
        var p = Rig.dry(); p.placeChange(at: 3_840, bpm: 180, over: 7_680, beats: 4, unit: 4); p.placeChange(at: 15_360, bpm: 70, over: 3_840, beats: 4, unit: 4); return p
    }

    func testTimeAddsUp() {
        let p = song(); XCTAssertEqual(p.glides, [3_840..<11_520, 15_360..<19_200])
        XCTAssertEqual([0, 3_840, 7_680, 11_520, 15_359, 15_360, 17_280, 19_200, 90_000].map { p.tempo(at: $0) }, [120, 120, 150, 180, 180, 180, 125, 70, 70])
        XCTAssertEqual([3_839, 3_840, 11_519, 11_520, 16_000].map { p.isGliding(at: $0) }, [false, true, true, false, true])
        // Adding up every single tick by hand gives the same time.
        var sum = 0.0
        for t in 0..<20_000 { if t % 97 == 0 { XCTAssertEqual(p.exactSamples(Double(t)), sum, accuracy: 0.05, "\(t)") }; sum += 24_000.0 * 120 / 960 / ((p.tempo(at: t) + (t == 15_359 ? 180 : p.tempo(at: t + 1))) / 2) }
        for t in stride(from: -4_000, to: 30_000, by: 37) { XCTAssertEqual(p.ticks(p.samples(t)), t); XCTAssertEqual(p.exactTicks(p.exactSamples(Double(t))), Double(t), accuracy: 1e-6) }
    }
    func testChangesCutEachOtherShort() {
        var p = Rig.dry(); p.placeChange(at: 3_840, bpm: 240, over: 7_680, beats: 4, unit: 4); p.placeChange(at: 7_680, bpm: 60, over: 3_840, beats: 4, unit: 4)
        XCTAssertEqual(p.glides, [3_840..<7_680, 7_680..<11_520]); XCTAssertEqual(p.tempo(at: 7_680), 180, accuracy: 1e-9, "goes on from where it had got to"); XCTAssertEqual(p.tempo(at: 11_520), 60)
        XCTAssertEqual(p.tempoSet(at: 7_680), 60); p.removeChanges(at: 7_680); XCTAssertEqual(p.tempo(at: 11_520), 240, "the first one runs its course again")
        p.moveChanges(from: 3_840, to: 5_760); XCTAssertEqual(p.tempoChanges, [TempoChange(tick: 5_760, bpm: 240, length: 7_680)])
        p.setTempo(200, at: 6_000); XCTAssertEqual(p.tempoChanges[0].length, 7_680); p.placeChange(at: 5_760, bpm: 200, beats: 4, unit: 4); XCTAssertEqual(p.glides, []); XCTAssertEqual(p.tempo(at: 5_760), 200)
        p = Rig.dry(); p.placeChange(at: 3_840, bpm: 240, over: 7_680, beats: 4, unit: 4); let t = p.exactSamples(20_000); p.placeChange(at: 7_680, bpm: p.tempoSet(at: 7_680), beats: 3, unit: 4)
        XCTAssertEqual(p.exactSamples(20_000), t, "a time signature halfway changes no tempo"); XCTAssertEqual(p.signatureChanges.count, 1)
    }
    /// The engine plays gradual changes as many short steps. They must be exact on beats and close everywhere.
    func testStepsStayClose() {
        for (from, to, over) in [(120.0, 180.0, 7_680), (300, 30, 960), (30, 300, 3_840), (60, 61, 200_000), (90, 140, 1_000), (100, 200, 240)] {
            var p = Rig.dry(); p.tempo = from; p.placeChange(at: 3_840, bpm: to, over: over, beats: 4, unit: 4); p.placeChange(at: 3_840 * 2, bpm: p.tempoSet(at: 7_680), beats: 7, unit: 8)
            let s = p.tempoSections; XCTAssertLessThan(s.count, 900); XCTAssertEqual(s.map(\.from), s.map(\.from).sorted())
            for t in stride(from: 0, to: 3_840 + over + 5_000, by: max(over / 700, 7)) {
                let at = p.exactSamples(Double(t)), k = s.last { Double($0.from) <= at + 0.5 }!, quarters = k.quarters + (at - k.anchor) / k.quarter
                XCTAssertEqual(quarters * k.quarter, Double(t) / 960 * k.quarter, accuracy: 5.5, "\(from) to \(to) at \(t)")
            }
        }
    }
    func testMetronomeNotesRepeatAndCountIn() {
        let rig = Rig(); var p = song(); p.metronome = true; let d = p.addTrack(.drums, instrument: Instrument(.drums, name: "Kit"))
        p.withChannel(d) { $0.pan = 1; $0.muted = true; $0.clips = [Clip(name: "n", start: 0, length: 24_000, content: .midi((0..<24).map { Note(start: $0 * 960, length: 100, pitch: 37) }))] }
        let beats = (0..<24).map { Int(p.samples($0 * 960)) }, end = beats[23] + 6_000
        rig.engine.update(p); rig.engine.play(from: 0); near(hits(rig.render(end, chunk: 333).l, 0.01, apart: 6_000), beats, 3, "clicks")
        p.withChannel(d) { $0.muted = false }; p.metronome = false; rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); _ = rig.render(48_000); rig.engine.play(from: 0)
        near(hits(rig.render(end).r, 0.002, apart: 8_000), beats, 12, "notes")
        // Counting in halfway keeps an even beat, and lands exactly on the bar.
        rig.engine.stop(); _ = rig.render(48_000); rig.engine.play(from: 7_680, countInBars: 1); let n = Int(p.countIn(to: 7_680, bars: 1)); XCTAssertEqual(Double(n), 4 * 2_880_000 / 150, accuracy: 800)
        near(hits(rig.render(n - 100).l, 0.01, apart: 6_000), [0, 1, 2, 3].map { $0 * n / 4 }, 3, "count-in")
    }
    func testPlugInsHearIt() async throws {
        let rig = Rig(); var p = song(); let id = p.addTrack(.audio); p.withChannel(id) { $0.effects = [SpyUnit.plugIn(140)] }; let fx = p.channels.flatMap(\.effects).map(\.id)
        rig.engine.update(p); try await until("the plug-in") { !fx.contains { rig.engine.isLoading($0) } }; rig.engine.update(p); _ = rig.render(512); SpyUnit.log[140] = []
        rig.engine.play(from: 0); _ = rig.render(Int(p.samples(21_000)), chunk: 441); let all = SpyUnit.log[140]!; XCTAssertGreaterThan(all.count, 500)
        for t in all {
            let tick = p.exactTicks(t.sample); XCTAssertEqual(t.beat, tick / 960, accuracy: 0.0003); XCTAssertEqual(t.tempo, p.tempo(at: Int(tick)), accuracy: 5, "\(tick)"); XCTAssertEqual(t.downbeat, Double(p.bar(at: Int(tick + 0.5)).start) / 960, accuracy: 1e-6)
        }
        XCTAssertGreaterThan(Set(all.map(\.tempo)).count, 20); for (a, b) in zip(all, all.dropFirst()) { XCTAssertGreaterThan(b.beat, a.beat, "never backwards") }
    }
    func testRecordings() async throws {
        let rig = Rig(); rig.file("b.wav", frames: 620_000) { let k = $0 % 24_000; return k < 2_400 ? sinf(Float(k) * 0.2) * 0.6 : 0 }       // a beep on every beat at 120
        var p = song(); let t = p.addTrack(.audio); var a = AudioContent(file: "b.wav"); a.followsTempo = true
        let c = Clip(name: "b", start: 0, length: 23 * 960, content: .audio(a)); p.withChannel(t) { $0.clips = [c] }
        XCTAssertLessThan(p.audioPieces(c).count, 40); rig.engine.update(p); try await rig.engine.finishPreparing(p); rig.engine.update(p); rig.engine.play(from: 0)
        let beats = (0..<23).map { Int(p.samples($0 * 960)) }, out = rig.render(beats[22] + 9_000).l; near(hits(out, 0.25, apart: 9_000), beats, 960, "within 20 ms"); XCTAssertLessThan(out.peak, 0.85)
        // One that keeps its own speed is not touched at all, and keeps its length when the tempo around it changes.
        let ten = p.ticks(480_000); p.withClip(c.id) { $0.content = .audio(AudioContent(file: "b.wav")); $0.length = ten }; XCTAssertEqual(p.audioPieces(p.clip(c.id)!).count, 1)
        rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); rig.engine.play(from: 0); near(hits(rig.render(479_000).l, 0.25, apart: 9_000), (0..<20).map { $0 * 24_000 }, 40, "untouched")
        p.placeChange(at: 3_840, bpm: 90, over: 1_920, beats: 4, unit: 4); XCTAssertEqual(p.duration(p.clip(c.id)!), 480_000, accuracy: 40)
        rig.engine.shutDown()
    }
    func testSaving() throws {
        let f = ProjectFile(FileManager.default.temporaryDirectory.appendingPathComponent("g-\(UUID()).faderwood")); defer { try? FileManager.default.removeItem(at: f.url) }
        func text() throws -> String { try String(contentsOf: f.main) }
        var p = song(); try f.save(p); XCTAssertTrue(try text().contains("\"formatVersion\":7")); XCTAssertEqual(try f.load().project.tempoChanges, p.tempoChanges)
        try text().replacingOccurrences(of: "\"length\":7680", with: "\"length\":-7680").write(to: f.main, atomically: true, encoding: .utf8); XCTAssertEqual(try f.load().project.tempoChanges[0].length, 0)
        p = Rig.dry(); p.placeChange(at: 3_840, bpm: 90, beats: 4, unit: 4); try f.save(p); XCTAssertTrue(try text().contains("\"formatVersion\":3"), "older versions open what they understand")
    }
    func testInTheWindow() throws {
        let d = Desk(), s = d.studio; defer { d.close() }; let v = d.find(RulerView.self), t = s.timeline; s.snap = 240
        s.edit("Add Change") { $0.placeChange(at: 3_840, bpm: 90, over: 3_840, beats: 4, unit: 4); $0.placeChange(at: 11_520, bpm: 150, over: 1_920, beats: 3, unit: 4) }; s.endEdit(); d.settle()
        XCTAssertEqual(RulerView.text(s.project, 3_840), "→ 90 BPM"); s.seek(5_760); d.settle(); d.shot("glide")
        let was = s.project; d.drag(v, (t.x(7_680), 42), (t.x(9_600), 42)); XCTAssertEqual(s.project.glides[0], 3_840..<9_600); XCTAssertEqual(s.project.tempo(at: 9_600), 90)
        d.drag(v, (t.x(9_600), 42), (t.x(1_000), 42)); XCTAssertEqual(s.project.glides[0].count, 240, "never backwards"); s.undo(); s.undo(); XCTAssertEqual(s.project, was, "one drag, one undo")
        d.drag(v, (t.x(3_840) + 20, 42), (t.x(4_800) + 20, 42)); XCTAssertEqual(s.project.glides[0], 4_800..<8_640, "the whole change moves"); s.undo()
        let host = NSHostingView(rootView: ChangeEditor(existing: 3_840) {}.environmentObject(s).background(Theme.panel.ui).preferredColorScheme(.dark)); host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua); w.contentView = host; w.setFrameOrigin(NSPoint(x: -4000, y: 0)); w.orderFront(nil); d.settle()
        if let dir = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] { let r = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: r); try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/glide-editor.png")) }; w.close()
    }
}
