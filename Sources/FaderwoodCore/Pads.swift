import Foundation

/// One pad of a sampler: a stretch of a recording and how it plays.
public struct Pad: Codable, Equatable, Sendable {
    public enum Play: String, Codable, CaseIterable, Sendable {
        case oneShot, hold, loop
        public var title: String { switch self { case .oneShot: "One Shot"; case .hold: "Hold"; case .loop: "Loop" } }
    }
    public var name = ""
    public var file: String?            // name inside the project's Audio folder; nil = empty
    public var start = 0, end = 0       // frames of the recording
    public var play = Play.oneShot
    public var gain = 0.0               // dB
    public var pan = 0.0                // -1...1
    public var tune = 0, cents = 0
    public var attack = 0.0, release = 0.02     // seconds
    public var velocity = 1.0           // 0 = always as loud
    public var reversed = false
    public var choke = 0                // pads with the same number cut each other off; 0 = only itself
    public init() {}
    public init(name: String, file: String, start: Int = 0, end: Int) { self.name = name; self.file = file; self.start = start; self.end = end }

    public static let count = 16, firstPitch = 36, shortest = 480
    /// The pad a note plays. Pads send notes from 36 up; keys start again at pad 1 on every sixteenth key from 48.
    public static func index(pitch: Int, fromKeys: Bool) -> Int {
        let base = fromKeys && pitch >= 48 ? 48 : firstPitch
        return ((pitch - base) % count + count) % count
    }
    /// Keeps at least 10 ms between the two ends.
    public mutating func trim(start s: Int? = nil, end e: Int? = nil, frames: Int) {
        if let s { start = min(max(s, 0), max(end - Self.shortest, 0)) }
        if let e { end = max(min(e, frames), min(start + Self.shortest, frames)) }
    }
}

/// How often a held pad plays again.
public enum RepeatRate: String, CaseIterable, Sendable {
    case quarter = "1/4", quarterT = "1/4 triplet", eighth = "1/8", eighthT = "1/8 triplet", sixteenth = "1/16", sixteenthT = "1/16 triplet", thirtySecond = "1/32", thirtySecondT = "1/32 triplet"
    public var ticks: Int {
        switch self { case .quarter: 960; case .quarterT: 640; case .eighth: 480; case .eighthT: 320; case .sixteenth: 240; case .sixteenthT: 160; case .thirtySecond: 120; case .thirtySecondT: 80 }
    }
}

extension Instrument {
    public static func kit() -> Instrument { var i = Instrument(.pads, name: "Pads"); i.pads = Array(repeating: Pad(), count: Pad.count); return i }
    /// One pad spread over the whole keyboard, at its own pitch on C3.
    public static func keys(_ p: Pad) -> Instrument { var i = Instrument(.pads, name: p.name + " keys"); i.pads = [p]; return i }
    public var isKit: Bool { kind == .pads && pads?.count == Pad.count }
}
extension Track { public var isKit: Bool { instrument?.isKit == true } }
extension DrumPattern {
    /// A grid with one lane for each pad.
    public init(steps: Int = 16, pads: [Pad]) {
        self.init(steps: steps)
        lanes = pads.indices.map { DrumLane(name: pads[$0].name, pitch: Pad.firstPitch + $0, steps: Array(repeating: 0, count: steps)) }
    }
}
