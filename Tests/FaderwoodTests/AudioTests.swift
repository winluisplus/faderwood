import XCTest
import CoreMIDI
import FaderwoodDSP
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class AudioTests: XCTestCase {
    func tone(_ rig: Rig, _ name: String, rate: Double, hz: Double, seconds: Double) { rig.file(name, frames: Int(rate * seconds), rate: rate) { Float(sin(Double($0) * hz * 2 * .pi / rate)) * 0.5 } }

    func testConversionKeepsPitchAndLength() throws {
        let rig = Rig(); tone(rig, "in.wav", rate: 44_100, hz: 440, seconds: 2)
        let out = rig.folder.appendingPathComponent("out.wav")
        let n = try AudioFiles.convert(rig.folder.appendingPathComponent("in.wav"), to: out); XCTAssertEqual(Double(n), 96_000, accuracy: 64)
        let s = try AudioSource(out); XCTAssertEqual((0..<s.frames).map { s.raw.f32[$0] }.pitch, 440, accuracy: 0.1)
        // A clock that ran 60 parts per million fast: the take must come out that much longer.
        let m = try AudioFiles.convert(rig.folder.appendingPathComponent("in.wav"), to: out, sourceRate: 44_100 * (1 - 60e-6)); XCTAssertEqual(Double(m - n), 5.8, accuracy: 3)
    }
    func testConversionDoesNotMoveAudioInTime() throws {
        let rig = Rig()
        for rate in [44_100.0, 88_200, 96_000] {
            rig.file("i.wav", frames: Int(rate), rate: rate) { abs($0 - Int(rate / 2)) < 20 ? 0.5 : 0 }
            let out = rig.folder.appendingPathComponent("o.wav"); let n = try AudioFiles.convert(rig.folder.appendingPathComponent("i.wav"), to: out)
            let s = try AudioSource(out), v = (0..<s.frames).map { s.raw.f32[$0] }, total = v.reduce(0, +)
            let centre = v.enumerated().reduce(0.0) { $0 + Double($1.offset) * Double($1.element) } / Double(total)
            XCTAssertEqual(n, 48_000, "\(rate)"); XCTAssertEqual(centre, 24_000, accuracy: 1, "\(rate)")
        }
    }
    func testMeasuredRate() {
        let s = UInt64(1 / hostSeconds)
        XCTAssertEqual(AudioInput.measuredRate(nominal: 48_000, from: (0, 0), to: (480_048, s * 10)), 48_000)              // too short to judge
        XCTAssertEqual(AudioInput.measuredRate(nominal: 48_000, from: (0, 0), to: (4_800_240, s * 100)), 48_002.4, accuracy: 0.01)
        XCTAssertEqual(AudioInput.measuredRate(nominal: 48_000, from: (0, 0), to: (4_000_000, s * 100)), 48_000)            // dropped audio, not drift
    }
    func testInterruptedRecordingIsStillReadable() throws {
        let rig = Rig(); let u = rig.folder.appendingPathComponent("t.wav"); let w = try WavWriter(u, rate: 48_000, channels: 1)
        for _ in 0..<100 { try [Float](repeating: 0.3, count: 1_000).withUnsafeBufferPointer { try w.write($0) } }      // never closed
        XCTAssertGreaterThan(try AudioSource(u).frames, 48_000)
    }
    func testDamagedFilesAreRefusedNotCrashed() throws {
        let rig = Rig(); let u = rig.folder.appendingPathComponent("bad.wav")
        for d in [Data(), Data("RIFF".utf8), Data(repeating: 7, count: 500), Data("RIFF\0\0\0\0WAVEfmt \u{10}\0\0\0".utf8) + Data(repeating: 0, count: 100)] { try d.write(to: u); XCTAssertThrowsError(try AudioSource(u)); XCTAssertThrowsError(try AudioFiles.convert(u, to: rig.folder.appendingPathComponent("o.wav"))) }
        var p = Rig.dry(); let id = p.addTrack(.audio); p.withChannel(id) { $0.clips = [Clip(name: "x", start: 0, length: 960, content: .audio(AudioContent(file: "bad.wav")))] }
        rig.engine.update(p); XCTAssertEqual(rig.engine.missingFiles, ["bad.wav"]); rig.engine.play(from: 0); XCTAssertEqual(rig.render(1_000).l.peak, 0)
    }
    func testInstallingAnSFZAndPlayingIt() async throws {
        let rig = Rig(); try FileManager.default.createDirectory(at: rig.folder.appendingPathComponent("lib/Samples"), withIntermediateDirectories: true)
        tone(rig, "lib/Samples/soft.wav", rate: 44_100, hz: 220, seconds: 1); tone(rig, "lib/Samples/loud.wav", rate: 48_000, hz: 440, seconds: 1)
        let sfz = rig.folder.appendingPathComponent("lib/My Keys.sfz")
        try "<control> default_path=Samples/\n<group> pitch_keycenter=57 lokey=0 hikey=127\n<region> sample=soft.wav hivel=63\n<region> sample=loud.wav lovel=64 pitch_keycenter=69 loop_mode=loop_continuous loop_start=0 loop_end=47999\n<region> sample=../../../etc/passwd key=1".write(to: sfz, atomically: true, encoding: .utf8)
        let lib = SoundLibrary(root: rig.folder.appendingPathComponent("Library")); let info = try await lib.add(sfz)
        XCTAssertEqual(lib.installed().map(\.name), ["My Keys"])
        var i = Instrument(.sampler, name: "My Keys"); i.source = .sfz(library: info.folder, path: "")
        var p = Rig.dry(); let id = p.addTrack(.instrument, instrument: i); rig.engine.update(p)
        for _ in 0..<100 where rig.engine.isLoading(i.id) { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(rig.engine.failures, [:])
        rig.engine.send(.noteOn(channel: 0, pitch: 57, velocity: 40), to: id); XCTAssertEqual(rig.render(24_000).l.pitch, 220, accuracy: 0.6)
        rig.engine.send(.noteOff(channel: 0, pitch: 57), to: id); _ = rig.render(48_000); XCTAssertLessThan(rig.render(1_000).l.peak, 0.001)
        rig.engine.send(.noteOn(channel: 0, pitch: 81, velocity: 100), to: id); XCTAssertEqual(rig.render(24_000).l.pitch, 880, accuracy: 1.5)
        _ = rig.render(96_000); XCTAssertGreaterThan(rig.render(4_800).l.peak, 0.1, "a looped sample keeps sounding")
    }
    func testLibraryPathsCannotEscape() { XCTAssertNil(SoundLibrary.resolve("../../x", in: "a")); XCTAssertEqual(SoundLibrary.resolve("../S\\x.wav", in: "Programs/k"), "Programs/S/x.wav") }

    /// A virtual controller that behaves like the MPK mini: keys on channel 1, pads on channel 10.
    func testControllerPlaysRecordsAndSurvivesUnplugging() async throws {
        let rig = Rig(); var p = Rig.dry()
        let keys = p.addTrack(.instrument, instrument: Instrument(.synth, name: "s", overrides: ["Sustain": 1, "Release": 0.01])), pads = p.addTrack(.drums, instrument: Instrument(.drums, name: "d"))
        rig.engine.update(p); let midi = MidiInput(engine: rig.engine); let port = "Fake MPK \(UUID().uuidString)"; midi.only = port; var knobs: [Int] = []; midi.onControl = { _, v in knobs.append(v) }; var programs: [Int] = []; midi.onProgram = { programs.append($0) }; var found: [String] = []; midi.onDevices = { found = $0 }; midi.start()
        midi.route(melodic: rig.engine.slot(keys), drums: rig.engine.slot(pads), mapped: [ControlID(channel: 0, number: 70)])
        var client = MIDIClientRef(), source = MIDIEndpointRef(); MIDIClientCreateWithBlock("test" as CFString, &client, nil); MIDISourceCreate(client, port as CFString, &source)
        func send(_ b: [UInt8]) { var l = MIDIPacketList(); let k = MIDIPacketListInit(&l); _ = MIDIPacketListAdd(&l, 1024, k, mach_absolute_time(), b.count, b); MIDIReceived(source, &l) }
        // macOS holds up the main thread while its audio service answers every test program at once.
        try await until("the controller", within: 60) { found == [port] }
        rig.engine.play(from: 0); _ = rig.render(512); midi.beginRecording(slots: [rig.engine.slot(keys), rig.engine.slot(pads)], latency: 0)
        send([0x90, 60, 100]); send([0x99, 36, 110]); send([0xB0, 70, 64]); send([0xC9, 2]); try await until("its notes", within: 2) { !programs.isEmpty }
        XCTAssertEqual(programs, [2])
        XCTAssertGreaterThan(rig.render(9_600).l.peak, 0.1); XCTAssertEqual(knobs, [64])
        XCTAssertGreaterThan(rig.engine.peak(pads).0, 0.1); XCTAssertGreaterThan(rig.engine.peak(keys).0, 0.02)
        MIDIEndpointDispose(source); try await until("unplugging") { found.isEmpty }
        _ = rig.render(48_000); XCTAssertLessThan(rig.render(4_800).l.peak, 0.002, "unplugging must release held keys")
        let takes = midi.endRecording(at: 1_000_000); XCTAssertEqual(takes[rig.engine.slot(keys)]?.takes.map(\.pitch), [60]); XCTAssertEqual(takes[rig.engine.slot(pads)]?.takes.map(\.pitch), [36])
        MIDIClientDispose(client)
    }
}
