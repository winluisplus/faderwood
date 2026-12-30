import SwiftUI
import XCTest
import FaderwoodAudio
@testable import FaderwoodCore
@testable import Faderwood

final class ControllerTests: XCTestCase {
    private func found(_ n: String, _ maker: String = "") -> String? { ControllerModel.find(name: n, manufacturer: maker)?.title }

    func testKnowsControllersByName() {
        XCTAssertEqual(found("MPK mini 3", "AKAI"), "Akai MPK mini 3")
        XCTAssertEqual(found("MPK Mini Mk II"), "Akai MPK mini"); XCTAssertEqual(found("MPK mini Plus"), "Akai MPK mini Plus"); XCTAssertEqual(found("MPK mini IV"), "Akai MPK mini IV")
        XCTAssertEqual(found("Launchkey MK4 49"), "Novation Launchkey 49 MK4"); XCTAssertEqual(found("Launchkey MK3 61"), "Novation Launchkey 61 MK3"); XCTAssertEqual(found("Launchkey Mini MK3"), "Novation Launchkey Mini 25")
        XCTAssertEqual(found("Minilab3"), "Arturia MiniLab 3"); XCTAssertEqual(found("Arturia MiniLab mkII"), "Arturia MiniLab mkII"); XCTAssertEqual(found("KL Essential 61 mk3"), "Arturia KeyLab Essential 61 mk3"); XCTAssertEqual(found("KeyLab mkII 88"), "Arturia KeyLab 88 mkII")
        XCTAssertEqual(found("A-88MKII"), "Roland A-88MKII"); XCTAssertEqual(found("A-49", "Roland"), "Roland A-49"); XCTAssertEqual(found("KOMPLETE KONTROL A49 MIDI"), "Native Instruments Komplete Kontrol A49")
        XCTAssertEqual(found("nanoKONTROL2"), "Korg nanoKONTROL2"); XCTAssertEqual(found("Oxygen Pro 49"), "M-Audio Oxygen Pro 49"); XCTAssertEqual(found("Oxygen 49 MKV"), "M-Audio Oxygen 49"); XCTAssertEqual(found("Impact LX61+"), "Nektar Impact LX61+")
        XCTAssertNil(found("Scarlett 2i2 USB", "Focusrite")); XCTAssertNil(found("USB Base49 Interface")); XCTAssertNil(found("IAC Driver", "Apple Inc."))
    }
    /// No two controls share a place, and nothing hangs over the edge.
    func testEveryDrawingFits() {
        XCTAssertEqual(Set(ControllerModel.all.map(\.id)).count, ControllerModel.all.count)
        for m in ControllerModel.all + [.other(brand: nil, name: "Thing")] {
            let l = m.layout, body = CGRect(origin: .zero, size: l.size).insetBy(dx: -1e-6, dy: -1e-6), keys = l.parts.filter { [.whiteKey, .blackKey].contains($0.kind) }, rest = l.parts.filter { ![.whiteKey, .blackKey].contains($0.kind) }
            XCTAssertEqual(keys.count, m.keys, m.title)
            for p in l.parts { XCTAssertTrue(body.contains(p.frame), "\(m.title) \(p.kind) \(p.index)"); XCTAssertGreaterThan(min(p.frame.width, p.frame.height), 0.008, "\(m.title) \(p.kind)") }
            for (i, a) in rest.enumerated() { for b in rest[(i + 1)...] { let x = a.frame.intersection(b.frame); XCTAssertFalse(!x.isNull && x.width > 0.002 && x.height > 0.002, "\(m.title): \(a.kind) \(a.index) and \(b.kind) \(b.index)") } }
            if let b = l.bounds([.whiteKey, .blackKey]) { for p in rest { let x = p.frame.intersection(b); XCTAssertFalse(!x.isNull && x.width > 0.002 && x.height > 0.002, "\(m.title): \(p.kind) over the keys") } }
            XCTAssertEqual(Set(m.knobTargets).count, m.knobTargets.count, m.title); XCTAssertTrue(Set(m.knobTargets).isDisjoint(with: m.faderTargets), m.title)
            if !m.factoryKnobs.isEmpty { XCTAssertGreaterThanOrEqual(m.factoryKnobs.count, m.knobTargets.count, m.title) }
            if m.padOrder != nil { let n = l.count(.pad); XCTAssertEqual(Set((36..<36 + n).compactMap { m.pad(for: $0) }), Set(0..<n), m.title) }
        }
    }
    func testFindsTheKeyAndPad() {
        let m = ControllerModel.find(name: "MPK mini 3")!
        XCTAssertEqual(m.pad(for: 36), 4); XCTAssertEqual(m.pad(for: 40), 0); XCTAssertEqual(m.pad(for: 44), 4)      // pad 1 is bottom left; bank B is the same pads
        XCTAssertEqual(m.key(for: 48), 0); XCTAssertEqual(m.key(for: 36), 0); XCTAssertEqual(m.key(for: 84), 24)
        let l = ControllerModel.find(name: "Launchkey MK4 37")!; XCTAssertEqual(l.pad(for: 36), 8); XCTAssertEqual(l.pad(for: 40), 0); XCTAssertEqual(l.pad(for: 48), 4); XCTAssertEqual(l.pad(for: 47), 15)
    }

    @MainActor private func turn(_ s: ControllerSetup, _ n: Int, _ v: [Int] = [10, 11, 12, 13]) { for x in v { s.receive(.control(channel: 0, number: n, value: x)) } }

    @MainActor func testSetsUpAnMPK() {
        let d = Desk(); defer { d.close() }; let s = d.studio, gear = Gear(name: "MPK mini 3", manufacturer: "AKAI", model: "MPK mini 3")
        s.plugged([gear]); XCTAssertEqual(s.settingUp, gear); d.settle(1.2)
        let u = ControllerSetup(s, gear); u.open()
        XCTAssertEqual(u.steps, [.hello, .keys, .bend, .pads, .knobs, .buttons, .done]); u.move(1); u.receive(.noteOn(channel: 0, pitch: 48, velocity: 90)); XCTAssertEqual(u.lit, [.init(kind: .whiteKey, index: 0)]); u.receive(.noteOff(channel: 0, pitch: 48)); XCTAssertTrue(u.lit.isEmpty)
        u.move(1); u.receive(.bend(channel: 0, lsb: 127, msb: 127)); XCTAssertEqual(u.bent!, 1, accuracy: 0.001); u.receive(.bend(channel: 0, lsb: 0, msb: 0)); XCTAssertEqual(u.bent, -1); u.receive(.bend(channel: 0, lsb: 0, msb: 64)); XCTAssertEqual(u.bent, 0); u.receive(.control(channel: 0, number: 1, value: 127)); XCTAssertEqual(u.wheel, 1)
        u.move(1); XCTAssertNil(u.bent); u.receive(.noteOn(channel: 9, pitch: 36, velocity: 90)); XCTAssertEqual(u.lit, [.init(kind: .pad, index: 4)])
        u.move(1); XCTAssertEqual(u.asked?.index, 0)
        turn(u, 20, [127, 0, 127, 0]); XCTAssertEqual(u.found[.knobs] ?? [], [])                                     // a button
        turn(u, 1); XCTAssertEqual(u.found[.knobs] ?? [], [])                                                         // the joystick
        turn(u, 70); XCTAssertEqual(u.found[.knobs]?.map(\.number), Array(70...77)); XCTAssertNil(u.asked)            // the maker’s own numbers fill in the rest
        let before = s.project; s.midi.receive(.control(channel: 0, number: 70, value: 3)); d.settle(); XCTAssertEqual(s.project, before)      // nothing in the song moves meanwhile
        u.startOver(); for n in 30..<38 { turn(u, n) }; XCTAssertEqual(u.found[.knobs]?.map(\.number), Array(30..<38))
        u.move(1); u.close(); XCTAssertEqual(s.preferences.controls[ControlID(channel: 0, number: 30)], .selected(.volume)); XCTAssertEqual(s.preferences.controls[ControlID(channel: 0, number: 37)], .macro(3))
        s.settingUp = nil; s.plugged([]); s.plugged([gear]); XCTAssertNil(s.settingUp)                                 // it asks once
        XCTAssertEqual(ControllerSetup(s, gear).found[.knobs]?.first?.number, 30)                                       // and remembers
    }
    /// The drawing plays itself with controls it really has, until somebody plays.
    @MainActor func testEveryModelShowsItself() {
        let d = Desk(demo: false); defer { d.close() }
        for m in ControllerModel.all {
            let u = ControllerSetup(d.studio, Gear(name: m.name, manufacturer: m.brand)); u.choose(m); let has = Set(m.layout.parts.map { ControllerDrawing.Spot(kind: $0.kind, index: $0.index) })
            for s in u.steps {
                XCTAssertEqual(u.step, s, m.title); if ![.hello, .done].contains(s) { XCTAssertNotNil(m.layout.bounds(u.focus), "\(m.title) \(s)") }
                var moved = false
                for t in stride(from: 0.0, to: 5, by: 0.1) { let x = u.demo(at: t); moved = moved || !x.lit.isEmpty || !x.turned.isEmpty; XCTAssertTrue(has.isSuperset(of: x.lit), "\(m.title) \(s)"); if m.layout.bender != .stick { XCTAssertTrue(has.isSuperset(of: x.turned.keys), "\(m.title) \(s)") }; XCTAssertTrue(x.turned.values.allSatisfy { (0...1).contains($0) }) }
                XCTAssertEqual(moved, ![.buttons, .done].contains(s) && !(s == .pads && m.padOrder == nil) && !(s == .hello && m.keys == 0 && m.layout.count(.pad) == 0), "\(m.title) \(s)")
                u.receive(.noteOn(channel: 0, pitch: 60, velocity: 1)); XCTAssertTrue(u.demo(at: 2).lit.isEmpty); u.move(1)
            }
        }
    }
    @MainActor func testTourComesOnceAndTheControllerWaits() {
        let d = Desk(demo: false); defer { d.close() }; let s = d.studio, g = Gear(name: "MPK mini 3", manufacturer: "AKAI")
        XCTAssertFalse(s.showTour); s.showTour = true; d.settle(0.8); s.plugged([g]); XCTAssertNil(s.settingUp); XCTAssertEqual(s.waiting, g)
        s.showTour = false; d.settle(1.2); XCTAssertEqual(s.preferences.tourSeen, true); XCTAssertEqual(s.settingUp, g); XCTAssertNil(s.waiting); d.settle(0.8); XCTAssertNotNil(d.window.attachedSheet)
        s.settingUp = nil; d.settle(1); s.showTour = true; s.waiting = g; s.plugged([]); s.showTour = false; d.settle(1.2); XCTAssertNil(s.settingUp)      // unplugged meanwhile
    }
    @MainActor func testTwoControllersKeepTheirOwnKnobs() {
        let d = Desk(demo: false); defer { d.close() }; let s = d.studio, mpk = Gear(name: "MPK mini 3", manufacturer: "AKAI"), key = Gear(name: "Launchkey MK4 37", manufacturer: "Focusrite")
        s.preferences.controls = Dictionary(uniqueKeysWithValues: zip((70...77).map { ControlID(channel: 0, number: $0) }, ControllerModel.knobOrder))      // set up by an earlier version
        let a = ControllerSetup(s, mpk); XCTAssertEqual(a.found[.knobs]?.count, 8); a.open(); a.close(); XCTAssertEqual(ControllerSetup(s, mpk).found[.knobs]?.count, 8)
        let b = ControllerSetup(s, key); XCTAssertNil(b.found[.knobs]); b.open(); while b.step != .knobs { b.move(1) }; XCTAssertEqual(b.asked?.index, 0)
        for n in 21...28 { turn(b, n) }; b.move(1); b.close(); d.settle(0.05)
        XCTAssertEqual(s.preferences.controls[ControlID(channel: 0, number: 21)], .selected(.volume)); XCTAssertEqual(s.preferences.controls[ControlID(channel: 0, number: 70)], .selected(.volume))
        XCTAssertEqual(ControllerSetup(s, key).found[.knobs]?.first?.number, 21); XCTAssertEqual(ControllerSetup(s, mpk).found[.knobs]?.first?.number, 70)
    }
    @MainActor func testFadersFollowTheTracks() {
        let d = Desk(); defer { d.close() }; let s = d.studio, gear = Gear(name: "nanoKONTROL2", manufacturer: "KORG INC.")
        let u = ControllerSetup(s, gear); u.open(); XCTAssertEqual(u.steps, [.hello, .knobs, .faders, .done])
        u.move(1); turn(u, 16); XCTAssertTrue(u.isComplete); u.move(1); turn(u, 0); XCTAssertEqual(u.found[.faders]?.map(\.number), Array(0...7)); u.move(1); u.close(); d.settle(0.1)
        s.control(ControlID(channel: 0, number: 1), 64); s.control(ControlID(channel: 0, number: 1), 127); XCTAssertEqual(s.project.tracks[1].volume, 1)
        s.control(ControlID(channel: 0, number: 16), 64); s.control(ControlID(channel: 0, number: 16), 0); XCTAssertEqual(s.project.tracks[0].pan, -1)
        s.control(ControlID(channel: 0, number: 7), 64); s.control(ControlID(channel: 0, number: 7), 0)                 // no eighth track: nothing happens
    }
    @MainActor func testDoesNotInterrupt() {
        let d = Desk(); defer { d.close() }; let s = d.studio
        s.plugged([Gear(name: "IAC Driver", manufacturer: "Apple Inc.", isPhysical: false)]); XCTAssertNil(s.settingUp); XCTAssertNil(s.notice)
        s.plugged([Gear(name: "Scarlett 18i8", manufacturer: "Focusrite")]); XCTAssertNil(s.settingUp); XCTAssertNotNil(s.notice?.action); s.notice?.perform?(); XCTAssertEqual(s.settingUp?.name, "Scarlett 18i8"); s.settingUp = nil
        s.isPlaying = true; s.plugged([Gear(name: "Minilab3", manufacturer: "Arturia")]); XCTAssertNil(s.settingUp); s.isPlaying = false
    }
    @MainActor func testOwnPhoto() throws {
        let d = Desk(demo: false); defer { d.close() }; let g = Gear(name: "MPK mini 3", manufacturer: "AKAI"), f = d.root.appendingPathComponent("p.png"), i = NSImage(size: NSSize(width: 8, height: 8)); i.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 8, height: 8).fill(); i.unlockFocus()
        try NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: f)
        XCTAssertNil(d.studio.photo(of: g)); try d.studio.setPhoto(f, of: g); XCTAssertNotNil(d.studio.photo(of: g))
        try Data("no".utf8).write(to: f); XCTAssertThrowsError(try d.studio.setPhoto(f, of: g)); XCTAssertNotNil(d.studio.photo(of: g)); try d.studio.setPhoto(nil, of: g); XCTAssertNil(d.studio.photo(of: g))
    }
    /// Pictures to look at, only when asked for.
    @MainActor private func save(_ v: some View, _ size: NSSize, _ name: String) {
            guard let dir = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] else { return }
            let h = NSHostingView(rootView: v.preferredColorScheme(.dark)), w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: 0), size: size), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = h; w.orderFront(nil); RunLoop.main.run(until: Date().addingTimeInterval(1.0)); let r = h.bitmapImageRepForCachingDisplay(in: h.bounds)!; h.cacheDisplay(in: h.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")); w.close()
    }
    @MainActor func testTourPictures() {
        guard ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] != nil else { return }
        for p in TourPage.all { save(TourSheet(Studio(root: FileManager.default.temporaryDirectory, live: false), page: p.id), NSSize(width: 900, height: 500), "tour-\(p.id)") }
        for k in TourScene.Kind.allCases { save(HStack { ForEach([0.4, 2, 3.4, 5, 6.6, 9], id: \.self) { t in TourScene(kind: k, at: t).frame(width: 405, height: 375) } }.background(Color(white: 0.2)), NSSize(width: 2480, height: 380), "scene-\(k)") }
    }
    @MainActor func testControllerPictures() {
        guard ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] != nil else { return }
        for b in ControllerModel.brands {
            let l = ControllerModel.all.filter { $0.brand == b }
            save(LazyVGrid(columns: Array(repeating: GridItem(.fixed(390)), count: 4)) { ForEach(l) { m in VStack { ControllerDrawing(m).frame(width: 380, height: 200); Text(m.name) } } }.padding().background(Color(white: 0.27)), NSSize(width: 1640, height: CGFloat((l.count + 3) / 4) * 232 + 30), "all-" + b)
        }
        let d = Desk(); defer { d.close() }
        for (name, knob) in [("MPK mini 3", 70), ("Minilab3", 74), ("Launchkey MK4 49", 21), ("Mystery Keys", 5)] {
            let g = Gear(name: name, manufacturer: name.hasPrefix("Mys") ? "Acme" : ""), u = ControllerSetup(d.studio, g); d.studio.gear = [g]; u.open()
            for s in u.steps {
                if s == .keys { for p in [48, 52, 55] { u.receive(.noteOn(channel: 0, pitch: p, velocity: 90)) } }
                if s == .pads { for p in [36, 42] { u.receive(.noteOn(channel: 9, pitch: p, velocity: 90)) } }
                if s == .knobs { turn(u, knob, [100, 101, 102]) }
                save(ControllerSheet(d.studio, u), NSSize(width: 900, height: 500), "setup-\(name)-\(s)"); u.move(1)
            }
            u.close()
        }
    }
}
