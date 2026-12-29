import AVFoundation
import FaderwoodDSP
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// A plug-in that does nothing but arrive late, and says so. One subtype for each amount.
final class LateUnit: AUAudioUnit {
    static var amounts: [OSType: Int] = [:]
    static let maker: OSType = 0x46647754
    static func plugIn(_ frames: Int, id: OSType) -> Effect {
        amounts[id] = frames
        AUAudioUnit.registerSubclass(LateUnit.self, as: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: id, componentManufacturer: maker, componentFlags: 0, componentFlagsMask: 0), name: "Test: Late \(id)", version: 1)
        var e = Effect(.audioUnit); e.audioUnit = AudioUnitRef(type: kAudioUnitType_Effect, subtype: id, manufacturer: maker, name: "Late"); return e
    }
    private var ins: AUAudioUnitBusArray!, outs: AUAudioUnitBusArray!
    private let line = UnsafeMutablePointer<Float>.allocate(capacity: 2 << 17), at = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    override init(componentDescription d: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: d, options: options)
        let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        ins = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: f)]); outs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: f)])
        line.initialize(repeating: 0, count: 2 << 17); at.initialize(to: 0)
    }
    deinit { line.deallocate(); at.deallocate() }
    override var inputBusses: AUAudioUnitBusArray { ins }
    override var outputBusses: AUAudioUnitBusArray { outs }
    override var latency: TimeInterval { Double(Self.amounts[componentDescription.componentSubType] ?? 0) / 48_000 }
    override func reset() { line.initialize(repeating: 0, count: 2 << 17) }
    override var internalRenderBlock: AUInternalRenderBlock {
        let line = line, at = at, late = Self.amounts[componentDescription.componentSubType] ?? 0, mask = (1 << 17) - 1
        return { flags, time, frames, _, list, _, pull in
            let s = pull!(flags, time, frames, 0, list); guard s == noErr else { return s }
            let b = UnsafeMutableAudioBufferListPointer(list)
            for i in 0..<Int(frames) {
                for c in 0..<2 { let p = b[c].mData!.assumingMemoryBound(to: Float.self), l = line + c << 17; l[at.pointee & mask] = p[i]; p[i] = l[(at.pointee - late) & mask] }
                at.pointee += 1
            }
            return noErr
        }
    }
}

@MainActor final class DelayTests: XCTestCase {
    private func ready(_ rig: Rig, _ p: Project) async throws {
        rig.engine.update(p)
        for t in p.channels { for e in t.effects { while rig.engine.isLoading(e.id) { try await Task.sleep(nanoseconds: 5_000_000) }; XCTAssertNil(rig.engine.failures[e.id]) } }
        rig.engine.update(p); _ = rig.render(512)
    }
    private func clicks(_ x: [Float], _ level: Float = 0.05, apart: Int = 2_000) -> [Int] { var out: [Int] = []; for (i, v) in x.enumerated() where abs(v) > level && (out.last.map { i - $0 > apart } ?? true) { out.append(i) }; return out }
    /// Audio tracks that each hold one short spike on every beat for two bars, panned apart so they can be told from one another.
    private func spikes(_ rig: Rig, pans: [Double]) -> (Project, [UUID]) {
        rig.file("spike.wav", frames: 192_000) { $0 % 24_000 == 0 ? 0.5 : 0 }
        var p = Rig.dry(); let ids = pans.map { pan in let id = p.addTrack(.audio); p.withChannel(id) { $0.pan = pan; $0.clips = [Clip(name: "s", start: 0, length: 7_680, content: .audio(AudioContent(file: "spike.wav")))] }; return id }
        return (p, ids)
    }

    func testTracksStayTogetherWithSlowPlugIns() async throws {
        let rig = Rig(); var (p, ids) = spikes(rig, pans: [-1, 1])
        p.withChannel(ids[0]) { $0.effects = [LateUnit.plugIn(1_000, id: 1), LateUnit.plugIn(37, id: 2)] }
        try await ready(rig, p); XCTAssertEqual(rig.engine.plugInDelay, 1_037)
        rig.engine.play(from: 0); var out = rig.render(100_000, chunk: 441)
        XCTAssertEqual(clicks(out.l), [1_037, 25_037, 49_037, 73_037, 97_037]); XCTAssertEqual(clicks(out.r), clicks(out.l))
        // Switched off, it no longer delays anything.
        p.withChannel(ids[0]) { $0.effects[0].bypassed = true }; rig.engine.stop(); _ = rig.render(4_800); rig.engine.update(p); XCTAssertEqual(rig.engine.plugInDelay, 37)
        _ = rig.render(4_800); rig.engine.play(from: 0); out = rig.render(50_000); XCTAssertEqual(clicks(out.l), [37, 24_037, 48_037]); XCTAssertEqual(clicks(out.r), clicks(out.l))
    }
    func testReverbSendsAndMasterStayInTime() async throws {
        let rig = Rig(); var (p, ids) = spikes(rig, pans: [-1])
        p.withChannel(ids[0]) { $0.sendA = 1; $0.effects = [LateUnit.plugIn(300, id: 3)] }
        p.buses[0].effects = [LateUnit.plugIn(2_000, id: 4)]; p.buses[1].effects = [LateUnit.plugIn(500, id: 5)]; p.master.effects = [LateUnit.plugIn(64, id: 6)]; p.metronome = true
        p.withChannel(ids[0]) { $0.sendB = 1 }
        try await ready(rig, p); XCTAssertEqual(rig.engine.plugInDelay, 2_364)
        rig.engine.play(from: 0); let out = rig.render(60_000)
        // Direct sound and both returns add up on one sample. The click, heard alone on the right after its silent first sample, starts there too.
        for beat in [2_364, 26_364, 50_364] { XCTAssertGreaterThan(out.l[beat], 1.5); XCTAssertLessThan(abs(out.l[beat - 1]), 0.01); XCTAssertLessThan(out.r[(beat - 400)..<beat].map(abs).max()!, 0.01) }
        XCTAssertGreaterThan(out.r[2_364..<2_400].map(abs).max()!, 0.05)
    }
    func testNotesAndCycleStayTogether() async throws {
        let rig = Rig(); var (p, ids) = spikes(rig, pans: [-1]); p.withChannel(ids[0]) { $0.effects = [LateUnit.plugIn(3_000, id: 7)] }
        let d = p.addTrack(.drums, instrument: Instrument(.drums, name: "Kit")); p.withChannel(d) { $0.pan = 1; $0.clips = [Clip(name: "n", start: 0, length: 1_920, content: .midi([0, 960].map { Note(start: $0, length: 100, pitch: 37) }))] }
        p.cycle = Cycle(on: true, start: 0, end: 1_920)
        try await ready(rig, p); rig.engine.play(from: 0); let out = rig.render(150_000)
        let audio = clicks(out.l), notes = clicks(out.r, 0.002, apart: 12_000)
        XCTAssertEqual(audio, (0..<7).map { 3_000 + $0 * 24_000 }.filter { $0 < 150_000 })
        XCTAssertEqual(notes.count, audio.count); for (a, b) in zip(audio, notes) { XCTAssertEqual(a, b, accuracy: 12, "through every pass of the cycle") }
    }
    func testKeysPlayedLiveAreNotHeldBack() async throws {
        let rig = Rig(); var (p, ids) = spikes(rig, pans: [-1]); p.withChannel(ids[0]) { $0.clips = []; $0.effects = [LateUnit.plugIn(9_600, id: 8)] }
        let d = p.addTrack(.drums, instrument: Instrument(.drums, name: "Kit")); try await ready(rig, p)
        for playing in [false, true] {
            if playing { rig.engine.play(from: 0) }; _ = rig.render(24_000)
            rig.engine.send(.noteOn(channel: 9, pitch: 37, velocity: 120), to: d); XCTAssertLessThan(try XCTUnwrap(rig.render(4_800).l.onset(0.002)), 20)
        }
    }
    func testNoNoteHangsWhenTheDelayChanges() async throws {
        let rig = Rig(); var (p, ids) = spikes(rig, pans: [-1]); p.withChannel(ids[0]) { $0.clips = []; $0.effects = [LateUnit.plugIn(6_000, id: 9)] }
        let k = p.addTrack(.instrument, instrument: Instrument(.synth, name: "s", overrides: ["Sustain": 1, "Release": 0.01]))
        p.withChannel(k) { $0.clips = [Clip(name: "n", start: 0, length: 3_840, content: .midi((0..<16).map { Note(start: $0 * 240, length: 200, pitch: 60 + $0) }))] }
        try await ready(rig, p); rig.engine.play(from: 0)
        for i in 0..<20 { p.withChannel(ids[0]) { $0.effects[0].bypassed = i % 2 == 0 }; rig.engine.update(p); _ = rig.render(2_300) }
        rig.engine.stop(); _ = rig.render(48_000); XCTAssertLessThan(rig.render(4_800).l.peak, 0.001)
        // Silencing everything also drops notes still on their way.
        p.withChannel(ids[0]) { $0.effects[0].bypassed = false }; rig.engine.update(p); _ = rig.render(9_600); rig.engine.play(from: 0); _ = rig.render(3_000); rig.engine.stop(); rig.engine.panic(); XCTAssertLessThan(rig.render(12_000).l.peak, 0.001)
    }
    func testAutomationMovesWithTheSound() async throws {
        let rig = Rig(); rig.file("one.wav", frames: 192_000) { _ in 0.25 }
        var p = Rig.dry(); let id = p.addTrack(.audio); p.withChannel(id) { $0.effects = [LateUnit.plugIn(12_000, id: 10)]; $0.clips = [Clip(name: "s", start: 0, length: 7_680, content: .audio(AudioContent(file: "one.wav")))] }
        p.setAutomation(id, .volume) { $0 = [AutomationPoint(tick: 960, value: Track.unity), AutomationPoint(tick: 961, value: 0)] }
        try await ready(rig, p); rig.engine.play(from: 0); let out = rig.render(60_000).l
        XCTAssertEqual(out[35_000], 0.25, accuracy: 0.001); XCTAssertEqual(out[36_300], 0, accuracy: 0.001)
    }
    func testRealPlugInsAreKeptInTime() async throws {
        // Every effect that comes with macOS and reports a delay: a spike through it lines up with one that goes round it.
        let rig = Rig(); var checked = 0
        for u in PlugIns.available(instruments: false) where u.manufacturer == 0x6170_706C {
            var (p, ids) = spikes(rig, pans: [-1, 1]); let e = Effect(audioUnit: u); p.withChannel(ids[0]) { $0.effects = [e] }
            rig.engine.update(p); while rig.engine.isLoading(e.id) { try await Task.sleep(nanoseconds: 5_000_000) }
            guard rig.engine.failures[e.id] == nil, rig.engine.delay(of: e.id) > 0 else { continue }
            rig.engine.update(p); _ = rig.render(24_000); rig.engine.play(from: 0); let out = rig.render(60_000), wait = rig.engine.plugInDelay
            rig.engine.stop(); _ = rig.render(24_000)
            let window = (24_000 + wait - 2_000)..<(24_000 + wait + 2_000), top = window.max { abs(out.l[$0]) < abs(out.l[$1]) }!
            print("LOAD \(u.name): \(wait) samples, loudest \(top - 24_000 - wait) from the beat, level \(out.l[top])"); checked += 1
            XCTAssertEqual(clicks(out.r).prefix(3), [wait, wait + 24_000, wait + 48_000])
        }
        print("LOAD checked \(checked)")
    }
    func testDelayIsShown() async throws {
        let d = Desk(), s = d.studio; defer { d.close() }; let id = s.project.tracks[1].id, e = LateUnit.plugIn(5_760, id: 30)
        s.edit("fx") { $0.withChannel(id) { $0.effects = [e] } }; s.panel = .mixer; s.flush(); while s.engine.isLoading(e.id) { try await Task.sleep(nanoseconds: 5_000_000) }
        d.settle(0.6); XCTAssertEqual(s.engine.plugInDelay, 5_824); XCTAssertEqual(milliseconds(5_824), "121 ms"); d.shot("delay")
    }
    func testExportsStartOnTheBeatAndPlayheadFollowsTheSound() async throws {
        let rig = Rig(); var (p, ids) = spikes(rig, pans: [0]); p.withChannel(ids[0]) { $0.effects = [LateUnit.plugIn(4_321, id: 11)] }; p.master.effects = [Effect(.limiter)]
        try await ready(rig, p); XCTAssertEqual(rig.engine.plugInDelay, 4_385)
        let u = rig.folder.appendingPathComponent("out.wav"); try await rig.engine.export(p, from: 0, to: 3_840, format: .wav16, url: u) { _ in }
        let s = try AudioSource(u), x = (0..<s.frames).map { Float(s.raw.i16![$0 * 2]) / 32_768 }
        XCTAssertEqual(clicks(x).prefix(3), [0, 24_000, 48_000]); XCTAssertGreaterThanOrEqual(s.frames, 72_000)
        rig.engine.shutDown()
        XCTAssertEqual(rig.engine.listeningLatency, 4_385 / 48_000, accuracy: 0.5)     // includes this Mac's own output
        // A plug-in that changes its mind is noticed.
        LateUnit.amounts[11] = 100; rig.engine.checkDelays(); XCTAssertEqual(rig.engine.plugInDelay, 164)
    }
}

@MainActor final class PlayheadTests: XCTestCase {
    /// The playhead shows what is heard, through a slow plug-in and round a cycle.
    func testPlayheadIsWhereTheSoundIs() async throws {
        let rig = Rig(); var p = Rig.dry(); let id = p.addTrack(.audio); p.withChannel(id) { $0.effects = [LateUnit.plugIn(9_600, id: 20)] }; p.cycle = Cycle(on: true, start: 960, end: 1_920)
        rig.engine.update(p); while rig.engine.isLoading(p.tracks[0].effects[0].id) { try await Task.sleep(nanoseconds: 5_000_000) }; rig.engine.update(p)
        func at(_ frames: Int) -> Int64 { _ = rig.render(frames); var l: Float = 0, r: Float = 0; ovRender(rig, &l, &r); return rig.engine.position }
        rig.engine.play(from: 960); XCTAssertEqual(Double(at(4_800)), 24_000, accuracy: 700, "nothing is heard yet")
        XCTAssertEqual(Double(at(14_400)), 24_000 + 9_600, accuracy: 700); XCTAssertEqual(Double(at(9_600)), 24_000 + 19_200, accuracy: 700, "the engine has gone round, the sound has not")
        XCTAssertEqual(Double(at(9_600)), 24_000 + 4_800, accuracy: 700)
    }
    private func ovRender(_ rig: Rig, _ l: inout Float, _ r: inout Float) { ov_render(rig.engine.raw, &l, &r, 1, mach_absolute_time()) }
}
