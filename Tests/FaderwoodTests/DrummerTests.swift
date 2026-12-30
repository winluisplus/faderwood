import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class DrummerTests: XCTestCase {
    private let bar = 3_840
    private func song(_ d: Drummer = Drummer(), bars: Int = 8, _ kit: Instrument? = nil) -> (Project, UUID) {
        var p = Project(); let t = p.addTrack(.drums, instrument: kit); var c = Clip(name: "D", start: 0, length: bars * bar, content: .midi([])); c.drummer = d
        p.withChannel(t) { $0.clips = [c] }; p.playDrummers(); return (p, c.id)
    }
    private func notes(_ p: Project, _ id: UUID) -> [Note] { p.clip(id)!.soundingNotes }
    private func plain(_ n: [Note]) -> [[Int]] { n.map { [$0.start, $0.pitch, $0.velocity, $0.length] } }
    private func exact(_ s: Drummer.Style) -> Drummer { var d = Drummer(s); d.feel = 0; d.swing = 0; d.fills = 0; return d }

    func testGroovesAreWellWritten() {
        for s in Drummer.Style.allCases { for (r, l) in Drummer.grooves[s]! { XCTAssertEqual(l.count, 32, "\(s) \(r)"); XCTAssertTrue(l.allSatisfy { $0 == "." || $0.isNumber }) } }
        for (_, l) in Drummer.threes { XCTAssertEqual(l.count, 12) }
        for set in [Drummer.played, Drummer.programmed] { for (n, list) in set { for f in list { XCTAssertEqual(f.count, n, f); XCTAssertTrue(f.allSatisfy { ".shmlkco".contains($0.lowercased()) }) } } }
        for s in Drummer.Style.allCases { XCTAssertTrue(Studio.packs.contains { $0.name == s.pack }) }
    }
    func testSameSettingsSameBeat() {
        for s in Drummer.Style.allCases {
            let (a, x) = song(Drummer(s)), (b, y) = song(Drummer(s)); XCTAssertEqual(plain(notes(a, x)), plain(notes(b, y)))
            var d = Drummer(s); d.take = 1; let (c, z) = song(d); XCTAssertNotEqual(plain(notes(a, x)), plain(notes(c, z)), "\(s): a new take differs")
            for n in notes(a, x) { XCTAssertTrue(n.start >= 0 && n.start + n.length <= bar * 8 && (1...127).contains(n.velocity)) }
            // A kick on the first beat of every bar, or a crash with it; and a backbeat.
            for b in 0..<7 { XCTAssertTrue(notes(a, x).contains { $0.pitch == 36 && abs($0.start - b * bar) < 30 }, "\(s) \(b)") }
        }
    }
    func testBusierAndLouder() {
        for s in Drummer.Style.allCases {
            var last: Set<[Int]> = [], counts: [Int] = []
            for c in stride(from: 0.0, through: 1, by: 0.125) {
                var d = exact(s); d.complexity = c; d.loudness = 0.5; let (p, id) = song(d); let now = Set(notes(p, id).filter { $0.start % 240 == 0 }.map { [$0.start, $0.pitch] })
                XCTAssertTrue(last.isSubset(of: now), "\(s) \(c): a busier drummer only adds"); last = now; counts.append(notes(p, id).count)
            }
            XCTAssertGreaterThan(Double(counts.last!), Double(counts.first!) * 1.4, "\(s) \(counts)")
            func level(_ l: Double) -> Double { var d = exact(s); d.loudness = l; let (p, id) = song(d); let n = notes(p, id); return Double(n.map(\.velocity).reduce(0, +)) / Double(n.count) }
            XCTAssertGreaterThan(level(0.9), level(0.3) + 25, "\(s)")
        }
        var d = exact(.rock); d.loudness = 0.1; let (p, id) = song(d); XCTAssertTrue(notes(p, id).contains { $0.pitch == 37 }, "played softly on the rim")
    }
    func testFillsAndCrashes() {
        func ends(_ f: Double, _ bars: Int = 16) -> [Int] {
            var d = exact(.rock); d.fills = f; let (p, id) = song(d, bars: bars); d.fills = 0; let (q, k) = song(d, bars: bars)
            return (0..<bars).filter { b in let inside = { (n: Note) in n.start >= b * self.bar + 480 && n.start < (b + 1) * self.bar }; return plain(notes(p, id).filter(inside)) != plain(notes(q, k).filter(inside)) }
        }
        XCTAssertEqual(ends(0), []); XCTAssertEqual(ends(0.2), [15]); XCTAssertEqual(ends(0.5), [7, 15]); XCTAssertEqual(ends(1), [3, 7, 11, 15]); XCTAssertEqual(ends(1, 6), [3, 5]); XCTAssertEqual(ends(1, 1), [])
        var d = exact(.rock); d.fills = 0.5; let (p, id) = song(d, bars: 16); XCTAssertEqual(notes(p, id).filter { $0.pitch == 49 }.map(\.start), [bar * 8], "a crash after the fill")
    }
    func testPartsCanBeLeftOut() {
        func pitches(_ f: (inout Drummer) -> Void) -> Set<Int> { var d = Drummer(.rock); d.complexity = 1; d.fills = 1; f(&d); let (p, id) = song(d); return Set(notes(p, id).map(\.pitch)) }
        XCTAssertTrue(pitches { _ in }.isSuperset(of: [36, 38, 42, 46, 49])); XCTAssertFalse(pitches { $0.kick = false }.contains(36)); XCTAssertTrue(pitches { $0.snare = false }.isDisjoint(with: [38, 39])); XCTAssertTrue(pitches { $0.extras = false }.isDisjoint(with: [37, 41, 45, 48]))
        XCTAssertTrue(pitches { $0.cymbal = .none }.isDisjoint(with: [42, 46, 49, 51])); XCTAssertTrue(pitches { $0.cymbal = .ride }.contains(51)); XCTAssertFalse(pitches { $0.cymbal = .ride }.contains(42))
    }
    func testOtherSignaturesAndPlaces() {
        for (beats, unit) in [(3, 4), (6, 8), (12, 8), (5, 4), (7, 8), (2, 4), (3, 16)] {
            var (p, id) = song(exact(.pop)); p.setSignature(beats, unit); p.playDrummers(); let len = p.bar(at: 0).length
            for b in 0..<(bar * 8 / len) { XCTAssertTrue(notes(p, id).contains { $0.pitch == 36 && $0.start == b * len }, "\(beats)/\(unit) bar \(b)") }
        }
        // A clip that starts in the middle of a bar still plays with the song's beat.
        var (p, id) = song(exact(.house)); p.moveClips([id], by: 960 * 5 + 120); p.playDrummers(); XCTAssertTrue(notes(p, id).filter { $0.pitch == 36 }.allSatisfy { ($0.start + 960 * 5 + 120) % 960 == 0 || ($0.start + 960 * 5 + 120) % 240 == 0 }); XCTAssertFalse(notes(p, id).isEmpty)
    }
    func testCuttingKeepsTheBeat() {
        var d = exact(.funk); d.fills = 1; let (p, id) = song(d, bars: 16); let all = plain(notes(p, id))
        func over(_ q: Project) -> [[Int]] { q.tracks[0].clips.sorted { $0.start < $1.start }.flatMap { c in c.soundingNotes.map { [$0.start + c.start, $0.pitch, $0.velocity, $0.length] } } }
        var q = p; q.splitClips([id], at: bar * 8); q.playDrummers(); XCTAssertEqual(over(q), all, "cut after a fill")
        q = p; q.trimClip(id, start: bar * 3); q.playDrummers(); XCTAssertEqual(over(q), all.filter { $0[0] >= bar * 3 }); q.trimClip(id, start: 0); q.playDrummers(); XCTAssertEqual(over(q), all, "and opened again")
        q = p; q.trimClip(id, end: bar * 24); q.playDrummers(); XCTAssertGreaterThan(notes(q, id).last!.start, bar * 23, "it plays on when the clip gets longer")
        q = p; q.loopClip(id, to: bar * 32); q.playDrummers(); XCTAssertEqual(over(q).filter { $0[0] >= bar * 16 }.map { [$0[0] - bar * 16, $0[1]] }, all.map { [$0[0], $0[1]] })
        let same = p; q = p; q.playDrummers(); XCTAssertEqual(q, same, "nothing changes when nothing changed")
    }
    func testKickFollowsAnotherTrack() {
        var d = exact(.pop); d.complexity = 1; var (p, id) = song(d); let bass = p.addTrack(.instrument); let line = [0, 720, 1_920, 2_640]
        p.withChannel(bass) { $0.clips = [Clip(name: "", start: 0, length: self.bar * 4, content: .midi((0..<4).flatMap { b in line.map { Note(start: b * self.bar + $0 + 20, length: 200, pitch: 40) } }))] }
        p.withClip(id) { $0.drummer?.follows = bass }; p.playDrummers(); let kick = notes(p, id).filter { $0.pitch == 36 }.map(\.start)
        XCTAssertEqual(kick.filter { $0 < bar * 4 }, (0..<4).flatMap { b in line.map { b * bar + $0 } }); XCTAssertTrue(kick.contains(bar * 5), "its own beat where the bass rests")
        p.tracks.removeAll { $0.id == bass }; p.playDrummers(); XCTAssertNotEqual(notes(p, id).filter { $0.pitch == 36 }.map(\.start), kick)
    }
    func testKits() {
        for pack in Studio.packs { var k = Instrument.kit(); for s in pack.sounds { k.pads![s.pitch - 36] = Pad(name: s.name, file: s.file, end: 9_999) }
            let m = DrumMap(k), names = Dictionary(uniqueKeysWithValues: pack.sounds.map { ($0.pitch, $0.name) })
            if Drummer.Style.allCases.contains(where: { $0.pack == pack.name }) { XCTAssertTrue(names[m[.kick]!]!.contains("Kick")); XCTAssertTrue(names[m[.snare]!]!.contains("Snare")); XCTAssertTrue(names[m[.hat]!]!.contains("Hat")); XCTAssertTrue(names[m[.crash]!]!.contains("Crash")) }
            if pack.name == "Garage Kit" { XCTAssertNotEqual(names[m[.clap]!], "Soft Kick") } }
        var mine = Instrument.kit(); mine.pads![0] = Pad(name: "Take 1", file: "a.wav", end: 9_999); mine.pads![2] = Pad(name: "Take 2", file: "b.wav", end: 9_999); let (p, id) = song(Drummer(.rock), mine); XCTAssertEqual(Set(notes(p, id).map(\.pitch)), [36, 38], "only pads with something on them")
        let (e, k) = song(Drummer(.rock), .kit()); XCTAssertTrue(notes(e, k).isEmpty)
    }
    func testSaving() throws {
        var d = Drummer(.trap); d.follows = UUID(); let (p, id) = song(d); let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)); XCTAssertEqual(back, p); XCTAssertEqual(p.neededFormat, 1, "older versions open it and hear the notes")
        var bad = p; bad.withClip(id) { $0.drummer?.complexity = 1e300; $0.drummer?.fills = -.infinity; $0.drummer?.take = .max; $0.drummer?.phase = .min }; bad.playDrummers(); XCTAssertFalse(notes(bad, id).isEmpty)
    }
    func testInTheApp() async throws {
        let d = Desk(demo: false); defer { d.close() }; let s = d.studio, n = s.project.tracks.count
        s.addDrummer(.rock); try await until("the drummer") { s.project.tracks.count > n }; d.settle(); let id = try XCTUnwrap(s.openClip), t = s.track!
        XCTAssertEqual(t.instrument?.name, "Studio Drums"); XCTAssertEqual(s.project.clip(id)?.length, bar * 8); XCTAssertFalse(notes(s.project, id).isEmpty); XCTAssertEqual(s.panel, .editor); d.shot("drummer")
        s.setStyle(id, .house); try await until("the kit") { s.project.channel(t.id)?.instrument?.name == "Club House" }; XCTAssertEqual(s.project.clip(id)?.drummer?.style, .house); s.undo(); XCTAssertEqual(s.project.channel(t.id)?.instrument?.name, "Studio Drums"); XCTAssertEqual(s.project.clip(id)?.drummer?.style, .rock)
        s.choose(Presets.drums[1].instrument); s.setStyle(id, .funk); try await until("the style") { s.project.clip(id)?.drummer?.style == .funk }; XCTAssertEqual(s.project.channel(t.id)?.instrument?.name, Presets.drums[1].instrument.name, "drums the user chose stay")
        let was = plain(notes(s.project, id)); s.editDrummer(id, "New Take") { $0.take += 1 }; XCTAssertNotEqual(plain(notes(s.project, id)), was); s.quantize(); XCTAssertNotNil(s.project.clip(id)?.drummer)
        var p = s.project; Studio.add([Note(start: 100, length: 100, pitch: 36)], to: t.id, in: &p); XCTAssertEqual(p.channel(t.id)?.clips.count, 2, "recording over a drummer makes a clip of its own")
        let kept = plain(notes(s.project, id)); s.freeDrummer(id); XCTAssertNil(s.project.clip(id)?.drummer); XCTAssertEqual(plain(notes(s.project, id)), kept); d.settle(); XCTAssertNotNil(d.find(PianoRollView.self))
        s.addDrummer(on: t.id, at: bar * 9 + 500); try await until("another clip") { s.project.channel(t.id)!.clips.count == 2 }; XCTAssertEqual(s.project.clip(s.openClip!)?.start, bar * 9)
        s.seek(bar * 2); s.addDrummer(.trap); try await until("another drummer") { s.project.tracks.count == n + 2 }; XCTAssertEqual(s.project.clip(s.openClip!)?.end, bar * 17, "to the end of the song")
        d.window.setContentSize(NSSize(width: 1100, height: 700)); d.settle(); d.shot("drummer-small")
    }
    /// Every style through its own kit: neither silent nor too loud.
    func testSound() async throws {
        let d = Desk(demo: false); defer { d.close() }; let s = d.studio
        for style in Drummer.Style.allCases {
            let n = s.project.tracks.count; s.seek(0); s.addDrummer(style); try await until("the drummer") { s.project.tracks.count > n }
            let id = s.openClip!; s.edit("") { $0.trimClip(id, end: self.bar * 4) }
            var p = s.project; p.tracks = [s.track!]; let u = d.root.appendingPathComponent("a.wav"); try await s.engine.export(p, from: 0, to: bar * 4, format: .wav24, url: u) { _ in }
            let w = try LoopPreview.read(.init(forReading: u), from: 0, count: 48_000 * 8), x = Array(UnsafeBufferPointer(start: w.floatChannelData![0], count: 48_000 * 8)), db = 20 * log10(x.rms)
            XCTAssertTrue((-24 ... -12).contains(db), "\(style) \(db)"); XCTAssertLessThan(x.peak, 0.99); print("LOOP", style, db, x.peak)
        }
    }
}
