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
        slowestTrack = p.tracks.map { tracks[$0.id]! }.max() ?? 0; slowestBus = p.buses.map { tracks[$0.id]! }.max() ?? 0; master = p.spatial ? 0 : tracks[p.master.id]!     // a spatial mix goes without the master’s effects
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

    struct Options { var clickLevel: Float = 0.35, metronome = true, monitoring = true, cycle = true, audibleOnly: UUID?, layout = OV_SPATIAL_7_1_4 }

    init(_ p: Project, slots: [UUID: Int], nodes: [UUID: RuntimeNode], audio: (AudioContent) -> AudioSource?, delays: DelayPlan, line: (String, Int) -> DelayLine?, options: Options = Options(), number: (UUID) -> Int64 = { _ in 0 }) {
        raw = .allocate(capacity: 1); raw.initialize(to: OvSnapshot())
        var tracks: [OvTrack] = [], objects: [UUID: Int] = [:]
        for (i, o) in p.spatialObjects.enumerated() where objects[o.channel] == nil { objects[o.channel] = i }
        let steady = p.steady
        for t in p.channels {
            guard let slot = slots[t.id] else { continue }
            var o = OvTrack()
            o.slot = Int32(slot)
            o.kind = Int32((t.playsNotes ? OV_TRACK_INSTRUMENT : t.kind == .audio ? OV_TRACK_AUDIO : t.kind == .bus ? OV_TRACK_BUS : OV_TRACK_MASTER).rawValue)
            o.volume = Float(t.volume); o.pan = Float(t.pan); o.sends = (Float(t.sendA), Float(t.sendB))
            o.audible = p.isAudible(t) && (options.audibleOnly == nil || options.audibleOnly == t.id || !p.tracks.contains { $0.id == t.id }) ? 1 : 0
            o.monitor = t.kind == .audio && t.monitoring && options.monitoring ? 1 : 0

            let own = delays.tracks[t.id] ?? 0
            // How late the sound is when it reaches the first plug-in, and then each one after it.
            var late = t.kind == .bus ? delays.slowestTrack : t.kind == .master ? delays.slowestTrack + delays.slowestBus : delays.slowestTrack - own
            switch t.kind {
            case .bus: o.wait = Int32(delays.slowestBus - own); o.lag = Int32(delays.slowestTrack + delays.slowestBus)
            case .master: o.lag = Int32(delays.total)
            default: o.wait = Int32(delays.slowestTrack - own); o.lag = Int32(delays.slowestTrack)
            }
            if t.kind == .audio || t.kind == .bus, let d = line(t.id.uuidString, Int(o.wait)) { keep.append(d); o.line = d.raw }

            if let i = t.instrument, let n = nodes[i.id] {
                keep.append(n); o.instrument = slotFor(n, i.values); o.instrument.lag = Int32(late); late += n.delay
                if let z = n.zones { keep.append(z); o.instrument.zones = UnsafePointer(z.zones.baseAddress); o.instrument.zoneCount = Int32(z.count) }
            }
            if p.spatial, t.kind != .master {
                o.low = Float(t.low ?? 0)
                if let place = t.place {
                    o.placed = 1; o.object = Int32(objects[t.id] ?? Int(OV_MAX_OUT)); o.place = (Float(place.x), Float(place.y), Float(place.z)); o.spread = Float(place.spread)
                    // It passes the buses by, so it waits for them here.
                    o.placeWait = t.kind == .bus ? 0 : Int32(delays.slowestBus)
                    if let d = line("place" + t.id.uuidString, Int(o.placeWait)) { keep.append(d); o.placeLine = d.raw }
                }
            }
            var fx: [OvSlot] = []
            for e in t.effects.prefix(Int(OV_MAX_FX)) {
                guard let n = nodes[e.id] else { continue }
                keep.append(n); var s = slotFor(n, e.values); s.bypass = e.bypassed ? 1 : 0; s.lag = Int32(late); if !e.bypassed { late += n.delay }; fx.append(s)
            }
            withUnsafeMutableBytes(of: &o.fx) { raw in for (i, s) in fx.enumerated() { raw.storeBytes(of: s, toByteOffset: i * MemoryLayout<OvSlot>.stride, as: OvSlot.self) } }
            o.fxCount = Int32(fx.count)

            var notes: [OvNote] = [], regions: [OvRegion] = []
            func pieces(_ c: Clip, _ a: AudioContent, _ p: Project) -> [OvRegion] {
                var regions: [OvRegion] = []
                    let fades = (Int64(a.fadeIn * sampleRate), Int64(a.fadeOut * sampleRate))
                    for k in p.audioPieces(c) {
                        guard let s = audio(k.content) else { continue }
                        keep.append(s)
                        regions.append(OvRegion(start: k.start, length: k.length, offset: k.offset, fadeIn: fades.0, fadeOut: fades.1, into: k.into, whole: k.whole, seamIn: k.seamIn, seamOut: k.seamOut, gain: Float(pow(10, k.content.gain / 20)), source: s.raw))
                    }
                return regions
            }
            for c in t.clips where !c.muted {
                if case .audio(let a) = c.content { regions += pieces(c, a, p) } else {
                    for n in c.soundingNotes {
                        let start = p.samples(c.start + n.start)
                        notes.append(OvNote(start: start, length: p.samples(c.start + n.start + n.length) - start, pitch: UInt8(clamping: n.pitch), velocity: UInt8(clamping: n.velocity)))
                    }
                }
            }
            notes.sort { $0.start < $1.start }
            o.notes = store(notes); o.noteCount = Int32(notes.count)
            o.regions = store(regions); o.regionCount = Int32(regions.count)
            let launches = t.slots.values.filter { !$0.muted }.map { c in
                var l = OvLaunch(); l.id = number(c.id); l.length = p.beats(c); l.once = c.once == true ? 1 : 0
                if case .audio(let a) = c.content { let r = pieces(c, a, steady); l.regions = store(r); l.regionCount = Int32(r.count) } else {
                    let n = c.soundingNotes.map { OvBeatNote(start: Double($0.start) / Double(ticksPerQuarter), length: Double($0.length) / Double(ticksPerQuarter), pitch: UInt8(clamping: $0.pitch), velocity: UInt8(clamping: $0.velocity)) }
                    l.notes = store(n); l.noteCount = Int32(n.count)
                }
                return l
            }
            o.launches = store(launches); o.launchCount = Int32(launches.count)
            func curve(_ a: AutomationTarget) -> OvCurve {
                let pts = (t.automation[a.rawValue] ?? []).map { OvPoint(position: p.samples($0.tick), value: Float([.pan, .placeX, .placeY].contains(a) ? $0.value * 2 - 1 : $0.value)) }
                return OvCurve(points: store(pts), count: Int32(pts.count))
            }
            o.volumeCurve = curve(.volume); o.panCurve = curve(.pan); o.sendCurves = (curve(.sendA), curve(.sendB))
            if o.placed != 0 { o.placeCurves = (curve(.placeX), curve(.placeY), curve(.placeZ)) }
            tracks.append(o)
        }
        raw.pointee.directWait = Int32(delays.slowestBus); raw.pointee.clickWait = Int32(delays.total)
        if let d = line("direct", delays.slowestBus) { keep.append(d); raw.pointee.directLine = d.raw }
        raw.pointee.spatial = p.spatial ? Int32(options.layout.rawValue) : 0
        if p.spatial, let d = line("low", delays.slowestBus) { keep.append(d); raw.pointee.lowLine = d.raw }
        if let d = line("click", delays.total) { keep.append(d); raw.pointee.clickLine = d.raw }
        raw.pointee.tracks = store(tracks); raw.pointee.trackCount = Int32(tracks.count)
        raw.pointee.cycleStart = p.samples(p.cycle.start); raw.pointee.cycleEnd = p.samples(p.cycle.end)
        raw.pointee.cycleStartQuarter = Double(p.cycle.start) / Double(ticksPerQuarter); raw.pointee.cycleEndQuarter = Double(p.cycle.end) / Double(ticksPerQuarter)
        raw.pointee.cycleOn = p.cycle.on && options.cycle ? 1 : 0
        let tempos = p.tempoSections.map { OvTempo(from: $0.from, anchor: $0.anchor, beat: $0.beat, quarter: $0.quarter, quarters: $0.quarters, beatsPerBar: Int32($0.beatsPerBar), beatUnit: Int32($0.beatUnit)) }
        raw.pointee.tempos = store(tempos); raw.pointee.tempoCount = Int32(tempos.count)
        raw.pointee.metronome = p.metronome && options.metronome ? 1 : 0; raw.pointee.metronomeLevel = options.clickLevel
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
