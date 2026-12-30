import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class TakeTests: XCTestCase {
    private func content(_ c: Clip?) -> AudioContent { if case .audio(let a)? = c?.content { return a }; XCTFail("no audio"); return AudioContent(file: "") }
    /// Three passes of one second each round a cycle at 120 BPM (a second is 1,920 ticks), in one file.
    private func passes(_ p: inout Project, last: Int = 48_000) -> (UUID, UUID) {
        let t = p.addTrack(.audio, name: "Voice")
        let c = p.addRecording((0..<3).map { Recorded(file: "v.wav", skip: $0 * 48_000, length: $0 == 2 ? last : 48_000, position: 0) }, to: t, name: "Voice take", frames: { _ in 144_000 })!
        return (t, c)
    }

    func testPassesBecomeTakesAndPartsAreChosen() {
        var p = Rig.dry(); let (t, id) = passes(&p); var a = content(p.clip(id))
        XCTAssertEqual(p.tracks.count, 1); XCTAssertEqual(p.channel(t)!.clips.count, 1); XCTAssertEqual(p.clip(id)!.length, 1_920)
        XCTAssertEqual(a.takes.map(\.name), ["Take 1", "Take 2", "Take 3"]); XCTAssertEqual(a.parts.map(\.take), [a.takes[2].id], "the newest is heard")
        let (x, y, z) = (a.takes[0].id, a.takes[1].id, a.takes[2].id)
        a.choose(x, from: 10_000, to: 20_000); XCTAssertEqual(a.parts, [TakePart(from: 0, take: z), TakePart(from: 10_000, take: x), TakePart(from: 20_000, take: z)])
        a.choose(y, from: 19_500, to: 60_000); XCTAssertEqual(a.parts, [TakePart(from: 0, take: z), TakePart(from: 10_000, take: x), TakePart(from: 20_000, take: y)], "lands on the cut nearby")
        a.choose(y, from: 100, to: 300); XCTAssertEqual(a.parts.count, 3, "too short to hear")
        a.moveCut(1, to: 15_000); a.moveCut(2, to: 0); XCTAssertEqual(a.parts.map(\.from), [0, 15_000, 16_200], "cuts can’t pass each other")
        XCTAssertEqual(a.part(at: 15_500), 15_000..<16_200); XCTAssertEqual(a.part(at: 40_000), 16_200..<48_000)
        p.editTakes(id) { $0 = a }; p.removeTake(x, from: id); XCTAssertEqual(content(p.clip(id)).parts, [TakePart(from: 0, take: z), TakePart(from: 16_200, take: y)], "its part goes to the newest")
        p.removeTake(z, from: id); a = content(p.clip(id)); XCTAssertEqual(a, AudioContent(file: "v.wav", offset: 48_000), "one take left is an ordinary clip"); XCTAssertEqual(p.neededFormat, 1)

        // A last pass that was cut short is kept, but the one before it is heard.
        var q = Rig.dry(); let (_, k) = passes(&q, last: 9_000); a = content(q.clip(k)); XCTAssertEqual(a.takes.count, 3); XCTAssertEqual(a.parts.map(\.take), [a.takes[1].id])
        // So is a first pass that began before the cycle, for what only it has.
        var r = Rig.dry(); let u = r.addTrack(.audio), m = r.addRecording([Recorded(file: "a", skip: 0, length: 96_000, position: 0), Recorded(file: "a", skip: 96_000, length: 48_000, position: 48_000)], to: u, name: "a") { _ in nil }!
        a = content(r.clip(m)); XCTAssertEqual(a.parts, [TakePart(from: 0, take: a.takes[0].id), TakePart(from: 48_000, take: a.takes[1].id)])
    }

    func testRecordingOverAClipMakesATake() throws {
        var p = Rig.dry(); let t = p.addTrack(.audio)
        // A trimmed clip, 6 dB up: heard from bar 2, two seconds, starting 10,000 frames into its file.
        var old = Clip(name: "Lead", start: 3_840, length: 3_840, content: .audio(AudioContent(file: "old.wav", offset: 10_000))); if case .audio(var a) = old.content { a.gain = 6; a.fadeIn = 0.1; old.content = .audio(a) }
        p.withChannel(t) { $0.clips = [old] }; let before = p
        func record(_ from: Int, _ frames: Int) -> [Clip] { p.addRecording([Recorded(file: "new.wav", skip: 500, length: frames, position: p.samples(from))], to: t, name: "Lead take") { _ in 200_000 }; return p.channel(t)!.clips }
        // Punched in for half a second in the middle.
        var c = record(5_760, 24_000), a = content(c[0]); XCTAssertEqual(c.count, 1); XCTAssertEqual(c[0].id, old.id); XCTAssertEqual(c[0].start, 3_840); XCTAssertEqual(c[0].length, 3_840)
        XCTAssertEqual(a.takes[0].length, 200_000); XCTAssertEqual(a.takes[0].gain, 6); XCTAssertEqual(a.gain, 0); XCTAssertEqual(a.fadeIn, 0.1)
        XCTAssertEqual(a.parts, [TakePart(from: 0, take: a.takes[0].id), TakePart(from: 58_000, take: a.takes[1].id), TakePart(from: 82_000, take: a.takes[0].id)])
        // From before the clip until after it.
        c = record(1_920, 48_000 * 4); a = content(c[0]); XCTAssertEqual(c.count, 1); XCTAssertEqual(c[0].start, 1_920); XCTAssertEqual(c[0].end, 9_600); XCTAssertEqual(a.takes.count, 3); XCTAssertGreaterThanOrEqual(a.offset, 0)
        let k = p.audioPieces(c[0]); XCTAssertEqual(k.count, 1); XCTAssertEqual(k[0].content.file, "new.wav"); XCTAssertEqual(k[0].offset, 500); XCTAssertEqual(k[0].start, 48_000)
        // The first take is still heard exactly where it was.
        p.editTakes(old.id) { $0.choose($0.takes[0].id, from: 0, to: .max, snapping: false) }
        let one = p.audioPieces(p.clip(old.id)!).first { $0.content.file == "old.wav" }!; XCTAssertEqual(one.start - one.offset, 96_000 - 10_000); XCTAssertEqual(one.content.gain, 6)
        // Clips that only touch, that loop or that were stretched stay as they are.
        p = before; XCTAssertEqual(record(7_200, 96_000).count, 2); p = before; p.loopClip(old.id, to: 11_520); XCTAssertEqual(record(3_840, 96_000).count, 2); p = before; p.stretchClip(old.id, to: 1.5); XCTAssertEqual(record(3_840, 96_000).count, 2)
        p = before; p.withClip(old.id) { $0.muted = true }; XCTAssertEqual(record(3_840, 96_000).count, 2)
    }

    func testTheChosenPartsAreHeardWithoutClicks() throws {
        let rig = Rig(), tones = [0.05, 0.08, 0.11]
        rig.file("v.wav", frames: 144_000) { Float(sin(Double($0) * tones[$0 / 48_000])) * 0.3 }
        var p = Rig.dry(); let (_, id) = passes(&p)
        p.editTakes(id) { a in a.choose(a.takes[0].id, from: 0, to: 16_000); a.choose(a.takes[1].id, from: 16_000, to: 32_000) }
        func render(_ p: Project, _ n: Int) -> [Float] { rig.engine.update(p); rig.engine.play(from: 0); defer { rig.engine.stop(); _ = rig.render(4_800) }; return rig.render(n).l }
        func tone(_ x: [Float], _ r: Range<Int>) -> Double { Array(x[r]).pitch * 2 * .pi / 48_000 }
        let out = render(p, 60_000)
        for (i, r) in [1_000..<15_000, 17_000..<31_000, 33_000..<47_000].enumerated() { XCTAssertEqual(tone(out, r), tones[i], accuracy: 0.001) }
        let steepest = zip(out[100..<47_900], out[101..<47_901]).map { abs($0 - $1) }.max()!; XCTAssertLessThan(steepest, 0.3 * 0.11 * 1.5 * 0.75, "no jump at a cut"); XCTAssertEqual(Array(out[48_600...]).peak, 0)
        for cut in [16_000, 32_000] { XCTAssertGreaterThan(Array(out[cut + 100..<cut + 400]).peak, 0.1, "no hole at a cut") }

        // Flattened, it sounds the same.
        var flat = p; let made = flat.flattenTakes(id); XCTAssertEqual(made.count, 3); XCTAssertEqual(flat.neededFormat, 1); XCTAssertFalse(flat.tracks[0].clips.contains { !content($0).takes.isEmpty })
        let same = render(flat, 60_000); XCTAssertLessThan(zip(out, same).map { abs($0 - $1) }.max()!, 0.03)
        // Split, moved and trimmed like any other clip.
        var cut = p; let right = cut.splitClips([id], at: 960).first!; cut.moveClips([right], by: 1_920); let apart = render(cut, 110_000)
        XCTAssertEqual(tone(apart, 17_000..<23_000), tones[1], accuracy: 0.001); XCTAssertEqual(tone(apart, 73_000..<79_000), tones[1], accuracy: 0.001); XCTAssertEqual(tone(apart, 81_500..<95_000), tones[2], accuracy: 0.001)
        // Looped: the second time round is the same as the first.
        var loop = p; loop.loopClip(id, to: 3_840); let twice = render(loop, 96_000); XCTAssertLessThan(zip(twice[1_000..<47_000], twice[49_000..<95_000]).map { abs($0 - $1) }.max()!, 0.0001)
    }

    func testStretchedTakesKeepTheirPlaces() async throws {
        let rig = Rig(), tones = [0.05, 0.08, 0.11]; rig.file("v.wav", frames: 144_000) { Float(sin(Double($0) * tones[$0 / 48_000])) * 0.3 }
        var p = Rig.dry(); let (_, id) = passes(&p); p.editTakes(id) { a in a.choose(a.takes[0].id, from: 0, to: 24_000) }; p.stretchClip(id, to: 1.5)
        rig.engine.update(p); try await rig.engine.finishPreparing(p); rig.engine.update(p); rig.engine.play(from: 0); let out = rig.render(80_000).l
        XCTAssertEqual(Array(out[4_000..<34_000]).pitch * 2 * .pi / 48_000, 0.05, accuracy: 0.001); XCTAssertEqual(Array(out[38_000..<69_000]).pitch * 2 * .pi / 48_000, 0.11, accuracy: 0.001); XCTAssertEqual(Array(out[72_600...]).peak, 0)
        let flat = { var q = p; q.flattenTakes(id); return q }().tracks[0].clips; XCTAssertEqual(flat.map(\.start), [0, 1_440]); XCTAssertEqual(flat[1].end, 2_880)
    }

    func testTakesAreSavedAndDamageIsRepaired() throws {
        var p = Rig.dry(); let (_, id) = passes(&p); p.editTakes(id) { $0.choose($0.takes[0].id, from: 0, to: 20_000) }; XCTAssertEqual(p.neededFormat, 7)
        let d = try JSONEncoder().encode(p); XCTAssertEqual(try JSONDecoder().decode(Project.self, from: d), p)
        var a = content(p.clip(id)); a.parts = [TakePart(from: 900, take: UUID()), TakePart(from: 500, take: a.takes[1].id), TakePart(from: -4, take: a.takes[0].id)]; a.takes[2].length = -1; a.tidyTakes()
        XCTAssertEqual(a.takes.count, 2); XCTAssertEqual(a.parts, [TakePart(from: 0, take: a.takes[1].id)])
    }

    func testTakesAreRecordedAndChosenInTheEditor() throws {
        let d = Desk(), s = d.studio; defer { d.close() }
        let t = s.project.tracks[2].id, bar = s.project.ticksPerBar, one = Int(s.project.samples(bar)); s.edit("Empty") { $0.withChannel(t) { $0.clips = [] } }
        func record(_ passes: Int) throws {
            let u = s.file.audio.appendingPathComponent("t.recording.wav"), w = try WavWriter(u, rate: sampleRate, channels: 1)
            let x: [Float] = (0..<one * passes).map { i in
                let slow = 7_000 + (i / one) * 3_000, swell: Double = abs(sin(Double(i) / Double(slow)))
                return Float(sin(Double(i) * 0.03) * 0.8 * (0.35 + 0.65 * swell))
            }
            try x.withUnsafeBufferPointer { try w.write($0) }; try w.close()
            s.finish(AudioInput.Take(file: u, frames: x.count, rate: sampleRate, hostTime: 0, dropped: 0), began: 0, until: Int64(x.count), clock: RecordClock(start: 0, cycle: (0, Int64(one))), on: [t]); for _ in 0..<60 where s.isSaving { d.settle(0.05) }
        }
        try record(3); let id = s.project.channel(t)!.clips[0].id; func a() -> AudioContent { content(s.project.clip(id)) }
        XCTAssertEqual(s.project.tracks.count, 3); XCTAssertEqual(a().takes.count, 3); XCTAssertEqual(s.notice?.action, "Show Takes"); s.notice?.perform?(); s.notice = nil; d.settle(0.6)
        let v = d.find(TakesView.self), k = s.project.stackPieces(s.project.clip(id)!)[0], q = one / 4
        d.drag(v, (v.x(q, k), v.rowRect(0).midY), (v.x(q * 2, k), v.rowRect(0).midY))
        XCTAssertEqual(a().parts.count, 3); XCTAssertEqual(Double(a().parts[1].from), Double(q), accuracy: 400); XCTAssertEqual(Double(a().parts[2].from), Double(q * 2), accuracy: 400); XCTAssertEqual(a().parts[1].take, a().takes[0].id)
        s.undo(); XCTAssertEqual(a().parts.count, 1, "the drag is one step"); s.redo()
        let mid = Double(a().parts[1].from); d.drag(v, (v.x(Int(mid), k), v.rowRect(2).midY), (v.x(q / 2, k), v.rowRect(2).midY)); XCTAssertEqual(Double(a().parts[1].from), Double(q / 2), accuracy: 400, "a cut is moved")
        d.click(v, v.x(q * 3, k), v.rowRect(1).midY); XCTAssertEqual(a().parts.map(\.take), [2, 0, 1].map { a().takes[$0].id }, "a click swaps the part"); d.shot("takes")
        s.useTake(id, a().takes[1].id); XCTAssertEqual(a().parts.count, 1); s.undo()

        // Recording again adds to the same clip, and while it runs the track’s earlier takes are quiet.
        try record(1); XCTAssertEqual(a().takes.map(\.name).last, "Take 4"); XCTAssertEqual(s.project.channel(t)!.clips.count, 1); s.undo(); s.notice = nil
        s.takeTracks = [t]; s.recordClock = RecordClock(start: 0, cycle: nil); XCTAssertTrue(s.heardProject.channel(t)!.clips[0].muted); XCTAssertFalse(s.project.channel(t)!.clips[0].muted); s.recordClock = nil; XCTAssertEqual(s.heardProject, s.project)
        s.show(.notes); d.shot("takes-notes"); s.show(.clip); d.shot("takes-clip"); s.show(.takes)
        s.flatten(id); XCTAssertEqual(s.project.channel(t)!.clips.count, 3); XCTAssertNotNil(s.openClip.flatMap(s.project.clip)); d.shot("takes-flat"); s.undo(); XCTAssertEqual(a().takes.count, 3)
        s.open(id); for _ in 0..<6 { try record(1) }; d.window.setContentSize(NSSize(width: 1080, height: 640)); d.settle(); XCTAssertNil(s.notice, "the takes are already in view"); d.shot("takes-many"); XCTAssertEqual(a().takes.count, 9); let few = d.find(TakesView.self); XCTAssertLessThanOrEqual(few.rowRect(8).maxY, few.bounds.height + 1)
    }
}
