import FaderwoodDSP
import AppKit
import AVFoundation
import CoreMIDI
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
import FaderwoodCore

/// Drives the real window, off screen, with real mouse and key events. No sound device is opened.
/// Set FADERWOOD_SHOTS to a folder to keep pictures of what was drawn.
@MainActor final class Desk {
    let studio: Studio, window: NSWindow, root: URL
    init(size: NSSize = NSSize(width: 1440, height: 880), demo: Bool = true) {
        Preferences.store = UserDefaults(suiteName: "org.faderwood.tests.\(UUID().uuidString)")!
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("faderwood-app-\(UUID().uuidString)")
        studio = Studio(root: root, live: false); studio.newProject()
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: 0), size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: MainView().environmentObject(studio).preferredColorScheme(.dark)); window.setContentSize(size)
        window.orderFront(nil)
        if demo { fill() }
        settle()
    }
    /// Waits until the screen has caught up with the notes being held.
    func settle(held: Set<Int>) { let end = Date().addingTimeInterval(8); repeat { settle(0.05) } while studio.held != held && Date() < end }
    func settle(_ t: Double = 0.25) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    func close() { studio.engine.shutDown(); window.close(); try? FileManager.default.removeItem(at: root) }
    func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"], let v = window.contentView else { return }
        settle(); let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
    func find<T: NSView>(_ t: T.Type) -> T { func go(_ v: NSView) -> T? { if let x = v as? T { return x }; for s in v.subviews { if let x = go(s) { return x } }; return nil }; return go(window.contentView!)! }
    func mouse(_ v: NSView, _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1, _ f: NSEvent.ModifierFlags = []) {
        let e = NSEvent.mouseEvent(with: type, location: v.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: f, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        switch type { case .leftMouseDown: v.mouseDown(with: e); case .leftMouseDragged: v.mouseDragged(with: e); default: v.mouseUp(with: e) }
    }
    func drag(_ v: NSView, _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ f: NSEvent.ModifierFlags = []) {
        mouse(v, .leftMouseDown, a.0, a.1, f); for i in 1...4 { let k = CGFloat(i) / 4; mouse(v, .leftMouseDragged, a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k, f) }; mouse(v, .leftMouseUp, b.0, b.1, f)
    }
    func click(_ v: NSView, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1, _ f: NSEvent.ModifierFlags = []) { mouse(v, .leftMouseDown, x, y, clicks: clicks, f); mouse(v, .leftMouseUp, x, y, clicks: clicks, f) }
    @discardableResult func key(_ c: String, code: UInt16 = 0, _ f: NSEvent.ModifierFlags = []) -> Bool {
        Keys.handle(studio, NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
    }
    private func fill() {
        let s = studio, bar = s.project.ticksPerBar, ids = s.project.tracks.map(\.id)
        s.edit("Demo") { p in
            var beat = DrumPattern(steps: 16)
            for (l, hits) in [(0, [0, 6, 8, 14]), (1, [4, 12]), (3, [0, 2, 4, 6, 8, 10, 12, 14])] where l < beat.lanes.count { for h in hits { beat.lanes[l].steps[h] = h % 4 == 0 ? 112 : 74 } }
            p.withChannel(ids[0]) { $0.clips = [Clip(name: "Main beat", start: 0, length: bar * 8, content: .pattern(beat))] }
            var n: [Note] = []; for (b, chord) in [[48, 60, 64, 67], [45, 57, 60, 64], [41, 57, 60, 65], [43, 59, 62, 67]].enumerated() { for (k, q) in chord.enumerated() { n.append(Note(start: b * bar + k * 240, length: bar - k * 240 - 60, pitch: q, velocity: 96 - k * 9)) } }
            let keys = Clip(name: "Verse chords", start: 0, length: bar * 4, content: .midi(n)); p.withChannel(ids[1]) { $0.clips = [keys]; $0.sendA = 0.3 }
            p.loopClip(keys.id, to: bar * 8)
            p.setAutomation(ids[1], .volume) { $0 = [AutomationPoint(tick: 0, value: 0.4), AutomationPoint(tick: bar * 2, value: 0.8), AutomationPoint(tick: bar * 6, value: 0.7)] }
        }
        var x: [Float] = []; for i in 0..<Int(sampleRate * 7) { let t = Float(i) / Float(sampleRate); x.append(sin(t * 1380) * exp(-3 * t.truncatingRemainder(dividingBy: 0.5)) * 0.7) }
        let u = root.appendingPathComponent("Vocal take.wav"), w = try! WavWriter(u, rate: sampleRate, channels: 1); x.withUnsafeBufferPointer { try! w.write($0) }; try! w.close()
        s.importAudio([u], track: ids[2], at: bar); settle(0.8)
    }
}

@MainActor final class AppTests: XCTestCase {
    private func desk(_ body: @MainActor (Desk, Studio) throws -> Void) rethrows { let d = Desk(); defer { d.close() }; try body(d, d.studio) }

    func testPictures() throws {
        desk { d, s in
            let keys = s.project.tracks[1]
            s.automationShown[keys.id] = .volume; s.selectedTrack = keys.id; s.open(keys.clips[0].id); d.shot("1-piano-roll")
            s.open(s.project.tracks[0].clips[0].id); d.shot("2-steps")
            s.open(s.project.tracks[2].clips[0].id); d.shot("3-audio")
            s.panel = .mixer; s.edit("fx") { $0.withChannel(keys.id) { $0.effects = [Effect(.eq), Effect(.compressor)] } }; d.shot("4-mixer")
            s.choose(Presets.synths[0].instrument); s.panel = .sound; d.shot("5-sound")
            s.notice = Notice(text: "Some audio files are missing: Take 1.wav. Those clips stay silent until you locate them.", isError: true); s.panel = nil; d.shot("6-notice")
        }
        let small = Desk(size: NSSize(width: 1080, height: 640)); small.studio.open(small.studio.project.tracks[1].clips[0].id); small.shot("7-small"); small.close()
        for (n, v) in [("9-export", AnyView(ExportSheet())), ("10-settings", AnyView(SettingsView()))] {
            let d = Desk(demo: false); d.window.contentView = NSHostingView(rootView: v.environmentObject(d.studio).preferredColorScheme(.dark).background(Theme.window.ui)); d.window.setContentSize(d.window.contentView!.fittingSize); d.shot(n); d.close()
        }
    }

    /// The sample as a download has it: only project.json, because git keeps no empty Audio folder.
    func testSampleSongOpens() throws {
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Examples/Kitchen Lights.faderwood").standardizedFileURL
        let d = Desk(demo: false); defer { d.close() }
        let copy = d.root.appendingPathComponent("Kitchen Lights.faderwood"); try FileManager.default.copyItem(at: sample, to: copy)
        XCTAssertTrue(d.studio.openProject(copy)); XCTAssertNil(d.studio.notice); XCTAssertTrue(d.studio.engine.failures.isEmpty)
        XCTAssertEqual(d.studio.project.tracks.map(\.name), ["Drums", "Crash", "Soft Piano", "Piano Stabs", "Piano Chops", "Round Sub"])
        XCTAssertTrue(d.studio.save())
    }

    /// Draws the pictures used in the README: a small song, as it looks in the app.
    func testReadmePictures() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] == nil, "only when pictures are wanted")
        desk { d, s in
            let bar = s.project.ticksPerBar; var ids = s.project.tracks.map(\.id)
            s.edit("Song") { p in
                func add(_ name: String, _ preset: String, _ color: Int, _ clips: [Clip]) { let t = p.addTrack(.instrument, name: name, instrument: Presets.synths.first { $0.instrument.name == preset }!.instrument); p.withChannel(t) { $0.color = color; $0.clips = clips }; ids.append(t) }
                var low: [Note] = []; for (b, r) in [36, 33, 29, 31].enumerated() { for (st, l) in [(0, 420), (720, 200), (1440, 420), (2160, 200), (2640, 420), (3360, 300)] { low.append(Note(start: b * bar + st, length: l, pitch: st == 2160 ? r + 12 : r, velocity: st == 0 ? 110 : 88)) } }
                var top: [Note] = []; for (b, ps) in [[76, 79, 76, 72], [76, 72, 69, 72], [77, 76, 72, 69], [74, 79, 77, 74]].enumerated() { for (n, q) in ps.enumerated() { top.append(Note(start: b * bar + [0, 1440, 1920, 3120][n], length: [1300, 420, 1100, 640][n], pitch: q, velocity: 80 + n * 8)) } }
                add("Bass", "Rubber Bass", 4, [Clip(name: "Bass line", start: bar * 2, length: bar * 4, content: .midi(low))])
                add("Lead", "Soft Square", 3, [Clip(name: "Melody", start: bar * 4, length: bar * 4, content: .midi(top))])
                p.loopClip(p.channel(ids[3])!.clips[0].id, to: bar * 8)
                p.withChannel(ids[2]) { $0.name = "Guitar"; $0.clips[0].name = "Guitar take"; $0.pan = -0.1; $0.sendA = 0.45; $0.sendB = 0.2; $0.effects = [Effect(.eq), Effect(.compressor)] }
                p.withChannel(ids[4]) { $0.pan = 0.3; $0.sendB = 0.35; $0.effects = [Effect(.chorus)] }; p.withChannel(ids[3]) { $0.volume = 0.68; $0.effects = [Effect(.compressor)] }
            }
            s.showLibrary = true; s.selectedClips = []; s.seek(bar * 5)
            s.selectedTrack = ids[4]; s.open(s.project.channel(ids[4])!.clips[0].id); s.automationShown[ids[1]] = .volume; d.shot("studio")
            s.automationShown = [:]; s.selectedTrack = ids[0]; s.open(s.project.channel(ids[0])!.clips[0].id); d.shot("beats")
            s.selectedTrack = ids[2]; s.panel = .mixer; d.shot("mixer")
            s.selectedTrack = ids[4]; s.panel = .sound; d.shot("sound")
        }
    }

    func testClipsMoveTrimLoopCopyAndSplitWithTheMouse() throws {
        desk { d, s in
            let v = d.find(TracksView.self), row = Theme.rowHeight, bar = s.project.ticksPerBar; s.snap = 240
            @MainActor func x(_ t: Int) -> CGFloat { s.timeline.x(t) }; @MainActor func audio() -> [Clip] { s.project.tracks[2].clips }
            let y = row * 2.5, len = audio()[0].length
            d.drag(v, (x(bar) + 40, y), (x(bar) + 40 + CGFloat(bar) * s.timeline.pointsPerTick, y)); XCTAssertEqual(audio()[0].start, bar * 2, "drag moves by a bar")
            s.undo(); XCTAssertEqual(audio()[0].start, bar, "one undo reverses the whole drag"); s.redo()
            d.drag(v, (x(audio()[0].end) - 3, row * 2 + row * 0.8), (x(bar * 3), y)); XCTAssertEqual(audio()[0].end, bar * 3, "right edge trims"); XCTAssertLessThan(audio()[0].length, len)
            d.drag(v, (x(bar * 3) - 3, row * 2 + 8), (x(bar * 5), row * 2 + 8)); XCTAssertEqual(audio()[0].end, bar * 5); XCTAssertEqual(audio()[0].loopLength, bar, "upper right edge loops")
            d.drag(v, (x(bar * 2) + 40, y), (x(bar * 6) + 40, y), .option); XCTAssertEqual(audio().count, 2, "Option-drag copies"); XCTAssertEqual(Set(audio().map(\.start)), [bar * 2, bar * 6])
            s.seek(bar * 3); s.selectedClips = [audio().first { $0.start == bar * 2 }!.id]; s.splitAtPlayhead(); XCTAssertEqual(audio().count, 3)
            d.click(v, x(bar * 12), row * 0.5); XCTAssertTrue(s.selectedClips.isEmpty)
            d.drag(v, (x(bar * 12), row * 2.9), (x(0) + 2, row * 2.1)); XCTAssertEqual(s.selectedClips.count, 3, "rubber band selects"); d.key("\u{7f}", code: 51); XCTAssertEqual(audio().count, 0)
            d.click(v, x(bar * 9) + 5, row * 1.5, clicks: 2); XCTAssertEqual(s.project.tracks[1].clips.last?.start, bar * 9, "double-click makes a clip"); XCTAssertEqual(s.panel, .editor)
        }
    }
    func testAutomationPointsAreDrawnAndDeleted() throws {
        desk { d, s in
            let id = s.project.tracks[0].id; s.automationShown[id] = .pan; d.settle(); let v = d.find(TracksView.self), top = Theme.rowHeight
            d.click(v, s.timeline.x(3840), top + 6); XCTAssertEqual(s.project.tracks[0].automation["pan"]?.first?.value ?? 0, 1, accuracy: 0.02)
            d.drag(v, (s.timeline.x(3840), top + 6), (s.timeline.x(7680), top + Theme.laneHeight - 7)); let p = s.project.tracks[0].automation["pan"]!; XCTAssertEqual(p.count, 1); XCTAssertEqual(p[0].tick, 7680); XCTAssertEqual(p[0].value, 0, accuracy: 0.02)
            d.click(v, s.timeline.x(7680), top + Theme.laneHeight - 7, clicks: 2); XCTAssertTrue(s.project.tracks[0].automation["pan"]?.isEmpty ?? true)
        }
    }
    func testPianoRollDrawsMovesResizesAndQuantizes() throws {
        desk { d, s in
            let id = s.project.tracks[1].id; s.newClip(on: id, at: 3840 * 10); d.settle(); let v = d.find(PianoRollView.self), clip = s.openClip!
            @MainActor func notes() -> [Note] { if case .midi(let n) = s.project.clip(clip)!.content { return n }; return [] }
            @MainActor func x(_ t: Int) -> CGFloat { 52 + s.editorSpan.x(3840 * 10 + t) }
            d.click(v, x(960) + 2, 100, clicks: 2); XCTAssertEqual(notes().count, 1); XCTAssertEqual(notes()[0].start, 960); let p = notes()[0].pitch
            d.drag(v, (x(960) + 3, 100), (x(1920) + 3, 100 - 26)); XCTAssertEqual(notes()[0].start, 1920); XCTAssertEqual(notes()[0].pitch, p + 2)
            d.drag(v, (x(1920 + 240) - 2, 74), (x(2880), 74)); XCTAssertEqual(notes()[0].length, 960)
            s.edit("Nudge") { $0.withClip(clip) { $0.editNotes { $0[0].start = 1991 } } }; s.quantize(); XCTAssertEqual(notes()[0].start, 1920)
            d.drag(v, (x(1920) + 1, v.bounds.height - 30), (x(1920) + 1, v.bounds.height - 6)); XCTAssertLessThan(notes()[0].velocity, 30)
            d.window.makeFirstResponder(v); d.key("a", .command); d.key("\u{7f}", code: 51); XCTAssertEqual(notes().count, 0); XCTAssertNotNil(s.project.clip(clip), "deleting notes keeps the clip")
        }
    }
    func testWorkFromBeforeTheRenameComesAcross() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("rename-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: base) }
        Preferences.store = UserDefaults(suiteName: "org.faderwood.tests.\(UUID().uuidString)")!
        let old = base.appendingPathComponent("Overdub"), new = base.appendingPathComponent("Faderwood"), f = ProjectFile(old.appendingPathComponent("Untitled/a/Untitled.overdub"))
        var p = Studio.starter(); p.setTempo(93); try f.create(); try f.autosave(p)
        var set = Preferences(); set.knobsAreSetUp = true; let data = try JSONEncoder().encode(set)
        EarlierName.bringOver(from: old, to: new, settings: data, store: Preferences.store)
        let s = Studio(root: new, live: false); s.restore(); XCTAssertEqual(s.project.tempo, 93); XCTAssertTrue(s.preferences.knobsAreSetUp); s.engine.shutDown()
        XCTAssertEqual(try f.load().project.tempo, 93, "the original is untouched")
    }
    func testStepsPaintAndErase() throws {
        desk { d, s in
            let c = s.project.tracks[0].clips[0].id; s.open(c); d.settle(); let v = d.find(StepView.self)
            @MainActor func lane(_ l: Int) -> [Int] { if case .pattern(let p) = s.project.clip(c)!.content { return p.lanes[l].steps }; return [] }
            let w = (v.bounds.width - 128) / 16, h: CGFloat = min((v.bounds.height - 20) / CGFloat(DrumPattern().lanes.count), 30), y = 16 + h * 2.5
            d.drag(v, (118 + w * 0.5, y), (118 + w * 3.5, y)); XCTAssertEqual(lane(2).prefix(5).map { $0 > 0 }, [true, true, true, true, false]); s.undo(); XCTAssertEqual(lane(2).filter { $0 > 0 }.count, 0, "one stroke, one undo")
        }
    }
    func testKeyboard() throws {
        desk { d, s in
            let id = s.selectedTrack!
            d.key("m"); XCTAssertTrue(s.project.channel(id)!.muted); d.key("s"); XCTAssertTrue(s.project.channel(id)!.soloed); d.key("c"); XCTAssertTrue(s.project.cycle.on); d.key("k")
            d.key("x"); XCTAssertEqual(s.panel, .mixer); d.key("x"); XCTAssertNil(s.panel); d.key("p"); XCTAssertEqual(s.panel, .editor); d.key("y"); XCTAssertFalse(s.showLibrary)
            d.key(" ", code: 49); XCTAssertTrue(s.isPlaying); d.key(" ", code: 49); XCTAssertFalse(s.isPlaying)
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20)); d.window.contentView!.addSubview(f); d.window.makeFirstResponder(f); XCTAssertFalse(d.key("m"), "typing in a field is not a shortcut")
        }
    }
    func testRulerSetsPlayheadAndCycle() throws {
        desk { d, s in
            let v = d.find(RulerView.self), bar = s.project.ticksPerBar; s.snap = bar
            d.click(v, s.timeline.x(bar * 3) + 3, 24); XCTAssertEqual(s.live.tick, bar * 3)
            s.edit("off") { $0.cycle = Cycle(on: false, start: 0, end: bar) }
            d.drag(v, (s.timeline.x(bar * 4), 6), (s.timeline.x(bar * 6), 6)); XCTAssertEqual(s.project.cycle, Cycle(on: true, start: bar * 4, end: bar * 6))
            d.click(v, s.timeline.x(bar * 5), 6); XCTAssertFalse(s.project.cycle.on)
        }
    }
    func testKnobsActOnTheSelectedTrackWithoutJumping() throws {
        desk { _, s in
            let k = ControlID(channel: 0, number: 70), m = ControlID(channel: 0, number: 74); s.preferences.controls = [k: .selected(.volume), m: .macro(0)]
            let id = s.selectedTrack!, before = s.project.channel(id)!.volume
            s.control(k, 100); XCTAssertEqual(s.project.channel(id)!.volume, before, "first message must not jump")
            s.control(k, 110); XCTAssertGreaterThan(s.project.channel(id)!.volume, before)
            s.learning = .track(id, .pan); s.control(ControlID(channel: 0, number: 75), 5); XCTAssertNil(s.learning); XCTAssertEqual(s.preferences.controls[ControlID(channel: 0, number: 75)], .track(id, .pan))
        }
    }
    func testClipsArePitchedAndStretched() throws {
        desk { d, s in
            let v = d.find(TracksView.self), t = s.timeline, bar = s.project.ticksPerBar
            @MainActor func clip() -> Clip { s.project.tracks[2].clips[0] }
            @MainActor func audio() -> AudioContent { if case .audio(let a) = clip().content { return a }; fatalError() }
            let y = Theme.rowHeight * 2 + 45 + (s.automationShown.isEmpty ? 0 : Theme.laneHeight), first = clip(), before = s.project
            s.selectedClips = [first.id]; s.snap = bar
            d.drag(v, (t.x(first.end) - 2, y), (t.x(bar * 5), y), .option)
            XCTAssertEqual(clip().start, bar); XCTAssertEqual(clip().end, bar * 5, "the end lands on the bar line"); XCTAssertEqual(audio().stretch, Double(bar * 4) / Double(first.length), accuracy: 1e-6)
            s.undo(); XCTAssertEqual(s.project, before, "one drag, one undo")
            // Turning the length knob there and back leaves nothing behind.
            for k in [1.01, 1.137, 1.7, 0.6, 1.0] { s.stretch(first.id, to: k) }; s.endEdit(); XCTAssertEqual(clip().length, first.length)
            s.stretch(first.id, to: 1.25); s.endEdit(); s.edit("Transpose") { $0.withClip(first.id) { var a = audio(); a.transpose = 5; a.followsTempo = true; $0.content = .audio(a) } }
            s.open(first.id); d.shot("processing"); for _ in 0..<100 where s.engine.isPreparing(audio()) { d.settle(0.1) }; XCTAssertFalse(s.engine.isPreparing(audio())); d.shot("pitch-and-time")
            let length = clip().length; s.edit("Tempo") { $0.setTempo(100) }; XCTAssertEqual(clip().length, length); XCTAssertEqual(audio().stretch, 1.5, accuracy: 1e-9)
        }
        let small = Desk(size: NSSize(width: 1080, height: 640)); small.studio.open(small.studio.project.tracks[2].clips[0].id); small.shot("pitch-small"); small.close()
    }
    func testVoiceIsTunedByHand() throws {
        let sung = Singer.sing(Singer.melody, seconds: 7)
        desk { d, s in
            let wav = d.root.appendingPathComponent("Vocal.wav"); let w = try! WavWriter(wav, rate: 48_000, channels: 1); sung.withUnsafeBufferPointer { try! w.write($0) }; try! w.close()
            s.importAudio([wav], track: nil, at: 0); for _ in 0..<60 where s.project.tracks.last!.name != "Vocal" { d.settle(0.05) }
            @MainActor func clip() -> Clip { s.project.tracks.last!.clips[0] }
            @MainActor func audio() -> AudioContent { if case .audio(let a) = clip().content { return a }; fatalError() }
            @MainActor func notes() -> [SungNote] { s.sungNotes(clip()) ?? [] }
            s.open(clip().id); s.tuning = true; d.settle(); d.shot("tune-listening"); for _ in 0..<100 where notes().isEmpty { d.settle(0.05) }; d.settle(0.2)
            XCTAssertEqual(notes().count, 8); XCTAssertEqual(audio().tuning, []); d.shot("tune-found"); let before = s.project, v = d.find(TuneView.self)
            @MainActor func at(_ i: Int) -> (CGFloat, CGFloat) { let n = notes()[i], x = 52 + s.editorSpan.x(s.project.ticks(Int64((n.start + n.end) / 2))); return (x, 16 + CGFloat(127 - (n.pitch + n.shift)) * 13 - v.scrollY + 6.5) }
            // Two rows up from 64.3 lands exactly on 66; Control moves freely; one drag is one undo.
            v.centre(64); var q = at(3); d.drag(v, q, (q.0, q.1 - 26)); XCTAssertEqual(notes()[3].pitch + notes()[3].shift, 66, accuracy: 1e-9); XCTAssertEqual(s.selectedSung, [notes()[3].id]); XCTAssertEqual(s.project.tracks.last!.clips.count, 1)
            s.undo(); XCTAssertEqual(s.project, before); d.drag(v, q, (q.0, q.1 - 20), .control); XCTAssertEqual(notes()[3].shift, 20.0 / 13, accuracy: 0.02); s.undo()
            // Keys: up a semitone, up an octave, and Delete puts it back without touching the clip.
            d.click(v, q.0, q.1); d.key("", code: 126); XCTAssertEqual(notes()[3].pitch + notes()[3].shift, 65, accuracy: 1e-9); d.key("", code: 125); d.key("", code: 126, .shift); XCTAssertEqual(notes()[3].pitch + notes()[3].shift, 76, accuracy: 0.31)
            d.key("", code: 51); XCTAssertEqual(audio().tuning, []); d.key("", code: 51); XCTAssertEqual(s.project.tracks.last!.clips.count, 1)
            // Everything onto C major at once, held steadier, then one note split and joined.
            s.selectedSung = []; s.tuneScale = Scale(root: 0, minor: false); s.tuneNotes(); for n in notes() { XCTAssertTrue(Scale(root: 0, minor: false).contains(Int((n.pitch + n.shift).rounded()))); XCTAssertEqual(n.pitch + n.shift, (n.pitch + n.shift).rounded(), accuracy: 1e-6) }
            let id = notes()[3].id, middle = (notes()[3].start + notes()[3].end) / 2; s.splitNote(id, at: middle); XCTAssertEqual(notes().count, 9); XCTAssertEqual(notes()[4].start, middle); s.selectedSung = [middle]; s.nudgeNotes(2); d.settle(); q = at(4); XCTAssertNotNil(v.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: v.convert(NSPoint(x: q.0, y: q.1), to: nil), modifierFlags: [], timestamp: 0, windowNumber: d.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!))
            for _ in 0..<100 where s.engine.isPreparing(audio()) { d.settle(0.05) }; XCTAssertFalse(s.engine.isPreparing(audio())); d.shot("tune-moved")
            s.joinNote(id); XCTAssertEqual(notes().count, 8)
            // Saved with the project and there again when it is opened.
            let u = d.root.appendingPathComponent("Tuned.faderwood"), kept = audio().tuning; XCTAssertTrue(s.save(to: u)); let again = Studio(root: d.root, live: false); XCTAssertTrue(again.openProject(u)); if case .audio(let a) = again.project.tracks.last!.clips[0].content { XCTAssertEqual(a.tuning, kept) } else { XCTFail() }; again.engine.shutDown()
            // Looped and stretched, every repeat shows and moves the same notes.
            s.edit("Loop") { $0.stretchClip(clip().id, to: 0.5); $0.withClip(clip().id) { $0.loopLength = $0.length; $0.length *= 2 } }; for _ in 0..<100 where s.engine.isPreparing(clip(), in: s.project) { d.settle(0.05) }; d.settle(); d.shot("tune-loop"); XCTAssertEqual(notes().count, 8)
            let n = notes()[3], again2 = s.project.ticks(Int64(Double(n.start + n.end) / 4)) + clip().loopLength!, xx = 52 + s.editorSpan.x(again2), yy = 16 + CGFloat(127 - (n.pitch + n.shift)) * 13 - v.scrollY + 6.5, was = n.shift
            d.drag(v, (xx, yy), (xx, yy - 13 * 3)); XCTAssertGreaterThan(notes()[3].shift, was + 1, "a repeat can be dragged too")
        }
        let small = Desk(size: NSSize(width: 1080, height: 640)); small.studio.tuning = true; small.studio.open(small.studio.project.tracks[2].clips[0].id); small.settle(1); small.shot("tune-small"); small.close()
    }
    /// Five short bursts in a two-second recording.
    private func bursts(_ d: Desk, _ name: String) throws -> URL {
        let u = d.root.appendingPathComponent(name), w = try WavWriter(u, rate: sampleRate, channels: 1)
        try (0..<96_000).map { f -> Float in let k = f % 19_200; return k < 2_400 ? 0 : sinf(Float(f) * 0.06) * expf(-Float(k - 2_400) / 3_500) * 0.8 }.withUnsafeBufferPointer { try w.write($0) }; try w.close(); return u
    }
    func testSamplingWithPadsAndKeys() throws {
        try desk { d, s in
            d.key("g"); XCTAssertEqual(s.panel, .pads); d.shot("pads-none"); s.addKit(); d.settle(); d.shot("pads-empty")
            let kit = s.selectedTrack!, v = d.find(PadGridView.self); @MainActor func here() -> [Pad] { s.project.channel(kit)!.instrument!.pads! }
            s.load([try bursts(d, "Ooh ahh.wav")], pad: 0); d.settle(0.6); XCTAssertEqual(here()[0].name, "Ooh ahh"); XCTAssertEqual(here()[0].end, 96_000)
            // Pads (channel 10) and keys reach the same pads; so does the screen.
            @MainActor func centre(_ i: Int) -> (CGFloat, CGFloat) { let r = v.rect(i); return (r.midX, r.midY) }
            s.midi.receive(.noteOn(channel: 9, pitch: 38, velocity: 100)); s.midi.receive(.noteOn(channel: 0, pitch: 53, velocity: 100)); d.settle(held: [38, 41]); XCTAssertEqual(s.held, [38, 41]); d.shot("pads-held")
            s.midi.receive(.noteOff(channel: 9, pitch: 38)); s.midi.receive(.noteOff(channel: 0, pitch: 53)); d.settle(held: []); XCTAssertEqual(s.held, [])
            d.mouse(v, .leftMouseDown, centre(0).0, centre(0).1); d.settle(held: [36]); XCTAssertEqual(s.held, [36]); d.mouse(v, .leftMouseUp, centre(0).0, centre(0).1); d.settle(held: []); XCTAssertEqual(s.held, []); XCTAssertGreaterThan(v.rect(0).minY, v.rect(15).minY, "pad 1 is at the bottom")
            s.typing = true; d.key("s", code: 1); d.settle(held: [38]); XCTAssertEqual(s.held, [38], "S is pad 3")
            _ = Keys.handle(s, NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: d.window.windowNumber, context: nil, characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)!); s.typing = false; d.settle(held: []); XCTAssertEqual(s.held, [])
            // Note repeat: a held pad fills a recording, exactly on the grid.
            d.key("n"); XCTAssertTrue(s.padRepeat); s.repeatRate = .eighth; d.settle(); d.shot("pads-repeat"); s.seek(0); s.edit("x") { $0.countInBars = 0 }; let had = s.project.channel(kit)!.clips.count
            var begun = false; Task { @MainActor in await s.startRecording(); begun = true }; while !begun { d.settle(0.02) }
            s.midi.receive(.noteOn(channel: 9, pitch: 36, velocity: 101)); var l = [Float](repeating: 0, count: 512), r = l; for k in 0..<150 { ov_render(s.engine.raw, &l, &r, 512, mach_absolute_time()); if k % 20 == 0 { d.settle(0.01) } }
            s.midi.receive(.noteOff(channel: 9, pitch: 36)); s.stopRecording(); d.settle(held: []); let clips = s.project.channel(kit)!.clips; XCTAssertEqual(clips.count, had + 1)
            if case .midi(let n)? = clips.last?.content { XCTAssertGreaterThan(n.count, 4); XCTAssertEqual(n.map { $0.start % 480 }.filter { $0 != 0 }, []); XCTAssertEqual(Set(n.map(\.velocity)), [101]); XCTAssertEqual(Set(n.map(\.start)).count, n.count) } else { XCTFail("no notes") }
            s.undo(); d.key("n"); XCTAssertFalse(s.padRepeat)
            // Chop, trim one piece, undo.
            s.selectedPad = 0; s.chop(here()[0], .hits); d.settle(0.6); XCTAssertEqual(here().filter { $0.file != nil }.count, 5); XCTAssertEqual(s.selectedTrack, kit)
            for k in 1..<5 { XCTAssertEqual(Double(here()[k].start), Double(k * 19_200 + 2_400), accuracy: 200) }
            s.selectedPad = 2; s.editPad("Choke") { $0.choke = 1 }; d.settle(); d.shot("pads-chopped")
            let wave = d.find(PadWaveView.self), x = CGFloat(here()[2].start) / 96_000 * wave.bounds.width, was = here()[2]; d.drag(wave, (x, 30), (x + 20, 30))
            XCTAssertEqual(Double(here()[2].start), Double(was.start) + 20.0 / Double(wave.bounds.width) * 96_000.0, accuracy: 130); XCTAssertEqual(here()[2].end, was.end); s.undo(); XCTAssertEqual(here()[2], was)
            d.click(wave, 100, 30, clicks: 2); d.settle(); d.shot("pads-close")
            // A grid with the pads' names, and one pad on the keys.
            s.newClip(on: kit, at: 0); let c = s.project.clip(s.openClip!)!; guard case .pattern(let g) = c.content else { return XCTFail() }; XCTAssertEqual(g.lanes.map(\.pitch), Array(36...51)); d.settle(); d.shot("pads-steps")
            s.panel = .pads; s.playOnKeys(); let keys = s.track!; XCTAssertEqual(keys.kind, .instrument); XCTAssertEqual(keys.instrument!.pads!.count, 1); XCTAssertEqual(s.kitTrack?.id, kit, "the pads stay on screen")
            // A sound chosen from the Library never replaces the pads.
            s.selectedTrack = kit; s.choose(Presets.drums[1].instrument); XCTAssertNotEqual(s.selectedTrack, kit); XCTAssertTrue(s.project.channel(kit)!.isKit)
            let u = d.root.appendingPathComponent("Pads.faderwood"); XCTAssertTrue(s.save(to: u)); let again = Studio(root: d.root, live: false); XCTAssertTrue(again.openProject(u)); XCTAssertEqual(again.pads, here()); XCTAssertNil(again.notice); again.engine.shutDown()
        }
        let small = Desk(size: NSSize(width: 1080, height: 640)); small.studio.panel = .pads; small.studio.addKit(); small.studio.load([try bursts(small, "Voice.wav")], pad: 0); small.settle(0.6); small.shot("pads-small"); small.studio.beginSampling(); small.settle(); small.shot("pads-small-waiting"); small.studio.cancelSampling(); small.studio.panel = .master; small.shot("master-small"); small.close()
    }
    func testRecordingIntoAPad() throws {
        try desk { d, s in
            s.panel = .pads; s.addKit(); let kit = s.selectedTrack!, tick = UInt64(1 / Studio.hostToSeconds); @MainActor func here() -> [Pad] { s.project.channel(kit)!.instrument!.pads! }
            @MainActor func idle() { for _ in 0..<60 where s.isSaving { d.settle(0.05) } }
            @MainActor func ended() { for _ in 0..<100 where s.sampling != .off { d.settle(0.03) }; XCTAssertEqual(s.sampling, .off) }       // a busy Mac may take a while
            // While a pad is awaited, hitting one doesn't play it. Held: ends on letting go. Tapped: ends on the next tap.
            s.beginSampling(); d.settle(); d.shot("pads-waiting"); let t = mach_absolute_time()
            s.midi.receive(.noteOn(channel: 9, pitch: 41, velocity: 90), at: t); d.settle(); XCTAssertEqual(s.sampling, .recording(pad: 5, since: t, latched: false)); XCTAssertEqual(s.selectedPad, 5); d.shot("pads-recording")
            s.midi.receive(.noteOff(channel: 9, pitch: 41), at: t + tick); ended(); idle(); XCTAssertNil(here()[5].file); XCTAssertNotNil(s.notice, "no microphone here, and it says so"); s.notice = nil
            s.beginSampling(); s.midi.receive(.noteOn(channel: 0, pitch: 48, velocity: 90), at: t); s.midi.receive(.noteOff(channel: 0, pitch: 48), at: t + tick / 10); d.settle(); XCTAssertEqual(s.sampling, .recording(pad: 0, since: t, latched: true), "keys work too")
            s.midi.receive(.noteOn(channel: 0, pitch: 48, velocity: 90), at: t + tick * 2); ended(); idle(); s.midi.receive(.noteOff(channel: 0, pitch: 48)); d.settle(held: []); XCTAssertEqual(s.held, []); s.notice = nil
            s.beginSampling(); s.panel = .mixer; XCTAssertEqual(s.sampling, .off, "leaving the pads stops waiting"); s.panel = .pads
            // A take at 44.1 kHz: a tone from 1.5 s to 2.0 s, with the pad held from 1.2 s to 2.4 s.
            @MainActor func take(_ level: Float, _ from: Double, _ to: Double) throws { try s.file.create(); let u = s.file.audio.appendingPathComponent("x.recording.wav"), w = try WavWriter(u, rate: 44_100, channels: 1)
                try (0..<132_300).map { $0 >= 66_150 && $0 < 88_200 ? sinf(Float($0) * 0.0627) * level : 0 }.withUnsafeBufferPointer { try w.write($0) }; try w.close(); let done = expectation(description: "placed")
                Task { @MainActor in await s.place(AudioInput.Take(file: u, frames: 132_300, rate: 44_100, hostTime: t, dropped: 0), pad: 2, on: kit, from: t + UInt64(from * Double(tick)), to: t + UInt64(to * Double(tick))); done.fulfill() }; wait(for: [done], timeout: 10); XCTAssertFalse(FileManager.default.fileExists(atPath: u.path)) }
            try take(0.5, 1.2, 2.4); let p = here()[2]; XCTAssertEqual(p.name, "Sample 1"); XCTAssertEqual(Double(p.end - p.start), 24_000, accuracy: 3_000); let src = try XCTUnwrap(s.engine.source(p.file!)); XCTAssertEqual(Double(src.frames), 1.25 * 48_000, accuracy: 200)
            XCTAssertEqual(Double(p.start), 0.33 * 48_000, accuracy: 400, "the silence before it is skipped, not the start of the sound"); XCTAssertGreaterThan(src.peak(p.start, p.start + 700), 0.2)
            try take(0, 1.2, 2.4); XCTAssertEqual(here()[2], p, "silence never replaces a sound"); XCTAssertNotNil(s.notice); s.notice = nil; try take(0.5, 1.6, 1.61); XCTAssertNil(s.notice, "nothing is too short"); XCTAssertEqual(here()[2].name, "Sample 2"); XCTAssertLessThan(here()[2].end - here()[2].start, 3_000)
            try take(0.5, 90, 95); XCTAssertNil(s.notice); XCTAssertEqual(here()[2].name, "Sample 3", "if the times make no sense, all that was heard is kept"); XCTAssertEqual(Double(here()[2].end - here()[2].start), 24_000, accuracy: 3_000)
            s.editPad("Tune") { $0.tune = -5 }; try take(0.5, 1.2, 2.4); XCTAssertEqual(here()[2].name, "Sample 4"); XCTAssertEqual(here()[2].tune, -5)
        }
    }
    func testSamplePacks() {
        desk { d, s in
            XCTAssertEqual(Studio.packs.count, 11); let drums = s.project.tracks[0].id, clips = s.project.tracks[0].clips, count = s.project.tracks.count
            @MainActor func pick(_ n: Int) { let q = Studio.packs[n]; s.choose(q); for _ in 0..<200 where s.track?.instrument?.name != q.name { d.settle(0.02) }; XCTAssertNil(s.notice) }
            @MainActor func heard() -> Float { s.seek(0); s.engine.prefetch(); s.engine.play(from: 0); var l = [Float](repeating: 0, count: 48_000), r = l; for k in 0..<93 { l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in ov_render(s.engine.raw, a.baseAddress! + k * 512, b.baseAddress! + k * 512, 512, 0) } } }; s.engine.stop(); return l.peak }
            // A beat keeps its notes and plays with the pack, and packs can be tried one after another.
            s.selectedTrack = drums; s.panel = nil; for n in 0..<11 { pick(n) }; XCTAssertEqual(s.project.tracks.count, count); XCTAssertEqual(s.selectedTrack, drums); XCTAssertEqual(s.project.tracks[0].clips, clips); XCTAssertEqual(s.panel, .pads)
            pick(0); for t in s.project.tracks.dropFirst() { s.edit("x") { $0.withChannel(t.id) { $0.muted = true } } }; s.flush(); XCTAssertGreaterThan(heard(), 0.05); XCTAssertEqual(s.engine.missingFiles, []); d.settle(); d.shot("pack")
            s.edit("x") { $0.withClip(clips[0].id) { $0.editPattern { for i in $0.lanes.indices { let on = $0.lanes[i].pitch == 56 ? 100 : 0; $0.lanes[i].steps = $0.lanes[i].steps.map { _ in on } } } } }; s.flush(); XCTAssertGreaterThan(heard(), 0.05, "a cowbell written for the drum machine"); s.undo(); s.flush()
            XCTAssertEqual(s.pads.filter { $0.choke == 1 }.map(\.name), ["Hat", "Tight Hat", "Open Hat"])
            s.choose(Studio.packs[1]); s.choose(Studio.packs[2]); d.settle(1); XCTAssertEqual(s.track?.instrument?.name, "Boom Bap", "the last one clicked wins"); s.undo(); XCTAssertEqual(s.track?.instrument?.name, "Club House")
            s.choose(Presets.drums[1].instrument); XCTAssertEqual(s.project.tracks.count, count, "back to a built-in kit on the same track"); XCTAssertEqual(s.track?.instrument?.name, "Long Boom Kit")
            // The user's own sounds are never replaced.
            pick(3); s.editPad(pad: 4, "x") { $0.file = "My voice.wav" }; pick(4); XCTAssertEqual(s.project.tracks.count, count + 1); XCTAssertEqual(s.project.channel(drums)!.instrument!.pads![4].file, "My voice.wav"); XCTAssertEqual(s.track?.name, "Studio Drums")
            // Repeat is at hand wherever drums are.
            s.selectedTrack = s.project.tracks.first { $0.instrument?.name == "Trap" }?.id; s.choose(Presets.drums[0].instrument); s.panel = .sound; s.padRepeat = true; d.settle(); d.shot("repeat-sound"); s.open(clips[0].id); d.settle(); d.shot("repeat-steps")
        }
        let small = Desk(size: NSSize(width: 1080, height: 640)); small.studio.open(small.studio.project.tracks[0].clips[0].id); small.shot("repeat-steps-small"); small.studio.selectedTrack = small.studio.project.tracks[0].id; small.studio.panel = .sound; small.settle(); small.shot("repeat-sound-small"); small.close()
    }
    /// One click: 808 drums on the pads, a gliding bass on the keys.
    func testEightOhEightSet() {
        desk { d, s in
            let before = s.project; s.addEights(); for _ in 0..<200 where s.track?.name != "Classic 808" { d.settle(0.02) }
            let kit = s.project.tracks.first { $0.kind == .drums }!; XCTAssertEqual(kit.name, "808 Drums"); XCTAssertEqual(s.project.tracks.count, before.tracks.count + 2); XCTAssertEqual(s.padTrack?.id, kit.id, "the pads play them, though there were drums before"); XCTAssertEqual(s.playedTrack?.name, "Classic 808")
            @MainActor func peak(_ id: UUID?) -> Float { s.engine.prefetch(); s.engine.send(.noteOn(channel: 0, pitch: 36, velocity: 100), to: id!); var l = [Float](repeating: 0, count: 24_000), r = l; for k in 0..<46 { l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in ov_render(s.engine.raw, a.baseAddress! + k * 512, b.baseAddress! + k * 512, 512, 0) } } }; s.engine.send(.noteOff(channel: 0, pitch: 36), to: id!); return l.peak }
            let bass = peak(s.selectedTrack); for _ in 0..<3 { _ = peak(s.selectedTrack) }; let kick = peak(kit.id); XCTAssertGreaterThan(bass, kick * 0.5); XCTAssertLessThan(bass, kick * 2)
            d.settle(); d.shot("eights"); s.panel = .pads; s.selectedTrack = kit.id; d.settle(); s.notice = nil; d.settle(0.3); d.shot("eights-pads"); s.undo(); XCTAssertEqual(s.project.tracks, before.tracks, "one undo takes it all away")
        }
    }
    /// The microphone opens when Record Sample is clicked, so the take begins before any sound has arrived.
    func testSamplingWithAMicrophoneThatJustOpened() throws {
        desk { d, s in
            s.panel = .pads; s.addKit(); let kit = s.selectedTrack!, second = 1 / Studio.hostToSeconds, raw = s.input.openFed(rate: 48_000)
            var ready = false; Task { @MainActor in await s.startSampling(); ready = true }; while !ready { d.settle(0.02) }; XCTAssertEqual(s.sampling, .waiting)
            // Six seconds arrive, with a voice from 1.5 s to 5.2 s. The pad is held from 1.0 s to 5.6 s.
            let t = mach_absolute_time(), at = { (x: Double) in t + UInt64(x * second) }
            for k in 0..<563 { let b = (0..<512).map { i -> Float in let n = k * 512 + i; return n >= 72_000 && n < 249_600 ? sinf(Float(n % 4_800) * 0.0576) * 0.4 : 0 }; ov_input_feed(raw, b, b, 512, at(Double(k * 512) / 48_000)); if k % 60 == 0 { d.settle(0.03) } }
            s.midi.receive(.noteOn(channel: 9, pitch: 36, velocity: 90), at: at(1)); d.settle(0.05); s.midi.receive(.noteOff(channel: 9, pitch: 36), at: at(5.6)); d.settle(0.2); for _ in 0..<100 where s.isSaving { d.settle(0.05) }
            let p = s.project.channel(kit)!.instrument!.pads![0]; XCTAssertNil(s.notice, s.notice?.text ?? ""); XCTAssertEqual(p.name, "Sample 1"); XCTAssertEqual(Double(p.end - p.start) / 48_000, 3.7, accuracy: 0.1); s.input.close()
        }
    }
    func testMasterPanel() throws {
        desk { d, s in
            d.key("l"); XCTAssertEqual(s.panel, .master); d.shot("master"); s.useChain(.punchy); d.settle(); d.shot("master-chain"); s.undo()
            s.edit("x") { $0.tracks[1].instrument = Presets.synths[0].instrument }; s.flush(); d.settle()
            s.matchLoudness(to: -14); XCTAssertNotNil(s.mastering); d.settle(0.1); d.shot("master-measuring"); for _ in 0..<600 where s.mastering != nil { d.settle(0.05) }
            XCTAssertNil(s.mastering); XCTAssertEqual(s.project.master.effects.map(\.kind), [.maximizer], "takes the limiter's place"); XCTAssertEqual(s.loudness.integrated!, -14, accuracy: 0.15); d.shot("master-matched")
            s.matchLoudness(to: -9); s.mastering?.cancel(); let was = s.project.master; for _ in 0..<200 where s.mastering != nil { d.settle(0.05) }; XCTAssertEqual(s.project.master, was, "cancelling changes nothing"); s.undo(); XCTAssertEqual(s.project.master.effects.map(\.kind), [.limiter])
        }
    }
    func testPadsSelectTracks() throws {
        desk { d, s in
            let ids = s.project.tracks.map(\.id), before = s.project
            s.midi.receive(.program(channel: 0, number: 2)); d.settle(); XCTAssertEqual(s.selectedTrack, ids[2])
            s.midi.receive(.program(channel: 9, number: 0)); d.settle(); XCTAssertEqual(s.selectedTrack, ids[0])
            s.midi.receive(.program(channel: 0, number: 15)); d.settle(); XCTAssertEqual(s.selectedTrack, ids[0], "a pad without a track changes nothing")
            XCTAssertNotNil(s.notice); XCTAssertEqual(s.project, before)
            s.midi.receive(.program(channel: 0, number: 1)); d.settle(); XCTAssertEqual(s.selectedTrack, ids[1]); XCTAssertNil(s.notice)
            d.shot("track-numbers")
            for _ in 0..<13 { s.addTrack(.instrument) }; d.settle()
            let scroll = d.find(TracksView.self).enclosingScrollView!
            s.midi.receive(.program(channel: 0, number: 0)); d.settle(); let top = scroll.contentView.bounds.minY
            s.midi.receive(.program(channel: 0, number: 15)); d.settle(); XCTAssertEqual(s.selectedTrack, s.project.tracks[15].id)
            let end = Date().addingTimeInterval(8); while abs(scroll.contentView.bounds.minY - top) <= 200, Date() < end { d.settle(0.05) }     // it scrolls smoothly, which takes longer on a busy Mac
            XCTAssertGreaterThan(abs(scroll.contentView.bounds.minY - top), 200, "the chosen track scrolls into view"); d.shot("track-16")
        }
    }
    func testSaveReopenAndCrashRecovery() throws {
        desk { d, s in
            let u = d.root.appendingPathComponent("Song.faderwood"), before = s.project
            XCTAssertTrue(s.save(to: u)); XCTAssertEqual(s.file.url, u); XCTAssertFalse(s.isDirty)
            s.edit("Tempo") { $0.setTempo(97) }; d.settle(1.9)                        // autosaves, then "crashes"
            let again = Studio(root: d.root, live: false); XCTAssertTrue(again.openProject(u)); XCTAssertEqual(again.project.tempo, 97); XCTAssertTrue(again.isDirty)
            XCTAssertEqual(again.project.tracks.count, before.tracks.count); XCTAssertTrue(again.engine.missingFiles.isEmpty, "audio travelled with the project"); again.engine.shutDown()
        }
    }

    /// A take whose capture began before the count-in ended must land so that what was played on beat 1 is on beat 1.
    func testTakeLandsWhereItWasPlayed() throws {
        try desk { d, s in
            let id = s.project.tracks[2].id, bar = s.project.ticksPerBar; s.edit("Empty") { $0.withChannel(id) { $0.clips = [] } }
            @MainActor func record(_ clicks: [Int], frames: Int, clock: RecordClock, began: Int64, until: Int64) throws -> [Track] {
                try s.file.create(); let u = s.file.audio.appendingPathComponent("t.recording.wav"), w = try WavWriter(u, rate: sampleRate, channels: 1)
                var x = [Float](repeating: 0, count: frames); for c in clicks { x[c] = 0.9 }
                try x.withUnsafeBufferPointer { try w.write($0) }; try w.close()
                s.finish(AudioInput.Take(file: u, frames: frames, rate: sampleRate, hostTime: 0, dropped: 0), began: began, until: until, clock: clock, on: [id]); for _ in 0..<40 where s.isSaving { d.settle(0.05) }
                return s.project.tracks.filter { $0.kind == .audio }
            }
            // Recording starts at bar 3. Capture opened 5,000 samples into the count-in's last stretch; the hit came exactly on bar 4.
            let second = Int64(sampleRate), start = s.project.samples(bar * 2), oneBar = s.project.samples(bar)
            var t = try record([5_000 + Int(oneBar)], frames: Int(second) * 6, clock: RecordClock(start: start, cycle: nil), began: -5_000, until: second * 5)
            XCTAssertEqual(t.count, 1); let c = t[0].clips[0]; XCTAssertEqual(c.start, bar * 2); if case .audio(let a) = c.content { XCTAssertEqual(a.offset, 5_000) }
            XCTAssertEqual(s.project.samples(c.length), second * 5, accuracy: 30)
            let out = d.root.appendingPathComponent("mix.wav"); s.edit("Solo") { $0.withChannel(id) { $0.soloed = true } }; s.flush()
            let e = expectation(description: "export"); Task { @MainActor in try await s.engine.export(s.project, from: 0, to: bar * 6, format: .wav24, url: out) { _ in }; e.fulfill() }; wait(for: [e], timeout: 20)
            let flat = d.root.appendingPathComponent("flat.wav"); _ = try AudioFiles.convert(out, to: flat); let mix = try AudioSource(flat); let p = mix.peaks(), hit = p.firstIndex(of: p.max()!)! * 256; XCTAssertEqual(Double(hit), Double(s.project.samples(bar * 3)), accuracy: 256, "the hit plays back on bar 4")
            // Three passes round a one-bar cycle: they are kept as takes of one clip, and the last is heard.
            s.undo(); s.undo(); t = try record([], frames: Int(oneBar) * 3, clock: RecordClock(start: 0, cycle: (0, oneBar)), began: 0, until: oneBar * 3)
            XCTAssertEqual(t.count, 1); XCTAssertEqual(t[0].clips.count, 1); XCTAssertEqual(t[0].clips[0].start, 0); if case .audio(let a) = t[0].clips[0].content { XCTAssertEqual(a.takes.count, 3); XCTAssertEqual(a.parts.map(\.take), [a.takes[2].id]) }
        }
    }
}

/// Uses the Mac's real sound output, with the master channel muted, and a virtual controller.
@MainActor final class LiveTests: XCTestCase {
    func testRecordingFromAControllerAgainstTheRealClock() async throws {
        Preferences.store = UserDefaults(suiteName: "org.faderwood.tests.\(UUID().uuidString)")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("faderwood-live-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: root) }
        let port = "Fake keys \(UUID().uuidString)", s = Studio(root: root, live: true); s.midi.only = port; s.newProject(); defer { s.engine.shutDown() }
        try XCTSkipIf(s.engine.outputError != nil, "no sound output on this Mac")
        s.edit("Quiet") { p in p.master.muted = true; p.countInBars = 0; p.setTempo(240); p.tracks[1].instrument = Presets.synths[0].instrument }
        s.selectedTrack = s.project.tracks[1].id; s.flush()
        var client = MIDIClientRef(), source = MIDIEndpointRef(); MIDIClientCreateWithBlock("live" as CFString, &client, nil); MIDISourceCreate(client, port as CFString, &source); defer { MIDIClientDispose(client) }
        func send(_ b: [UInt8]) { var l = MIDIPacketList(); let k = MIDIPacketListInit(&l); _ = MIDIPacketListAdd(&l, 1024, k, mach_absolute_time(), b.count, b); MIDIReceived(source, &l) }
        func wait(_ t: Double) async throws { try await Task.sleep(nanoseconds: UInt64(t * 1e9)) }
        try await until("the controller, found without setup") { s.controllers == [port] }; try await wait(0.5)
        await s.startRecording(); XCTAssertTrue(s.isRecording); let t0 = mach_absolute_time()
        try await wait(0.5); let on = Double(mach_absolute_time() - t0) * Studio.hostToSeconds; send([0x90, 64, 90]); try await wait(0.5); let off = Double(mach_absolute_time() - t0) * Studio.hostToSeconds; send([0x80, 64, 0]); try await wait(0.3); let slot = s.engine.slot(s.project.tracks[1].id); try await until("the note", within: 2) { s.midi.recorded(slot)?.takes.isEmpty == false }
        XCTAssertGreaterThan(s.live.tick, 3_000, "the playhead moves"); s.stopRecording()
        let clip = try XCTUnwrap(s.project.tracks[1].clips.first), n = try XCTUnwrap(clip.soundingNotes.first)
        let at = Double(s.project.samples(clip.start + n.start)) / sampleRate, held = Double(s.project.samples(n.length)) / sampleRate
        print("LOAD placed \(Int((at - on) * 1000)) ms from the key press, held \(Int(held * 1000)) ms, output delay \(s.engine.listeningLatency)")
        // Headphones pulled out while playing: stop where we are, and say so.
        s.seek(1_920); s.play(); try await wait(0.3); NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: s.engine.output); try await wait(0.4)
        XCTAssertFalse(s.isPlaying); XCTAssertNotNil(s.notice); let here = s.live.tick; XCTAssertGreaterThan(here, 1_920); s.play(); try await wait(0.3); XCTAssertGreaterThan(s.live.tick, here, "plays on from the same place"); s.stop()
        // Players follow what they hear, so a take moves earlier by the output's delay (over 100 ms on Bluetooth speakers).
        XCTAssertEqual(at, on - s.engine.listeningLatency, accuracy: 0.08); XCTAssertEqual(held, off - on, accuracy: 0.01); XCTAssertEqual(n.pitch, 64); XCTAssertEqual(n.velocity, 90)
    }
}
