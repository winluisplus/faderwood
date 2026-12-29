import Foundation
import FaderwoodCore
import FaderwoodDSP

final class DelayLine: @unchecked Sendable {     // only the audio thread touches its contents
    let raw: OpaquePointer = ov_delay_create()
    deinit { ov_delay_destroy(raw) }
}

/// Where sound has to wait so that everything reaches the output together.
struct DelayPlan: Equatable {
    var tracks: [UUID: Int] = [:]          // through each channel's own plug-ins
    var slowestTrack = 0, slowestBus = 0, master = 0
    var total: Int { slowestTrack + slowestBus + master }

    init() {}
    init(_ p: Project, nodes: [UUID: RuntimeNode]) {
        func through(_ t: Track) -> Int {
            min((t.instrument.flatMap { nodes[$0.id]?.delay } ?? 0) + t.effects.prefix(Int(OV_MAX_FX)).reduce(0) { $0 + ($1.bypassed ? 0 : nodes[$1.id]?.delay ?? 0) }, Int(OV_MAX_DELAY) / 3)
        }
        for t in p.channels { tracks[t.id] = through(t) }
        slowestTrack = p.tracks.map { tracks[$0.id]! }.max() ?? 0; slowestBus = p.buses.map { tracks[$0.id]! }.max() ?? 0; master = tracks[p.master.id]!
    }
}

/// Owns one immutable picture of the project in the form the engine reads, and everything it points to.
final class SnapshotBox {
    let raw: UnsafeMutablePointer<OvSnapshot>
    private var free: [() -> Void] = []
    private var keep: [AnyObject] = []

    private func store<T>(_ a: [T]) -> UnsafePointer<T>? {
        guard !a.isEmpty else { return nil }
        let p = UnsafeMutablePointer<T>.allocate(capacity: a.count)
        p.initialize(from: a, count: a.count); free.append { p.deallocate() }
        return UnsafePointer(p)
    }

    struct Options { var metronome = true, monitoring = true, cycle = true, audibleOnly: UUID? }

    init(_ p: Project, slots: [UUID: Int], nodes: [UUID: RuntimeNode], audio: (AudioContent) -> AudioSource?, delays: DelayPlan, line: (String, Int) -> DelayLine?, options: Options = Options()) {
        raw = .allocate(capacity: 1); raw.initialize(to: OvSnapshot())
        var tracks: [OvTrack] = []
        let quarter = sampleRate * 60 / p.tempo
        for t in p.channels {
            guard let slot = slots[t.id] else { continue }
            var o = OvTrack()
            o.slot = Int32(slot)
            o.kind = Int32((t.playsNotes ? OV_TRACK_INSTRUMENT : t.kind == .audio ? OV_TRACK_AUDIO : t.kind == .bus ? OV_TRACK_BUS : OV_TRACK_MASTER).rawValue)
            o.volume = Float(t.volume); o.pan = Float(t.pan); o.sends = (Float(t.sendA), Float(t.sendB))
            o.audible = p.isAudible(t) && (options.audibleOnly == nil || options.audibleOnly == t.id || !p.tracks.contains { $0.id == t.id }) ? 1 : 0
            o.monitor = t.kind == .audio && t.monitoring && options.monitoring ? 1 : 0

            let own = delays.tracks[t.id] ?? 0
            switch t.kind {
            case .bus: o.wait = Int32(delays.slowestBus - own); o.lag = Int32(delays.slowestTrack + delays.slowestBus)
            case .master: o.lag = Int32(delays.total)
            default: o.wait = Int32(delays.slowestTrack - own); o.lag = Int32(delays.slowestTrack)
            }
            if t.kind == .audio || t.kind == .bus, let d = line(t.id.uuidString, Int(o.wait)) { keep.append(d); o.line = d.raw }

            if let i = t.instrument, let n = nodes[i.id] {
                keep.append(n); o.instrument = slotFor(n, i.values)
                if let z = n.zones { keep.append(z); o.instrument.zones = UnsafePointer(z.zones.baseAddress); o.instrument.zoneCount = Int32(z.count) }
            }
            var fx: [OvSlot] = []
            for e in t.effects.prefix(Int(OV_MAX_FX)) {
                guard let n = nodes[e.id] else { continue }
                var v = e.values
                if e.kind == .delay, !v.isEmpty { v[0] *= Double(p.beatUnit) / 4 }     // the engine counts metronome beats
                keep.append(n); var s = slotFor(n, v); s.bypass = e.bypassed ? 1 : 0; fx.append(s)
            }
            withUnsafeMutableBytes(of: &o.fx) { raw in for (i, s) in fx.enumerated() { raw.storeBytes(of: s, toByteOffset: i * MemoryLayout<OvSlot>.stride, as: OvSlot.self) } }
            o.fxCount = Int32(fx.count)

            var notes: [OvNote] = [], regions: [OvRegion] = []
            for c in t.clips where !c.muted {
                if case .audio(let a) = c.content {
                    guard let s = audio(a) else { continue }
                    keep.append(s)
                    for pass in c.passes {
                        let whole = c.loopLength ?? c.length
                        let from = max(pass, 0), to = min(pass + whole, c.length); guard to > from else { continue }
                        let start = p.samples(c.start + from), length = p.samples(c.start + to) - start
                        let seam = c.loopLength == nil ? 0 : 96.0 / sampleRate       // avoids a click where a loop repeats
                        regions.append(OvRegion(start: start, length: length, offset: Int64((Double(a.offset) * a.stretch).rounded()) + p.samples(from - pass),
                                                fadeIn: Int64((from == 0 ? a.fadeIn : seam) * sampleRate), fadeOut: Int64((to == c.length ? a.fadeOut : seam) * sampleRate),
                                                gain: Float(pow(10, a.gain / 20)), source: s.raw))
                    }
                } else {
                    for n in c.soundingNotes {
                        let start = p.samples(c.start + n.start)
                        notes.append(OvNote(start: start, length: p.samples(c.start + n.start + n.length) - start, pitch: UInt8(clamping: n.pitch), velocity: UInt8(clamping: n.velocity)))
                    }
                }
            }
            notes.sort { $0.start < $1.start }
            o.notes = store(notes); o.noteCount = Int32(notes.count)
            o.regions = store(regions); o.regionCount = Int32(regions.count)
            func curve(_ a: AutomationTarget) -> OvCurve {
                let pts = (t.automation[a.rawValue] ?? []).map { OvPoint(position: p.samples($0.tick), value: Float(a == .pan ? $0.value * 2 - 1 : $0.value)) }
                return OvCurve(points: store(pts), count: Int32(pts.count))
            }
            o.volumeCurve = curve(.volume); o.panCurve = curve(.pan); o.sendCurves = (curve(.sendA), curve(.sendB))
            tracks.append(o)
        }
        raw.pointee.directWait = Int32(delays.slowestBus); raw.pointee.clickWait = Int32(delays.total)
        if let d = line("direct", delays.slowestBus) { keep.append(d); raw.pointee.directLine = d.raw }
        if let d = line("click", delays.total) { keep.append(d); raw.pointee.clickLine = d.raw }
        raw.pointee.tracks = store(tracks); raw.pointee.trackCount = Int32(tracks.count)
        raw.pointee.cycleStart = p.samples(p.cycle.start); raw.pointee.cycleEnd = p.samples(p.cycle.end)
        raw.pointee.cycleOn = p.cycle.on && options.cycle ? 1 : 0
        raw.pointee.samplesPerBeat = quarter * 4 / Double(p.beatUnit); raw.pointee.beatsPerBar = Int32(p.beatsPerBar)
        raw.pointee.metronome = p.metronome && options.metronome ? 1 : 0; raw.pointee.metronomeLevel = 0.35
    }
    deinit { for f in free { f() }; raw.deallocate() }

    private func slotFor(_ n: RuntimeNode, _ values: [Double]) -> OvSlot {
        var s = OvSlot(); s.node = n.node
        withUnsafeMutableBytes(of: &s.params) { b in
            for (i, v) in values.prefix(Int(OV_PARAMS)).enumerated() { b.storeBytes(of: Float(v), toByteOffset: i * 4, as: Float.self) }
        }
        return s
    }
}
