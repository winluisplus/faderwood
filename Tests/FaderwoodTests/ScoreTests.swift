import PDFKit
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodCore

@MainActor final class ScoreTests: XCTestCase {
    private let bar = 3_840
    private func n(_ s: Int, _ l: Int, _ p: Int = 72) -> Note { Note(start: s, length: l, pitch: p) }
    private func make(_ notes: [Note], bars: Int = 1, step: Int = 240, clef: Score.Clef = .automatic, drums: ((Int) -> String)? = nil, _ f: (inout Project) -> Void = { _ in }) -> Score {
        var p = Project(); p.key = Scale(root: 0, minor: false); f(&p); return Score([.init(name: "T", notes: notes, clef: clef, drums: drums)], in: p, from: 0, to: p.barStart(bars), step: step)
    }
    /// w h q e s t; a dot after dotted ones, 3 after triplets, r before rests, ~ after ties, | between bars, W for a whole empty bar.
    private func text(_ s: Score, staff: Int = 0, voice: Int = 0) -> String {
        s.parts[0].measures.map { m in m.staves[staff].indices.contains(voice) ? m.staves[staff][voice].map { e in e.wholeBar ? "W" : (e.isRest ? "r" : "") + String(Array("whqest")[e.value.level]) + (e.value.dotted ? "." : "") + (e.value.triplet ? "3" : "") + (e.heads.contains { $0.tieOut } ? "~" : "") }.joined(separator: " ") : "" }.joined(separator: " | ")
    }
    private func check(_ s: Score, _ what: String = "") {
        for p in s.parts { for (m, b) in zip(p.measures, s.bars) { for v in m.staves.flatMap({ $0 }) {
            var at = b.start; for e in v { XCTAssertEqual(e.start, at, what); if !e.wholeBar { XCTAssertEqual(e.length, e.value.ticks, what) }; at = e.end }; XCTAssertEqual(at, b.end, what)
        } } }
    }
    func testRhythms() {
        func t(_ notes: [Note], _ want: String, bars: Int = 1, step: Int = 240, line: UInt = #line, _ f: (inout Project) -> Void = { _ in }) { let s = make(notes, bars: bars, step: step, f); XCTAssertEqual(text(s), want, line: line); check(s) }
        t([], "W"); t([n(0, 3_840)], "w"); t([n(0, 960), n(960, 960), n(1_920, 1_920)], "q q h"); t([n(0, 1_440), n(1_440, 480), n(1_920, 720), n(2_640, 240), n(2_880, 960)], "q. e e. s q")
        t((0..<8).map { n($0 * 480, 480) }, "e e e e e e e e"); t([n(0, 480), n(480, 960), n(1_440, 480), n(1_920, 1_920)], "e q e h"); t([n(0, 1_440), n(1_440, 1_440), n(2_880, 960)], "q. e~ q q")
        t([n(2_880, 1_920)], "rh rq q~ | q rq rh", bars: 2); t([n(960, 960)], "rq q rh"); t([n(480, 480)], "re e rq rh"); t([n(240, 480), n(720, 240)], "rs e s rq rh")
        t([n(0, 320), n(320, 320), n(640, 320), n(960, 2_880)], "e3 e3 e3 h."); t([n(0, 640), n(640, 320)], "q3 e3 rq rh"); t([n(640, 1_280)], "rq3 e3~ q rh"); t((0..<6).map { n($0 * 160, 160) }, "s3 s3 s3 s3 s3 s3 rq rh")
        t((0..<8).map { n($0 * 120, 120) }, "t t t t t t t t rq rh", step: 120)
        // Played by hand: early, late and let go a little soon.
        t([n(12, 880), n(948, 900), n(1_935, 430), n(2_390, 440), n(2_870, 900)], "q q e e q"); t([n(5, 290), n(330, 280), n(628, 300), n(965, 900)], "e3 e3 e3 q rh"); t([n(0, 70, 72)], "s rs re rq rh")
        t([n(0, 1_440), n(1_440, 1_440)], "q. q.") { $0.setSignature(6, 8) }; t([n(0, 480), n(480, 480), n(960, 480), n(1_440, 960), n(2_400, 480)], "e e e q e") { $0.setSignature(6, 8) }; t([n(0, 2_880)], "h.") { $0.setSignature(6, 8) }; t([n(0, 2_880)], "h.") { $0.setSignature(3, 4) }; t([n(0, 3_360)], "h.~ e") { $0.setSignature(7, 8) }
    }
    func testVoicesAndStaves() {
        // A held note under a moving line needs two voices, and the higher one points up.
        var s = make([n(0, 3_840, 62), n(0, 960, 72), n(960, 960, 74), n(1_920, 1_920, 76)]); XCTAssertEqual(text(s), "q q h"); XCTAssertEqual(text(s, voice: 1), "w"); check(s)
        s = make([n(0, 960, 60), n(0, 950, 64), n(0, 970, 67)]); XCTAssertEqual(text(s), "q rq rh"); XCTAssertEqual(s.parts[0].measures[0].staves[0][0][0].heads.map(\.place), [28, 30, 32])
        s = make([n(0, 3_840, 40), n(0, 3_840, 72)]); XCTAssertEqual(s.parts[0].signs, [.treble, .bass]); XCTAssertEqual(text(s, staff: 1), "w"); XCTAssertEqual(make([n(0, 960, 40)]).parts[0].signs, [.bass]); XCTAssertEqual(make([n(0, 960, 40)], clef: .treble).parts[0].signs, [.treble]); XCTAssertEqual(make([n(0, 960, 72)], clef: .both).parts[0].signs, [.treble, .bass])
        // More than two at once: nothing is lost.
        s = make([n(0, 3_840, 60), n(240, 3_000, 65), n(480, 2_000, 69), n(720, 1_000, 74)]); check(s); XCTAssertEqual(Set(s.parts[0].measures[0].staves[0].flatMap { $0 }.flatMap { $0.heads.map(\.pitch) }), [60, 65, 69, 74])
    }
    func testNames() {
        func spelled(_ p: Int, _ k: Int) -> String { let x = Score.spell(p, fifths: k); return String(Array("CDEFGAB")[((x.place % 7) + 7) % 7]) + ["bb", "b", "", "#", "x"][x.alter + 2] }
        XCTAssertEqual((60..<72).map { spelled($0, 0) }, ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "G#", "A", "Bb", "B"]); XCTAssertEqual(spelled(61, -5), "Db"); XCTAssertEqual(spelled(65, 6), "E#"); XCTAssertEqual(spelled(66, -3), "Gb")
        for k in -6...6 { for p in 0...127 { let x = Score.spell(p, fifths: k); XCTAssertTrue((-2...2).contains(x.alter)); let o = Int((Double(x.place) / 7).rounded(.down)); XCTAssertEqual((o + 1) * 12 + [0, 2, 4, 5, 7, 9, 11][x.place - o * 7] + x.alter, p) }
            for place in 0...70 { XCTAssertEqual(Score.spell(Score.pitch(of: place, fifths: k), fifths: k).place, place, "\(k)") } }
        XCTAssertEqual(Scale(root: 9, minor: true).fifths, 0); XCTAssertEqual(Scale(root: 7, minor: false).fifths, 1); XCTAssertEqual(Scale(root: 0, minor: true).fifths, -3); XCTAssertEqual(Score.likelyKey([]).fifths, 0); XCTAssertEqual(Score.likelyKey([62, 64, 66, 67, 69, 71, 73].map { n(0, 960, $0) }).fifths, 2)
        // Signs last for the bar, are taken back, and aren’t repeated on a tied note.
        let s = make([n(0, 960, 66), n(960, 960, 66), n(1_920, 960, 65), n(2_880, 1_920, 66), n(4_800, 960, 66)], bars: 2); XCTAssertEqual(s.parts[0].measures.flatMap { $0.staves[0][0] }.filter { !$0.isRest }.map { $0.heads[0].accidental }, [1, nil, 0, 1, nil, 1])
        XCTAssertNil(make([n(0, 960, 66)]) { $0.key = Scale(root: 7, minor: false) }.parts[0].measures[0].staves[0][0][0].heads[0].accidental)
    }
    func testDrums() {
        let names = [36: "Kick", 38: "Snare", 42: "Closed Hat"], hats: [Note] = (0..<8).map { n($0 * 480, 120, 42) }, kicks: [Note] = [n(0, 120, 36), n(960, 120, 38), n(1_920, 120, 36), n(2_880, 120, 38)], beat = hats + kicks, s = make(beat) { names[$0]! }
        XCTAssertEqual(text(s), "e e e e e e e e"); XCTAssertEqual(s.parts[0].signs, [.drums]); let e = s.parts[0].measures[0].staves[0][0]; XCTAssertEqual(e[0].heads.map(\.place), [31, 39]); XCTAssertEqual(e[0].heads.map(\.cross), [false, true]); XCTAssertEqual(text(make([n(0, 100, 36), n(1_920, 100, 36)]) { names[$0]! }), "q rq q rq")
        for p in Studio.packs { for x in p.sounds { XCTAssertTrue((29...41).contains(Score.drumPlace(x.name))) } }
    }
    /// Whatever is played, every bar adds up and every note is written near where it was heard.
    func testAnyPlaying() {
        var r = SystemRandomNumberGenerator()
        for round in 0..<300 {
            let sigs: [(Int, Int)] = [(4, 4), (3, 4), (6, 8), (5, 4), (7, 8), (12, 8), (2, 2), (3, 16)], sig = sigs[round % 8], step: Int = [240, 480, 120][round % 3]
            var all: [Note] = []; for _ in 0..<Int.random(in: 1...60, using: &r) { let a = Int.random(in: 0..<15_000, using: &r), b = Int.random(in: 15...4_000, using: &r), c = Int.random(in: 21...108, using: &r); all.append(n(a, b, c)) }
            let s = make(all, bars: 5, step: step) { p in p.setSignature(sig.0, sig.1); if round % 5 == 0 { p.placeChange(at: p.barStart(2), bpm: 90, beats: 3, unit: 4) } }; check(s, "\(sig) \(step)")
            var first: [UUID: Int] = [:]; for m in s.parts[0].measures { for e in m.staves.flatMap({ $0 }).flatMap({ $0 }) { for h in e.heads { for i in h.ids { first[i] = min(first[i] ?? .max, e.start) } } } }
            for x in all where x.start < s.bars.last!.end - 480 { guard let f = first[x.id] else { XCTFail("a note is missing \(sig) \(step)"); continue }; XCTAssertLessThanOrEqual(abs(f - x.start), 240) }
            let l = ScoreLayout(s, sp: 8, width: .random(in: 300...1_400, using: &r)); XCTAssertEqual(l.lines.flatMap { Array($0.measures) }, Array(s.bars.indices)); for m in l.marks { XCTAssertTrue(m.rect.minX.isFinite && m.rect.minY >= 0 && m.rect.maxY <= l.height) }
        }
    }
    func testMusicXML() throws {
        let s = make([n(0, 3_840, 40), n(0, 320, 72), n(320, 320, 73), n(640, 320, 75), n(960, 4_000, 76), n(5_760, 240, 77), n(6_000, 720, 79)], bars: 3) { p in p.placeChange(at: 3_840, bpm: 97.5, beats: 3, unit: 4) }, x = s.musicXML(title: "A & <B>\u{1}"), d = try XMLDocument(xmlString: x, options: [])
        XCTAssertEqual(try d.nodes(forXPath: "//work-title").first?.stringValue, "A & <B>"); XCTAssertEqual(try d.nodes(forXPath: "//measure").count, 3); XCTAssertEqual(try d.nodes(forXPath: "//sound/@tempo").map(\.stringValue), ["120", "97.5"]); XCTAssertEqual(try d.nodes(forXPath: "//tuplet").count, 2)
        for (k, m) in try d.nodes(forXPath: "//measure").enumerated() {
            var at = 0, top = 0; for e in m.children ?? [] { let t = Int(try e.nodes(forXPath: "duration").first?.stringValue ?? "") ?? 0; if e.name == "backup" { XCTAssertEqual(at, s.bars[k].length / 40); at -= t } else if e.name == "note", try e.nodes(forXPath: "chord").isEmpty { at += t }; top = max(top, at) }; XCTAssertEqual(at, s.bars[k].length / 40); XCTAssertEqual(top, at)
            let starts = try m.nodes(forXPath: "note/beam[text()='begin']").count, stops = try m.nodes(forXPath: "note/beam[text()='end']").count; XCTAssertEqual(starts, stops)
        }
        XCTAssertEqual(try d.nodes(forXPath: "//tie[@type='start']").count, try d.nodes(forXPath: "//tie[@type='stop']").count)
        // What notation apps demand: the parts of a note in this order.
        let order = ["chord", "pitch", "unpitched", "rest", "duration", "tie", "voice", "type", "dot", "accidental", "time-modification", "notehead", "staff", "beam", "notations"]
        for e in try d.nodes(forXPath: "//note") { let k = (e.children ?? []).compactMap { order.firstIndex(of: $0.name ?? "") }; XCTAssertEqual(k, k.sorted()); XCTAssertEqual(k.count, e.childCount) }
    }
    private func tune() -> [Note] {
        let top: [(Int, Int, Int)] = [(0, 720, 74), (720, 240, 76), (960, 480, 78), (1_440, 480, 81), (1_920, 960, 79), (2_880, 320, 78), (3_200, 320, 76), (3_520, 320, 74), (3_840, 1_440, 76), (5_280, 480, 73), (5_760, 1_920, 69), (7_680, 240, 74), (7_920, 240, 76), (8_160, 240, 77), (8_400, 240, 78), (8_640, 480, 81), (9_120, 960, 83), (10_080, 480, 81), (10_560, 960, 78), (11_520, 2_880, 74), (14_400, 960, 73)]
        var out: [Note] = top.map { n($0.0, $0.1, $0.2) }; let roots: [(Int, Int)] = [(0, 50), (3_840, 45), (7_680, 47), (11_520, 43)]
        for (s, p) in roots { out += [n(s, 3_840, p), n(s + 960, 960, p + 7), n(s + 960, 960, p + 12)]; out += [n(s + 1_920, 1_920, p + 7), n(s + 1_920, 1_920, p + 12)] }
        return out
    }
    func testInTheApp() throws {
        let d = Desk(); defer { d.close() }; let s = d.studio, t = s.project.tracks[1].id; let c = Clip(name: "Theme", start: 0, length: bar * 4, content: .midi(tune())); s.edit("") { $0.withChannel(t) { $0.clips = [c] }; $0.key = Scale(root: 2, minor: false) }
        s.selectedTrack = t; s.openClip = c.id; s.selectedClips = [c.id]; s.panel = .editor; s.showScore = true; d.settle(); let v = d.find(ScoreView.self), l = v.drawn!; XCTAssertEqual(l.score.parts[0].signs, [.treble, .bass]); d.shot("score")
        func at(_ p: Int, _ k: Int = 0) -> (CGFloat, CGFloat) { let l = v.drawn!, id = notes().filter { $0.pitch == p }[k].id, r = l.marks.first { $0.ids.contains(id) }!.rect; return (r.midX + 22, r.midY + 6) }
        func notes() -> [Note] { if case .midi(let n)? = s.project.clip(c.id)?.content { return n }; return [] }
        // Up two places: D becomes F sharp, as the key says.
        let from = at(74); d.drag(v, from, (from.0, from.1 - 8)); XCTAssertEqual(notes()[0].pitch, 78); XCTAssertEqual(s.selectedNotes, [notes()[0].id]); s.undo(); XCTAssertEqual(notes()[0].pitch, 74)
        d.click(v, at(74).0, at(74).1); d.window.makeFirstResponder(v); XCTAssertTrue(d.key("\u{F700}", code: 126)); XCTAssertEqual(notes()[0].pitch, 75); s.undo(); s.setScoreLength(480); XCTAssertEqual(notes()[0].length, 480); s.undo(); XCTAssertTrue(d.key("", code: 51)); XCTAssertEqual(notes().count, tune().count - 1); s.undo()
        let e = at(81); d.click(v, e.0, e.1 + 28, clicks: 2); XCTAssertEqual(notes().count, tune().count + 1); let new = notes().last!; XCTAssertEqual(new.start, 1_440, "joins the chord above it"); XCTAssertEqual(new.pitch, Score.pitch(of: 40 - 7, fifths: 2)); d.click(v, at(new.pitch).0, at(new.pitch, notes().filter { $0.pitch == new.pitch }.count - 1).1, clicks: 1); s.undo()
        d.click(v, at(83).0, at(83).1, clicks: 2); XCTAssertFalse(notes().contains { $0.pitch == 83 }); s.undo(); let kept = notes(); s.scoreStep = 480; d.settle(); XCTAssertEqual(notes(), kept); s.scoreStep = 240
        s.seek(bar * 2); d.settle(); XCTAssertFalse(v.head.isHidden); XCTAssertEqual(v.head.frame.midX, 22 + v.drawn!.head(bar * 2)!.x, accuracy: 1.5)
        s.edit("") { $0.withChannel(t) { $0.clef = .treble } }; d.settle(); XCTAssertEqual(v.drawn!.score.parts[0].signs, [.treble]); s.undo(); d.window.setContentSize(NSSize(width: 1100, height: 700)); d.settle(); d.shot("score-small")
        // On paper.
        let song = s.score(of: nil)!; XCTAssertEqual(song.parts.count, 2); let dir = d.root
        for (k, x, paper) in [("one", s.score(of: t)!, CGSize(width: 595, height: 842)), ("all", song, CGSize(width: 612, height: 792))] {
            let p = PDFDocument(data: ScorePages.pdf(x, title: "Kitchen Theme", paper: paper)!)!; XCTAssertLessThanOrEqual(p.pageCount, 2); XCTAssertTrue(p.string!.contains("Kitchen Theme"))
            if let o = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] { let i = p.page(at: 0)!.thumbnail(of: CGSize(width: 1_190, height: 1_684), for: .mediaBox), r = NSBitmapImageRep(data: i.tiffRepresentation!)!; try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: o).appendingPathComponent("page-\(k).png")) }
        }
        s.save(song, .musicXML, title: "x", to: dir.appendingPathComponent("a.musicxml")); XCTAssertNoThrow(try XMLDocument(contentsOf: dir.appendingPathComponent("a.musicxml"), options: [])); s.save(song, .pdf, title: "x", to: URL(fileURLWithPath: "/nowhere/a.pdf")); XCTAssertTrue(s.notice?.isError ?? false)
        s.edit("") { $0.withChannel(t) { $0.clips = [] }; $0.tracks.removeFirst() }; XCTAssertNil(s.score(of: nil))
    }
    /// A repeat is written out, but a note added in it belongs to the part that repeats. On a drum staff, places are drums.
    func testLoopsAndDrumsInTheApp() {
        let d = Desk(); defer { d.close() }; let s = d.studio, piano = s.project.tracks[1].id, drums = s.project.tracks[0].id
        func open(_ t: UUID, _ c: Clip) -> ScoreView { s.edit("") { $0.withChannel(t) { $0.clips = [c] } }; s.selectedTrack = t; s.openClip = c.id; s.selectedClips = [c.id]; s.panel = .editor; s.showScore = true; d.settle(); return d.find(ScoreView.self) }
        func notes(_ c: Clip) -> [Note] { if case .midi(let n)? = s.project.clip(c.id)?.content { return n }; return [] }
        var c = Clip(name: "Loop", start: bar, length: bar * 3, content: .midi((0..<4).map { n($0 * 960, 960) })); c.loopLength = bar
        var v = open(piano, c), l = v.drawn!; XCTAssertEqual(l.score.bars.count, 3); XCTAssertEqual(l.marks.count, 12)
        s.scoreLength = 960; let m = l.marks[5].rect; d.click(v, m.midX + 22, m.midY + 6 + 16, clicks: 2); XCTAssertEqual(notes(c).count, 5); XCTAssertEqual(notes(c).last?.start, 960); XCTAssertEqual(notes(c).last?.pitch, 65); XCTAssertEqual(v.drawn!.marks.count, 15)
        let k = Clip(name: "Beat", start: 0, length: bar, content: .midi((0..<4).map { n($0 * 960, 120, 36) })); v = open(drums, k); l = v.drawn!; XCTAssertEqual(l.score.parts[0].signs, [.drums]); XCTAssertEqual(l.marks.count, 4)
        let q = l.marks[1].rect, up = CGFloat(Score.drumPlace("Snare") - l.marks[1].place) * l.sp / 2; d.drag(v, (q.midX + 22, q.midY + 6), (q.midX + 22, q.midY + 6 - up)); XCTAssertEqual(Score.drumPlace(HitsView.name(notes(k)[1].pitch, s.project.tracks[0].instrument)), Score.drumPlace("Snare")); d.shot("score-drums")
    }
    /// A long song has to stay quick to edit, and needs several pages.
    func testLongSong() {
        let many = (0..<50).flatMap { k in tune().map { x in var y = x; y.id = UUID(); y.start += k * bar * 4; return y } }, t = Date(), s = make(many, bars: 200), l = ScoreLayout(s, sp: 8, width: 1_100); let took = Date().timeIntervalSince(t); XCTAssertGreaterThan(l.lines.count, 40); print("SCORE", took); XCTAssertLessThan(took, 1.5)
        XCTAssertGreaterThan(PDFDocument(data: ScorePages.pdf(s, title: "Long", paper: CGSize(width: 595, height: 842))!)!.pageCount, 5)
    }
}
