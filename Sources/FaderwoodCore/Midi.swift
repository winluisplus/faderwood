import Foundation

/// How hard a key or pad has to be hit. Changes only what arrives from a controller.
public enum Touch: String, Codable, CaseIterable, Sendable {
    case soft = "Soft", normal = "Normal", hard = "Hard", full = "Always loudest"
    public func velocity(_ v: Int) -> Int {
        guard v > 0 else { return v }
        switch self {
        case .normal: return v
        case .soft: return min(max(Int((127 * pow(Double(v) / 127, 0.6)).rounded()), 1), 127)
        case .hard: return min(max(Int((127 * pow(Double(v) / 127, 1.6)).rounded()), 1), 127)
        case .full: return 127
        }
    }
}

public enum MidiMessage: Equatable, Sendable {
    case noteOn(channel: Int, pitch: Int, velocity: Int), noteOff(channel: Int, pitch: Int)
    case control(channel: Int, number: Int, value: Int), bend(channel: Int, lsb: Int, msb: Int)
    case pressure(channel: Int, value: Int), program(channel: Int, number: Int)

    /// Parses complete messages from one packet, tolerating running status, clock bytes and SysEx.
    public static func parse(_ bytes: some Sequence<UInt8>) -> [MidiMessage] {
        var out: [MidiMessage] = [], status = 0, data: [Int] = [], sysex = false
        for b in bytes.map(Int.init) {
            if b >= 0xF8 { continue }
            if b >= 0x80 { sysex = b == 0xF0; status = b < 0xF0 ? b : 0; data = []; continue }
            if sysex || status == 0 { continue }
            data.append(b)
            let type = status & 0xF0, ch = status & 0x0F
            guard data.count == (type == 0xC0 || type == 0xD0 ? 1 : 2) else { continue }
            switch type {
            case 0x90 where data[1] > 0: out.append(.noteOn(channel: ch, pitch: data[0], velocity: data[1]))
            case 0x80, 0x90: out.append(.noteOff(channel: ch, pitch: data[0]))
            case 0xB0: out.append(.control(channel: ch, number: data[0], value: data[1]))
            case 0xE0: out.append(.bend(channel: ch, lsb: data[0], msb: data[1]))
            case 0xC0: out.append(.program(channel: ch, number: data[0]))
            case 0xD0: out.append(.pressure(channel: ch, value: data[0]))
            default: break
            }
            data = []
        }
        return out
    }
    public var bytes: (UInt8, UInt8, UInt8) {
        switch self {
        case .noteOn(_, let p, let v): (0x90, UInt8(p), UInt8(v))
        case .noteOff(_, let p): (0x80, UInt8(p), 0)
        case .control(_, let n, let v): (0xB0, UInt8(n), UInt8(v))
        case .bend(_, let l, let m): (0xE0, UInt8(l), UInt8(m))
        case .pressure(_, let v): (0xD0, UInt8(v), 0)
        case .program(_, let n): (0xC0, UInt8(n), 0)
        }
    }
}

public struct ControlID: Codable, Hashable, Sendable {
    public var channel, number: Int
    public init(channel: Int, number: Int) { self.channel = channel; self.number = number }
}

/// What a hardware control moves.
public enum ControlTarget: Codable, Hashable, Sendable {
    case selected(AutomationTarget)
    case macro(Int)
    case track(UUID, AutomationTarget)
    case instrument(UUID, Int)
    case effect(UUID, Int)
    case strip(Int, AutomationTarget)       // the first track, the second and so on, in any song
    case master(AutomationTarget)
}

public enum KnobScaling {
    /// Moves `value` with the knob without ever jumping: it covers the remaining distance in
    /// proportion to the knob's remaining travel, so both arrive at the ends together.
    public static func move(_ value: Double, from old: Int, to new: Int) -> Double {
        if new >= 127 { return 1 }
        if new <= 0 { return 0 }
        if new > old { return value + (1 - value) * Double(new - old) / Double(127 - old) }
        if new < old { return value - value * Double(old - new) / Double(old) }
        return value
    }
}

/// Turns time since play began into timeline positions while recording, following cycle jumps.
public struct RecordClock: Sendable {
    public let start: Int64                   // where recording began, samples
    public let cycleStart, cycleEnd: Int64?   // nil when not cycling
    public init(start: Int64, cycle: (Int64, Int64)?) {
        self.start = start
        if let c = cycle, start < c.1, c.1 > c.0 { cycleStart = c.0; cycleEnd = c.1 } else { cycleStart = nil; cycleEnd = nil }
    }
    /// Pass 0 runs from the start position to the cycle end.
    public func locate(_ elapsed: Int64) -> (pass: Int, position: Int64) {
        guard let a = cycleStart, let b = cycleEnd, start + elapsed >= b else { return (0, start + elapsed) }
        let over = start + elapsed - b, len = b - a
        return (1 + Int(over / len), a + over % len)
    }
    /// Splits a take that covers `from..<to` elapsed samples into one piece per pass.
    public func pieces(from: Int64, to: Int64) -> [(pass: Int, position: Int64, elapsed: Int64, length: Int64)] {
        var out: [(Int, Int64, Int64, Int64)] = [], at = max(from, 0)
        while at < to {
            let (pass, pos) = locate(at)
            let room = cycleEnd.map { $0 - pos } ?? (to - at)
            let len = min(room, to - at)
            out.append((pass, pos, at, len)); at += len
        }
        return out.map { (pass: $0.0, position: $0.1, elapsed: $0.2, length: $0.3) }
    }
}

/// Collects played notes while recording. Times are elapsed samples.
public struct NoteRecorder: Sendable {
    public struct Take: Sendable {
        public var start, end: Int64; public var pitch, velocity: Int
        public init(start: Int64, end: Int64, pitch: Int, velocity: Int) { self.start = start; self.end = end; self.pitch = pitch; self.velocity = velocity }
    }
    private var open: [Int: (Int64, Int)] = [:]
    public private(set) var takes: [Take] = []
    public init() {}
    public var isEmpty: Bool { takes.isEmpty && open.isEmpty }
    public mutating func on(_ pitch: Int, _ velocity: Int, at t: Int64) { off(pitch, at: t); open[pitch] = (t, velocity) }
    public mutating func off(_ pitch: Int, at t: Int64) {
        guard let (s, v) = open.removeValue(forKey: pitch), t > 0 else { return }
        takes.append(Take(start: s, end: max(t, s + 1), pitch: pitch, velocity: v))
    }
    /// A whole note at once, from note repeat.
    public mutating func add(_ t: Take) { takes.append(t) }
    public mutating func finish(at t: Int64) { for p in Array(open.keys) { off(p, at: t) } }
    /// Absolute timeline notes. A note struck just before the count-in ends is moved to the start, not lost.
    public func notes(_ clock: RecordClock, project: Project) -> [Note] {
        let grace = Int64(sampleRate * 0.12)
        return takes.compactMap { k in
            guard k.start > -grace else { return nil }
            let s = max(k.start, 0), (_, pos) = clock.locate(s)
            var len = max(k.end - s, 1)
            if let end = clock.cycleEnd { len = min(len, max(end - pos, 1)) }
            return Note(start: project.ticks(pos), length: max(project.ticks(pos + len) - project.ticks(pos), 30), pitch: k.pitch, velocity: k.velocity)
        }
    }
}

public func pitchName(_ p: Int) -> String { ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"][p % 12] + "\(p / 12 - 2)" }
