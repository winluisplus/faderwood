import XCTest
import SwiftUI
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class SoundTests: XCTestCase {
    private func play(_ i: Instrument, _ keys: [Int], _ frames: Int, off: Int? = nil) -> (l: [Float], r: [Float]) {
        let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.instrument, instrument: i); rig.engine.update(p)
        for k in keys { rig.engine.send(.noteOn(channel: 0, pitch: k, velocity: 100), to: id) }
        let a = rig.render(off ?? frames); guard let off else { return (a.l, a.r) }
        for k in keys { rig.engine.send(.noteOff(channel: 0, pitch: k), to: id) }; let b = rig.render(frames - off); return (a.l + b.l, a.r + b.r)
    }
    /// How far the repeat of the wave is from where it should be, in cents.
    private func cents(_ x: ArraySlice<Float>, _ hz: Double) -> Double {
        let y = Array(x), lag = 48_000 / hz * 4, lo = Int(lag * 0.955), hi = Int(lag * 1.045), n = y.count - hi; var best: Float = -.infinity, at = lo, all: [Float] = []
        for d in lo...hi { var s: Float = 0; for i in stride(from: 0, to: n, by: 2) { s += y[i] * y[i + d] }; all.append(s); if s > best { best = s; at = d } }
        var place = Double(at); let k = at - lo; if k > 0, k < all.count - 1 { let a = Double(all[k - 1]), b = Double(all[k]), c = Double(all[k + 1]); if a + c - 2 * b != 0 { place += 0.5 * (a - c) / (a - 2 * b + c) } }
        return 1200 * log2(lag / place)
    }
    private func loudness(_ o: (l: [Float], r: [Float])) -> Double {
        var best = 0.0, sum = 0.0, z = 0.0, y: [Double] = []; let a = exp(-2 * Double.pi * 110 / 48_000)
        for i in o.l.indices { let x = Double(o.l[i] + o.r[i]) / 2; z = a * z + (1 - a) * x; let h = x - 0.75 * z; y.append(h * h); sum += h * h; if i >= 9_600 { sum -= y[i - 9_600]; best = max(best, sum) } }
        return 10 * log10(best / 9_600 + 1e-12)
    }
    private func check(_ sounds: ArraySlice<Preset>) {
        for q in sounds {
            let bass = ["Bass", "808"].contains(q.category), lead = q.category == "Lead", effect = q.category == "Effects", o = play(q.instrument, bass ? [36] : lead ? [72] : [60, 64, 67], 144_000, off: 96_000), loud = loudness(o), peak = max(o.l.peak, o.r.peak)
            XCTAssertTrue(o.l.allSatisfy(\.isFinite), q.id); XCTAssertLessThan(peak, 0.95, q.id); XCTAssertGreaterThan(loud, effect ? -30 : -27, q.id); XCTAssertLessThan(loud, -14, q.id)
            let still = q.instrument.values[13] < 1 ? Array(o.l[134_400...]).peak : 0; XCTAssertLessThan(still, 0.05, "\(q.id) stops after the key is let go")
            if effect || q.category == "Bells and mallets" || q.instrument.name == "Donk Bass" { continue }     // these aren't meant to repeat exactly
            // Detuned copies beat against each other, so those are judged over several moments and notes.
            let thick = q.instrument.values[29] > 0; var off: [Double] = []
            for k in thick ? [45, 52, 57, 62] : [57] { let both = play(q.instrument, [k], thick ? 96_000 : 48_000), one = zip(both.l, both.r).map { $0 + $1 }; for a in stride(from: 12_000, to: one.count - 23_999, by: 24_000) { off.append(cents(one[a..<(a + 24_000)], 440 * pow(2, Double(k - 69) / 12))); if !thick { break } } }
            let mean = off.reduce(0, +) / Double(off.count); XCTAssertEqual(mean, 0, accuracy: thick ? 8 : 20, "\(q.id) is in tune")
        }
    }
    func testNewSoundsFirstPart() { check(SynthCatalog.all[..<50]) }
    func testNewSoundsSecondPart() { check(SynthCatalog.all[50...]) }
    /// An 808 slides only while two keys overlap, and a key struck after the last one has died away sounds again.
    func testEightsGlide() throws {
        let slow = Instrument(.synth, name: "s", overrides: SynthCatalog.all.first { $0.instrument.name == "Clean 808" }!.instrument.params.enumerated().reduce(into: [:]) { o, p in o[p.element.name] = SynthCatalog.all.first { $0.instrument.name == "Clean 808" }!.instrument.values[p.offset] }.merging(["Glide": 0.4, "Sustain": 1, "Pitch env": 0]) { $1 })
        func second(_ i: Instrument, overlap: Bool, wait: Int = 24_000) -> [Float] {
            let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.instrument, instrument: i); rig.engine.update(p); func send(_ m: MidiMessage) { rig.engine.send(m, to: id) }
            send(.noteOn(channel: 0, pitch: 36, velocity: 100)); _ = rig.render(wait); if !overlap { send(.noteOff(channel: 0, pitch: 36)) }; send(.noteOn(channel: 0, pitch: 48, velocity: 100)); if overlap { send(.noteOff(channel: 0, pitch: 36)) }; return rig.render(72_000).l
        }
        let low = 65.41, high = 130.81, slide = second(slow, overlap: true), jump = second(slow, overlap: false)
        XCTAssertLessThan(Array(slide[0..<4_800]).pitch, high * 0.8); XCTAssertGreaterThan(Array(slide[0..<4_800]).pitch, low * 0.95); XCTAssertEqual(Array(slide[60_000...]).pitch, high, accuracy: 1.5); XCTAssertEqual(Array(jump[0..<9_600]).pitch, high, accuracy: 2.5, "no slide without overlap")
        var always = slow; always.values[36] = 0; XCTAssertLessThan(Array(second(always, overlap: false)[0..<4_800]).pitch, high * 0.8, "older sounds still slide every time")
        let short = SynthCatalog.all.first { $0.instrument.name == "Short 808" }!.instrument, first = second(short, overlap: false, wait: 1_000), late = second(short, overlap: true, wait: 96_000); XCTAssertGreaterThan(late.peak, first.peak * 0.7, "the first key was held until it had died away")
        for i in [slow, short] { let o = second(i, overlap: true); XCTAssertLessThan(zip(o, o.dropFirst()).map { abs($1 - $0) }.max()!, 0.03, "no click") }
        var p = Rig.dry(); let t = p.addTrack(.instrument, instrument: short); XCTAssertEqual(p.neededFormat, 8); XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)), p); p.withChannel(t) { $0.instrument!.values[36] = 0 }; XCTAssertEqual(p.neededFormat, 7)
    }
    func testNamesAndNumbers() {
        XCTAssertGreaterThanOrEqual(SynthCatalog.all.count, 95); let own = Presets.synths + Presets.system + Presets.drums; XCTAssertEqual(Set(own.map(\.instrument.name)).count, own.count, "no two share a name")
        for q in SynthCatalog.all { for (v, p) in zip(q.instrument.values, q.instrument.params) { XCTAssertTrue(p.range.contains(v), "\(q.id) \(p.name) \(v)") } }
        let all = RemoteInstrument.catalog; XCTAssertGreaterThanOrEqual(all.count, 100); XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        for r in all { XCTAssertTrue(r.path.hasSuffix(".sfz")); XCTAssertEqual(r.library.revision.count, 40); XCTAssertTrue((1...760).contains(r.megabytes)); XCTAssertTrue(r.library.licence.hasPrefix("CC0") || r.library.licence.hasPrefix("CC BY ") || r.library.licence.hasPrefix("Unlicense"), r.name); XCTAssertFalse(r.library.credit.isEmpty) }
        XCTAssertEqual(Set(RemoteInstrument.libraries.map(\.id)).count, RemoteInstrument.libraries.count)
        let names = Set(all.map(\.name)); for q in Presets.synths { XCTAssertFalse(names.contains(q.instrument.name), q.id) }
    }
    /// Every sound of the bank macOS brings, with its variations and drum kits.
    private func bank(_ part: Int) {
        let list = Presets.system.enumerated().filter { $0.offset % 2 == part }.map(\.element); var heard: [String: Float] = [:]
        for q in list {
            let kit = q.category == "Drum kits", rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.instrument, instrument: q.instrument); rig.engine.update(p); XCTAssertEqual(rig.engine.failures, [:], q.id)
            for k in kit ? [36, 38, 42, 49] : [48, 60, 72] { rig.engine.send(.noteOn(channel: 0, pitch: k, velocity: 110), to: id) }
            let o = rig.render(72_000).l; XCTAssertGreaterThan(o.peak, 0.004, q.id); heard[q.id] = o.rms; rig.engine.shutDown()
        }
        XCTAssertGreaterThan(Set(heard.values).count, list.count - 3, "they are different sounds")
    }
    func testMacBankOddHalf() { bank(1) }
    func testMacBankEvenHalf() { bank(0) }

    func testNewControls() throws {
        func synth(_ o: [String: Double]) -> Instrument { Instrument(.synth, name: "s", overrides: ["Osc 2 mix": 0, "Detune": 0, "Cutoff": 18000, "Filter env": 0, "Sustain": 1].merging(o) { $1 }) }
        func high(_ x: [Float]) -> Float { var y = x; for _ in 0..<3 { y = zip(y, y.dropFirst()).map { $1 - $0 } }; return y.rms }      // what is left far above the cutoff
        let plain = play(synth(["Cutoff": 900]), [57], 24_000), steep = play(synth(["Cutoff": 900, "Slope": 1]), [57], 24_000); XCTAssertLessThan(high(steep.l), high(plain.l) * 0.3)
        let sub = play(synth(["Wave 1": 3]), [33], 24_000), cut = play(synth(["Wave 1": 3, "Low cut": 400]), [33], 24_000); XCTAssertLessThan(Array(cut.l[9_600...]).rms, Array(sub.l[9_600...]).rms * 0.05)
        for q in [["Unison": 1, "Detune": 12], ["Chorus": 1]] as [[String: Double]] { let o = play(synth(q.merging(["Width": 0.8]) { $1 }), [57], 24_000); XCTAssertGreaterThan(zip(o.l, o.r).map { $0 - $1 }.rms, 0.01, "\(q) is wide"); XCTAssertEqual(cents(o.l[4_800...], 220), 0, accuracy: 12) }
        let shake = play(synth(["Tremolo": 1, "LFO rate": 4]), [57], 48_000).l; var parts: [Float] = []; for i in stride(from: 9_600, to: 45_600, by: 1_200) { parts.append(Array(shake[i..<(i + 1_200)]).rms) }; XCTAssertLessThan(parts.min()!, parts.max()! * 0.2)
        let thin = play(synth(["Wave 1": 1, "Pulse width": 0.1]), [57], 24_000).l; XCTAssertEqual(thin[4_800...].reduce(0, +) / 19_200, 0, accuracy: 0.004, "no offset")
        // Songs from before these controls existed open and sound the same; new ones ask for a new version.
        var p = Rig.dry(); let t = p.addTrack(.instrument, instrument: Presets.synths[3].instrument); XCTAssertEqual(p.neededFormat, 1)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Presets.synths[3].instrument)) as! [String: Any]; old["values"] = Array((old["values"] as! [Double]).prefix(27)); XCTAssertEqual(try JSONDecoder().decode(Instrument.self, from: JSONSerialization.data(withJSONObject: old)), Presets.synths[3].instrument)
        for i in [SynthCatalog.all.first { $0.instrument.name == "Dusty Tines" }!.instrument, Presets.system.first { $0.instrument.name == "Classic Acid Bass" }!.instrument] { p.withChannel(t) { $0.instrument = i }; XCTAssertEqual(p.neededFormat, 7); XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)), p) }
    }
    /// Saves one panel by itself, when pictures are asked for.
    private func picture(_ name: String, _ view: some View, _ width: CGFloat, _ height: CGFloat) {
        guard let dir = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] else { return }
        let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: .darkAqua); defer { w.close() }
        let v = NSHostingView(rootView: view.background(Theme.panel.ui).preferredColorScheme(.dark)); w.contentView = v; w.orderFront(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
    func testChoosingInTheApp() async throws {
        let d = Desk(); defer { d.close() }; let s = d.studio; try await until("the demo clip") { !s.project.tracks[2].clips.isEmpty }; s.selectedTrack = s.project.tracks[1].id; d.settle(); d.shot("library")
        s.choose(SynthCatalog.all.first { $0.instrument.name == "Super Saw" }!.instrument); s.panel = .sound; d.settle(); XCTAssertEqual(s.track?.instrument?.name, "Super Saw"); d.shot("library-synth")
        picture("sound", SoundPanel().environmentObject(s), 1200, 400)
        s.choose(Presets.system.first { $0.instrument.name == "Classic Acid Bass" }!.instrument); d.settle(); XCTAssertEqual(s.engine.failures, [:])
        for (name, search) in [("library-roland", "roland"), ("library-search", "strings")] { picture(name, LibraryPanel(search: search).environmentObject(s), 224, 900) }
        d.window.setContentSize(NSSize(width: 1100, height: 700)); d.settle(); d.shot("library-small")
    }
}
