import Foundation

public struct Param: Sendable {
    public enum Unit: Sendable { case number, decibels, hertz, seconds, milliseconds, percent, semitones, cents, ratio, beats, choice([String]) }
    public let name: String, range: ClosedRange<Double>, initial: Double, unit: Unit, logarithmic: Bool
    init(_ name: String, _ range: ClosedRange<Double>, _ initial: Double, _ unit: Unit = .number, log: Bool = false) {
        self.name = name; self.range = range; self.initial = initial; self.unit = unit; logarithmic = log
    }
    public func normalized(_ v: Double) -> Double {
        let v = min(max(v, range.lowerBound), range.upperBound)
        if logarithmic { return log(v / range.lowerBound) / log(range.upperBound / range.lowerBound) }
        return (v - range.lowerBound) / (range.upperBound - range.lowerBound)
    }
    public func value(_ n: Double) -> Double {
        let n = min(max(n, 0), 1)
        let v = logarithmic ? range.lowerBound * pow(range.upperBound / range.lowerBound, n)
                            : range.lowerBound + n * (range.upperBound - range.lowerBound)
        switch unit { case .choice, .semitones: return v.rounded(); default: return v }
    }
    public func text(_ v: Double) -> String {
        switch unit {
        case .number: return String(format: "%.2f", v)
        case .decibels: return String(format: "%.1f dB", v)
        case .hertz: return v >= 1000 ? String(format: "%.1f kHz", v / 1000) : String(format: v < 10 ? "%.1f Hz" : "%.0f Hz", v)
        case .seconds: return v < 1 ? String(format: "%.0f ms", v * 1000) : String(format: "%.1f s", v)
        case .milliseconds: return String(format: "%.0f ms", v)
        case .percent: return String(format: "%.0f%%", v * 100)
        case .semitones: return String(format: "%+.0f st", v)
        case .cents: return String(format: "%.0f ct", v)
        case .ratio: return String(format: "%.1f:1", v)
        case .beats: return String(format: "%.2f beats", v)
        case .choice(let names): return names[min(max(Int(v), 0), names.count - 1)]
        }
    }
}

public struct AudioUnitRef: Codable, Equatable, Hashable, Sendable {
    public var type, subtype, manufacturer: UInt32
    public var name: String
    public init(type: UInt32, subtype: UInt32, manufacturer: UInt32, name: String) {
        self.type = type; self.subtype = subtype; self.manufacturer = manufacturer; self.name = name
    }
}

public enum SampleSource: Codable, Equatable, Hashable, Sendable {
    case sfz(library: String, path: String)
    case soundBank(library: String, path: String, program: Int, bank: Int)  // library "system" = built into macOS
    case file(String)                                                       // in the project's Audio folder
}

public enum InstrumentKind: String, Codable, Sendable { case synth, drums, sampler, audioUnit, pads }

public struct Instrument: Codable, Equatable, Sendable {
    public var id = UUID()
    public var kind: InstrumentKind
    public var name: String
    public var values: [Double]
    public var source: SampleSource?
    public var audioUnit: AudioUnitRef?
    public var state: Data?
    public var pads: [Pad]?             // sixteen, or one that is spread over the keyboard

    public init(_ kind: InstrumentKind, name: String, overrides: [String: Double] = [:]) {
        self.kind = kind; self.name = name
        values = Self.params(kind).map { overrides[$0.name] ?? $0.initial }
        for key in overrides.keys { precondition(Self.params(kind).contains { $0.name == key }, "Unknown parameter \(key)") }
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); kind = try c.decode(InstrumentKind.self, forKey: .kind); name = try c.decode(String.self, forKey: .name)
        values = try c.decode([Double].self, forKey: .values); source = try c.decodeIfPresent(SampleSource.self, forKey: .source); audioUnit = try c.decodeIfPresent(AudioUnitRef.self, forKey: .audioUnit)
        state = try c.decodeIfPresent(Data.self, forKey: .state); pads = try c.decodeIfPresent([Pad].self, forKey: .pads)
        let all = Self.params(kind); if values.count < all.count { values += all[values.count...].map(\.initial) }     // saved before these controls existed
    }
    /// Uses something the released versions before 0.8.0 would play differently.
    var isNewest: Bool { kind == .synth && values.count > 36 && values[36] != 0 }
    /// Uses something the released versions before 0.7.0 would play differently.
    var isNewer: Bool {
        if case .soundBank("system", _, _, let bank) = source { return bank != 0 }
        return kind == .synth && zip(values, params).dropFirst(27).contains { $0 != $1.initial }
    }
    public var params: [Param] { isSoundBank ? [] : Self.params(kind) }
    public var isSoundBank: Bool { if case .soundBank = source { return true } else { return false } }
    /// The four parameters the controller's second row of knobs moves.
    public var macros: [Int] {
        switch kind {
        case .synth: return [7, 8, 10, 13]
        case .drums: return [1, 4, 5, 6]
        case .sampler, .pads: return isSoundBank ? [] : [3, 1, 2, 0]
        case .audioUnit: return []
        }
    }
    /// Order must match the parameter enums in the C engine.
    public static func params(_ k: InstrumentKind) -> [Param] {
        let waves = Param.Unit.choice(["Saw", "Square", "Triangle", "Sine"])
        switch k {
        case .synth: return [
            Param("Wave 1", 0...3, 0, waves), Param("Wave 2", 0...3, 0, waves), Param("Osc 2 pitch", -24...24, 0, .semitones),
            Param("Detune", 0...50, 8, .cents), Param("Osc 2 mix", 0...1, 0.4, .percent), Param("Sub", 0...1, 0, .percent), Param("Noise", 0...1, 0, .percent),
            Param("Cutoff", 40...18000, 4000, .hertz, log: true), Param("Resonance", 0...1, 0.15, .percent), Param("Filter env", 0...6, 1.5),
            Param("Attack", 0.001...4, 0.005, .seconds, log: true), Param("Decay", 0.01...8, 0.6, .seconds, log: true), Param("Sustain", 0...1, 0.7, .percent), Param("Release", 0.01...8, 0.25, .seconds, log: true),
            Param("Filter attack", 0.001...4, 0.005, .seconds, log: true), Param("Filter decay", 0.01...8, 0.5, .seconds, log: true), Param("Filter sustain", 0...1, 0.3, .percent), Param("Filter release", 0.01...8, 0.3, .seconds, log: true),
            Param("LFO rate", 0.05...20, 5, .hertz, log: true), Param("Vibrato", 0...100, 0, .cents), Param("LFO to cutoff", 0...3, 0),
            Param("Glide", 0...1, 0, .seconds), Param("Voices", 0...1, 0, .choice(["Poly", "Mono"])), Param("Width", 0...1, 0.6, .percent), Param("Level", 0...1.5, 1, .percent),
            Param("FM", 0...1.5, 0), Param("Vel. to filter", 0...1, 0.3, .percent),
            // Added later. Their first values change nothing, so older songs sound the same.
            Param("Pulse width", 0.05...0.5, 0.5, .percent), Param("PWM", 0...1, 0, .percent), Param("Unison", 0...1, 0, .percent), Param("Low cut", 20...2000, 20, .hertz, log: true),
            Param("Slope", 0...1, 0, .choice(["12 dB", "24 dB"])), Param("Drive", 0...1, 0, .percent), Param("Chorus", 0...1, 0, .percent), Param("Pitch env", -24...24, 0, .semitones), Param("Tremolo", 0...1, 0, .percent),
            Param("Glide when", 0...1, 0, .choice(["Always", "Overlap"]))]      // on every note, or only when the next key goes down before the last is let go
        case .drums: return [
            Param("Tune", -12...12, 0, .semitones), Param("Kick decay", 0...1, 0.45, .percent), Param("Kick punch", 0...1, 0.5, .percent),
            Param("Snare tone", 0...1, 0.4, .percent), Param("Snare snap", 0...1, 0.5, .percent), Param("Hat decay", 0...1, 0.3, .percent),
            Param("Drive", 0...1, 0.1, .percent), Param("Level", 0...1.5, 1, .percent)]
        case .sampler, .pads: return [
            Param("Level", 0...1.5, 1, .percent), Param("Attack", 0...2, 0, .seconds), Param("Release", 0...4, 0, .seconds),
            Param("Cutoff", 80...20000, 20000, .hertz, log: true), Param("Tune", -12...12, 0, .semitones)]
        case .audioUnit: return []
        }
    }
}

public enum EffectKind: String, Codable, CaseIterable, Sendable {
    case eq, compressor, drive, chorus, delay, reverb, limiter, audioUnit, multiband, width, maximizer
    public var title: String {
        switch self {
        case .eq: "Channel EQ"; case .compressor: "Compressor"; case .drive: "Drive"; case .chorus: "Chorus"
        case .delay: "Delay"; case .reverb: "Reverb"; case .limiter: "Limiter"; case .audioUnit: "Audio Unit"
        case .multiband: "Multiband"; case .width: "Stereo Width"; case .maximizer: "Maximizer"
        }
    }
    public var params: [Param] {
        switch self {
        case .eq: [Param("Low cut", 20...1000, 20, .hertz, log: true), Param("Low freq", 30...600, 120, .hertz, log: true), Param("Low gain", -18...18, 0, .decibels),
                   Param("Mid freq", 100...8000, 1000, .hertz, log: true), Param("Mid gain", -18...18, 0, .decibels), Param("Mid Q", 0.2...10, 0.9, .number, log: true),
                   Param("High freq", 1500...16000, 8000, .hertz, log: true), Param("High gain", -18...18, 0, .decibels), Param("High cut", 1000...20000, 20000, .hertz, log: true)]
        case .compressor: [Param("Threshold", -60...0, -18, .decibels), Param("Ratio", 1...20, 3, .ratio, log: true), Param("Attack", 0.1...200, 10, .milliseconds, log: true),
                           Param("Release", 5...2000, 120, .milliseconds, log: true), Param("Make-up", 0...24, 0, .decibels), Param("Mix", 0...1, 1, .percent)]
        case .drive: [Param("Amount", 0...1, 0.35, .percent), Param("Tone", 500...18000, 8000, .hertz, log: true), Param("Mix", 0...1, 1, .percent)]
        case .chorus: [Param("Rate", 0.05...6, 0.6, .hertz, log: true), Param("Depth", 0...1, 0.5, .percent), Param("Mix", 0...1, 0.6, .percent)]
        case .delay: [Param("Time", 0.125...2, 0.75, .beats), Param("Feedback", 0...0.95, 0.35, .percent), Param("Tone", 500...18000, 5000, .hertz, log: true),
                      Param("Mix", 0...1, 0.3, .percent), Param("Mode", 0...1, 1, .choice(["Stereo", "Ping-pong"]))]
        case .reverb: [Param("Decay", 0.2...12, 1.8, .seconds, log: true), Param("Pre-delay", 0...150, 12, .milliseconds), Param("Damping", 800...18000, 6500, .hertz, log: true),
                       Param("Low cut", 20...600, 150, .hertz, log: true), Param("Mix", 0...1, 0.25, .percent)]
        case .limiter: [Param("Ceiling", -12...0, -0.3, .decibels), Param("Release", 10...1000, 120, .milliseconds, log: true), Param("Gain", 0...18, 0, .decibels)]
        case .multiband: [Param("Low split", 40...500, 120, .hertz, log: true), Param("High split", 1000...12000, 4000, .hertz, log: true),
                          Param("Low thresh.", -48...0, -20, .decibels), Param("Mid thresh.", -48...0, -22, .decibels), Param("High thresh.", -48...0, -26, .decibels),
                          Param("Ratio", 1...10, 2, .ratio, log: true), Param("Attack", 0.5...100, 15, .milliseconds, log: true), Param("Release", 20...1000, 150, .milliseconds, log: true),
                          Param("Low gain", -12...12, 0, .decibels), Param("Mid gain", -12...12, 0, .decibels), Param("High gain", -12...12, 0, .decibels)]
        case .width: [Param("Width", 0...2, 1, .percent), Param("Bass to middle", 20...400, 20, .hertz, log: true)]
        case .maximizer: [Param("Gain", -12...24, 0, .decibels), Param("Ceiling", -6...0, -1, .decibels), Param("Release", 10...1000, 150, .milliseconds, log: true)]
        case .audioUnit: []
        }
    }
}

public struct Effect: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var kind: EffectKind
    public var bypassed = false
    public var values: [Double]
    public var audioUnit: AudioUnitRef?
    public var state: Data?
    public init(_ kind: EffectKind, overrides: [String: Double] = [:]) {
        self.kind = kind; values = kind.params.map { overrides[$0.name] ?? $0.initial }
    }
    public init(audioUnit: AudioUnitRef) { kind = .audioUnit; values = []; self.audioUnit = audioUnit }
    public var title: String { audioUnit?.name ?? kind.title }
}

public struct Preset: Identifiable, Sendable {
    public var id: String { category + "/" + instrument.name }
    public let category: String
    public let instrument: Instrument
}

public enum Presets {
    static func synth(_ c: String, _ n: String, _ o: [String: Double]) -> Preset { Preset(category: c, instrument: Instrument(.synth, name: n, overrides: o)) }
    static func kit(_ n: String, _ o: [String: Double]) -> Preset { Preset(category: "Drum kits", instrument: Instrument(.drums, name: n, overrides: o)) }

    public static let drums: [Preset] = [
        kit("Eight-Oh Kit", ["Kick decay": 0.55, "Kick punch": 0.4]),
        kit("Long Boom Kit", ["Kick decay": 1, "Kick punch": 0.25, "Tune": -2, "Drive": 0.25]),
        kit("Tight Club Kit", ["Kick decay": 0.18, "Kick punch": 0.9, "Snare tone": 0.6, "Snare snap": 0.65, "Drive": 0.3]),
        kit("Dusty Kit", ["Kick decay": 0.3, "Snare tone": 0.15, "Snare snap": 0.35, "Hat decay": 0.15, "Drive": 0.7, "Tune": -3]),
    ]
    public static let synths: [Preset] = [
        synth("Keys", "Tine Piano", ["Wave 1": 3, "Wave 2": 3, "FM": 0.35, "Osc 2 pitch": 0, "Detune": 2, "Osc 2 mix": 0, "Cutoff": 9000, "Filter env": 0, "Decay": 2.5, "Sustain": 0, "Release": 0.35, "Filter decay": 0.7, "Filter sustain": 0.1]),
        synth("Keys", "Glass Bells", ["FM": 0.7, "Osc 2 pitch": 19, "Osc 2 mix": 0.1, "Cutoff": 14000, "Filter env": 0, "Decay": 4, "Sustain": 0, "Release": 2, "Filter decay": 1.2, "Filter sustain": 0]),
        synth("Keys", "Drawbar Organ", ["Wave 1": 3, "Wave 2": 3, "Osc 2 pitch": 12, "Osc 2 mix": 0.45, "Sub": 0.6, "Detune": 1, "Cutoff": 9000, "Filter env": 0, "Sustain": 1, "Release": 0.05, "Vibrato": 6, "LFO rate": 6.2, "Vel. to filter": 0]),
        synth("Bass", "Round Sub", ["Wave 1": 3, "Wave 2": 2, "Osc 2 mix": 0.25, "Sub": 0.5, "Cutoff": 700, "Filter env": 1, "Sustain": 0.9, "Release": 0.12, "Voices": 1, "Width": 0, "Glide": 0.04]),
        synth("Bass", "Rubber Bass", ["Wave 1": 1, "Osc 2 pitch": -12, "Osc 2 mix": 0.4, "Cutoff": 260, "Resonance": 0.45, "Filter env": 3.2, "Filter decay": 0.28, "Filter sustain": 0.05, "Sustain": 0.6, "Voices": 1, "Width": 0.1, "Release": 0.1]),
        synth("Bass", "Wide Reese", ["Detune": 28, "Osc 2 pitch": 0, "Osc 2 mix": 0.5, "Sub": 0.5, "Cutoff": 900, "Filter env": 0.5, "Sustain": 1, "Voices": 1, "LFO to cutoff": 0.4, "LFO rate": 0.4]),
        synth("Lead", "Saw Lead", ["Detune": 14, "Osc 2 mix": 0.5, "Cutoff": 6000, "Sustain": 0.85, "Voices": 1, "Glide": 0.06, "Vibrato": 5]),
        synth("Lead", "Soft Square", ["Wave 1": 1, "Wave 2": 2, "Cutoff": 2200, "Filter env": 0.8, "Attack": 0.02, "Sustain": 0.8, "Voices": 1, "Glide": 0.08, "Vibrato": 10, "Width": 0.2]),
        synth("Pads", "Warm Pad", ["Detune": 16, "Osc 2 pitch": -12, "Attack": 0.7, "Release": 1.8, "Sustain": 0.9, "Cutoff": 1100, "Filter env": 1.2, "Filter attack": 1.2, "Filter decay": 3, "Filter sustain": 0.6, "Width": 1, "LFO rate": 0.25, "LFO to cutoff": 0.3]),
        synth("Pads", "Air Strings", ["Detune": 20, "Osc 2 pitch": 12, "Osc 2 mix": 0.35, "Attack": 0.35, "Release": 1.1, "Sustain": 0.9, "Cutoff": 5200, "Filter env": 0.4, "Noise": 0.03, "Width": 1, "Vibrato": 4]),
        synth("Plucks", "Short Pluck", ["Cutoff": 700, "Resonance": 0.3, "Filter env": 4, "Filter decay": 0.22, "Filter sustain": 0, "Decay": 0.7, "Sustain": 0, "Release": 0.3, "Detune": 10]),
        synth("Plucks", "Mallet", ["Wave 1": 3, "Wave 2": 3, "FM": 0.2, "Osc 2 pitch": 24, "Osc 2 mix": 0, "Cutoff": 8000, "Filter env": 0, "Decay": 1, "Sustain": 0, "Release": 0.5, "Filter decay": 0.12, "Filter sustain": 0]),
    ] + SynthCatalog.all
    /// General MIDI sounds that every Mac already has. They are read in place, never copied or redistributed.
    public static let systemBankPath = "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
    /// Everything the Mac's own bank holds: the best known sounds first, in the order they were always listed.
    public static let system: [Preset] = SystemBank.all.map { s in
        var i = Instrument(.sampler, name: s.name); i.source = .soundBank(library: "system", path: systemBankPath, program: s.program, bank: s.bank)
        return Preset(category: s.category, instrument: i)
    }
}
