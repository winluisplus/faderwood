// Makes the sounds of the "808 Drums" pack from nothing but arithmetic: no recording of any machine is involved.
// Run from the project folder: swift scripts/make-808.swift
// It writes Support/Packs/808 Drums and the pack's entry in packs.json.
import AVFoundation

let rate = 48_000.0, over = 4                       // the metal is made four times finer, so its squares don't fold back as whistles
var seed: UInt64 = 808
func noise() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(Int64(bitPattern: seed)) / Double(Int64.max) }

struct Filter {                                     // the usual two-pole filters
    enum Kind { case low, high, band }
    var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, z1 = 0.0, z2 = 0.0
    init(_ k: Kind, _ hz: Double, _ q: Double = 0.707, rate r: Double = rate) {
        let w = 2 * Double.pi * hz / r, c = cos(w), al = sin(w) / (2 * q), a0 = 1 + al
        switch k { case .low: b0 = (1 - c) / 2; b1 = 1 - c; b2 = b0; case .high: b0 = (1 + c) / 2; b1 = -1 - c; b2 = b0; case .band: b0 = al; b2 = -al }
        b0 /= a0; b1 /= a0; b2 /= a0; a1 = -2 * c / a0; a2 = (1 - al) / a0
    }
    mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
}
/// `seconds` is how long a sound takes to fall by 60 dB.
func fall(_ t: Double, _ seconds: Double) -> Double { t < 0 ? 0 : exp(-6.908 * t / seconds) }
func make(_ seconds: Double, _ f: (Double) -> Double) -> [Double] { (0..<Int(seconds * rate)).map { f(Double($0) / rate) } }

/// A struck circuit that rings at one note, which starts high and drops at once.
func ring(_ seconds: Double, hz: Double, jump: Double, drop: Double, sag: Double = 0, decay: Double, drive: Double = 0) -> [Double] {
    var phase = 0.0
    return make(seconds) { t in
        let f = hz * (1 + jump * exp(-t / drop) + sag * exp(-t / 0.25)); phase += f / rate
        let y = sin(2 * .pi * phase) * fall(t, decay); return drive > 0 ? tanh(y * (1 + drive)) / tanh(1 + drive) : y
    }
}
func mix(_ a: [Double], _ b: [Double], _ g: Double = 1) -> [Double] { (0..<max(a.count, b.count)).map { ($0 < a.count ? a[$0] : 0) + ($0 < b.count ? b[$0] * g : 0) } }

/// Six squares that don't fit together: the metal in the hats and the cymbal.
func metal(_ seconds: Double, bands: [(hz: Double, q: Double, decay: Double, gain: Double)], cut: Double) -> [Double] {
    let hz = [205.3, 304.4, 369.6, 522.7, 540.0, 800.0], fine = rate * Double(over); var ph = hz.map { _ in (noise() + 1) / 2 }
    var f = bands.map { Filter(.band, $0.hz, $0.q, rate: fine) }, down = [Filter(.low, 19_000, 0.54, rate: fine), Filter(.low, 19_000, 1.31, rate: fine)], hi = [Filter(.high, cut), Filter(.high, cut)]
    return make(seconds) { t in
        var last = 0.0
        for _ in 0..<over {
            var x = 0.0; for i in hz.indices { ph[i] += hz[i] / fine; if ph[i] >= 1 { ph[i] -= 1 }; x += ph[i] < 0.5 ? 1 : -1 }
            var y = 0.0; for i in bands.indices { y += f[i].run(x) * bands[i].gain * fall(t, bands[i].decay) }
            last = down[1].run(down[0].run(y))
        }
        return hi[1].run(hi[0].run(last))
    }
}

func clap() -> [Double] {
    var a = Filter(.band, 1_050, 1.1), h = Filter(.high, 500)
    return make(0.75) { t in
        var e = 0.0; for k in 0..<3 { let u = t - Double(k) * 0.0105; if u >= 0, u < 0.0105 { e = exp(-u * 210) } }        // three quick hands
        if t >= 0.0315 { e = 0.95 * fall(t - 0.0315, 0.11) + 0.3 * fall(t - 0.0315, 0.65) }                             // and the room after them
        return h.run(a.run(noise())) * e
    }
}
func snare(tone: Double, snap: Double, length: Double) -> [Double] {
    var a = Filter(.high, 1_400), b = Filter(.low, 9_500), p = 0.0, q = 0.0
    return make(length + 0.12) { t in
        p += 178 * (1 + 0.35 * exp(-t / 0.006)) / rate; q += 331 * (1 + 0.2 * exp(-t / 0.006)) / rate
        return (sin(2 * .pi * p) * fall(t, 0.28) + 0.55 * sin(2 * .pi * q) * fall(t, 0.16)) * tone + b.run(a.run(noise())) * fall(t, length) * snap
    }
}
func rim() -> [Double] {
    var h = Filter(.high, 380)
    return make(0.09) { t in h.run(tanh(3 * (sin(2 * .pi * 1_667 * t) * fall(t, 0.035) + 0.8 * sin(2 * .pi * 455 * t) * fall(t, 0.05)))) }
}
func cowbell() -> [Double] {
    let fine = rate * Double(over); var a = 0.0, b = 0.25, f = Filter(.band, 1_900, 0.55, rate: fine), l = Filter(.low, 17_000, rate: fine), h = Filter(.high, 450)
    return make(0.85) { t in
        var y = 0.0; for _ in 0..<over { a += 540 / fine; b += 800 / fine; a -= a >= 1 ? 1 : 0; b -= b >= 1 ? 1 : 0; y = l.run(f.run((a < 0.5 ? 1 : -1) + (b < 0.5 ? 1 : -1))) }
        return h.run(y) * (0.6 * fall(t, 0.07) + 0.4 * fall(t, 0.8))
    }
}
func shaken() -> [Double] { var a = Filter(.high, 5_200), b = Filter(.high, 5_200); return make(0.11) { t in b.run(a.run(noise())) * (t < 0.012 ? t / 0.012 : fall(t - 0.012, 0.06)) } }
func tom(_ hz: Double) -> [Double] {
    var l = Filter(.low, 900); let skin = make(0.5) { t in l.run(noise()) * fall(t, 0.3) }
    return mix(ring(0.95, hz: hz, jump: 0.5, drop: 0.018, sag: 0.09, decay: 0.75), skin, 0.12)
}
func kick(_ seconds: Double, decay: Double, drive: Double) -> [Double] {
    var l = Filter(.low, 3_200); let click = make(0.012) { t in l.run(t < 0.0008 ? 1 : 0) * fall(t, 0.012) }
    return mix(ring(seconds, hz: 49, jump: 2.6, drop: 0.009, sag: 0.13, decay: decay, drive: drive), click, 0.5)
}

/// Rounds off the highest peaks, so that a short sound is as loud as it looks.
func press(_ x: [Double], _ k: Double, cut: Double = 60) -> [Double] { let top = x.map(abs).max()!; var a = Filter(.high, cut), b = Filter(.high, cut); return x.map { b.run(a.run(tanh($0 / top * k) / tanh(k))) } }

let sounds: [(Int, String, Double, Int?, [Double])] = [          // pad, name, peak, choke group, sound
    (36, "Boom", 0.9, nil, kick(2.6, decay: 2.5, drive: 0.5)), (37, "Rim", 0.6, nil, rim()),
    (38, "Snare", 0.8, nil, press(snare(tone: 1, snap: 0.75, length: 0.3), 1.8)), (39, "Clap", 0.72, nil, press(clap(), 2.2)),
    (40, "Snappy", 0.8, nil, press(snare(tone: 0.5, snap: 1.3, length: 0.45), 2)), (41, "Low Tom", 0.72, nil, tom(82)),
    (42, "Hat", 0.42, 1, press(metal(0.2, bands: [(10_000, 1.2, 0.17, 1)], cut: 6_800), 3, cut: 5_000)), (43, "Punch", 0.9, nil, kick(0.5, decay: 0.45, drive: 0.8)),
    (44, "Tight Hat", 0.4, 1, press(metal(0.11, bands: [(11_000, 1.4, 0.09, 1)], cut: 8_000), 3, cut: 6_000)), (45, "Mid Tom", 0.72, nil, tom(122)),
    (46, "Open Hat", 0.4, 1, press(metal(0.8, bands: [(9_500, 1.1, 0.7, 1)], cut: 6_500), 2, cut: 5_000)), (47, "Cowbell", 0.42, nil, press(cowbell(), 2.5, cut: 400)),
    (48, "High Tom", 0.55, nil, tom(168)), (49, "Cymbal", 0.5, nil, press(metal(2.6, bands: [(3_400, 1.4, 1.1, 0.55), (7_400, 1.0, 2.4, 1), (10_500, 1.5, 0.7, 0.8)], cut: 2_600), 2.5, cut: 2_000)),
    (50, "Clave", 0.48, nil, make(0.13) { t in sin(2 * .pi * 2_480 * t) * fall(t, 0.09) }), (51, "Maracas", 0.42, nil, press(shaken(), 2.5)),
]

let name = "808 Drums", packs = URL(fileURLWithPath: "Support/Packs"), folder = packs.appendingPathComponent(name)
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var list: [String] = []
for (pad, n, peak, choke, raw) in sounds {
    let top = raw.map(abs).max()!, fade = Double(min(raw.count / 5, 1_440))
    let x = raw.enumerated().map { i, y in Float(y / top * peak * min(1, Double(raw.count - 1 - i) / fade)) }
    let file = "\(name)/\(pad) \(n).caf", url = packs.appendingPathComponent(file); try? FileManager.default.removeItem(at: url)
    let out = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVEncoderBitDepthHintKey: 16])
    let b = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: AVAudioFrameCount(x.count))!; b.frameLength = b.frameCapacity
    x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }; try out.write(from: b)
    list.append(#"{"pitch": \#(pad), "name": "\#(n)", "file": "\#(file)", \#(choke.map { #""choke": \#($0), "# } ?? "")"from": "Faderwood scripts/make-808.swift"}"#)
}
// Put in as text, so the other packs' lines stay as they are.
let index = packs.appendingPathComponent("packs.json"); var json = try String(contentsOf: index, encoding: .utf8)
let entry = #"{"name": "\#(name)", "credit": "Made for Faderwood (CC0)", "sounds": [\#(list.joined(separator: ", "))]}"#
if !json.contains("\"name\": \"\(name)\""), let end = json.lastIndex(of: "]") { json.replaceSubrange(end..., with: ", " + entry + "]\n"); try json.write(to: index, atomically: true, encoding: .utf8) }
print("Made \(sounds.count) sounds")
