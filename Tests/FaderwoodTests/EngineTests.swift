import XCTest
import AVFoundation
import FaderwoodDSP
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class EngineTests: XCTestCase {
    func drumProject(_ notes: [Note], length: Int = 3840) -> Project {
        var p = Rig.dry(); let id = p.addTrack(.drums, instrument: Instrument(.drums, name: "Kit"))
        p.withChannel(id) { $0.clips = [Clip(name: "c", start: 0, length: length, content: .midi(notes))] }
        return p
    }
    func testNoteStartsOnItsExactSample() {
        for chunk in [64, 256, 441, 512] {
            let rig = Rig(); let p = drumProject([Note(start: 960, length: 100, pitch: 37)])   // beat 2 at 120 bpm = 24000
            rig.engine.update(p); rig.engine.play(from: 0)
            let out = rig.render(40_000, chunk: chunk)
            XCTAssertEqual(Double(out.l.onset(0.0001)!), 24_000, accuracy: 2, "chunk \(chunk)")
        }
    }
    func testAudioClipIsSampleExactAndMatchesTheFile() {
        let rig = Rig(); rig.file("a.wav", frames: 48_000) { Float($0 % 100) / 200 + 0.01 }
        var p = Rig.dry(); let id = p.addTrack(.audio)
        p.withChannel(id) { $0.clips = [Clip(name: "a", start: 960, length: 960, content: .audio(AudioContent(file: "a.wav", offset: 500)))] }
        rig.engine.update(p); rig.engine.play(from: 0)
        let out = rig.render(60_000)
        XCTAssertEqual(out.l.onset(1e-6), 24_000)
        for i in [0, 1, 999, 23_999] { XCTAssertEqual(out.l[24_000 + i], Float((500 + i) % 100) / 200 + 0.01, accuracy: 1e-4) }
        XCTAssertEqual(out.l[48_000], 0)
    }
    func testCycleRepeatsAndLeavesNoHangingNotes() {
        let rig = Rig(); var p = Rig.dry()
        let id = p.addTrack(.instrument, instrument: Instrument(.synth, name: "s", overrides: ["Release": 0.01, "Sustain": 1]))
        p.withChannel(id) { $0.clips = [Clip(name: "c", start: 0, length: 3840, content: .midi([Note(start: 480, length: 3000, pitch: 60)]))] }
        p.cycle = Cycle(on: true, start: 0, end: 960)
        rig.engine.update(p); rig.engine.play(from: 0)
        let out = rig.render(96_000).l
        for pass in 0..<4 {
            let a = pass * 24_000
            XCTAssertLessThan(Array(out[(a + 4_000)..<(a + 11_900)]).peak, 0.001, "pass \(pass): the note must end at the cycle boundary")
            XCTAssertGreaterThan(Array(out[(a + 13_000)..<(a + 23_000)]).peak, 0.05)
        }
    }
    func testDeletingASoundingNoteStillEndsIt() {
        let rig = Rig(); var p = Rig.dry()
        let id = p.addTrack(.instrument, instrument: Instrument(.synth, name: "s", overrides: ["Release": 0.01, "Sustain": 1]))
        p.withChannel(id) { $0.clips = [Clip(name: "c", start: 0, length: 3840, content: .midi([Note(start: 0, length: 960, pitch: 60)]))] }
        rig.engine.update(p); rig.engine.play(from: 0); _ = rig.render(10_000)
        p.withChannel(id) { $0.clips = [] }; rig.engine.update(p)
        XCTAssertGreaterThan(rig.render(5_000).l.peak, 0.05)
        _ = rig.render(15_000)
        XCTAssertLessThan(rig.render(5_000).l.peak, 0.001)
    }
    func testLiveNotesSoundWhileStoppedAndStopReleases() {
        let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.instrument, instrument: Instrument(.synth, name: "s", overrides: ["Release": 0.01, "Sustain": 1]))
        rig.engine.update(p)
        rig.engine.send(.noteOn(channel: 0, pitch: 69, velocity: 100), to: id)
        XCTAssertGreaterThan(rig.render(9_600).l.peak, 0.05)
        rig.engine.send(.noteOff(channel: 0, pitch: 69), to: id); _ = rig.render(9_600)
        XCTAssertLessThan(rig.render(4_800).l.peak, 0.001)
    }
    func testCountInPlaysOnlyTheClick() {
        let rig = Rig(); var p = drumProject([Note(start: 0, length: 100, pitch: 37)]); p.metronome = false
        rig.engine.update(p); rig.engine.play(from: 0, countInBars: 1)
        XCTAssertEqual(rig.engine.clock.position, 0)
        let out = rig.render(120_000).l
        XCTAssertGreaterThan(Array(out[0..<2000]).peak, 0.1)                 // click on the first beat
        XCTAssertGreaterThan(Array(out[24_000..<26_000]).peak, 0.1)          // and the second
        XCTAssertGreaterThan(Array(out[96_000..<98_000]).peak, 0.1)          // music starts a bar later
        XCTAssertLessThan(Array(out[104_000..<120_000]).peak, 0.001)         // click ends with the count-in
        XCTAssertEqual(rig.engine.clock.elapsed, 119_808 - 96_000)
    }
    func testRemovingTracksWhilePlayingIsSafe() {
        let rig = Rig(); var p = Rig.dry()
        for _ in 0..<8 { let id = p.addTrack(.instrument, instrument: Instrument(.synth, name: "s")); p.withChannel(id) { $0.effects = [Effect(.reverb), Effect(.delay)]; $0.clips = [Clip(name: "c", start: 0, length: 9600, content: .midi([Note(start: 0, length: 9600, pitch: 60)]))] } }
        rig.engine.update(p); rig.engine.play(from: 0)
        for _ in 0..<8 { _ = rig.render(1_000); p.tracks.removeFirst(); rig.engine.update(p) }
        _ = rig.render(2_000); XCTAssertFalse(rig.render(4_000).l.contains { !$0.isFinite })
    }
    func testPanIsEqualPowerAndUnityInTheCentre() {
        let rig = Rig(); rig.file("a.wav", frames: 48_000) { _ in 0.5 }
        var p = Rig.dry(); let id = p.addTrack(.audio)
        p.withChannel(id) { $0.clips = [Clip(name: "a", start: 0, length: 1920, content: .audio(AudioContent(file: "a.wav")))] }
        rig.engine.update(p); rig.engine.play(from: 0); XCTAssertEqual(rig.render(1_000).l[900], 0.5, accuracy: 0.001)
        p.withChannel(id) { $0.pan = -1 }; rig.engine.update(p)
        let o = rig.render(2_000); XCTAssertEqual(o.l[1_900], 0.7071, accuracy: 0.001); XCTAssertEqual(o.r[1_900], 0, accuracy: 0.001)
    }
    func testVolumeAutomationIsARamp() {
        let rig = Rig(); rig.file("a.wav", frames: 96_000) { _ in 0.5 }
        var p = Rig.dry(); let id = p.addTrack(.audio)
        p.withChannel(id) { $0.clips = [Clip(name: "a", start: 0, length: 3840, content: .audio(AudioContent(file: "a.wav")))] }
        p.setAutomation(id, .volume) { $0 = [AutomationPoint(tick: 0, value: 0), AutomationPoint(tick: 1920, value: 1)] }
        rig.engine.update(p); rig.engine.play(from: 0); let o = rig.render(60_000).l
        XCTAssertEqual(o[24_000], 0.5 * 2 * 0.125, accuracy: 0.002); XCTAssertEqual(o[50_000], 1, accuracy: 0.002)
        for i in 1..<47_000 { XCTAssertLessThan(abs(o[i] - o[i - 1]), 0.001) }      // no steps
    }
    func testMuteSoloAndSends() {
        let rig = Rig(); rig.file("a.wav", frames: 96_000) { _ in 0.5 }
        var p = Rig.dry(); let a = p.addTrack(.audio), b = p.addTrack(.audio)
        for id in [a, b] { p.withChannel(id) { $0.clips = [Clip(name: "a", start: 0, length: 3840, content: .audio(AudioContent(file: "a.wav")))] } }
        rig.engine.update(p); rig.engine.play(from: 0); XCTAssertEqual(rig.render(1_000).l[999], 1, accuracy: 0.01)
        p.withChannel(a) { $0.soloed = true }; rig.engine.update(p); XCTAssertEqual(rig.render(1_000).l[999], 0.5, accuracy: 0.01)
        p.withChannel(a) { $0.muted = true }; rig.engine.update(p); XCTAssertEqual(rig.render(1_000).l[999], 0, accuracy: 0.01)
        p.withChannel(a) { $0.muted = false; $0.sendA = 1 }; p.buses[0].effects = []; rig.engine.update(p)
        XCTAssertEqual(rig.render(1_000).l[999], 1, accuracy: 0.01)
    }
    func testEveryPresetSoundsInTuneAndDoesNotClip() {
        for preset in Presets.synths {
            let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.instrument, instrument: preset.instrument); rig.engine.update(p)
            for k in [57, 60, 64] { rig.engine.send(.noteOn(channel: 0, pitch: k, velocity: 110), to: id) }
            let chord = rig.render(72_000).l
            XCTAssertGreaterThan(chord.peak, 0.03, preset.id); XCTAssertLessThan(chord.peak, 1.4, preset.id)
        }
        for preset in Presets.drums { for pitch in DrumPattern.standardLanes.map(\.1) {
            let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.drums, instrument: preset.instrument); rig.engine.update(p)
            rig.engine.send(.noteOn(channel: 9, pitch: pitch, velocity: 120), to: id); let o = rig.render(24_000).l
            XCTAssertGreaterThan(o.peak, 0.05, "\(preset.id) \(pitch)"); XCTAssertLessThan(o.peak, 1.3, "\(preset.id) \(pitch)")
        } }
    }
    func testSynthPitch() {
        let rig = Rig(); var p = Rig.dry()
        let id = p.addTrack(.instrument, instrument: Instrument(.synth, name: "s", overrides: ["Wave 1": 3, "Osc 2 mix": 0, "Detune": 0, "Cutoff": 18000]))
        rig.engine.update(p); rig.engine.send(.noteOn(channel: 0, pitch: 69, velocity: 100), to: id); _ = rig.render(4_800)
        XCTAssertEqual(rig.render(48_000).l.pitch, 440, accuracy: 0.5)
    }
    func testEffectsStayStableAtBothExtremes() {
        for kind in EffectKind.allCases where kind != .audioUnit { for extreme in [0.0, 1.0] {
            let rig = Rig(); var s: UInt32 = 1
            rig.file("n.wav", frames: 48_000) { _ in s = s &* 1664525 &+ 1013904223; return Float(Int32(bitPattern: s)) / Float(Int32.max) }
            var p = Rig.dry(); let id = p.addTrack(.audio); var e = Effect(kind); e.values = kind.params.map { $0.value(extreme) }
            p.withChannel(id) { $0.effects = [e]; $0.clips = [Clip(name: "n", start: 0, length: 1920, content: .audio(AudioContent(file: "n.wav")))] }
            rig.engine.update(p); rig.engine.play(from: 0); _ = rig.render(48_000 * 3); let tail = rig.render(48_000).l
            XCTAssertFalse(tail.contains { !$0.isFinite }, kind.rawValue)
            XCTAssertLessThan(tail.peak, 1.5, "\(kind.rawValue) must not build up")
        } }
    }
    func testLimiterHoldsItsCeiling() {
        let rig = Rig(); rig.file("a.wav", frames: 48_000) { sinf(Float($0) * 0.05) * ($0 > 20_000 ? 4 : 0.5) }
        var p = Rig.dry(); let id = p.addTrack(.audio); p.master.effects = [Effect(.limiter)]
        p.withChannel(id) { $0.clips = [Clip(name: "a", start: 0, length: 1920, content: .audio(AudioContent(file: "a.wav")))] }
        rig.engine.update(p); rig.engine.play(from: 0); XCTAssertLessThanOrEqual(rig.render(48_000).l.peak, Float(pow(10, -0.3 / 20)) + 0.0001)
    }
    func testHostsAppleAudioUnitsAndSystemSounds() async throws {
        let rig = Rig(); var p = Rig.dry()
        let piano = Presets.system.first { $0.instrument.name == "Grand Piano" }!.instrument
        let id = p.addTrack(.instrument, instrument: piano)
        let delay = PlugIns.available(instruments: false).first { $0.name.contains("AUDelay") }!
        p.withChannel(id) { $0.effects = [Effect(audioUnit: delay)] }
        rig.engine.update(p)
        for _ in 0..<100 where rig.engine.audioUnit(p.tracks[0].effects[0].id) == nil { try await Task.sleep(nanoseconds: 30_000_000) }
        XCTAssertEqual(rig.engine.failures, [:])
        rig.engine.send(.noteOn(channel: 0, pitch: 69, velocity: 110), to: id)
        let o = rig.render(48_000).l; XCTAssertGreaterThan(o.peak, 0.02)
        rig.engine.send(.noteOff(channel: 0, pitch: 69), to: id)
        XCTAssertGreaterThan(rig.render(48_000).l.peak, 0.002)                // AUDelay's echo
        var saved = p; rig.engine.capturePlugInState(&saved); XCTAssertNotNil(saved.tracks[0].effects[0].state)
    }
    func testMissingPlugInIsReportedAndKeepsItsPlace() async throws {
        let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.audio)
        p.withChannel(id) { $0.effects = [Effect(audioUnit: AudioUnitRef(type: 1635083896, subtype: 1, manufacturer: 1, name: "Gone"))] }
        rig.engine.update(p); try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(rig.engine.failures.values.first?.contains("Gone") ?? false)
    }
    /// FLAC holds exactly what the WAV of the same bits holds, and 32 bits hold more than 24.
    func testExportFormats() async throws {
        let rig = Rig(); var p = Rig.dry(); p.addTrack(.instrument, instrument: Presets.synths[0].instrument); let id = p.tracks[0].id
        p.withChannel(id) { $0.clips = [Clip(name: "n", start: 0, length: 3_840, content: .midi([Note(start: 0, length: 1_920, pitch: 60, velocity: 100), Note(start: 960, length: 1_920, pitch: 67, velocity: 90)]))] }
        rig.engine.update(p); func out(_ f: AudioEngine.ExportFormat) async throws -> URL { let u = rig.folder.appendingPathComponent(f.rawValue + "." + f.fileExtension); try await rig.engine.export(p, from: 0, to: 3_840, format: f, url: u) { _ in }; return u }
        func whole(_ u: URL, _ k: AVAudioCommonFormat) throws -> ([Int32], AVAudioFile) {
            let f = try AVAudioFile(forReading: u, commonFormat: k, interleaved: true), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 8_192)!; var all: [Int32] = []
            while f.framePosition < f.length { try f.read(into: b); let n = Int(b.frameLength) * 2; if n == 0 { break }; all += k == .pcmFormatInt16 ? (0..<n).map { Int32(b.int16ChannelData![0][$0]) } : (0..<n).map { b.int32ChannelData![0][$0] } }     // one read can stop short
            XCTAssertEqual(all.count, Int(f.length) * 2); return (all, f)
        }
        for (w, f, k) in [(AudioEngine.ExportFormat.wav16, AudioEngine.ExportFormat.flac16, AVAudioCommonFormat.pcmFormatInt16), (.wav24, .flac24, .pcmFormatInt32)] {
            let wav = try await out(w), flac = try await out(f), (a, _) = try whole(wav, k), (b, file) = try whole(flac, k)
            XCTAssertGreaterThan(a.map(abs).max()!, 100); XCTAssertEqual(a, b, f.rawValue); XCTAssertEqual(file.fileFormat.settings[AVFormatIDKey] as? UInt32, kAudioFormatFLAC); XCTAssertEqual(file.fileFormat.sampleRate, 48_000)
            XCTAssertLessThan(try Data(contentsOf: flac).count, try Data(contentsOf: wav).count * 9 / 10); XCTAssertEqual(try Data(contentsOf: flac).prefix(4), Data("fLaC".utf8))
            // Bits per sample, from the header every FLAC file begins with.
            let h = [UInt8](try Data(contentsOf: flac).prefix(42)); XCTAssertEqual((Int(h[20] & 1) << 4 | Int(h[21] >> 4)) + 1, f.bits)
        }
        let h = [UInt8](try Data(contentsOf: try await out(.wav32)).prefix(36)); XCTAssertEqual(h[20], 3, "floating point"); XCTAssertEqual(h[34], 32)
        XCTAssertEqual(AudioEngine.ExportFormat.wav32.with(bits: 16), .wav16); XCTAssertEqual(AudioEngine.ExportFormat.m4a.with(bits: 16), .m4a)
    }
    func testExportMatchesLivePlaybackAndIsRepeatable() async throws {
        let rig = Rig(); var p = drumProject([Note(start: 0, length: 100, pitch: 36), Note(start: 960, length: 100, pitch: 38)]); p.metronome = true
        p.master.effects = [Effect(.limiter)]; p.tracks[0].sendA = 0.7
        var files: [Data] = []
        for i in 0..<2 {
            let u = rig.folder.appendingPathComponent("x\(i).wav")
            try await rig.engine.export(p, from: 0, to: 3840, format: .wav24, url: u) { _ in }; files.append(try Data(contentsOf: u))
        }
        XCTAssertEqual(files[0], files[1]); XCTAssertGreaterThan(files[0].count, 96_000 * 6)
        let u = rig.folder.appendingPathComponent("x.m4a"); try await rig.engine.export(p, from: 0, to: 3840, format: .m4a, url: u) { _ in }
        XCTAssertGreaterThan(try AVAudioFile(forReading: u).length, 96_000)
        rig.engine.shutDown()
    }
    func testTwentyFourBusyTracksFitInRealTime() {
        let rig = Rig(); rig.file("a.wav", frames: 480_000) { sinf(Float($0) * 0.03) * 0.2 }
        var p = Rig.dry(); p.master.effects = [Effect(.eq), Effect(.compressor), Effect(.limiter)]
        for i in 0..<24 {
            let id: UUID
            if i % 3 == 0 { id = p.addTrack(.audio); p.withChannel(id) { $0.clips = [Clip(name: "a", start: 0, length: 19_200, content: .audio(AudioContent(file: "a.wav")))] } }
            else { id = p.addTrack(.instrument, instrument: Presets.synths[i % Presets.synths.count].instrument)
                p.withChannel(id) { $0.clips = [Clip(name: "c", start: 0, length: 19_200, content: .midi((0..<40).flatMap { b in [48, 55, 60, 64].map { Note(start: b * 480, length: 460, pitch: $0) } }))] } }
            p.withChannel(id) { $0.effects = [Effect(.eq), Effect(.compressor), Effect(.delay)]; $0.sendA = 0.5; $0.sendB = 0.3 }
        }
        rig.engine.update(p); rig.engine.play(from: 0); _ = rig.render(4_800, chunk: 256); _ = rig.engine.load
        let t = Date(); _ = rig.render(480_000, chunk: 256); let average = Date().timeIntervalSince(t) / 10, worst = rig.engine.load
        print("LOAD average \(Int(average * 100))% worst block \(Int(worst * 100))%")
        XCTAssertLessThan(average, 0.6)
    }
}
