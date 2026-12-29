import Foundation

/// Loudness of a mix in LUFS, from its energy in every 100 ms (EBU R 128).
public struct LoudnessMeter: Sendable, Equatable {
    private var energy: [Float] = [], joined: [Float] = []      // joined: 400 ms, starting every 100 ms
    public private(set) var peak: Float = 0
    public init() {}
    public mutating func add(energy e: Float, peak p: Float) {
        energy.append(e.isFinite ? e : 0); peak = max(peak, p)
        if energy.count >= 4 { joined.append(energy.suffix(4).reduce(0, +) / 4) }
    }
    static func lufs(_ e: Double) -> Double { e > 0 ? -0.691 + 10 * log10(e) : -.infinity }
    private func recent(_ n: Int) -> Double? { energy.count < n ? nil : Self.lufs(energy.suffix(n).reduce(0) { $0 + Double($1) } / Double(n)) }
    /// The last 400 ms, and the last 3 seconds.
    public var momentary: Double? { recent(4) }
    public var shortTerm: Double? { recent(30) }
    /// The whole song. Silence and quiet passages don't count. Nil until something has been heard.
    public var integrated: Double? {
        func mean(above gate: Double) -> Double? {
            let limit = Float(pow(10, (gate + 0.691) / 10)); var sum = 0.0, n = 0
            for e in joined where e > limit { sum += Double(e); n += 1 }
            return n > 0 ? sum / Double(n) : nil
        }
        return mean(above: -70).flatMap { mean(above: Self.lufs($0) - 10) }.map(Self.lufs)
    }
    /// Highest peak in dB, counting what lies between samples.
    public var truePeak: Double? { peak > 0 ? 20 * log10(Double(peak)) : nil }
}

/// Ready-made chains for the master.
public enum Mastering: String, CaseIterable, Sendable {
    case clean = "Clean", warm = "Warm", punchy = "Punchy", wide = "Wide"
    public var effects: [Effect] {
        let end = Effect(.maximizer)
        switch self {
        case .clean: return [Effect(.eq, overrides: ["Low cut": 25]), end]
        case .warm: return [Effect(.eq, overrides: ["Low cut": 25, "Low gain": 1.5, "High freq": 9000, "High gain": -1]), Effect(.drive, overrides: ["Amount": 0.12, "Tone": 16000, "Mix": 0.25]), Effect(.multiband, overrides: ["Ratio": 1.6]), end]
        case .punchy: return [Effect(.eq, overrides: ["Low cut": 28, "Mid freq": 350, "Mid gain": -1.5, "High freq": 9000, "High gain": 1.5]), Effect(.multiband, overrides: ["Ratio": 2.5, "Attack": 30, "Release": 110, "Low gain": 1, "High gain": 1]), end]
        case .wide: return [Effect(.eq, overrides: ["Low cut": 25, "High freq": 10000, "High gain": 1.5]), Effect(.width, overrides: ["Width": 1.3, "Bass to middle": 140]), Effect(.multiband, overrides: ["Ratio": 1.8]), end]
        }
    }
}
