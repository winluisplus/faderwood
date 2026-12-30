import FaderwoodDSP
import XCTest
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class PadTests: XCTestCase {
    /// A ramp in level, so that every frame of the recording can be told apart.
    private func kit(_ rig: Rig, _ set: (inout [Pad]) -> Void) -> (Project, UUID) {
        rig.file("ramp.wav", frames: 48_000) { Float($0) / 48_000 }
        var p = Rig.dry(), i = Instrument.kit(); set(&i.pads!); let id = p.addTrack(.drums, instrument: i); rig.engine.update(p); return (p, id)
    }
    private func ramp(_ a: Int, _ b: Int, _ f: (inout Pad) -> Void = { _ in }) -> Pad { var p = Pad(name: "r", file: "ramp.wav", start: a, end: b); p.velocity = 0; f(&p); return p }

    func testAPadPlaysExactlyItsPart() {
        let rig = Rig(), (_, id) = kit(rig) { $0[0] = ramp(12_000, 24_000); $0[1] = ramp(12_000, 24_000) { $0.reversed = true } }
        rig.engine.send(.noteOn(channel: 9, pitch: 36, velocity: 100), to: id); let a = rig.render(14_000).l
        for k in [100, 5_000, 11_000] { XCTAssertEqual(a[k], Float(12_000 + k) / 48_000, accuracy: 0.0001) }
        XCTAssertEqual(a[12_100..<14_000].map { $0 }.peak, 0, "stops at its end"); XCTAssertLessThan(abs(a[11_998]), 0.02, "without a click")
        rig.engine.send(.noteOn(channel: 9, pitch: 37, velocity: 100), to: id); let b = rig.render(14_000).l
        for k in [100, 5_000, 11_000] { XCTAssertEqual(b[k], Float(23_999 - k) / 48_000, accuracy: 0.0001, "backwards") }
        rig.engine.send(.noteOn(channel: 9, pitch: 40, velocity: 100), to: id); XCTAssertEqual(rig.render(2_000).l.peak, 0, "an empty pad is silent")
    }
    func testPlayModesAndChokeGroups() {
        let rig = Rig(), (_, id) = kit(rig) {
            $0[0] = ramp(0, 48_000); $0[1] = ramp(24_000, 48_000) { $0.play = .hold }; $0[2] = ramp(24_000, 28_800) { $0.play = .loop }
            $0[3] = ramp(24_000, 48_000) { $0.choke = 1 }; $0[4] = ramp(0, 480) { $0.choke = 1 }
        }
        func on(_ n: Int) { rig.engine.send(.noteOn(channel: 9, pitch: 35 + n, velocity: 100), to: id) }; func off(_ n: Int) { rig.engine.send(.noteOff(channel: 9, pitch: 35 + n), to: id) }
        on(1); _ = rig.render(1_000); off(1); XCTAssertGreaterThan(rig.render(30_000).l.peak, 0.5, "one shot plays on"); _ = rig.render(30_000)
        on(2); _ = rig.render(1_000); off(2); _ = rig.render(4_800); XCTAssertLessThan(rig.render(1_000).l.peak, 0.001, "hold stops")
        on(3); _ = rig.render(20_000); let l = rig.render(4_800).l; XCTAssertGreaterThan(l.map { abs($0) }.min()!, 0.45, "loop goes round"); off(3); _ = rig.render(9_600)
        on(4); _ = rig.render(1_000); on(5); _ = rig.render(4_800); XCTAssertLessThan(rig.render(1_000).l.peak, 0.001, "choked by its group")
        on(1); _ = rig.render(20_000); on(1); _ = rig.render(4_800); XCTAssertEqual(rig.render(10).l[0], 4_800 / 48_000, accuracy: 0.001, "hitting a pad again starts it over instead of piling up")
    }
    func testOnePadAcrossTheKeyboard() {
        let rig = Rig(); rig.file("tone.wav", frames: 96_000) { sinf(Float($0) * 2 * .pi * 220 / 48_000) * 0.5 }
        var p = Rig.dry(), pad = Pad(name: "t", file: "tone.wav", end: 96_000); pad.play = .hold; let id = p.addTrack(.instrument, instrument: .keys(pad)); rig.engine.update(p)
        for (key, hz) in [(60, 220.0), (72, 440), (55, 220 * pow(2, -5.0 / 12))] {
            rig.engine.send(.noteOn(channel: 0, pitch: key, velocity: 100), to: id); _ = rig.render(4_800); XCTAssertEqual(rig.render(24_000).l.pitch, hz, accuracy: 0.6); rig.engine.send(.noteOff(channel: 0, pitch: key), to: id); _ = rig.render(24_000)
        }
    }
    func testEditingWhileItPlaysIsSafe() {
        let rig = Rig(); var (p, id) = kit(rig) { $0[0] = ramp(0, 48_000) { $0.play = .loop } }
        for k in 0..<60 { rig.engine.send(.noteOn(channel: 9, pitch: 36, velocity: 100), to: id); p.withChannel(id) { $0.instrument!.pads![0].trim(start: k * 300, frames: 48_000); $0.instrument!.pads![0].reversed = k % 2 == 0 }; rig.engine.update(p); XCTAssertTrue(rig.render(700).l.allSatisfy(\.isFinite)) }
        p.withChannel(id) { $0.instrument!.pads![0] = Pad() }; rig.engine.update(p); _ = rig.render(9_600)
        p.tracks = []; rig.engine.update(p); XCTAssertEqual(rig.render(4_800).l.peak, 0)
    }
    func testHitsAreFoundWhereTheyStart() throws {
        let rig = Rig(), starts = [6_000, 21_000, 30_500, 52_000, 70_000]; var s: UInt32 = 7
        rig.file("hits.wav", frames: 96_000) { f in
            s = s &* 1664525 &+ 1013904223; let n = Float(Int32(bitPattern: s)) / Float(Int32.max); var x = n * 0.0006
            for (i, a) in starts.enumerated() where f >= a { x += n * expf(-Float(f - a) / 3_000) * [0.8, 0.3, 0.6, 0.15, 0.7][i] }; return x
        }
        let src = try AudioSource(rig.folder.appendingPathComponent("hits.wav")), found = Chop.hits(in: src, 0..<96_000)
        XCTAssertEqual(found.count, 5); for (a, b) in zip(found, starts) { XCTAssertEqual(Double(a), Double(b), accuracy: 150, "within 3 ms") }
        XCTAssertTrue(zip(found, starts).allSatisfy { $0 <= $1 + 24 }, "the attack is never cut off")
        XCTAssertEqual(Chop.hits(in: src, 0..<96_000, most: 2).count, 2); XCTAssertEqual(Chop.parts(100..<900, 4), [100, 300, 500, 700])
        let r = try XCTUnwrap(Chop.sound(in: src)); XCTAssertEqual(Double(r.lowerBound), 6_000, accuracy: 400); XCTAssertLessThan(r.upperBound, 96_001)
        rig.file("steady.wav", frames: 48_000) { sinf(Float($0) * 0.05) * 0.4 }; XCTAssertEqual(Chop.hits(in: try AudioSource(rig.folder.appendingPathComponent("steady.wav")), 0..<48_000).count, 1, "a held note is one piece")
        rig.file("quiet.wav", frames: 48_000) { _ in s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / Float(Int32.max) * 0.0005 }; XCTAssertNil(Chop.sound(in: try AudioSource(rig.folder.appendingPathComponent("quiet.wav"))))
    }
    func testPadsAndKeysReachEveryPad() {
        XCTAssertEqual((36...51).map { Pad.index(pitch: $0, fromKeys: false) }, Array(0..<16)); XCTAssertEqual((48...63).map { Pad.index(pitch: $0, fromKeys: true) }, Array(0..<16))
        XCTAssertEqual(Pad.index(pitch: 36, fromKeys: true), 0); XCTAssertEqual(Pad.index(pitch: 0, fromKeys: false), 12); XCTAssertEqual(Pad.index(pitch: 127, fromKeys: true), 15)
        var p = Pad(name: "a", file: "f", end: 4_800); p.trim(start: 9_000, frames: 4_800); XCTAssertEqual(p.start, 4_320); p.trim(end: 0, frames: 4_800); XCTAssertEqual(p.end, 4_800); p.trim(start: -5, frames: 4_800); XCTAssertEqual(p.start, 0)
    }
    /// A kit whose pads 1 and 2 are single clicks, so that every hit can be found in the sound to the sample.
    private func clicks(_ change: (inout Project) -> Void = { _ in }) -> (Rig, Project, MidiInput, UUID) {
        let rig = Rig(); rig.file("click.wav", frames: 2_000) { $0 < 60 ? 0.8 : 0 }
        var p = Rig.dry(), i = Instrument.kit(); for k in 0..<2 { i.pads![k] = Pad(name: "c", file: "click.wav", end: 2_000); i.pads![k].velocity = 0; i.pads![k].pan = k == 0 ? -1 : 1 }
        let id = p.addTrack(.drums, instrument: i); change(&p); rig.engine.update(p)
        let m = MidiInput(engine: rig.engine), slot = rig.engine.slot(id); m.route(melodic: 1000, drums: slot, kits: [slot], mapped: []); return (rig, p, m, id)
    }
    /// Where pulses begin: the first sample to rise out of silence.
    private func at(_ x: [Float]) -> [Int] { x.indices.filter { abs(x[$0]) > 0.0005 && ($0 == 0 || abs(x[$0 - 1]) <= 0.0005) } }
    private func pad(_ m: MidiInput, _ n: Int, _ on: Bool) { m.receive(on ? .noteOn(channel: 9, pitch: 35 + n, velocity: 100) : .noteOff(channel: 9, pitch: 35 + n)) }

    func testRepeatWithoutTheSongStartsAtOnceAndKeepsTime() {
        let (rig, _, m, _) = clicks(); m.repeatPads(.sixteenth)       // 120 BPM: every 6,000 samples
        _ = rig.render(1_000); pad(m, 1, true); XCTAssertEqual(at(rig.render(13_000).l), [0, 6_000, 12_000])
        pad(m, 2, true); XCTAssertEqual(at(rig.render(5_120).r), [0, 5_000], "a second pad, just late, plays at once and then joins the first one’s time")
        m.repeatPads(.eighthT); XCTAssertEqual(at(rig.render(12_000).l).map { ($0 + 18_120) % 8_000 }.filter { $0 != 0 }, [], "a new rate counts while held"); _ = rig.render(80)
        pad(m, 1, false); pad(m, 2, false); XCTAssertEqual(rig.render(30_000).l.peak, 0, "letting go stops it")
        m.repeatPads(nil); pad(m, 1, true); XCTAssertEqual(at(rig.render(30_000).l).count, 1); pad(m, 1, false)
        m.repeatPads(.quarter); pad(m, 1, true); _ = rig.render(100); m.repeatPads(nil); XCTAssertEqual(rig.render(60_000).l.peak, 0, "switching it off lets go")
    }
    func testRepeatFollowsTheSongAndIsRecordedOnTheGrid() {
        for bpm in [120.0, 97.3, 174.61] {
            let (rig, p, m, id) = clicks { $0.tempo = bpm }, slot = rig.engine.slot(id); m.repeatPads(.sixteenthT); m.beginRecording(slots: [slot], latency: 0); rig.engine.play(from: 0)
            let early = 512 * 5; _ = rig.render(early); pad(m, 1, true); let out = rig.render(100_000 / 512 * 512).l; pad(m, 1, false); _ = rig.render(512)
            let lines = (0..<400).map { Int(p.samples($0 * 160)) }, heard = at(out).map { $0 + early }, first = lines.first { $0 >= early }!
            XCTAssertEqual(heard, lines.filter { $0 >= first && $0 < early + out.count }, "\(bpm)")
            let r = m.endRecording(at: 1_000_000)[slot]!.notes(RecordClock(start: 0, cycle: nil), project: p)
            XCTAssertEqual(r.map { $0.start % 160 }.filter { $0 != 0 }, []); XCTAssertEqual(r.count, heard.count); XCTAssertEqual(r.map(\.length).max()!, 120, "with room between the notes")
        }
    }
    func testAPadHitJustLateOrTappedStillCounts() {
        let (rig, p, m, id) = clicks(), slot = rig.engine.slot(id); m.repeatPads(.eighth); m.beginRecording(slots: [slot], latency: 0); rig.engine.play(from: 0)      // lines 12,000 apart
        _ = rig.render(12_800); pad(m, 1, true); XCTAssertEqual(at(rig.render(12_800).l), [0, 11_200], "800 late: at once, then on the grid"); pad(m, 1, false)
        _ = rig.render(5_120); pad(m, 1, true); pad(m, 1, false); XCTAssertEqual(at(rig.render(20_480).l), [36_000 - 30_720], "a tap between lines sounds once, on the next")
        let n = m.endRecording(at: 1_000_000)[slot]!.notes(RecordClock(start: 0, cycle: nil), project: p); XCTAssertEqual(n.map(\.start), [480, 960, 1_440])
    }
    func testRepeatThroughCountInCycleTempoAndStop() {
        let (rig, p, m, id) = clicks { $0.cycle = Cycle(on: true, start: 0, end: 1_920); $0.countInBars = 1 }, slot = rig.engine.slot(id)
        m.repeatPads(.quarter); m.beginRecording(slots: [slot], latency: 0); rig.engine.play(from: 0, countInBars: 1); pad(m, 1, true)      // two beats round, 24,000 each
        let o = rig.render(96_000 + 48_000 * 2 + 100)       // the metronome is in the middle, the pad on the left
        XCTAssertEqual(at(zip(o.l, o.r).map { $0 - $1 }), Array(0...8).map { $0 * 24_000 }, "count-in, then twice round without a gap or a double")
        let n = m.endRecording(at: 96_100)[slot]!; XCTAssertEqual(n.takes.map(\.start), [0, 24_000, 48_000, 72_000, 96_000], "the count-in isn’t recorded")
        XCTAssertEqual(n.notes(RecordClock(start: 0, cycle: (0, 48_000)), project: p).map(\.start), [0, 960, 0, 960, 0])
        rig.engine.stop(); XCTAssertEqual(at(rig.render(48_000).l).count, 2, "still held after the song stops"); pad(m, 1, false); XCTAssertEqual(rig.render(48_000).l.peak, 0)
        let (r2, q, m2, _) = clicks { $0.tempoChanges = [TempoChange(tick: 1_920, bpm: 90)] }; m2.repeatPads(.eighth); r2.engine.play(from: 0); pad(m2, 1, true)
        XCTAssertEqual(at(r2.render(150_000).l), (0..<40).map { Int(q.samples($0 * 480)) }.filter { $0 < 150_000 }, "and across a tempo change")
        let (r3, g, m3, _) = clicks { $0.tempoChanges = [TempoChange(tick: 960, bpm: 200, length: 3_840)] }; m3.repeatPads(.eighthT); r3.engine.play(from: 0); pad(m3, 1, true)
        let heard = at(r3.render(150_000).l), lines = (0..<60).map { Int(g.samples($0 * 320)) }.filter { $0 < 150_000 }; XCTAssertEqual(heard.count, lines.count, "and while it speeds up"); for (x, y) in zip(heard, lines) { XCTAssertEqual(x, y, accuracy: 5) }
    }
    func testRepeatWaitsWithTheRestOfTheSong() {
        // The maximizer on another track makes the song arrive 248 samples later; the repeats must keep to what is heard.
        let (rig, p, m, id) = clicks { let x = $0.addTrack(.drums, instrument: .kit()); $0.withChannel(x) { $0.effects = [Effect(.maximizer)] }; let k = $0.tracks[0].id; $0.withChannel(k) { $0.clips = [Clip(name: "", start: 0, length: 7_680, content: .midi([Note(start: 1_920, length: 240, pitch: 37)]))] } }
        m.repeatPads(.quarter); m.beginRecording(slots: [rig.engine.slot(id)], latency: 0); rig.engine.play(from: 0); _ = rig.render(5_120); pad(m, 1, true); let o = rig.render(60_416)
        XCTAssertEqual(at(o.l).last, at(o.r).last, "together with a clip’s note on the same beat"); XCTAssertEqual(at(o.r).count, 1)
        XCTAssertEqual(m.endRecording(at: 1_000_000)[rig.engine.slot(id)]!.notes(RecordClock(start: 0, cycle: nil), project: p).map(\.start), [960, 1_920])
    }
    /// A built-in drum kit repeats like the pads do, on whichever sound is held, and other instruments never do.
    func testRepeatOnADrumKit() {
        let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.drums, instrument: Presets.drums[0].instrument), keys = p.addTrack(.instrument, instrument: Presets.synths[0].instrument); rig.engine.update(p)
        let m = MidiInput(engine: rig.engine), slot = rig.engine.slot(id); m.route(melodic: rig.engine.slot(keys), drums: slot, repeats: [slot], mapped: []); m.repeatPads(.sixteenth); m.beginRecording(slots: [slot, rig.engine.slot(keys)], latency: 0)
        rig.engine.play(from: 0); m.receive(.noteOn(channel: 9, pitch: 42, velocity: 70)); m.receive(.noteOn(channel: 0, pitch: 60, velocity: 80)); let o = rig.render(48_000).l; m.receive(.noteOff(channel: 9, pitch: 42)); m.receive(.noteOff(channel: 0, pitch: 60))
        XCTAssertGreaterThan(o.peak, 0.01); let r = m.endRecording(at: 48_000), n = r[slot]!.notes(RecordClock(start: 0, cycle: nil), project: p)
        XCTAssertEqual(n.map(\.start), (0..<8).map { $0 * 240 }); XCTAssertEqual(Set(n.map(\.pitch)), [42], "a hi-hat stays a hi-hat"); XCTAssertEqual(r[rig.engine.slot(keys)]!.takes.count, 1, "a piano plays once")
    }
    func testEveryPackIsCompleteAndSounds() throws {
        let folder = URL(fileURLWithPath: "Support/Packs"), packs = SamplePack.all(in: folder); XCTAssertEqual(packs.count, 11); XCTAssertEqual(Set(packs.map(\.name)).count, 11)
        let onDisk = Set(FileManager.default.enumerator(atPath: folder.path)!.compactMap { $0 as? String }.filter { $0.hasSuffix(".caf") }); XCTAssertEqual(onDisk, Set(packs.flatMap(\.sounds).map(\.file)), "nothing missing, nothing left over")
        let out = Rig().folder.deletingLastPathComponent().appendingPathComponent("packs-" + UUID().uuidString); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: out) }
        for p in packs {
            XCTAssertEqual(p.sounds.map(\.pitch).sorted(), Array(36...51), p.name); XCTAssertEqual(Set(p.sounds.map(\.name)).count, 16); XCTAssertTrue(p.credit.contains("CC0"))
            for s in p.sounds {
                let n = try p.copy(s, from: folder, to: out), a = try AudioSource(out.appendingPathComponent(p.audioName(s))), k = a.peak(0, n)
                XCTAssertEqual(a.frames, n); XCTAssertGreaterThan(k, 0.1, s.file); XCTAssertLessThanOrEqual(k, 1, s.file); XCTAssertGreaterThan(a.peak(0, min(n, 1_920)), k * 0.02, "\(s.file) starts at once"); XCTAssertEqual(try p.copy(s, from: folder, to: out), n, "and is copied once")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 176)
    }
    func testPadsAreSavedAndOlderVersionsSaySo() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).faderwood"); defer { try? FileManager.default.removeItem(at: u) }
        var p = Project(), i = Instrument.kit(); XCTAssertEqual(p.neededFormat, 1); i.pads![3] = Pad(name: "x", file: "x.wav", start: 5, end: 900); i.pads![3].choke = 2; i.pads![3].reversed = true; p.addTrack(.drums, instrument: i)
        XCTAssertEqual(p.neededFormat, 5); try ProjectFile(u).save(p); let back = try ProjectFile(u).load().project; XCTAssertEqual(back.tracks, p.tracks)
        p.tracks = []; p.master.effects = Mastering.clean.effects; XCTAssertEqual(p.neededFormat, 5)
    }
}

@MainActor final class MasterTests: XCTestCase {
    private func play(_ rig: Rig, _ fx: [Effect], frames: Int = 48_000 * 2, _ f: @escaping (Int) -> Float) -> (Project, [Float]) {
        rig.file("m.wav", frames: frames, f); var p = Rig.dry(); let id = p.addTrack(.audio); p.master.effects = fx
        let long = p.ticks(Int64(frames)); p.withChannel(id) { $0.clips = [Clip(name: "m", start: 0, length: long, content: .audio(AudioContent(file: "m.wav")))] }
        rig.engine.update(p); rig.engine.play(from: 0); return (p, rig.render(frames).l)
    }
    /// EBU Tech 3341: a 1 kHz stereo sine at -23 dBFS measures -23 LUFS; quiet passages are left out.
    func testLoudnessFollowsTheStandard() {
        func level(_ db: Double) -> Float { Float(pow(10, db / 20)) }
        func measure(_ parts: [(Double, Double)]) -> LoudnessMeter {
            let m = ov_loudness_create()!; defer { ov_loudness_destroy(m) }; var out = LoudnessMeter(), at = 0
            for (db, s) in parts { for _ in 0..<Int(s * 10) { let x = (0..<4_800).map { sinf(Float((Double(at + $0) * 1_000 / 48_000).truncatingRemainder(dividingBy: 1)) * 2 * .pi) * level(db) }; at += 4_800; ov_loudness_process(m, x, x, 4_800); var b = OvLoudnessBlock(); while ov_loudness_take(m, &b, 1) == 1 { out.add(energy: b.energy, peak: b.peak) } } }
            return out
        }
        let a = measure([(-23, 20)]); XCTAssertEqual(a.integrated!, -23, accuracy: 0.1); XCTAssertEqual(a.momentary!, -23, accuracy: 0.1); XCTAssertEqual(a.shortTerm!, -23, accuracy: 0.1); XCTAssertEqual(a.truePeak!, -23, accuracy: 0.1)
        XCTAssertEqual(measure([(-36, 10), (-23, 60), (-36, 10)]).integrated!, -23, accuracy: 0.1); XCTAssertEqual(measure([(-72, 10), (-36, 10), (-23, 60), (-36, 10), (-72, 10)]).integrated!, -23, accuracy: 0.1)
        XCTAssertEqual(measure([(-26, 20), (-20, 20.1), (-26, 20)]).integrated!, -23, accuracy: 0.1); XCTAssertNil(LoudnessMeter().integrated)
        // A tone at a quarter of the sample rate, sampled halfway up its waves: its real peak is 3 dB above every sample.
        let m = ov_loudness_create()!; defer { ov_loudness_destroy(m) }; let x = (0..<4_800).map { sinf(Float($0 % 4) * .pi / 2 + .pi / 4) * 0.5 }; ov_loudness_process(m, x, x, 4_800); var b = OvLoudnessBlock(); XCTAssertEqual(ov_loudness_take(m, &b, 1), 1); XCTAssertEqual(20 * log10(Double(b.peak)), -6.02, accuracy: 0.3)
    }
    func testMaximizerNeverPassesItsCeiling() {
        var s: UInt32 = 3
        for source in 0..<3 {
            let rig = Rig(), (_, out) = play(rig, [Effect(.maximizer, overrides: ["Gain": 14])]) { f in
                s = s &* 1664525 &+ 1013904223; let n = Float(Int32(bitPattern: s)) / Float(Int32.max)
                return source == 0 ? n * 0.6 : source == 1 ? sinf(Float(f % 4) * .pi / 2 + .pi / 4) * 0.7 : (f % 9_000 < 40 ? n : sinf(Float(f) * 0.03) * 0.1)
            }
            var m = LoudnessMeter(); rig.engine.readLoudness(into: &m)
            XCTAssertLessThanOrEqual(20 * log10(Double(out.peak)), -1 + 0.001); XCTAssertLessThan(m.truePeak!, -0.75, "between samples too, source \(source)"); XCTAssertGreaterThan(m.truePeak!, -1.6, "and close to it")
        }
        // Below the ceiling nothing changes but the moment it comes out.
        let rig = Rig(), (_, out) = play(rig, [Effect(.maximizer)]) { sinf(Float($0) * 0.01) * 0.5 }; for k in [5_000, 40_000] { XCTAssertEqual(out[k + Int(OV_MAXIMIZER_DELAY)], sinf(Float(k) * 0.01) * 0.5, accuracy: 0.0005) }
    }
    func testMultibandIsFlatAtRestAndSqueezesOneBand() {
        for hz in [40.0, 120, 700, 4_000, 12_000] {
            let rig = Rig(), (_, out) = play(rig, [Effect(.multiband, overrides: ["Low thresh.": 0, "Mid thresh.": 0, "High thresh.": 0])]) { Float(sin(Double($0) * 2 * .pi * hz / 48_000) * 0.25) }
            XCTAssertEqual(20 * log10(Array(out[48_000...]).rms / (0.25 / Float(2).squareRoot())), 0, accuracy: 0.1, "\(hz) Hz")
        }
        func low(_ hz: Double) -> Float { let rig = Rig(); return 20 * log10(Array(play(rig, [Effect(.multiband, overrides: ["Low thresh.": -30, "Mid thresh.": 0, "High thresh.": 0, "Ratio": 4])]) { Float(sin(Double($0) * 2 * .pi * hz / 48_000) * 0.5) }.1[48_000...]).rms / (0.5 / Float(2).squareRoot())) }
        XCTAssertLessThan(low(50), -12); XCTAssertGreaterThan(low(1_000), -0.3)
    }
    func testWidthLeavesTheMiddleAloneAndKeepsBassCentred() {
        func run(_ v: [Float], _ l: (Int) -> Float, _ r: (Int) -> Float) -> ([Float], [Float]) { let n = ov_node_create(OV_NODE_WIDTH)!; defer { ov_node_destroy(n) }; var p = [Float](repeating: 0, count: 32); p[0] = v[0]; p[1] = v[1]; var a = (0..<48_000).map(l), b = (0..<48_000).map(r); ov_node_run(n, p, &a, &b, 48_000); return (a, b) }
        let t = { (f: Int) in sinf(Float(f) * 0.1) * 0.3 }, bass = { (f: Int) in sinf(Float(f) * 0.0052) * 0.3 }
        XCTAssertEqual(run([2, 20], t, t).0[900], t(900), accuracy: 1e-6); XCTAssertEqual(run([2, 20], t) { -t($0) }.0[900], t(900) * 2, accuracy: 1e-5); XCTAssertEqual(run([0, 20], t) { -t($0) }.0.peak, 0, accuracy: 1e-6)
        XCTAssertLessThan(Array(run([1, 200], bass) { -bass($0) }.0[24_000...]).peak, 0.02, "40 Hz at the sides goes"); XCTAssertGreaterThan(Array(run([1, 200], t) { -t($0) }.0[24_000...]).peak, 0.28)
    }
    func testMatchingLoudnessLandsOnTheTarget() async throws {
        let rig = Rig(); defer { rig.engine.shutDown() }; var s: UInt32 = 5
        var (p, _) = play(rig, [Effect(.eq), Effect(.maximizer)], frames: 48_000 * 8) { f in s = s &* 1664525 &+ 1013904223; return (Float(Int32(bitPattern: s)) / Float(Int32.max)) * 0.3 * expf(-Float(f % 24_000) / 6_000) + sinf(Float(f) * 0.02) * 0.05 }
        rig.engine.stop(); p.master.volume = Track.unity * 0.95
        for target in [-14.0, -9, -30] {
            let r = try await rig.engine.matchLoudness(p, to: target, from: 0, to: p.contentEnd) { _ in }; XCTAssertEqual(r.result.integrated!, target, accuracy: 0.1)
            var q = p; q.master.effects[1].values[0] = r.gain
            let real = try await rig.engine.export(q, from: 0, to: q.contentEnd, format: .wav24, url: rig.folder.appendingPathComponent("o.wav")) { _ in }
            XCTAssertEqual(real.integrated!, target, accuracy: 0.15, "the exported file agrees"); XCTAssertLessThan(real.truePeak!, -0.75)
        }
        let far = try await rig.engine.matchLoudness(p, to: 3, from: 0, to: p.contentEnd) { _ in }; XCTAssertEqual(far.gain, 24, accuracy: 0.01, "does what it can"); XCTAssertLessThan(far.result.integrated!, 0)
        var silent = p; silent.tracks[0].muted = true; do { _ = try await rig.engine.matchLoudness(silent, to: -14, from: 0, to: p.contentEnd) { _ in }; XCTFail("silence has no loudness") } catch {}
    }
}
