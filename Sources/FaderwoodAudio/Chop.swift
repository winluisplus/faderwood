import FaderwoodCore
import FaderwoodDSP
import Foundation

extension AudioSource {
    /// One sample with its channels mixed together.
    func mono(_ f: Int) -> Float {
        var x: Float = 0
        for c in 0..<channels { let i = f * channels + c; x += raw.f32.map { $0[i] } ?? Float(raw.i16[i]) / 32768 }
        return x / Float(channels)
    }
    /// Loudest sample of a stretch, for drawing up close.
    public func peak(_ from: Int, _ to: Int) -> Float { var t: Float = 0; for f in max(from, 0)..<max(min(to, frames), max(from, 0)) { t = max(t, abs(mono(f))) }; return t }
}

/// Finds where sounds begin and end.
public enum Chop {
    private static let hop = 120        // 2.5 ms
    private static func levels(_ s: AudioSource, _ r: Range<Int>) -> [Float] {
        stride(from: r.lowerBound, to: r.upperBound, by: hop).map { a in
            let b = min(a + hop, r.upperBound); var e: Float = 0
            for f in a..<b { let x = s.mono(f); e += x * x }
            return 10 * log10(e / Float(b - a) + 1e-12)
        }
    }
    /// The part of a recording with sound in it, or nil when there is only silence or faint noise.
    public static func sound(in s: AudioSource) -> Range<Int>? {
        let l = levels(s, 0..<s.frames); guard let top = l.max(), top > -55 else { return nil }
        // Room noise sits far below the voice: whatever is 40 dB down, or within 6 dB of the quietest tenth, is not part of it.
        let floor = l.sorted()[l.count / 10], gate = max(top - 40, min(floor + 6, top - 15))
        guard let a = l.firstIndex(where: { $0 > gate }), let b = l.lastIndex(where: { $0 > gate }) else { return nil }
        return max(a * hop - 240, 0)..<min((b + 1) * hop + 2_400, s.frames)
    }
    /// Where each hit or syllable starts, at most `most`, the clearest ones first chosen. Always begins with the start of the range.
    public static func hits(in s: AudioSource, _ r: Range<Int>, most: Int = Pad.count) -> [Int] {
        let l = levels(s, r); guard l.count > 8, let top = l.max(), top > -60 else { return [r.lowerBound] }
        let v = l.map { max($0, top - 45) }
        let rise = v.indices.map { k -> Float in k < 1 ? 0 : v[k..<min(k + 3, v.count)].max()! - v[max(0, k - 8)..<k].reduce(0, +) / Float(k - max(0, k - 8)) }
        var found: [(Int, Float)] = []
        let gap = 24                    // 60 ms
        for k in rise.indices where rise[k] > 7 && v[k..<min(k + 8, v.count)].max()! > top - 30 && rise[k] >= rise[max(0, k - gap)...min(k + gap, rise.count - 1)].max()! {
            if let last = found.last, k - last.0 < gap { continue }
            found.append((k, rise[k]))
        }
        let chosen = found.sorted { $0.1 > $1.1 }.prefix(most).map(\.0).sorted().map { k -> Int in
            // Step to the sample itself: the first that reaches a tenth of the hit, less 1 ms.
            let a = r.lowerBound + max(k - 1, 0) * hop, b = min(a + hop * 8, r.upperBound), limit = s.peak(a, b) / 10
            return max((a..<b).first { abs(s.mono($0)) >= limit }! - 48, r.lowerBound)
        }
        guard let first = chosen.first else { return [r.lowerBound] }
        // What comes before the first hit is only a part of its own when something is heard there.
        if first - r.lowerBound < gap * hop || s.peak(r.lowerBound, first - 240) < 0.03 * s.peak(r.lowerBound, r.upperBound) { return chosen }
        return ([r.lowerBound] + chosen).prefix(most).map { $0 }
    }
    /// The millisecond in which a hit found by `hits` really starts, also when the sound before it still rings.
    public static func start(of hit: Int, in s: AudioSource) -> Int {
        let step = 48, from = max(hit - 480, 0), l = stride(from: from, to: min(hit + 960, s.frames), by: step).map { s.peak($0, $0 + step) }; guard l.count > 10 else { return hit }
        let rise = (8..<l.count).map { l[$0] - l[($0 - 8)..<$0].max()! }; guard let top = rise.max(), top > 0 else { return hit }
        return from + (8 + rise.firstIndex { $0 > top / 4 }!) * step
    }
    public static func parts(_ r: Range<Int>, _ n: Int) -> [Int] { (0..<n).map { r.lowerBound + r.count * $0 / n } }
}

extension ZoneSet {
    /// Pads in engine form. `source` gives nil for a recording that is missing; that pad stays silent.
    convenience init(pads: [Pad], source: (String) -> AudioSource?) {
        // The drum machine’s cowbell is the one lane of a beat above the sixteen pads; the percussion pad plays it.
        let lanes = pads.enumerated().map { ($0, $1, Pad.firstPitch + $0) } + (pads.count == Pad.count ? [(11, pads[11], 56)] : [])
        self.init(lanes.compactMap { i, p, pitch -> (SFZRegion, AudioSource)? in
            guard let f = p.file, let s = source(f) else { return nil }
            let end = min(max(p.end, 0), s.frames), start = min(max(p.start, 0), end); guard end - start > 1 else { return nil }
            var r = SFZRegion(); let kit = pads.count > 1
            if kit { r.lokey = pitch; r.hikey = pitch; r.keytrack = 0; r.group = p.choke > 0 ? p.choke : 100 + i; r.offBy = r.group } else { r.root = 60 }
            r.tune = Double(p.tune * 100 + p.cents); r.volume = p.gain; r.pan = p.pan * 100
            r.attack = p.attack; r.release = p.release; r.veltrack = p.velocity * 100
            r.offset = start; r.end = end - 1; r.reversed = p.reversed
            switch p.play { case .oneShot: r.loopMode = kit ? "one_shot" : nil; case .hold: break; case .loop: r.loopStart = start; r.loopEnd = end }
            return (r, s)
        }, fetch: false)
        for (z, s) in zip(zones, sources) { var raw = s.raw; let from = z.offset, n = min(z.end - z.offset, 48_000 * 30); DispatchQueue.global(qos: .userInitiated).async { ov_prefetch(&raw, from, n); withExtendedLifetime(s) {} } }
    }
}
