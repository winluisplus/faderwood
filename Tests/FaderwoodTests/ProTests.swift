import AppKit
import FaderwoodDSP
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class ProTests: XCTestCase {
    override func tearDown() { Theme.use(Look()); super.tearDown() }
    private func run(_ s: Studio, _ frames: Int) { var l = [Float](repeating: 0, count: 512), r = l; var n = frames; while n > 0 { ov_render(s.engine.raw, &l, &r, Int32(min(n, 512)), 0); n -= 512 }; s.followGrid() }
    /// The demo song in Pro, with its clips copied to the grid.
    private func pro(_ d: Desk) -> (GridView, [UUID]) {
        let s = d.studio; s.options.workspace = .pro; s.copyToGrid(Set(s.project.tracks.flatMap(\.clips).map(\.id))); s.showGrid = true; s.notice = nil; d.settle(0.4)
        return (d.find(GridView.self), s.project.tracks.map(\.id))
    }

    func testClickingLaunches() {
        let d = Desk(), s = d.studio; defer { d.close() }
        XCTAssertFalse(d.key("\t", code: 48), "Tab does nothing in Standard"); let (g, t) = pro(d)
        XCTAssertEqual(s.project.tracks.map { $0.slots.count }, [1, 1, 1]); let beat = s.project[Cell(t[0], 0)]!, chords = s.project[Cell(t[1], 0)]!
        func at(_ c: Int, _ r: Int) -> (CGFloat, CGFloat) { let k = g.rect(c, r); return (k.minX + 10, k.midY) }
        d.click(g, at(1, 0).0, at(1, 0).1); XCTAssertTrue(s.isPlaying); run(s, 1_024)
        XCTAssertEqual(s.live(t[1]).now, chords.id); XCTAssertEqual(s.live(t[0]).now, Project.silence, "only what was launched is heard"); XCTAssertTrue(s.isLaunched)
        d.click(g, at(0, 0).0, at(0, 0).1); run(s, 1_024); XCTAssertEqual(s.live(t[0]).next, beat.id); d.settle(0.1); d.shot("pro-1-queued"); run(s, 96_000); XCTAssertEqual(s.live(t[0]).now, beat.id)
        d.settle(0.1); d.shot("pro-2-playing")
        d.click(g, at(1, 0).0, at(1, 0).1); run(s, 100_000); XCTAssertEqual(s.live(t[1]).now, Project.silence, "pressing it again stops it")
        d.click(g, g.rect(scene: 0).minX + 10, g.rect(scene: 0).midY); run(s, 100_000); XCTAssertEqual(s.live(t[1]).now, chords.id); XCTAssertEqual(s.live(t[2]).now, s.project[Cell(t[2], 0)]!.id)
        d.click(g, g.rect(stop: 2).minX + 10, g.rect(stop: 2).midY); run(s, 100_000); XCTAssertEqual(s.live(t[2]).now, Project.silence)
        d.key("", code: 53); run(s, 100_000); XCTAssertTrue(t.allSatisfy { s.live($0).now == Project.silence })
        s.backToArrangement(); run(s, 100_000); XCTAssertFalse(s.isLaunched); XCTAssertTrue(t.allSatisfy { s.live($0) .now == Project.arrangement })
        d.key("\t", code: 48); XCTAssertFalse(s.showGrid); d.key("\t", code: 48); XCTAssertTrue(s.showGrid)
        s.options.workspace = .standard; XCTAssertFalse(s.showsGrid); d.settle(); s.stop()
    }

    func testEditingTheGrid() {
        let d = Desk(), s = d.studio; defer { d.close() }; let (g, t) = pro(d)
        func mid(_ c: Int, _ r: Int) -> (CGFloat, CGFloat) { let k = g.rect(c, r); return (k.midX, k.midY) }
        func click(_ c: Int, _ r: Int, _ n: Int = 1) { d.click(g, mid(c, r).0, mid(c, r).1, clicks: n) }
        let chords = s.project[Cell(t[1], 0)]!
        click(1, 0); XCTAssertEqual(s.selectedCell, Cell(t[1], 0)); XCTAssertFalse(s.isPlaying); d.drag(g, mid(1, 0), mid(1, 3)); XCTAssertEqual(s.project[Cell(t[1], 3)]?.id, chords.id); XCTAssertNil(s.project[Cell(t[1], 0)])
        d.drag(g, mid(1, 3), mid(2, 0)); XCTAssertEqual(s.project[Cell(t[1], 3)]?.id, chords.id, "notes can’t go to an audio track")
        d.drag(g, mid(1, 3), mid(1, 1), .option); XCTAssertEqual(s.project[Cell(t[1], 1)]?.name, chords.name); XCTAssertNotEqual(s.project[Cell(t[1], 1)]?.id, chords.id)
        d.key("c", code: 8, .command); click(1, 5); d.key("v", code: 9, .command); XCTAssertEqual(s.project[Cell(t[1], 5)]?.name, chords.name); s.duplicateClips(); XCTAssertNotNil(s.project[Cell(t[1], 6)])
        XCTAssertEqual(s.project.channel(t[1])!.clips.count, 1, "the timeline isn’t touched"); d.key("", code: 51); XCTAssertNil(s.project[Cell(t[1], 6)]); s.undo(); XCTAssertNotNil(s.project[Cell(t[1], 6)])
        s.select(Cell(t[1], 6)); d.key("", code: 124); XCTAssertEqual(s.selectedCell, Cell(t[2], 6)); d.key("", code: 124); XCTAssertEqual(s.selectedScene, 6); d.key("", code: 125); XCTAssertEqual(s.selectedScene, 7); d.key("", code: 123); XCTAssertEqual(s.selectedCell, Cell(t[2], 7))
        click(0, 4, 2); let made = s.project[Cell(t[0], 4)]!; XCTAssertTrue(made.isPattern); XCTAssertEqual(s.openClip, made.id); d.settle(); XCTAssertEqual(s.panel, .editor); d.shot("pro-3-steps")
        click(1, 3, 2); XCTAssertEqual(s.openClip, chords.id); d.settle(); let roll = d.find(PianoRollView.self); XCTAssertLessThan(roll.headX, 0); d.click(g, g.rect(1, 3).minX + 10, mid(1, 3).1); run(s, 48_000); d.settle(0.1); XCTAssertGreaterThan(roll.headX, 0, "the playhead follows the clip itself"); d.shot("pro-4-editor"); s.stop()
        s.selectedScene = nil; s.selectedCell = Cell(t[1], 3); s.copyToArrangement(Cell(t[1], 3)); XCTAssertEqual(s.project.channel(t[1])!.clips.count, 2)
        s.selectedTrack = t[1]; s.panel = .sound; s.edit("fx") { $0.withChannel(t[1]) { $0.effects = [Effect(.eq), Effect(.compressor), Effect(.reverb)] } }; d.settle(0.4); d.shot("pro-5-devices")
        s.options.look.theme = .light; d.settle(0.4); d.shot("pro-6-light"); s.options.look.theme = .dark
        // Loops go where they are dropped, or in the first free row.
        s.selectedCell = Cell(t[0], 0); let l = Loop.all.first { $0.isDrums }!, n = s.project.tracks.flatMap { $0.slots.values }.count; s.add(.built(l)); for _ in 0..<60 where s.project.tracks.flatMap({ $0.slots.values }).count == n { d.settle(0.05) }
        XCTAssertEqual(s.project.tracks.flatMap { $0.slots.values }.count, n + 1); XCTAssertEqual(s.project[s.selectedCell!]?.name, l.name)
    }

    func testPadsLaunchClips() {
        let d = Desk(), s = d.studio; defer { d.close() }; let (_, t) = pro(d); s.edit("t") { $0.put($0[Cell(t[1], 0)]!, in: Cell(t[1], 1)) }
        let mpk = ControllerModel.all.first { $0.tested }!; s.gear = [Gear(name: mpk.title, manufacturer: mpk.brand, model: mpk.name)]
        d.key("h"); XCTAssertTrue(s.padsLaunch); XCTAssertEqual(s.padShape.rows, 2); XCTAssertEqual(s.padShape.columns, 4); XCTAssertEqual(s.padReach.rows, 4); d.settle(); d.shot("pro-7-pads")
        func hit(_ p: Int) { s.midi.receive(.noteOn(channel: 9, pitch: p, velocity: 100)); s.midi.receive(.noteOff(channel: 9, pitch: p)); d.settle(0.05); run(s, 100_000) }
        hit(41); XCTAssertEqual(s.live(t[1]).now, s.project[Cell(t[1], 0)]!.id, "the top row of pads is the top row of clips"); XCTAssertTrue(s.held.isEmpty)
        hit(37); XCTAssertEqual(s.live(t[1]).now, s.project[Cell(t[1], 1)]!.id); hit(37); XCTAssertEqual(s.live(t[1]).now, Project.silence)
        s.select(Cell(t[1], 7)); XCTAssertEqual(s.padCorner.scene, 4, "the pads follow what is selected"); s.movePads(0, -20); XCTAssertEqual(s.padCorner.scene, 0)
        s.padsLaunch = false; s.midi.receive(.noteOn(channel: 9, pitch: 36, velocity: 100)); d.settle(0.1); XCTAssertTrue(s.held.contains(36), "and then they play again"); s.midi.receive(.noteOff(channel: 9, pitch: 36))
        // A Launchpad, by its maker’s manual.
        var sent: [[UInt8]] = []; let p = Launchpad(model: 0x0D) { sent.append($0) }; XCTAssertEqual(sent[0], [0xF0, 0, 0x20, 0x29, 2, 0x0D, 0x0E, 1, 0xF7])
        p.show({ c, r in c == 0 && r == 0 ? .playing : .off }, scenes: { _ in .off }); XCTAssertEqual(sent[1].prefix(10), [0xF0, 0, 0x20, 0x29, 2, 0x0D, 3, 2, 81, 21]); let n = sent.count
        p.show({ c, r in c == 0 && r == 0 ? .playing : .off }, scenes: { _ in .off }); XCTAssertEqual(sent.count, n, "nothing is sent twice"); p.close(); XCTAssertEqual(sent.last!.suffix(3), [0x0E, 0, 0xF7])
        XCTAssertEqual(Launchpad.press(81), .pad(column: 0, row: 0)); XCTAssertEqual(Launchpad.press(18), .pad(column: 7, row: 7)); XCTAssertEqual(Launchpad.press(89), .scene(0)); XCTAssertEqual(Launchpad.press(92), .move(0, 1)); XCTAssertNil(Launchpad.press(10)); XCTAssertNil(Launchpad.press(99))
    }

    /// The picture on the home page, and the smallest window.
    func testProPictures() {
        for (name, size) in [("docs-pro", NSSize(width: 1440, height: 880)), ("pro-small", NSSize(width: 1080, height: 640))] {
            let d = Desk(size: size, demo: false), s = d.studio; defer { d.close() }; s.options.workspace = .pro
            var ids: [UUID] = []
            s.edit("t") { p in
                p.tracks = []; p.renameScene(0, "Intro"); p.renameScene(1, "Verse"); p.renameScene(2, "Build"); p.renameScene(3, "Drop"); p.renameScene(4, "Break"); p.renameScene(5, "Outro")
                let kit = Presets.drums[0].instrument, find = { (n: String) in Presets.synths.first { $0.category == n }?.instrument ?? Presets.synths[0].instrument }
                for (t, i, rows) in [("Drums", kit, ["", "Soft beat", "Roll", "Full beat", "", "Soft beat"]), ("Bass", find("Bass"), ["", "Low line", "Low line", "Wide bass", "", ""]), ("Chords", find("Pads"), ["Night pad", "Night pad", "Rising", "Stabs", "Night pad", "Night pad"]),
                                     ("Lead", find("Leads"), ["", "", "Hook, thin", "Hook", "Answer", ""]), ("Bells", find("Bells"), ["Sparkle", "", "", "Sparkle", "Sparkle", ""])] as [(String, Instrument, [String])] {
                    let id = p.addTrack(t == "Drums" ? .drums : .instrument, instrument: i); p.withChannel(id) { $0.name = t }; ids.append(id)
                    for (r, n) in rows.enumerated() where !n.isEmpty { p.put(Clip(name: n, start: 0, length: 3840 * (r % 2 + 1), content: .midi((0..<8).map { Note(start: $0 * 480, length: 240, pitch: 48 + $0) })), in: Cell(id, r)) }
                }
                p.withChannel(ids[0]) { $0.effects = [Effect(.compressor), Effect(.drive), Effect(.reverb)] }
            }
            s.showGrid = true; s.panel = .sound; s.selectedTrack = ids[0]; d.settle(0.5); s.launchScene(3); run(s, 40_000); s.selectedScene = nil; s.launch(Cell(ids[2], 4)); s.selectedCell = Cell(ids[0], 3); run(s, 1_024); d.settle(0.06)
            XCTAssertEqual(ids.filter { s.live($0).now != Project.silence }.count, 5); d.shot(name); s.stop()
        }
    }

    func testHelp() throws {
        XCTAssertEqual(Set(HelpTopic.all.map(\.title)).count, HelpTopic.all.count)
        for (typed, first) in [("flac", "Export your song"), ("autotune", "Tune a voice"), ("launchpad", "Launch clips from your pads"), ("latency", "My recording is late or early"), ("scenes", "Scenes"), ("how do I record", "Record a voice or an instrument"), ("lufs", "Master your song"), ("shortcuts", "Shortcuts"), ("mpk", "Choose tracks from an MPK mini 3"), ("Glidé", "Play an 808")] { XCTAssertEqual(HelpTopic.search(typed).first?.title, first, "\(typed): \(HelpTopic.search(typed).map(\.title))") }
        XCTAssertTrue(HelpTopic.search("zzz").isEmpty); XCTAssertTrue(HelpTopic.search(" ").isEmpty)
        var o = Options(); o.set(.record, to: "j"); for t in HelpTopic.all { let s = t.text(o); XCTAssertFalse(s.contains("{"), t.title); XCTAssertEqual(s.components(separatedBy: "**").count % 2, 1, t.title) }
        XCTAssertTrue(try XCTUnwrap(HelpTopic.search("first song").first).text(o).contains("Press J to record"))
        let d = Desk(demo: false); defer { d.close() }
        for (light, topic, typed) in [(false, "Play with the clip grid", ""), (false, "Export your song", "export"), (true, "Sample with the pads", "")] {
            d.studio.options.look.theme = light ? .light : .dark; d.settle(); let h = Help(); h.topic = HelpTopic.all.first { $0.title == topic }!
            let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 820, height: 560), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.appearance = Theme.appearance
            let v = NSHostingView(rootView: HelpView(help: h).environmentObject(d.studio)); w.contentView = v; w.orderFront(nil); d.settle(0.3); h.typed = typed; d.settle(0.4)
            if let dir = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] { let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r); try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir + "/help-\(topic.prefix(6)).png")) }
            w.close()
        }
        d.studio.options.look.theme = .dark
    }

    func testRecordingLaunches() async throws {
        let d = Desk(), s = d.studio; defer { d.close() }; let (_, t) = pro(d); s.edit("t") { $0.countInBars = 0; $0.metronome = false }
        let before = s.project; await s.startRecording(); XCTAssertTrue(s.isRecording); run(s, 5_000); s.launch(Cell(t[1], 0)); run(s, 30_000); s.launch(Cell(t[0], 0)); run(s, 96_000 * 3)
        s.stopRecording(); XCTAssertFalse(s.isRecording); run(s, 1_024); XCTAssertFalse(s.isLaunched); XCTAssertEqual(s.notice?.action, "Show Arrangement")
        let chords = try XCTUnwrap(s.project.channel(t[1])!.clips.first { $0.name == "Verse chords" && s.selectedClips.contains($0.id) }); XCTAssertEqual(chords.start, 3840, accuracy: 2)
        XCTAssertTrue(s.project.channel(t[0])!.clips.contains { s.selectedClips.contains($0.id) && $0.start >= 3838 }); s.undo(); XCTAssertEqual(s.project, before)
        s.notice?.perform?(); d.settle()
    }
}
