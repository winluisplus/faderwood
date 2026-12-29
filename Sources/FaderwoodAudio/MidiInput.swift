import CoreMIDI
import Foundation
import os
import FaderwoodCore
import FaderwoodDSP

/// Receives every connected MIDI controller and sends notes to the engine with no detour through the main thread.
public final class MidiInput: @unchecked Sendable {     // shared state is guarded by `lock`
    private struct State {
        var melodic = 1000, drums = 1000, kits: Set<Int> = []
        var sampling: Int?, sampled: Set<Int> = []      // while a pad waits to be recorded, playing it doesn’t sound
        var mapped: Set<ControlID> = []
        var routes: [Int: (slot: Int, pitch: Int)] = [:] // channel * 128 + pitch -> where it plays, so a note ends where it began
        var recording: Set<Int> = [], recorders: [Int: NoteRecorder] = [:], latency = 0.0
        var held: [MIDIEndpointRef: Set<Int>] = [:]
    }
    private let lock = OSAllocatedUnfairLock(uncheckedState: State())
    private let engine: AudioEngine, raw: OpaquePointer
    private var client = MIDIClientRef(), port = MIDIPortRef()
    private var connected: [MIDIEndpointRef: String] = [:]
    /// Main thread: a controller moved, notes started, a program was chosen, or the list of controllers changed.
    public var onControl: ((ControlID, Int) -> Void)?
    public var onNote: ((Int, Bool) -> Void)?
    public var onProgram: ((Int) -> Void)?
    /// A pad was hit or let go while sampling, and when.
    public var onSample: ((Int, Bool, UInt64) -> Void)?
    public var onDevices: (([String]) -> Void)?

    var only: String?       // tests listen to their own virtual keyboard, not to whatever is plugged in
    @MainActor public init(engine: AudioEngine) { self.engine = engine; raw = engine.raw }

    public func start() {
        MIDIClientCreateWithBlock("Faderwood" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged { DispatchQueue.main.async { self?.refresh() } }
        }
        MIDIInputPortCreateWithBlock(client, "Input" as CFString, &port) { [weak self] list, ref in
            guard let self else { return }
            let source = MIDIEndpointRef(UInt(bitPattern: ref))
            for p in list.unsafeSequence() {
                let stamp = p.pointee.timeStamp == 0 ? mach_absolute_time() : p.pointee.timeStamp, n = Int(p.pointee.length)
                let bytes = withUnsafeBytes(of: p.pointee.data) { Array($0.prefix(n)) }
                for m in MidiMessage.parse(bytes) { self.receive(m, at: stamp, from: source) }
            }
        }
        refresh()
    }
    private func refresh() {
        var now: [MIDIEndpointRef: String] = [:]
        for i in 0..<MIDIGetNumberOfSources() {
            let e = MIDIGetSource(i); var name: Unmanaged<CFString>?, offline: Int32 = 0
            MIDIObjectGetIntegerProperty(e, kMIDIPropertyOffline, &offline); guard e != 0, offline == 0 else { continue }
            MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &name)
            let title = name?.takeRetainedValue() as String? ?? "MIDI controller"
            if only == nil || only == title { now[e] = title }
        }
        for e in now.keys where connected[e] == nil { MIDIPortConnectSource(port, e, UnsafeMutableRawPointer(bitPattern: UInt(e))) }
        for e in connected.keys where now[e] == nil { MIDIPortDisconnectSource(port, e); release(e) }
        connected = now
        onDevices?(now.values.sorted())
    }
    /// A controller was unplugged: end the notes it was holding.
    private func release(_ e: MIDIEndpointRef) {
        let held = lock.withLockUnchecked { $0.held.removeValue(forKey: e) ?? [] }
        for k in held { receive(.noteOff(channel: k / 128, pitch: k % 128), at: mach_absolute_time(), from: 0) }
        ov_midi(raw, -1, 0xB0, 64, 0)
    }

    public func route(melodic: Int, drums: Int, kits: Set<Int> = [], mapped: Set<ControlID>) { lock.withLockUnchecked { $0.melodic = melodic; $0.drums = drums; $0.kits = kits; $0.mapped = mapped } }
    /// Notes for this track choose a pad to record instead of playing it. Nil goes back to playing.
    public func sample(_ slot: Int?) { lock.withLockUnchecked { $0.sampling = slot } }
    public func beginRecording(slots: Set<Int>, latency: Double) { lock.withLockUnchecked { $0.recording = slots; $0.recorders = [:]; $0.latency = latency } }
    public func recorded(_ slot: Int) -> NoteRecorder? { lock.withLockUnchecked { $0.recorders[slot] } }
    public func endRecording(at elapsed: Int64) -> [Int: NoteRecorder] {
        lock.withLockUnchecked { s in for k in s.recorders.keys { s.recorders[k]!.finish(at: elapsed) }; defer { s.recording = []; s.recorders = [:] }; return s.recorders }
    }

    /// Also used by the on-screen keyboard and the computer keyboard.
    public func receive(_ m: MidiMessage, at host: UInt64 = mach_absolute_time(), from source: MIDIEndpointRef = 0) {
        var slot: Int? = nil, ui: (() -> Void)?, m = m
        lock.withLockUnchecked { s in
            func place(_ c: Int, _ p: Int) -> (slot: Int, pitch: Int) { let k = into(c); return (k, s.kits.contains(k) ? Pad.firstPitch + Pad.index(pitch: p, fromKeys: c != 9) : p) }
            func into(_ channel: Int) -> Int { channel == 9 && s.drums < 1000 ? s.drums : s.melodic }
            switch m {
            case .noteOn(let c, let key, let v):
                let to = place(c, key), p = to.pitch; s.held[source, default: []].insert(c * 128 + key)
                if to.slot == s.sampling { s.sampled.insert(c * 128 + key); ui = { [weak self] in self?.onNote?(p, true); self?.onSample?(p - Pad.firstPitch, true, host) }; break }
                slot = to.slot; s.routes[c * 128 + key] = to; m = .noteOn(channel: c, pitch: p, velocity: v)
                if s.recording.contains(slot!) { let t = engine.elapsed(at: host, latency: s.latency); s.recorders[slot!, default: NoteRecorder()].on(p, v, at: t) }
                ui = { [weak self] in self?.onNote?(p, true) }
            case .noteOff(let c, let key):
                let to = s.routes.removeValue(forKey: c * 128 + key) ?? place(c, key), p = to.pitch; s.held[source]?.remove(c * 128 + key)
                if s.sampled.remove(c * 128 + key) != nil { ui = { [weak self] in self?.onNote?(p, false); self?.onSample?(p - Pad.firstPitch, false, host) }; break }
                slot = to.slot; m = .noteOff(channel: c, pitch: p)
                if s.recording.contains(slot!) { let t = engine.elapsed(at: host, latency: s.latency); s.recorders[slot!]?.off(p, at: t) }
                ui = { [weak self] in self?.onNote?(p, false) }
            case .control(let c, let n, let v):
                if n != 1 && n != 64 || s.mapped.contains(ControlID(channel: c, number: n)) { ui = { [weak self] in self?.onControl?(ControlID(channel: c, number: n), v) } }
                else { slot = into(c); ui = { [weak self] in self?.onControl?(ControlID(channel: c, number: n), v) } }
            case .bend(let c, _, _), .pressure(let c, _): slot = into(c)
            case .program(_, let n): ui = { [weak self] in self?.onProgram?(n) }      // chooses a track; sounds keep their own setting
            }
        }
        if let slot { let b = m.bytes; ov_midi(raw, Int32(slot), b.0, b.1, b.2) }
        if let ui { DispatchQueue.main.async(execute: ui) }
    }
}
