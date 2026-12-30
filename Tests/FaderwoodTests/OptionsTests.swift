import AppKit
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class OptionsTests: XCTestCase {
    override func tearDown() { Theme.use(Look()); super.tearDown() }

    /// A choice that can’t be read never costs the others.
    func testOptionsSurvive() throws {
        XCTAssertEqual(Options.read(nil), Options()); XCTAssertEqual(Options.read(Data("junk".utf8)), Options())
        let odd = Data(#"{"look":{"theme":"Neon","accent":"Pink"},"padTouch":"Hard","keptVersions":"many","newTempo":9000,"newSignature":[11,3],"later":{"a":1},"keys":{"record":"h"},"clickLevel":4}"#.utf8), o = Options.read(odd)
        XCTAssertEqual(o.look.theme, .dark); XCTAssertEqual(o.look.accent, .pink); XCTAssertEqual(o.padTouch, .hard); XCTAssertEqual(o.keptVersions, 10); XCTAssertEqual(o.newTempo, 300); XCTAssertEqual(o.newSignature, [4, 4]); XCTAssertEqual(o.key(.record), "h"); XCTAssertEqual(o.clickLevel, 1)
        var full = Options(); full.look.theme = .light; full.look.size = .large; full.songsFolder = "/tmp"; full.keys = ["mute": ""]; full.workspace = .pro
        XCTAssertEqual(Options.read(try JSONEncoder().encode(full)), full)
    }
    func testShortcutsCanChange() {
        let d = Desk(), s = d.studio; defer { d.close() }
        XCTAssertEqual(Set(Shortcut.allCases.map(\.initial)).count, Shortcut.allCases.count); XCTAssertEqual(Set(Shortcut.groups.flatMap(\.1)), Set(Shortcut.allCases))
        s.panel = nil; d.key("x"); XCTAssertEqual(s.panel, .mixer); s.options.set(.mixer, to: "h"); XCTAssertFalse(d.key("x"), "its old key does nothing"); d.key("h"); XCTAssertNil(s.panel)
        s.options.set(.library, to: "h"); XCTAssertEqual(s.options.key(.mixer), "", "one key, one action"); let shown = s.showLibrary; d.key("h"); XCTAssertNotEqual(s.showLibrary, shown); XCTAssertNil(s.panel)
        XCTAssertEqual(s.hint("Library", .library), "Library (H)"); XCTAssertEqual(s.hint("Mixer", .mixer), "Mixer"); s.options.keys = [:]; d.key("x"); XCTAssertEqual(s.panel, .mixer)
        XCTAssertNil(Shortcut.usable(" ")); XCTAssertNil(Shortcut.usable("\r")); XCTAssertEqual(Shortcut.usable("Ñ"), "ñ")
        XCTAssertEqual(Options.load().keys, [:])
    }
    func testNewSongsAndSaving() throws {
        let d = Desk(demo: false), s = d.studio; defer { d.close() }
        s.options.newTempo = 92; s.options.newSignature = [3, 4]; s.options.newCountIn = 2; s.options.newClick = false; s.options.newTracks = .pads; s.newProject()
        XCTAssertEqual(s.project.tempo, 92); XCTAssertEqual(s.project.beatsPerBar, 3); XCTAssertEqual(s.project.countInBars, 2); XCTAssertFalse(s.project.metronome); XCTAssertEqual(s.project.tracks.map(\.kind), [.drums, .instrument]); XCTAssertTrue(s.project.tracks[0].isKit)
        s.options.newTracks = .none; s.newProject(); XCTAssertEqual(s.project.tracks.count, 0)
        // Earlier versions: as many as asked for, the newest first, and going back can be undone.
        s.options.keptVersions = 3; let u = d.root.appendingPathComponent("Song.faderwood"); XCTAssertTrue(s.save(to: u)); XCTAssertEqual(s.file.versions.count, 0)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: s.file.url.appendingPathComponent("project.json").path)
        for k in 1...6 { s.edit("t") { $0.setTempo(100 + Double(k), at: 0) }; XCTAssertTrue(s.save()); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(k) * 60)], ofItemAtPath: s.file.url.appendingPathComponent("project.json").path) }
        let v = s.file.versions; XCTAssertEqual(v.count, 3); XCTAssertGreaterThan(v[0].date, v[1].date); XCTAssertEqual(try s.file.load(v[1]).tempo, 104)
        s.goBack(to: v[1]); XCTAssertEqual(s.project.tempo, 104); s.undo(); XCTAssertEqual(s.project.tempo, 106)
        s.goBack(to: v[1]); XCTAssertTrue(s.save()); XCTAssertEqual(try s.file.load().project.tempo, 104); XCTAssertEqual(try s.file.load(s.file.versions[0]).tempo, 106, "what was there is kept too")
        // A foreign file in the folder is left alone.
        let mine = s.file.url.appendingPathComponent("Earlier Versions/notes.json"); try Data("x".utf8).write(to: mine); s.options.keptVersions = 1; s.edit("t") { $0.setTempo(77, at: 0) }; s.save(); XCTAssertEqual(s.file.versions.count, 1); XCTAssertTrue(FileManager.default.fileExists(atPath: mine.path))
        s.options.keptVersions = 0; s.edit("t") { $0.setTempo(78, at: 0) }; s.save(); XCTAssertEqual(s.file.versions.count, 1, "turning it off deletes nothing")
        // A safety copy comes even while the changes go on.
        s.options.autosaveEvery = 1; let auto = s.file.url.appendingPathComponent("autosave.json"); let end = Date().addingTimeInterval(6); var k = 0; while !FileManager.default.fileExists(atPath: auto.path), Date() < end { k += 1; s.edit("t") { $0.setTempo(80 + Double(k % 9), at: 0) }; d.settle(0.1) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: auto.path)); XCTAssertTrue(s.save())
    }
    func testTouchAndClick() async throws {
        XCTAssertEqual(FaderwoodCore.Touch.normal.velocity(64), 64); XCTAssertGreaterThan(FaderwoodCore.Touch.soft.velocity(40), 55); XCTAssertLessThan(FaderwoodCore.Touch.hard.velocity(64), 50); XCTAssertEqual(FaderwoodCore.Touch.full.velocity(3), 127)
        for t in FaderwoodCore.Touch.allCases { XCTAssertEqual(t.velocity(0), 0); XCTAssertEqual(t.velocity(127), 127); XCTAssertGreaterThanOrEqual(t.velocity(1), 1); XCTAssertEqual((1...127).map(t.velocity), (1...127).map(t.velocity).sorted()) }
        let rig = Rig(); var p = Rig.dry(); let keys = p.addTrack(.instrument, instrument: Presets.synths[0].instrument), kit = p.addTrack(.drums, instrument: .kit()); rig.engine.update(p)
        let m = MidiInput(engine: rig.engine), a = rig.engine.slot(keys), b = rig.engine.slot(kit); m.route(melodic: a, drums: b, kits: [b], mapped: []); m.touch(pads: .full, keys: .hard)
        m.beginRecording(slots: [a, b], latency: 0); rig.engine.play(from: 0); _ = rig.render(4_096)
        m.receive(.noteOn(channel: 0, pitch: 60, velocity: 64), from: 5); m.receive(.noteOn(channel: 9, pitch: 36, velocity: 20), from: 5); m.receive(.noteOn(channel: 0, pitch: 62, velocity: 64)); _ = rig.render(4_096)
        for (c, n) in [(0, 60), (9, 36)] { m.receive(.noteOff(channel: c, pitch: n), from: 5) }; m.receive(.noteOff(channel: 0, pitch: 62)); _ = rig.render(4_096)
        let r = m.endRecording(at: 12_000), clock = RecordClock(start: 0, cycle: nil)
        XCTAssertEqual(Set(r[a]!.notes(clock, project: p).map(\.velocity)), [FaderwoodCore.Touch.hard.velocity(64), 64], "the screen’s own keys are as they are"); XCTAssertEqual(r[b]!.notes(clock, project: p).map(\.velocity), [127])
        // The click follows its level.
        func click(_ v: Float) -> Float { let g = Rig(); var q = Rig.dry(); q.metronome = true; g.engine.clickLevel = v; g.engine.update(q); g.engine.play(from: 0); return g.render(9_600).l.peak }
        let low = click(0.1), high = click(0.8); XCTAssertEqual(high / low, 8, accuracy: 0.4); XCTAssertGreaterThan(low, 0.02)
    }
    /// Every theme and size draws, and every settings page opens.
    func testLooks() {
        let d = Desk(), s = d.studio; defer { d.close() }; s.open(s.project.tracks[1].clips[0].id)
        for t in Theme.Name.allCases { s.options.look.theme = t; d.window.appearance = Theme.appearance; d.window.contentView = NSHostingView(rootView: MainView().environmentObject(s).preferredColorScheme(Theme.scheme)); d.settle(); d.shot("look-\(t.rawValue)"); s.panel = .mixer; d.settle(); d.shot("look-\(t.rawValue)-mixer"); s.panel = .editor }
        for t in Theme.Name.allCases { let p = Theme.palette(t); for (a, b) in [(p.text, p.window), (p.text, p.panel), (p.text, p.raised), (p.secondary, p.window), (p.secondary, p.panel)] { XCTAssertGreaterThan(contrast(a, b), 4.5, "\(t)") }
            // No theme may look washed out: text stands well clear of what it sits on, and colours of what they light up.
            XCTAssertGreaterThan(contrast(p.text, p.panel), 10, "\(t)"); XCTAssertGreaterThan(contrast(p.secondary, p.raised), 4.5, "\(t)"); XCTAssertGreaterThan(contrast(p.faint, p.panel), 3.5, "\(t)")
            if t != .light { for c in [p.cycle, p.play, p.mute, p.warning] { XCTAssertGreaterThan(contrast(c, p.raised), 3.5, "\(t)") }; for c in Theme.colors(.standard) { XCTAssertGreaterThan(contrast(c, p.well), 4, "\(t)") } } }
        s.options.look.theme = .light; d.window.appearance = Theme.appearance
        for p in BottomPanel.allCases where p != .mixer { s.panel = p; if p == .pads { s.addKit() }; if p == .editor { s.open(s.project.tracks.first { $0.name == "Drums" }!.clips[0].id) }; d.settle(); d.shot("light-\(p)") }
        s.open(s.project.tracks.first { $0.name == "Audio" }!.clips[0].id); d.shot("light-audio"); s.tuning = true; d.settle(0.6); d.shot("light-tune"); s.tuning = false; s.timing = true; d.shot("light-timing"); s.timing = false; s.open(s.project.tracks.first { $0.name == "Piano" }!.clips[0].id); s.showScore = true; d.shot("light-score"); s.showScore = false
        d.window.contentView = NSHostingView(rootView: MainView().environmentObject(s)); s.options.look = Look(); d.window.appearance = Theme.appearance; let v0 = TracksView.height(s, s.project.tracks[0]); s.options.look.size = .small; d.settle(); XCTAssertLessThan(TracksView.height(s, s.project.tracks[0]), v0); d.shot("look-small"); s.options.look.size = .large; d.settle(); d.shot("look-large")
        let v = d.find(TracksView.self); s.selectedClips = []; let y = TracksView.height(s, s.project.tracks[0]) + 40; d.click(v, s.timeline.x(480), y); XCTAssertEqual(s.selectedClips, [s.project.tracks[1].clips[0].id], "clicks land where the rows are now")
        s.options.look = Look()
    }
    func testSettingsPages() {
        let d = Desk(demo: false); defer { d.close() }
        for theme in [Theme.Name.dark, .light, .slate] { d.studio.options.look.theme = theme; d.window.appearance = Theme.appearance
            for p in SettingsView.Page.allCases { d.window.contentView = NSHostingView(rootView: SettingsView(page: p).environmentObject(d.studio).preferredColorScheme(Theme.scheme)); d.window.setContentSize(d.window.contentView!.fittingSize); d.settle(0.1); d.shot("settings-\(p)\(theme == .dark ? "" : "-\(theme)")") } }
    }
    private func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        func l(_ c: NSColor) -> Double { let v = [c.redComponent, c.greenComponent, c.blueComponent].map { x -> Double in let x = Double(x); return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }; return v[0] * 0.2126 + v[1] * 0.7152 + v[2] * 0.0722 }
        let x = l(a), y = l(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
