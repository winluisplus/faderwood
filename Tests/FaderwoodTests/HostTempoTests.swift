import AVFoundation
import FaderwoodDSP
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// What a plug-in heard about the song in one render, and where in that block a spike was, if any.
struct Told: Equatable {
    var tempo = 0.0, numerator = 0.0, denominator = 0, beat = 0.0, toNext = 0, downbeat = 0.0
    var playing = false, changed = false, cycling = false, sample = 0.0, cycleStart = 0.0, cycleEnd = 0.0, frames = 0
    var spike: Int?
}
/// A version 3 plug-in that changes nothing and writes down what the host says.
final class SpyUnit: AUAudioUnit {
    static let maker: OSType = 0x46647754
    static var log: [OSType: [Told]] = [:], ready: [OSType: Bool] = [:]
    static func ref(_ id: OSType, _ type: OSType) -> AudioUnitRef {
        log[id] = []; ready[id] = nil
        AUAudioUnit.registerSubclass(SpyUnit.self, as: AudioComponentDescription(componentType: type, componentSubType: id, componentManufacturer: maker, componentFlags: 0, componentFlagsMask: 0), name: "Test: Spy \(id)", version: 1)
        return AudioUnitRef(type: type, subtype: id, manufacturer: maker, name: "Spy")
    }
    static func plugIn(_ id: OSType) -> Effect { var e = Effect(.audioUnit); e.audioUnit = ref(id, kAudioUnitType_Effect); return e }
    private var ins: AUAudioUnitBusArray!, outs: AUAudioUnitBusArray!
    // Looked up once, the way Apple asks plug-ins to.
    private var music: AUHostMusicalContextBlock?, transport: AUHostTransportStateBlock?
    override init(componentDescription d: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: d, options: options)
        let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        ins = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: f)]); outs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: f)])
    }
    override var inputBusses: AUAudioUnitBusArray { ins }
    override var outputBusses: AUAudioUnitBusArray { outs }
    override func allocateRenderResources() throws { try super.allocateRenderResources(); music = musicalContextBlock; transport = transportStateBlock; Self.ready[componentDescription.componentSubType] = music != nil && transport != nil }
    override var internalRenderBlock: AUInternalRenderBlock {
        let id = componentDescription.componentSubType
        return { [unowned self] flags, time, frames, _, list, _, pull in
            let b = UnsafeMutableAudioBufferListPointer(list); var t = Told(frames: Int(frames)), f = AUHostTransportStateFlags()
            if let pull { let s = pull(flags, time, frames, 0, list); guard s == noErr else { return s }; let x = b[0].mData!.assumingMemoryBound(to: Float.self); t.spike = (0..<Int(frames)).first { abs(x[$0]) > 0.05 } }
            else { for c in b { memset(c.mData!, 0, Int(frames) * 4) } }
            _ = self.music?(&t.tempo, &t.numerator, &t.denominator, &t.beat, &t.toNext, &t.downbeat); _ = self.transport?(&f, &t.sample, &t.cycleStart, &t.cycleEnd)
            t.playing = f.contains(.moving); t.changed = f.contains(.changed); t.cycling = f.contains(.cycling); SpyUnit.log[id, default: []].append(t); return noErr
        }
    }
}

/// A version 2 plug-in, the kind most companies still ship. macOS translates between it and the app.
enum OldSpy {
    static var host = HostCallbackInfo(), log: [Told] = [], format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!.streamDescription.pointee, frames: UInt32 = 512
    static var pull = AURenderCallbackStruct(), hostSetBeforeStart = false
    static let ref = AudioUnitRef(type: kAudioUnitType_Effect, subtype: 0x6F6C6421, manufacturer: SpyUnit.maker, name: "Old spy")
    typealias Me = UnsafeMutableRawPointer
    static let open: @convention(c) (Me, AudioComponentInstance) -> OSStatus = { _, _ in noErr }, close: @convention(c) (Me) -> OSStatus = { _ in noErr }
    static let start: @convention(c) (Me) -> OSStatus = { _ in OldSpy.hostSetBeforeStart = OldSpy.host.beatAndTempoProc != nil; return noErr }
    static func size(_ p: AudioUnitPropertyID) -> UInt32? {
        switch p {
        case kAudioUnitProperty_StreamFormat: return UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        case kAudioUnitProperty_ElementCount, kAudioUnitProperty_MaximumFramesPerSlice: return 4
        case kAudioUnitProperty_Latency, kAudioUnitProperty_TailTime: return 8
        case kAudioUnitProperty_HostCallbacks: return UInt32(MemoryLayout<HostCallbackInfo>.size)
        case kAudioUnitProperty_SetRenderCallback: return UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        case kAudioUnitProperty_ParameterList: return 0
        default: return nil
        }
    }
    static let info: @convention(c) (Me, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<DarwinBoolean>?) -> OSStatus = { _, p, _, _, n, w in
        guard let s = OldSpy.size(p) else { return kAudioUnitErr_InvalidProperty }; n?.pointee = s; w?.pointee = true; return noErr
    }
    static let get: @convention(c) (Me, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, Me?, UnsafeMutablePointer<UInt32>) -> OSStatus = { _, p, _, _, out, n in
        guard let s = OldSpy.size(p) else { return kAudioUnitErr_InvalidProperty }; n.pointee = s; guard let out else { return noErr }
        switch p {
        case kAudioUnitProperty_StreamFormat: out.storeBytes(of: OldSpy.format, as: AudioStreamBasicDescription.self)
        case kAudioUnitProperty_ElementCount: out.storeBytes(of: 1, as: UInt32.self)
        case kAudioUnitProperty_MaximumFramesPerSlice: out.storeBytes(of: OldSpy.frames, as: UInt32.self)
        case kAudioUnitProperty_Latency, kAudioUnitProperty_TailTime: out.storeBytes(of: 0, as: Double.self)
        case kAudioUnitProperty_ParameterList: break
        default: return kAudioUnitErr_InvalidProperty
        }
        return noErr
    }
    static let set: @convention(c) (Me, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, UnsafeRawPointer?, UInt32) -> OSStatus = { _, p, _, _, d, n in
        guard OldSpy.size(p) != nil else { return kAudioUnitErr_InvalidProperty }; guard let d else { return noErr }
        switch p {
        case kAudioUnitProperty_StreamFormat: OldSpy.format = d.load(as: AudioStreamBasicDescription.self)
        case kAudioUnitProperty_MaximumFramesPerSlice: OldSpy.frames = d.load(as: UInt32.self)
        case kAudioUnitProperty_HostCallbacks: var h = HostCallbackInfo(); withUnsafeMutableBytes(of: &h) { $0.copyMemory(from: UnsafeRawBufferPointer(start: d, count: min(Int(n), $0.count))) }; OldSpy.host = h
        case kAudioUnitProperty_SetRenderCallback: OldSpy.pull = d.load(as: AURenderCallbackStruct.self)
        default: break
        }
        return noErr
    }
    static let render: @convention(c) (Me, UnsafeMutablePointer<AudioUnitRenderActionFlags>?, UnsafePointer<AudioTimeStamp>, UInt32, UInt32, UnsafeMutablePointer<AudioBufferList>) -> OSStatus = { _, f, time, _, frames, list in
        var flags = AudioUnitRenderActionFlags(); if let p = OldSpy.pull.inputProc { let s = p(OldSpy.pull.inputProcRefCon!, f ?? withUnsafeMutablePointer(to: &flags) { $0 }, time, 0, frames, list); guard s == noErr else { return s } }
        var t = Told(frames: Int(frames)); let h = OldSpy.host
        var next: UInt32 = 0, num: Float32 = 0, den: UInt32 = 0, moving = DarwinBoolean(false), changed = DarwinBoolean(false), cycling = DarwinBoolean(false)
        _ = h.beatAndTempoProc?(h.hostUserData, &t.beat, &t.tempo); _ = h.musicalTimeLocationProc?(h.hostUserData, &next, &num, &den, &t.downbeat)
        _ = h.transportStateProc?(h.hostUserData, &moving, &changed, &t.sample, &cycling, &t.cycleStart, &t.cycleEnd)
        t.toNext = Int(next); t.numerator = Double(num); t.denominator = Int(den); t.playing = moving.boolValue; t.cycling = cycling.boolValue; OldSpy.log.append(t); return noErr
    }
    static let listen: @convention(c) (Me, AudioUnitPropertyID, Me?, Me?) -> OSStatus = { _, _, _, _ in noErr }, reset: @convention(c) (Me, UInt32, UInt32) -> OSStatus = { _, _, _ in noErr }
    static func register() {
        var d = AudioComponentDescription(componentType: ref.type, componentSubType: ref.subtype, componentManufacturer: ref.manufacturer, componentFlags: 0, componentFlagsMask: 0)
        _ = AudioComponentRegister(&d, "Test: Old spy" as CFString, 1) { _ in
            let p = UnsafeMutablePointer<AudioComponentPlugInInterface>.allocate(capacity: 1)
            p.initialize(to: AudioComponentPlugInInterface(Open: { OldSpy.open($0, $1) }, Close: { OldSpy.close($0) }, Lookup: { which in
                switch Int(which) {
                case kAudioUnitInitializeSelect: return unsafeBitCast(OldSpy.start, to: AudioComponentMethod.self)
                case kAudioUnitUninitializeSelect: return unsafeBitCast(OldSpy.close, to: AudioComponentMethod.self)
                case kAudioUnitGetPropertyInfoSelect: return unsafeBitCast(OldSpy.info, to: AudioComponentMethod.self)
                case kAudioUnitGetPropertySelect: return unsafeBitCast(OldSpy.get, to: AudioComponentMethod.self)
                case kAudioUnitSetPropertySelect: return unsafeBitCast(OldSpy.set, to: AudioComponentMethod.self)
                case kAudioUnitAddPropertyListenerSelect, kAudioUnitRemovePropertyListenerWithUserDataSelect: return unsafeBitCast(OldSpy.listen, to: AudioComponentMethod.self)
                case kAudioUnitResetSelect: return unsafeBitCast(OldSpy.reset, to: AudioComponentMethod.self)
                case kAudioUnitRenderSelect: return unsafeBitCast(OldSpy.render, to: AudioComponentMethod.self)
                default: return nil
                }
            }, reserved: nil)); return p
        }
    }
}

@MainActor final class HostTempoTests: XCTestCase {
    private func ready(_ rig: Rig, _ p: Project) async throws {
        rig.engine.update(p); let ids = p.channels.flatMap { $0.effects.map(\.id) + ($0.instrument.map { [$0.id] } ?? []) }
        try await until("the plug-ins") { !ids.contains { rig.engine.isLoading($0) } }
        for i in ids { XCTAssertNil(rig.engine.failures[i]) }; rig.engine.update(p); _ = rig.render(512); SpyUnit.log = SpyUnit.log.mapValues { _ in [] }; OldSpy.log = []
    }
    /// 120 in 4/4, then 90 in 6/8 from bar 3, then 200 from bar 5.
    private func song() -> Project { var p = Rig.dry(); p.placeChange(at: 7_680, bpm: 90, beats: 6, unit: 8); p.placeChange(at: p.barStart(4), bpm: 200, beats: 6, unit: 8); return p }
    /// Checks one report against the project's own sums.
    private func check(_ t: Told, _ p: Project, line: UInt = #line) {
        let tick = p.exactTicks(t.sample), at = Int((tick + 0.02).rounded(.down)), bar = p.bar(at: at)
        XCTAssertEqual(t.tempo, p.tempo(at: at), accuracy: 1e-6, "\(t)", line: line); XCTAssertEqual(t.beat, tick / 960, accuracy: 0.0001, "\(t)", line: line)
        XCTAssertEqual([t.numerator, Double(t.denominator)], [Double(bar.beatsPerBar), Double(bar.beatUnit)], "\(t)", line: line); XCTAssertEqual(t.downbeat, Double(bar.start) / 960, accuracy: 1e-9, "\(t)", line: line)
        XCTAssertEqual(Double(t.toNext), (t.beat.rounded(.up) - t.beat) * 2_880_000 / t.tempo, accuracy: 0.51, "\(t)", line: line)
    }

    func testPlugInsFollowTempoAndSignature() async throws {
        OldSpy.register(); let rig = Rig(); var p = song(); let keys = p.addTrack(.instrument)
        var i = Instrument(.audioUnit, name: "spy"); i.audioUnit = SpyUnit.ref(101, kAudioUnitType_MusicDevice); var old = Effect(.audioUnit); old.audioUnit = OldSpy.ref
        p.withChannel(keys) { $0.instrument = i; $0.effects = [SpyUnit.plugIn(102), old] }; p.master.effects = [SpyUnit.plugIn(103)]
        try await ready(rig, p); XCTAssertTrue([101, 102, 103].allSatisfy { SpyUnit.ready[$0] == true }, "known before the plug-in gets ready"); XCTAssertTrue(OldSpy.hostSetBeforeStart)
        _ = rig.render(1_000, chunk: 441); XCTAssertTrue(SpyUnit.log[102]!.allSatisfy { !$0.playing && !$0.changed && $0.sample == 0 && $0.tempo == 120 })
        SpyUnit.log = SpyUnit.log.mapValues { _ in [] }; OldSpy.log = []; rig.engine.play(from: 0); _ = rig.render(900_000, chunk: 441)
        var all = SpyUnit.log[102]!, at = 0
        for t in all { XCTAssertTrue(t.playing); XCTAssertEqual(t.sample, Double(at)); check(t, p); at += t.frames }
        XCTAssertEqual(Set(all.map { $0.tempo.rounded() }), [120, 90, 200]); XCTAssertEqual(all.filter(\.changed).count, 1, "only when it starts")
        for id: OSType in [101, 103] { XCTAssertEqual(SpyUnit.log[id]!.map(\.beat), all.map(\.beat), "\(id)") }
        XCTAssertEqual(OldSpy.log.map(\.beat), all.map(\.beat)); XCTAssertEqual(OldSpy.log.map(\.tempo), all.map(\.tempo)); XCTAssertEqual(OldSpy.log.map(\.sample), all.map(\.sample)); XCTAssertEqual(OldSpy.log.map(\.downbeat), all.map(\.downbeat))
        XCTAssertEqual(OldSpy.log.map(\.toNext), all.map(\.toNext)); XCTAssertEqual(OldSpy.log.map(\.denominator), all.map(\.denominator)); XCTAssertEqual(OldSpy.log.map(\.numerator), all.map(\.numerator)); XCTAssertTrue(OldSpy.log.allSatisfy(\.playing))
        // Stopping, moving the playhead and changing the tempo are all noticed.
        rig.engine.stop(); _ = rig.render(4_800); rig.engine.seek(9_600); _ = rig.render(1_024); p.setTempo(75, at: 8_000); rig.engine.update(p); SpyUnit.log[102] = []; _ = rig.render(1_024)
        all = SpyUnit.log[102]!; XCTAssertFalse(all.last!.playing); XCTAssertEqual(all.last!.tempo, 75, accuracy: 1e-6); check(all.last!, p)
    }
    /// The beat a plug-in is told must be the beat of the sound it gets, also behind slow plug-ins.
    func testBeatsMatchTheSoundBehindSlowPlugIns() async throws {
        let rig = Rig(); var p = song()
        rig.file("one.wav", frames: 400) { $0 == 0 ? 0.5 : 0 }
        func spikes(_ fx: [Effect]) -> UUID { let id = p.addTrack(.audio); p.withChannel(id) { $0.effects = fx; $0.clips = (0..<20).map { Clip(name: "s", start: $0 * 960, length: 20, content: .audio(AudioContent(file: "one.wav"))) } }; return id }
        var off = LateUnit.plugIn(700, id: 91); off.bypassed = true
        let a = spikes([SpyUnit.plugIn(110), LateUnit.plugIn(1_000, id: 92), off, SpyUnit.plugIn(111), LateUnit.plugIn(333, id: 93)]); _ = spikes([SpyUnit.plugIn(112)])
        p.withChannel(a) { $0.sendA = 1 }; p.buses[0].effects = [LateUnit.plugIn(450, id: 94), SpyUnit.plugIn(113)]; p.master.effects = [SpyUnit.plugIn(114), LateUnit.plugIn(60, id: 95), SpyUnit.plugIn(115)]
        try await ready(rig, p); rig.engine.play(from: 0); _ = rig.render(700_000, chunk: 512)
        for id: OSType in 110...115 {
            let hits = SpyUnit.log[id]!.compactMap { t in t.spike.map { t.beat + Double($0) * t.tempo / 2_880_000 } }; XCTAssertGreaterThan(hits.count, 15, "\(id)")
            for (n, h) in hits.enumerated() { XCTAssertEqual(h, Double(n), accuracy: 0.0002, "plug-in \(id)") }
        }
    }
    func testLoopsAndCountIn() async throws {
        let rig = Rig(); var p = song(); p.cycle.on = true; p.cycle.start = 7_680; p.cycle.end = 9_600; let id = p.addTrack(.audio); p.withChannel(id) { $0.effects = [SpyUnit.plugIn(120)] }
        try await ready(rig, p); rig.engine.play(from: 7_680, countInBars: 1); let bar = Int(p.exactSamples(10_560) - p.exactSamples(7_680)); _ = rig.render(bar + 64_000 * 2 + 5_000)
        let all = SpyUnit.log[120]!; XCTAssertEqual(all[0].beat, 5, accuracy: 0.001, "one bar of the coming signature earlier"); XCTAssertEqual(all[0].tempo, 90, accuracy: 1e-6); XCTAssertEqual(all[0].downbeat, 5, accuracy: 1e-6)
        XCTAssertTrue(all.allSatisfy { $0.playing && $0.cycling && $0.cycleStart == 8 && $0.cycleEnd == 10 && $0.beat < 10 })
        XCTAssertEqual(all.filter(\.changed).map { ($0.beat * 1_000).rounded() / 1_000 }, [5, 8, 8], "the start and both jumps back")
    }
}
