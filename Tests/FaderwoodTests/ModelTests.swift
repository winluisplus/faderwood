import XCTest
@testable import FaderwoodCore

final class ModelTests: XCTestCase {
    func project(_ c: Clip, _ kind: TrackKind = .instrument) -> (Project, UUID, UUID) {
        var p = Project(); let t = p.addTrack(kind); p.withChannel(t) { $0.clips = [c] }; return (p, t, c.id)
    }
    func midi(_ n: [Note], start: Int = 0, length: Int = 3840) -> Clip { Clip(name: "m", start: start, length: length, content: .midi(n)) }
    func heard(_ p: Project) -> [[Int]] { p.tracks.flatMap { t in t.clips.flatMap { c in c.soundingNotes.map { [$0.start + c.start, $0.length, $0.pitch] } } }.sorted { $0.lexicographicallyPrecedes($1) } }

    func testPositionText() {
        let p = Project()
        XCTAssertEqual(p.positionText(0), "1.1.1"); XCTAssertEqual(p.positionText(3840 + 960 + 240), "2.2.2"); XCTAssertEqual(p.positionText(-960), "0.4.1")
    }
    func testSplitKeepsWhatIsHeard() {
        let (p, _, id) = project(midi([Note(start: 0, length: 480, pitch: 60), Note(start: 1920, length: 480, pitch: 62)], start: 960))
        var q = p; q.splitClips([id], at: 960 + 1920)
        XCTAssertEqual(q.tracks[0].clips.count, 2); XCTAssertEqual(heard(q), heard(p))
    }
    func testSplitLoopedClipKeepsWhatIsHeard() {
        let (p0, _, id) = project(midi([Note(start: 0, length: 100, pitch: 60), Note(start: 700, length: 100, pitch: 61)], length: 960))
        var p = p0; p.loopClip(id, to: 3840); let before = heard(p); XCTAssertEqual(before.count, 8)
        p.splitClips([id], at: 1440); XCTAssertEqual(p.tracks[0].clips.count, 2); XCTAssertEqual(heard(p), before)
    }
    func testSplitAudioContinuesInTheFile() {
        let (p0, _, id) = project(Clip(name: "a", start: 0, length: 3840, content: .audio(AudioContent(file: "f"))), .audio)
        var p = p0; p.splitClips([id], at: 960)
        guard case .audio(let r) = p.tracks[0].clips[1].content else { return XCTFail() }
        XCTAssertEqual(r.offset, 24_000)
    }
    func testTrimLeftHidesNotesAndCanRevealThemAgain() {
        let (p0, _, id) = project(midi([Note(start: 0, length: 480, pitch: 60), Note(start: 1920, length: 480, pitch: 62)]))
        var p = p0; p.trimClip(id, start: 960); XCTAssertEqual(heard(p), [[1920, 480, 62]])
        p.trimClip(id, start: 0); XCTAssertEqual(heard(p), heard(p0))
    }
    func testAudioCannotBeTrimmedPastItsFile() {
        let (p0, _, id) = project(Clip(name: "a", start: 1920, length: 960, content: .audio(AudioContent(file: "f", offset: 4_800))), .audio)
        var p = p0; p.trimClip(id, start: 0); XCTAssertEqual(p.clip(id)!.start, 1920 - 192); XCTAssertEqual(p.clip(id)!.end, 2880)
        p.trimClip(id, end: 99_999, audioFrames: 28_800); XCTAssertEqual(p.clip(id)!.length, 1152)
    }
    func testTempoChangeKeepsRecordedAudioDuration() {
        let (p0, _, id) = project(Clip(name: "a", start: 960, length: 1920, content: .audio(AudioContent(file: "f"))), .audio)
        var p = p0; let before = p.samples(p.clip(id)!.length); p.setTempo(90)
        XCTAssertEqual(Double(p.samples(p.clip(id)!.length)), Double(before), accuracy: 30); XCTAssertEqual(p.clip(id)!.start, 960)
    }
    func testMovingAGroupStopsAtZeroAndRespectsTrackKinds() {
        var p = Project(); let a = p.addTrack(.instrument), b = p.addTrack(.audio)
        let one = midi([], start: 480), two = midi([], start: 960); p.withChannel(a) { $0.clips = [one, two] }
        p.moveClips([one.id, two.id], by: -5000, trackDelta: 1)
        XCTAssertEqual(p.channel(a)!.clips.map(\.start).sorted(), [0, 480]); XCTAssertTrue(p.channel(b)!.clips.isEmpty)
    }
    func testPatternSwingAndGrow() {
        var d = DrumPattern(); d.lanes[0].steps[1] = 100; d.swing = 1; XCTAssertEqual(d.notes[0].start, 320)
        d.setStepCount(32); XCTAssertEqual(d.lanes[0].steps.filter { $0 > 0 }.count, 2)
    }
    func testQuantize() {
        XCTAssertEqual(Quantize.apply(250, grid: 240), 240); XCTAssertEqual(Quantize.apply(250, grid: 240, strength: 0.5), 245)
        XCTAssertEqual(Quantize.apply(300, grid: 240, swing: 1), 320); XCTAssertEqual(Quantize.apply(-10, grid: 240), 0)
    }
    private func content(_ p: Project, _ i: Int = 0) -> AudioContent { if case .audio(let a) = p.tracks[0].clips[i].content { return a }; fatalError() }
    func testStretchScalesTheClipAndKeepsItsPlaceInTheFile() {
        let (p0, _, id) = project(Clip(name: "a", start: 960, length: 1920, content: .audio(AudioContent(file: "f", offset: 4_800))), .audio)
        var p = p0; p.stretchClip(id, to: 2)
        XCTAssertEqual(p.tracks[0].clips[0].length, 3840); XCTAssertEqual(p.tracks[0].clips[0].start, 960); XCTAssertEqual(content(p).offset, 4_800)
        p.splitClips([id], at: 2880); XCTAssertEqual(content(p, 1).offset, 4_800 + 24_000, "two beats heard at double length are one beat of the recording")
        var q = p0; q.stretchClip(id, to: 0.5); q.trimClip(id, start: 0); XCTAssertEqual(q.tracks[0].clips[0].start, 960 - 96, "only 0.05 s are hidden before the start"); XCTAssertEqual(content(q).offset, 0)
        q.trimClip(id, end: 99_999, audioFrames: 96_000); XCTAssertEqual(q.tracks[0].clips[0].length, 1920, "two seconds of recording last one second")
        q.stretchClip(id, to: 99); XCTAssertEqual(content(q).stretch, 4); q.stretchClip(id, to: .nan); XCTAssertEqual(content(q).stretch, 4)
    }
    func testClipsThatFollowTheTempoStayOnTheBeat() {
        var c = AudioContent(file: "f"); c.followsTempo = true
        let (p0, _, _) = project(Clip(name: "a", start: 960, length: 3840, content: .audio(c)), .audio); var p = p0
        p.setTempo(150); XCTAssertEqual(p.tracks[0].clips[0].length, 3840); XCTAssertEqual(content(p).stretch, 0.8, accuracy: 1e-9)
        p.setTempo(120); XCTAssertEqual(content(p).stretch, 1, accuracy: 1e-9); XCTAssertFalse(content(p).isProcessed)
    }
    func testPitchAndTimeAreSavedAndOlderProjectsOpen() throws {
        let f = ProjectFile(FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID()).faderwood")); defer { try? FileManager.default.removeItem(at: f.url) }
        func text() throws -> String { try String(contentsOf: f.main) }
        let (p0, _, id) = project(Clip(name: "a", start: 0, length: 960, content: .audio(AudioContent(file: "f"))), .audio); var p = p0
        try f.save(p); XCTAssertTrue(try text().contains("\"formatVersion\":1"), "older versions can still open it")
        var old = try text(); for k in ["\"cents\":0,", "\"followsTempo\":false,", "\"parts\":[],", ",\"stretch\":1,\"takes\":[],\"transpose\":0", ",\"warp\":[]"] { XCTAssertTrue(old.contains(k), k); old = old.replacingOccurrences(of: k, with: "") }
        try old.write(to: f.main, atomically: true, encoding: .utf8); XCTAssertEqual(try f.load().project, p)
        p.withClip(id) { var a = AudioContent(file: "f"); a.transpose = -5; a.cents = 20; $0.content = .audio(a) }; p.stretchClip(id, to: 1.25)
        try f.save(p); XCTAssertTrue(try text().contains("\"formatVersion\":2")); XCTAssertEqual(try f.load().project, p)
    }
    func testUndoGroupsOneDrag() {
        var h = History(), p = Project()
        for v in [0.1, 0.2, 0.3] { h.record(p, name: "Volume", key: "v"); p.master.volume = v }
        h.endGroup(); h.record(p, name: "Tempo"); p.setTempo(99)
        p = h.undo(p)!; XCTAssertEqual(p.tempo, 120); XCTAssertEqual(p.master.volume, 0.3)
        p = h.undo(p)!; XCTAssertEqual(p.master.volume, Track.unity); XCTAssertNil(h.undo(p))
        p = h.redo(p)!; XCTAssertEqual(p.master.volume, 0.3)
    }
    func testSaveLoadAndCrashRecovery() throws {
        let f = ProjectFile(FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID()).faderwood")); defer { try? FileManager.default.removeItem(at: f.url) }
        var p = Project(); let id = p.addTrack(.drums, instrument: Presets.drums[0].instrument)
        p.withChannel(id) { $0.clips = [Clip(name: "p", start: 0, length: 3840, content: .pattern(DrumPattern()))]; $0.volume = 0 }
        p.setAutomation(id, .pan) { $0 = [AutomationPoint(tick: 5, value: 2)] }
        try f.save(p); var r = try f.load(); XCTAssertEqual(r.project, p); XCTAssertFalse(r.recovered)
        p.setTempo(77); try f.autosave(p); r = try f.load(); XCTAssertEqual(r.project.tempo, 77); XCTAssertTrue(r.recovered)
        try Data("half a fi".utf8).write(to: f.autosave); r = try f.load(); XCTAssertEqual(r.project.tempo, 120)
        try Data(#"{"formatVersion":99}"#.utf8).write(to: f.main); XCTAssertThrowsError(try f.load()) { XCTAssertTrue($0.localizedDescription.contains("newer")) }
    }
    func testParamsRoundTrip() {
        for ps in EffectKind.allCases.map(\.params) + [.synth, .drums, .sampler].map(Instrument.params) { for q in ps {
            XCTAssertTrue(q.range.contains(q.initial), q.name); XCTAssertEqual(q.value(q.normalized(q.initial)), q.initial, accuracy: 0.001 * max(1, abs(q.initial)), q.name)
        } }
    }
}

final class MidiTests: XCTestCase {
    /// Large pianos define the same name again before each velocity layer.
    func testSFZNamesCanBeDefinedAgain() {
        let layers = (1...12).map { "<group> #define $VEL v\($0)\nlovel=\($0 * 10 - 9) hivel=\($0 * 10) #include \"r.txt\"" }.joined(separator: "\n")
        let r = SFZ.parse(layers) { $0.hasSuffix("r.txt") ? "<region> key=60 sample=C4$VEL.wav" : nil }
        XCTAssertEqual(r.sorted { $0.lovel < $1.lovel }.map { $0.sample }, (1...12).map { "C4v\($0).wav" })
    }

    func testParsing() {
        XCTAssertEqual(MidiMessage.parse([0x90, 60, 100, 0xF8, 62, 0]), [.noteOn(channel: 0, pitch: 60, velocity: 100), .noteOff(channel: 0, pitch: 62)])
        XCTAssertEqual(MidiMessage.parse([0xF0, 1, 2, 0xF7, 0xB9, 70, 5, 0xE0, 0]), [.control(channel: 9, number: 70, value: 5)])
    }
    func testKnobNeverJumpsAndReachesBothEnds() {
        var v = 0.8, last = 10
        for k in 11...127 { let n = KnobScaling.move(v, from: last, to: k); XCTAssertGreaterThanOrEqual(n, v); XCTAssertLessThan(n - v, 0.01); v = n; last = k }
        XCTAssertEqual(v, 1)
        for k in stride(from: 126, through: 0, by: -1) { v = KnobScaling.move(v, from: last, to: k); last = k }
        XCTAssertEqual(v, 0)
    }
    func testRecordClockFoldsCyclePasses() {
        let c = RecordClock(start: 500, cycle: (0, 1000))
        XCTAssertEqual(c.locate(499).position, 999); XCTAssertEqual(c.locate(500).position, 0); XCTAssertEqual(c.locate(1700).pass, 2); XCTAssertEqual(c.locate(1700).position, 200)
        let p = c.pieces(from: -50, to: 1700); XCTAssertEqual(p.map(\.length), [500, 1000, 200]); XCTAssertEqual(p.map(\.position), [500, 0, 0]); XCTAssertEqual(p.map(\.elapsed), [0, 500, 1500])
    }
    func testNotesPlayedJustBeforeTheBeatAreKept() {
        var r = NoteRecorder(); r.on(60, 90, at: -2000); r.off(60, at: 10_000); r.on(62, 90, at: -40_000); r.off(62, at: -20_000); r.on(64, 80, at: 24_000); r.finish(at: 48_000)
        let n = r.notes(RecordClock(start: 0, cycle: nil), project: Project()).sorted { $0.start < $1.start }
        XCTAssertEqual(n.map(\.pitch), [60, 64]); XCTAssertEqual(n.map(\.start), [0, 960]); XCTAssertEqual(n[1].length, 960)
    }
    func testNoteHeldAcrossCycleEndIsCutThere() {
        var r = NoteRecorder(); r.on(60, 90, at: 72_000); r.off(60, at: 110_000)
        XCTAssertEqual(r.notes(RecordClock(start: 0, cycle: (0, 96_000)), project: Project())[0].length, 960)
    }
    func testAutomationRecordingReplacesItsSpan() {
        var p = Project(); let id = p.addTrack(.audio)
        p.setAutomation(id, .volume) { $0 = [0, 500, 2000].map { AutomationPoint(tick: $0, value: 0.5) } }
        p.writeAutomation(id, .volume, recorded: (0...100).map { AutomationPoint(tick: 400 + $0 * 5, value: Double($0) / 100) })
        let pts = p.channel(id)!.automation["volume"]!; XCTAssertEqual(pts.first!.tick, 0); XCTAssertEqual(pts.last!.tick, 2000); XCTAssertFalse(pts.contains { $0.tick == 500 && $0.value == 0.5 }); XCTAssertLessThan(pts.count, 24)
        XCTAssertEqual(pts.first { $0.tick == 900 }?.value, 1)
    }
    func testSFZ() {
        let text = """
        // c
        #define $EXT wav
        <control> default_path=Samples\\ set_cc64=0
        <global> ampeg_release=0.5
        <group> lovel=1 hivel=64 volume=-3
        <region> sample=my piano c4.$EXT key=c4 tune=5 <region> sample=b.$EXT lokey=61 hikey=d4 pitch_keycenter=62
        <group> #include "more.sfz"
        <region> sample=ped.wav key=60 locc64=64
        <region> sample=*sine key=60
        """
        let r = SFZ.parse(text) { $0 == "more.sfz" ? "seq_length=2\n<region> sample=x.$EXT seq_position=2 key=63 loop_mode=one_shot\n" : nil }
        XCTAssertEqual(r.map(\.sample), ["Samples/my piano c4.wav", "Samples/b.wav", "Samples/x.wav"])
        XCTAssertEqual(r[0].lokey, 60); XCTAssertEqual(r[0].release, 0.5); XCTAssertEqual(r[0].hivel, 64); XCTAssertEqual(r[0].volume, -3); XCTAssertEqual(r[0].tune, 5)
        XCTAssertEqual(r[1].hikey, 62); XCTAssertEqual(r[1].root, 62); XCTAssertEqual(r[2].hivel, 127); XCTAssertEqual(r[2].seqLength, 2); XCTAssertEqual(r[2].loopMode, "one_shot")
    }
    func testThinningCoversEveryVelocity() {
        let r = (0..<16).map { i -> SFZRegion in var r = SFZRegion(); r.lovel = i * 8; r.hivel = i * 8 + 7; r.sample = "\(i)"; return r }
        let t = SFZ.thin(r, layers: 4); XCTAssertEqual(t.map(\.lovel), [0, 32, 64, 96]); XCTAssertEqual(t.map(\.hivel), [31, 63, 95, 127])
    }
}
