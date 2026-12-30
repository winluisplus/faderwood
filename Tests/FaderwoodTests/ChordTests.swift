import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// Plucked strings whose notes are known exactly, slightly stiff like real ones.
enum Strings {
    static func pluck(_ x: inout [Float], _ pitch: Double, _ from: Double, _ to: Double, level: Double = 0.12) {
        let f0 = 440 * pow(2, (pitch - 69) / 12)
        for h in 1..<26 {
            let k = Double(h), f = k * f0 * (1 + 0.0002 * k * k).squareRoot(); if f > 14_000 { break }
            let amp = level / pow(k, 1.2) * (0.8 + 0.2 * cos(k * 1.7 + pitch)), w = 2 * Double.pi * f / 48_000, a = Int(from * 48_000), off = Int(to * 48_000), decay = Float(exp(-1.2 * (1 + k * 0.08) / 48_000)), damp = Float(exp(-25.0 / 48_000)), cw = cos(w), sw = sin(w); var e = Float(amp), c = cos(k * k * 0.7), s = sin(k * k * 0.7)
            for i in a..<min(x.count, off + 14_400) { x[i] += e * Float(s) * min(1, Float(i - a) / 96); let n = c * cw - s * sw; s = c * sw + s * cw; c = n; e *= decay; if i >= off { e *= damp } }
        }
    }
    static let song: [(Double, Double, [Int])] = [(0.3, 1.2, [60, 64, 67]), (1.2, 2.1, [57, 60, 65]), (2.1, 3, [55, 59, 62, 67]), (3, 4.4, [48, 55, 64, 70])]
    static let played = play(song, seconds: 5)
    static func play(_ song: [(Double, Double, [Int])], seconds: Double, skip: Int? = nil) -> [Float] { var x = [Float](repeating: 0, count: Int(seconds * 48_000)); for (a, b, ks) in song { for k in ks where k != skip { pluck(&x, Double(k), a, b) } }; return x }
}

@MainActor final class ChordTests: XCTestCase {
    private func source(_ rig: Rig, _ x: [Float], _ name: String = "c.wav", channels: Int = 1) throws -> AudioSource {
        let u = rig.folder.appendingPathComponent(name), w = try WavWriter(u, rate: 48_000, channels: channels)
        try (channels == 1 ? x : x.flatMap { [$0, $0 * 0.5] }).withUnsafeBufferPointer { try w.write($0) }; try w.close(); return try AudioSource(u)
    }
    private func moved(_ rig: Rig, _ s: AudioSource, _ n: [SungNote]) throws -> AudioSource { let u = rig.folder.appendingPathComponent(UUID().uuidString + ".wav"); try Stretcher.retune(s, chords: n, to: u); return try AudioSource(u) }
    private func samples(_ s: AudioSource) -> [Float] { Array(UnsafeBufferPointer(start: s.raw.f32, count: s.frames * s.channels)) }
    private func tone(_ x: ArraySlice<Float>, _ f: Double) -> Double { var a = 0.0, b = 0.0, w = 0.0; let n = Double(x.count); for (i, v) in x.enumerated() { let h = 0.5 - 0.5 * cos(2 * .pi * Double(i) / n), p = 2 * .pi * f * Double(i) / 48_000; a += h * Double(v) * cos(p); b += h * Double(v) * sin(p); w += h }; return 20 * log10(2 * (a * a + b * b).squareRoot() / w + 1e-9) }
    private func hz(_ p: Int) -> Double { 440 * pow(2, Double(p - 69) / 12) }

    func testFindsTheNotesOfChords() throws {
        let rig = Rig(), t = ChordTrack(try source(rig, Strings.played)); XCTAssertTrue(t.isChords)
        XCTAssertEqual(t.notes.map(\.key), Strings.song.flatMap { $0.2.map(Optional.some) }, "\(t.notes)")
        for (n, m) in zip(t.notes, Strings.song.flatMap { s in s.2.map { (s.0, s.1, $0) } }) { XCTAssertEqual(Double(n.start) / 48_000, m.0, accuracy: 0.02); XCTAssertGreaterThan(Double(n.end) / 48_000, m.1 - 0.1); XCTAssertEqual(n.pitch, Double(m.2), accuracy: 0.12) }
        // One singer is not a chord, and nothing is found where nothing plays.
        XCTAssertFalse(ChordTrack(try source(rig, Singer.sing(Singer.melody, seconds: 7), "v.wav")).isChords)
        var seed: UInt32 = 7; let noise = (0..<96_000).map { _ -> Float in seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return Float(Double(seed) / 4_294_967_296 - 0.5) * 0.3 }
        for (k, x) in [[Float](repeating: 0, count: 48_000), [0.1], noise].enumerated() { let n = ChordTrack(try source(rig, x, "n\(k).wav")); XCTAssertFalse(n.isChords, "\(k) \(n.notes)"); if k < 2 { XCTAssertEqual(n.notes, []) } }
    }
    /// One note moves, the rest stays: compared with the same chord without that note, and with the new chord.
    func testMovesOneNoteAndLeavesTheOthers() throws {
        let rig = Rig(), s = try source(rig, Strings.played, channels: 2), found = ChordTrack(s).notes; var n = found; n[1].shift = -1; let k = n[1].start
        let a = samples(s), b = samples(try moved(rig, s, n)); XCTAssertEqual(a.count, b.count)
        XCTAssertEqual(Array(a[0..<(k * 2)]), Array(b[0..<(k * 2)]), "nothing is heard early"); let tail = (n[1].end + 15_000) * 2; XCTAssertEqual(Array(a[tail...]), Array(b[tail...]), "later chords stay sample for sample")
        for i in stride(from: 0, to: b.count, by: 2) where abs(b[i] * 0.5 - b[i + 1]) > 1e-4 { return XCTFail("left and right stay together, \(i)") }
        let left = stride(from: 0, to: b.count, by: 2).map { b[$0] }, was = stride(from: 0, to: a.count, by: 2).map { a[$0] }, part = 24_000..<52_000
        XCTAssertLessThan(tone(left[part], hz(64)), tone(was[part], hz(64)) - 40); XCTAssertEqual(tone(left[part], hz(63)), tone(was[part], hz(64)), accuracy: 1.5); for p in [60, 67] { XCTAssertEqual(tone(left[part], hz(p)), tone(was[part], hz(p)), accuracy: 0.5) }
        // Everything but that note, against a recording without it.
        n[1].shift = 200; let gone = samples(try moved(rig, s, n)), want = Strings.play([Strings.song[0]], seconds: 5, skip: 64); var off = 0.0, all = 0.0; for i in 16_000..<56_000 { let d = Double(gone[i * 2] - want[i]); off += d * d; all += Double(want[i] * want[i]) }; print("LOAD what is left of a removed note: \(10 * log10(off / all)) dB"); XCTAssertLessThan(10 * log10(off / all), -15)
        // Every note of a chord a different way, and heard again as the new chord.
        var m = found; for (i, d) in [(0, -1.0), (1, 1), (2, 2)] { m[i].shift = d }; let again = ChordTrack(try moved(rig, s, m)).notes; XCTAssertEqual(again.prefix(3).map(\.key), [59, 65, 69]); XCTAssertEqual(again.dropFirst(3).map(\.key), found.dropFirst(3).map(\.key), "nothing of the next chord moves along, though it repeats a note that still rings")
        XCTAssertEqual(samples(try moved(rig, s, found)), a, "nothing moved, nothing changed")
        // Notes at the very edges, on top of each other and out of range don’t break anything.
        let odd = [SungNote(start: 0, end: 500, pitch: 21, key: 21), SungNote(start: 0, end: 240_000, pitch: 60, key: 60), SungNote(start: 0, end: 240_000, pitch: 60.4, key: 61), SungNote(start: 239_000, end: 999_999, pitch: 127, key: 127)].map { q -> SungNote in var q = q; q.shift = 12; return q }
        XCTAssertTrue(samples(try moved(rig, s, odd)).allSatisfy { $0.isFinite && abs($0) < 4 }); let tiny = try source(rig, [0.1, 0.2], "t.wav"); XCTAssertEqual(try moved(rig, tiny, odd).frames, 2)
    }
    /// A real piano from the sounds every Mac has, through the engine: major becomes minor.
    func testARealPianoAndTheClip() async throws {
        let rig = Rig(); var p = Rig.dry(); let t = p.addTrack(.instrument), song = [(0.2, [48, 60, 64, 67]), (1.2, [53, 57, 60, 65])]
        p.withChannel(t) { c in c.instrument = Presets.system.first { $0.instrument.name == "Grand Piano" }!.instrument; c.clips = [Clip(name: "c", start: 0, length: 4_800, content: .midi(song.flatMap { a, ks in ks.map { Note(start: Int(a * 1_920), length: 1_860, pitch: $0) } }))] }
        rig.engine.update(p); try await Task.sleep(nanoseconds: 1_500_000_000); let out = rig.folder.appendingPathComponent("p24.wav"); try await rig.engine.export(p, from: 0, to: 4_800, format: .wav24, url: out) { _ in }
        _ = try AudioFiles.convert(out, to: rig.folder.appendingPathComponent("p.wav")); let found = ChordTrack(try AudioSource(rig.folder.appendingPathComponent("p.wav"))).notes; for k in [60, 64, 67] { XCTAssertTrue(found.contains { $0.key == k && $0.start < 14_000 }, "\(found)") }
        var q = Rig.dry(); let u = q.addTrack(.audio), c = Clip(name: "p", start: 0, length: 4_800, content: .audio(AudioContent(file: "p.wav"))); q.withChannel(u) { $0.clips = [c] }
        XCTAssertNil(rig.engine.chords("p.wav")); try await until("the chords") { rig.engine.chords("p.wav") != nil }; XCTAssertEqual(rig.engine.chords("p.wav")!.notes, found)
        q.editTuning(c.id, found: found) { n in for i in n.indices where n[i].key == 64 { n[i].shift = -1 } }; guard case .audio(let a) = q.clip(c.id)!.content else { return XCTFail() }
        XCTAssertEqual(StretchKey(a).tuning.count, found.count, "every note helps to tell them apart"); rig.engine.update(q); XCTAssertTrue(rig.engine.isPreparing(a))
        let end = rig.folder.appendingPathComponent("o24.wav"); try await rig.engine.export(q, from: 0, to: 4_800, format: .wav24, url: end) { _ in }; _ = try AudioFiles.convert(end, to: rig.folder.appendingPathComponent("o.wav"))
        let now = ChordTrack(try AudioSource(rig.folder.appendingPathComponent("o.wav"))).notes.filter { $0.start < 14_000 }.map(\.key); XCTAssertTrue(now.contains(63) && now.contains(60) && now.contains(67) && !now.contains(64), "\(now)")
    }
    func testSavedAndKeptInOrder() throws {
        var p = Rig.dry(); let t = p.addTrack(.audio), c = Clip(name: "v", start: 0, length: 9_600, content: .audio(AudioContent(file: "v.wav"))); p.withChannel(t) { $0.clips = [c] }
        func audio() -> AudioContent { if case .audio(let a) = p.clip(c.id)!.content { return a }; fatalError() }
        let found = [60, 64, 67].map { SungNote(start: 0, end: 10_000, pitch: Double($0), key: $0) }; XCTAssertEqual(Set(found.map(\.id)).count, 3)
        p.editTuning(c.id, found: found) { $0[1].shift = -1 }; XCTAssertEqual(audio().tuning.count, 3); XCTAssertTrue(audio().isChordTuned); XCTAssertEqual(p.neededFormat, 7); XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)), p)
        p.setChords(c.id, true); XCTAssertEqual(audio().tuning.count, 3); p.setChords(c.id, false); XCTAssertEqual(audio().tuning, []); XCTAssertEqual(audio().chords, false)
        // The same key can't sound twice at once; other keys can. Notes of a voice don't mix with chords.
        XCTAssertEqual(AudioContent.tidied([SungNote(start: 0, end: 90, pitch: 60, key: 60), SungNote(start: 50, end: 120, pitch: 60, key: 60), SungNote(start: 40, end: 80, pitch: 64, key: 64), SungNote(start: 5, end: 9, pitch: 60), SungNote(start: 5, end: 9, pitch: 60, key: 400)]).map { [$0.start, $0.end, $0.key!] }, [[0, 90, 60], [40, 80, 64], [90, 120, 60]])
    }
    func testInTheApp() async throws {
        let d = Desk(); defer { d.close() }; let s = d.studio, w = try WavWriter(s.file.audio.appendingPathComponent("guitar.wav"), rate: 48_000, channels: 1); try Strings.played.withUnsafeBufferPointer { try w.write($0) }; try w.close()
        let t = s.project.tracks[2].id; try await until("the demo clip") { !s.project.tracks[2].clips.isEmpty }; let c = Clip(name: "Guitar", start: 0, length: 9_600, content: .audio(AudioContent(file: "guitar.wav"))); s.edit("") { $0.withChannel(t) { $0.clips = [c] } }; s.selectedTrack = t; s.openClip = c.id; s.selectedClips = [c.id]; s.panel = .editor; s.tuning = true; d.settle()
        func notes() -> [SungNote] { s.sungNotes(s.project.clip(c.id)!) ?? [] }; func content() -> AudioContent { if case .audio(let a) = s.project.clip(c.id)!.content { return a }; fatalError() }
        try await until("the notes") { !notes().isEmpty }; XCTAssertEqual(s.showsChords(content()), true); XCTAssertEqual(notes().count, 14); d.settle()
        // C major to C minor with the scale: only the E moves in the first chord.
        s.tuneScale = Scale(root: 0, minor: true); s.selectedSung = Set(notes().prefix(3).map(\.id)); s.tuneNotes(); XCTAssertEqual(notes().prefix(3).map { ($0.pitch + $0.shift).rounded() }, [60, 63, 67]); XCTAssertEqual(notes()[4].shift, 0)
        s.selectedSung = [notes()[1].id]; try await until("the new sound") { !s.engine.isPreparing(content()) }; d.settle(); d.shot("chords"); s.nudgeNotes(2); XCTAssertEqual((notes()[1].pitch + notes()[1].shift).rounded(), 65); s.restoreNotes(); s.undo(); s.undo(); XCTAssertEqual((notes()[1].pitch + notes()[1].shift).rounded(), 63)
        s.selectedSung = [notes()[2].id]; s.removeNotes(); XCTAssertEqual(notes().count, 13); s.addNote(67.2, at: 30_000); XCTAssertEqual(notes().count, 14); XCTAssertTrue(notes().contains { $0.key == 67 && $0.start == notes()[0].start })
        let id = notes()[0].id, mid = (notes()[0].start + notes()[0].end) / 2; s.splitNote(id, at: mid); XCTAssertEqual(notes().count, 15); s.joinNote(id); XCTAssertEqual(notes().count, 14)
        s.edit("Notes") { $0.setChords(c.id, false) }; XCTAssertEqual(s.showsChords(content()), false); XCTAssertEqual(content().tuning, []); s.undo(); XCTAssertEqual(notes().count, 14); d.window.setContentSize(NSSize(width: 1100, height: 700)); d.settle(); d.shot("chords-small")
    }
    func testLongRecordingsAreQuick() throws {
        let rig = Rig(), one = Array(Strings.played[0..<230_400]), s = try source(rig, [Float](Array(repeating: one, count: 25).joined())); var t = Date(); var n = ChordTrack(s).notes; let look = Date().timeIntervalSince(t); XCTAssertGreaterThan(n.count, 300)
        for i in n.indices { n[i].shift = 1 }; t = Date(); _ = try moved(rig, s, n); let move = Date().timeIntervalSince(t); print("LOAD two minutes of chords: found in \(look) s, all \(n.count) moved in \(move) s"); XCTAssertLessThan(look, 8); XCTAssertLessThan(move, 40)
    }
}
