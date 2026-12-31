import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// Writes the parts of an FL Studio project that Faderwood reads.
struct FLWriter {
    var body: [UInt8] = [], ppq = 96, wide = true
    static func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
    mutating func number(_ id: Int, _ v: Int) { body.append(UInt8(id)); body += Self.le(v, id < 64 ? 1 : id < 128 ? 2 : 4) }
    mutating func data(_ id: Int, _ d: [UInt8]) { body.append(UInt8(id)); var n = d.count; while n > 127 { body.append(UInt8(n & 127) | 128); n >>= 7 }; body.append(UInt8(n)); body += d }
    mutating func text(_ id: Int, _ s: String) { data(id, wide ? Array((s + "\0").data(using: .utf16LittleEndian)!) : Array((s + "\0").utf8)) }
    mutating func version(_ v: String) { data(199, Array((v + "\0").utf8)) }
    mutating func channel(_ n: Int, _ name: String, generator: String = "", kind: Int = 2, path: String = "", on: Bool = true) {
        number(64, n); number(21, kind); text(201, generator); text(203, name); number(0, on ? 1 : 0); if !path.isEmpty { text(196, path) }; data(219, Self.le(6_400, 4) + Self.le(10_000, 4) + Array(repeating: 0, count: 16))
    }
    static func note(_ at: Int, _ channel: Int, _ length: Int, _ pitch: Int, _ velocity: Int = 100, slide: Bool = false) -> [UInt8] {
        var b = le(at, 4); b += le(slide ? 0x4008 : 0x4000, 2); b += le(channel, 2); b += le(length, 4); b += le(pitch, 2)
        let rest: [UInt8] = [0, 0, 120, 0, 64, 0, 64, UInt8(velocity), 128, 128]; return b + rest
    }
    static func item(_ at: Int, _ source: Int, _ length: Int, row: Int = 499, offset: Int = -1, muted: Bool = false, size: Int = 60) -> [UInt8] {
        var b = le(at, 4); b += le(20_480, 2); b += le(source, 2); b += le(length, 4); b += le(row, 2); b += [0, 0, 120, 0] as [UInt8]; b += le(muted ? 0x2040 : 0x40, 2)
        b += [64, 100, 128, 128] as [UInt8]; b += le(offset, 4); b += le(-1, 4); b += [UInt8](repeating: 7, count: size - 32); return b
    }
    var file: Data { var b = Array("FLhd".utf8); b += Self.le(6, 4); b += Self.le(0, 2); b += Self.le(4, 2); b += Self.le(ppq, 2); b += Array("FLdt".utf8); b += Self.le(body.count, 4); return Data(b + body) }
}

@MainActor final class SongFileTests: XCTestCase {
    private func song(size: Int = 60, version: String = "21.0.3.3517") -> FLWriter {
        var w = FLWriter(); w.version(version); w.number(156, 123_500); w.number(17, 3); w.number(18, 4)
        w.number(65, 1); w.data(224, FLWriter.note(0, 0, 96, 60) + FLWriter.note(96, 0, 48, 64, 128) + FLWriter.note(24, 0, 24, 62, slide: true) + FLWriter.note(0, 1, 0, 60)); w.number(65, 2); w.data(224, FLWriter.note(0, 0, 288, 67, 0))
        w.channel(0, "Chords", generator: "FL Keys"); w.channel(1, "Big Kick", kind: 0); w.channel(2, "Vox", kind: 4, path: "C:\\Stuff\\vox.wav"); w.channel(3, "Filter", kind: 5)
        w.number(65, 2); w.text(193, "Létting go")
        w.number(99, 0)
        // Up to version 12.9 the playlist counted down from 198, later from 499.
        let top = version.hasPrefix("12") ? 198 : 499
        var rows = FLWriter.item(0, 20_481, 288, row: top, size: size); rows += FLWriter.item(288, 20_482, 288, row: top, muted: true, size: size); rows += FLWriter.item(288, 20_481, 192, row: top - 1, offset: 96, size: size)
        rows += FLWriter.item(576, 2, 96, row: top - 2, size: size); rows += FLWriter.item(0, 3, 96, row: top - 3, size: size)
        w.data(233, rows)
        w.data(238, FLWriter.le(1, 4) + FLWriter.le(0, 8) + [1]); w.data(238, FLWriter.le(3, 4) + FLWriter.le(0, 8) + [0])
        // The mixer has names and switches of its own, which belong to no channel.
        w.number(98, 0); w.text(203, "Reverb"); w.number(0, 0)
        return w
    }

    func testReadsAnFLStudioProject() throws {
        for size in [32, 60, 80, 88] {
            let s = try ReadSong(song(size: size, version: size == 32 ? "12.3.0.72" : "21.0.3.3517").file, type: "FLP"), p = s.project
            XCTAssertEqual(p.tempo, 123.5); XCTAssertEqual([p.beatsPerBar, p.beatUnit], [3, 4]); XCTAssertFalse(p.metronome)
            XCTAssertEqual(p.tracks.map(\.name), ["Chords", "Chords 2", "Big Kick", "Vox"])
            let a = p.tracks[0]; XCTAssertEqual(a.instrument?.name, "Grand Piano"); XCTAssertEqual(a.volume, Track.unity, accuracy: 1e-9); XCTAssertEqual(a.pan, 0)
            XCTAssertEqual(a.clips[0].start, 0); XCTAssertEqual(a.clips[0].length, 2_880); XCTAssertEqual(a.clips[0].name, "Pattern 1")
            XCTAssertEqual(a.clips[0].soundingNotes.map { [$0.start, $0.length, $0.pitch, $0.velocity] }, [[0, 960, 60, 100], [960, 480, 64, 127]])
            let all = p.tracks.filter { $0.name.hasPrefix("Chords") }.flatMap(\.clips)
            let quiet = try XCTUnwrap(all.first { $0.name == "Létting go" }); XCTAssertTrue(quiet.muted); XCTAssertEqual(quiet.start, 2_880); XCTAssertEqual(quiet.soundingNotes.map(\.velocity), [1])
            let cut = try XCTUnwrap(all.first { $0.start == 2_880 && !$0.muted }); XCTAssertEqual(cut.soundingNotes.map { [$0.start, $0.pitch] }, [[0, 64]], "a cut start leaves out what came before")
            let kick = try XCTUnwrap(p.tracks.first { $0.name == "Big Kick" }); XCTAssertEqual(kick.kind, .drums); XCTAssertEqual(kick.clips[0].soundingNotes.map { [$0.pitch, $0.length] }, [[36, 240]])
            XCTAssertEqual(s.sounds.map(\.path), ["C:\\Stuff\\vox.wav"]); XCTAssertEqual(s.sounds[0].clips, [.init(start: 5_760, length: 960, muted: true)], "its playlist track is off")
            XCTAssertEqual(s.missing, ["Automation", "Slide notes"])
        }
    }
    func testOldAndUnarrangedFLProjects() throws {
        var w = FLWriter(); w.wide = false; w.version("9.1.0"); w.number(66, 140); w.number(93, 250)
        w.number(65, 1); w.data(224, FLWriter.note(0, 0, 0, 60) + FLWriter.note(400, 0, 24, 60)); w.number(65, 4); w.data(224, FLWriter.note(0, 0, 24, 62)); w.channel(0, "Deep Bass", kind: 2)
        let s = try ReadSong(w.file, type: "flp"); XCTAssertEqual(s.project.tempo, 140.25)
        XCTAssertEqual(s.project.tracks.map(\.name), ["Deep Bass"]); XCTAssertEqual(s.project.tracks[0].instrument?.name, "Round Sub")
        XCTAssertEqual(s.project.tracks[0].clips.map { [$0.start, $0.length] }, [[0, 7_680], [7_680, 3_840]]); XCTAssertEqual(s.missing.count, 1)
    }
    func testDamagedFilesNeverCrash() throws {
        let fl = [UInt8](song().file), midi = [UInt8](MidiFile.write(try ReadSong(song().file, type: "flp").project))
        XCTAssertThrowsError(try ReadSong(Data(), type: "flp")); XCTAssertThrowsError(try ReadSong(Data("MThd".utf8), type: "mid")); XCTAssertThrowsError(try ReadSong(Data(fl), type: "mid")) { XCTAssertEqual($0 as? SongFileError, .notMidi) }
        var r = SystemRandomNumberGenerator()
        for (good, type) in [(fl, "flp"), (midi, "mid")] {
            for n in stride(from: 0, to: good.count, by: 7) { _ = try? ReadSong(Data(good.prefix(n)), type: type) }
            for _ in 0..<1_500 { var d = good; for _ in 0..<Int.random(in: 1...6, using: &r) { d[Int.random(in: 4..<d.count, using: &r)] = UInt8.random(in: 0...255, using: &r) }; if let s = try? ReadSong(Data(d), type: type) { _ = s.project.contentEnd } }
        }
    }
    func testMidiFilesKeepEverything() throws {
        var p = Project(); p.setTempo(90); p.setSignature(3, 4); p.placeChange(at: 2_880 * 2, bpm: 140, beats: 4, unit: 4)
        let a = p.addTrack(.instrument, name: "Pïano", instrument: StandIn.system(4)), d = p.addTrack(.drums, name: "Beat", instrument: StandIn.kit()), b = p.addTrack(.instrument, name: "Off", instrument: StandIn.synth("Round Sub"))
        p.withChannel(a) { t in t.volume = 0.6; t.pan = -0.5; var c = Clip(name: "x", start: 960, length: 1_920, content: .midi([Note(start: 0, length: 480, pitch: 60, velocity: 90), Note(start: 480, length: 480, pitch: 60, velocity: 80)])); c.loopLength = 960; t.clips = [c] }
        p.withChannel(d) { $0.clips = [Clip(name: "y", start: 0, length: 960, content: .midi([Note(start: 0, length: 120, pitch: 36, velocity: 127)]))] }
        p.withChannel(b) { t in var c = Clip(name: "z", start: 0, length: 960, content: .midi([Note(start: 0, length: 120, pitch: 36)])); c.muted = true; t.clips = [c] }
        let q = try ReadSong(MidiFile.write(p), type: "mid").project
        XCTAssertEqual(q.tempo, 90); XCTAssertEqual([487_805, 500_000, 434_783, 486_224].map(MidiFile.tidy), [123, 120, 138, 123.4]); XCTAssertEqual(q.tempo(at: 5_760), 140, accuracy: 0.001); XCTAssertEqual([q.beatsPerBar, q.signatureChanges.first?.beatsPerBar], [3, 4]); XCTAssertEqual(q.signatureChanges.map(\.tick), [5_760])
        XCTAssertEqual(q.tracks.map(\.name), ["Pïano", "Beat"], "muted clips stay out"); XCTAssertEqual(q.tracks.map(\.kind), [.instrument, .drums])
        XCTAssertEqual(q.tracks[0].instrument?.name, "Electric Piano"); XCTAssertEqual(q.tracks[0].volume, 0.6, accuracy: 0.01); XCTAssertEqual(q.tracks[0].pan, -0.5, accuracy: 0.02)
        func heard(_ t: Track) -> [[Int]] { t.clips.flatMap { c in c.soundingNotes.map { [$0.start + c.start, $0.length, $0.pitch, $0.velocity] } } }
        XCTAssertEqual(heard(q.tracks[0]), heard(p.tracks[0])); XCTAssertEqual(heard(q.tracks[1]), heard(p.tracks[1]))
    }
    func testMidiPedalRunningStatusAndGradualTempo() throws {
        // One track, running status, the pedal down under the first note until beat three.
        let track: [UInt8] = [0, 0xB0, 64, 127, 0, 0x90, 60, 100, 96, 60, 0, 96, 0xB0, 64, 0, 0, 0xFF, 0x2F, 0]
        let f = Data(Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 0, 96] + Array("MTrk".utf8) + [0, 0, 0, UInt8(track.count)] + track)
        XCTAssertEqual(try ReadSong(f, type: "midi").project.tracks[0].clips[0].soundingNotes.map { [$0.start, $0.length] }, [[0, 1_920]])
        var p = Project(); let a = p.addTrack(.instrument, name: "A", instrument: StandIn.piano); p.withChannel(a) { $0.clips = [Clip(name: "x", start: 0, length: 15_360, content: .midi([Note(start: 0, length: 15_000, pitch: 60)]))] }
        p.setTempo(100); p.placeChange(at: 3_840, bpm: 140, over: 3_840, beats: 4, unit: 4)
        let q = try ReadSong(MidiFile.write(p), type: "mid").project
        XCTAssertEqual(q.exactSamples(15_360) / 48_000, p.exactSamples(15_360) / 48_000, accuracy: 0.05); XCTAssertEqual(q.tempo(at: 8_000), 140, accuracy: 0.01)
    }
    func testOpeningInTheApp() async throws {
        let d = Desk(demo: false); defer { d.close() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("songs-\(UUID().uuidString)"), sub = dir.appendingPathComponent("Samples"); try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let fl = dir.appendingPathComponent("Mine.flp"); try song().file.write(to: fl)
        func open(_ f: () -> Void) async throws { f(); for _ in 0..<200 where d.studio.readingSong { try await Task.sleep(nanoseconds: 20_000_000) }; XCTAssertFalse(d.studio.readingSong) }
        XCTAssertTrue(Studio.isSong(fl))
        try await open { d.studio.openSong(fl) }
        XCTAssertEqual(d.studio.project.tempo, 123.5); XCTAssertTrue(d.studio.isUntitled); XCTAssertTrue(d.studio.isDirty); XCTAssertEqual(d.studio.openedName, "Mine")
        XCTAssertFalse(d.studio.project.tracks.contains { $0.name == "Vox" }); XCTAssertTrue(d.studio.notice!.text.contains("vox.wav"), d.studio.notice!.text)
        // With the sound next to the project, it plays.
        let w = try WavWriter(sub.appendingPathComponent("VOX.wav"), rate: 48_000, channels: 1); try Array(repeating: Float(0.3), count: 9_600).withUnsafeBufferPointer { try w.write($0) }; try w.close()
        XCTAssertTrue(d.studio.save(to: dir.appendingPathComponent("a.faderwood"))); try await open { d.studio.openSong(fl) }
        let vox = try XCTUnwrap(d.studio.project.tracks.first { $0.name == "Vox" }); XCTAssertEqual(vox.clips[0].start, 5_760); XCTAssertTrue(vox.clips[0].muted); XCTAssertFalse(d.studio.notice!.text.contains("vox.wav"))
        XCTAssertEqual(d.studio.project.samples(vox.clips[0].end) - d.studio.project.samples(vox.clips[0].start), 9_600, accuracy: 60)
        // Out as MIDI, and back in as more tracks of the same song.
        let mid = dir.appendingPathComponent("Out.mid"); d.studio.exportMidi(to: mid); let had = d.studio.project.tracks.count
        try await open { d.studio.importAudio([mid], at: 3_000) }
        let new = d.studio.project.tracks.dropFirst(had); XCTAssertFalse(new.isEmpty); XCTAssertEqual(new.map { $0.clips[0].start }.min(), 2_880, "on the bar line"); XCTAssertEqual(Set(d.studio.project.tracks.map(\.id)).count, d.studio.project.tracks.count)
        d.studio.undo(); XCTAssertEqual(d.studio.project.tracks.count, had)
        try Data("nonsense".utf8).write(to: fl); XCTAssertTrue(d.studio.save(to: dir.appendingPathComponent("b.faderwood"))); let before = d.studio.project; try await open { d.studio.openSong(fl) }
        XCTAssertEqual(d.studio.project, before); XCTAssertTrue(d.studio.notice!.isError)
    }
}
