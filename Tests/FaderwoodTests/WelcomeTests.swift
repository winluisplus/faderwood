import AppKit
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class WelcomeTests: XCTestCase {
    func testEveryTemplateIsASongInItsKey() {
        XCTAssertEqual(Set(SongTemplate.all.map(\.name)).count, SongTemplate.all.count)
        for t in SongTemplate.all {
            XCTAssertEqual(t.mix.count, 6, t.name); XCTAssertEqual([t.chords.rhythm.count, t.bass.rhythm.count], [16, 16], t.name)
            for s in t.sounds { XCTAssertNotNil(SongTemplate.sound(s), "\(t.name): \(s)") }
            let p = t.project(kit: Presets.drums[0].instrument), bar = p.ticksPerBar
            XCTAssertEqual(p.tempo, t.tempo); XCTAssertEqual(p.contentEnd, bar * 8, t.name); XCTAssertTrue(p.cycle.on)
            XCTAssertEqual(p.tracks.map(\.name), (t.style == nil ? [] : ["Drums"]) + ["Bass", "Chords", "Lead", "Voice"])
            for c in p.tracks.flatMap(\.clips) { XCTAssertFalse(c.soundingNotes.isEmpty, "\(t.name) \(c.name)") }
            for tr in p.tracks where tr.kind == .instrument { for n in tr.clips.flatMap(\.soundingNotes) { XCTAssertTrue(t.key.contains(n.pitch), "\(t.name) \(tr.name) \(n.pitch)"); XCTAssertTrue((28...84).contains(n.pitch)) } }
            XCTAssertEqual(t.beat.kick.contains(true), t.style != nil)
        }
    }

    func testBeginningFromATemplateAndRecentSongs() async throws {
        let d = Desk(demo: false), s = d.studio; defer { d.close() }
        for t in SongTemplate.all {
            let ok = await s.begin(t); XCTAssertTrue(ok); XCTAssertTrue(s.isUntitled); XCTAssertFalse(s.isDirty); XCTAssertNil(s.notice, t.name); XCTAssertTrue(s.engine.failures.isEmpty && s.engine.missingFiles.isEmpty, t.name)
            if let style = t.style { XCTAssertEqual(s.project.tracks[0].instrument?.name, style.pack) }
        }
        XCTAssertTrue(s.recentSongs.isEmpty)
        let a = d.root.appendingPathComponent("One.faderwood"), b = d.root.appendingPathComponent("Two.faderwood")
        XCTAssertTrue(s.save(to: a)); XCTAssertTrue(s.save(to: b)); XCTAssertEqual(s.recentSongs.map(\.lastPathComponent), ["Two.faderwood", "One.faderwood"])
        XCTAssertTrue(s.openProject(a)); XCTAssertEqual(s.recentSongs.map(\.lastPathComponent), ["One.faderwood", "Two.faderwood"])
        try FileManager.default.removeItem(at: b); XCTAssertEqual(s.recentSongs.map(\.lastPathComponent), ["One.faderwood"], "a song that is gone isn’t offered")
    }

    func testItOpensAfterTheTourAndAController() {
        let d = Desk(demo: false), s = d.studio; defer { d.close() }
        s.options.showsWelcome = false; s.welcome(); XCTAssertFalse(s.showWelcome || s.wantsWelcome)
        s.options.showsWelcome = true; s.showTour = true; s.welcome(); d.settle(0.8); XCTAssertFalse(s.showWelcome)
        s.showTour = false; d.settle(1.2); XCTAssertTrue(s.showWelcome); d.settle(0.8); XCTAssertNotNil(d.window.attachedSheet)
        if let dir = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"], let v = d.window.attachedSheet?.contentView { d.settle(1.5); let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("welcome-sheet.png")) }
        s.showWelcome = false; d.settle(1.2); XCTAssertNil(d.window.attachedSheet); XCTAssertFalse(s.wantsWelcome)
        let g = Gear(name: "MPK mini 3", manufacturer: "AKAI")
        s.showWelcome = true; d.settle(0.8); s.plugged([g]); XCTAssertNil(s.settingUp); s.showWelcome = false; d.settle(1.2); XCTAssertEqual(s.settingUp, g, "a controller waits for it")
    }

    func testPictures() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] == nil, "only when pictures are wanted")
        for (name, theme, t) in [("welcome", Theme.Name.dark, nil), ("welcome-house", .slate, SongTemplate.all[0]), ("welcome-light", .light, SongTemplate.all[4])] as [(String, Theme.Name, SongTemplate?)] {
            let d = Desk(demo: false), s = d.studio; s.options.look.theme = theme
            if t != nil { for n in ["Kitchen Lights", "Summer demo", "A song with a very long name that has to be cut somewhere in the middle", "Voice idea", "Beat 4", "Beat 3"] { XCTAssertTrue(s.save(to: d.root.appendingPathComponent(n + ".faderwood"))) } }
            NSApp.appearance = Theme.appearance; d.window.appearance = Theme.appearance; d.window.contentView = NSHostingView(rootView: WelcomeSheet(pointed: t, up: true).environmentObject(s).preferredColorScheme(Theme.scheme)); d.window.setContentSize(NSSize(width: 920, height: 600)); d.settle(1.2); d.shot(name); d.close()
        }
        NSApp.appearance = nil; Theme.use(Look())
    }

    /// Levels of each template, and of each of its parts, when OUT is set.
    func testLevels() async throws {
        guard let out = ProcessInfo.processInfo.environment["OUT"] else { throw XCTSkip("only for measuring") }
        let d = Desk(demo: false), s = d.studio; defer { d.close() }
        for t in SongTemplate.all where ProcessInfo.processInfo.environment["ONLY"].map({ $0 == t.name }) ?? true {
            _ = await s.begin(t); var line = t.name
            for id in [nil] + s.project.tracks.prefix(t.style == nil ? 2 : 3).map({ Optional($0.id) }) {
                let m = try await s.engine.export(s.project, from: 0, to: s.project.contentEnd, format: .wav16, url: URL(fileURLWithPath: out).appendingPathComponent(t.name + (id == nil ? "" : " part") + ".wav"), only: id) { _ in }
                line += String(format: "  %@ %.1f/%.1f", id.flatMap { s.project.channel($0)?.name } ?? "all", m.integrated ?? -99, m.truePeak ?? -99)
            }
            print("LEVEL", line)
        }
    }
}
