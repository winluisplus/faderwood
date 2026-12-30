import Foundation

/// A moment in a recording, pinned to a place. Between two of them the sound is stretched evenly.
public struct WarpPoint: Codable, Equatable, Hashable, Sendable {
    public var frame: Double           // in the recording, or in the stack of takes
    public var at: Double              // where it is heard, before the clip’s own stretch
    public init(frame: Double, at: Double) { self.frame = frame; self.at = at }
}

/// A clip with points plays an imaginary recording whose parts were already stretched: its offset counts frames of that one.
/// So moving, trimming, splitting, looping and stretching treat it like any other clip.
/// Before the first point and after the last nothing is stretched, and the first is always where it was recorded.
extension AudioContent {
    public static let shortestWarp = 480.0, warpRange = 0.25...4.0
    /// Whether any part lasts longer or shorter than it was recorded.
    public var isWarped: Bool { warp.contains { abs($0.at - $0.frame) > 0.01 } }
    /// Where a frame of the recording is heard, and which frame is heard at a place.
    public func warped(_ frame: Double) -> Double {
        guard let i = warp.lastIndex(where: { $0.frame <= frame }) else { return frame }
        let a = warp[i]; guard i + 1 < warp.count else { return a.at + frame - a.frame }
        let b = warp[i + 1]; return a.at + (frame - a.frame) * (b.at - a.at) / (b.frame - a.frame)
    }
    public func unwarped(_ at: Double) -> Double {
        guard let i = warp.lastIndex(where: { $0.at <= at }) else { return at }
        let a = warp[i]; guard i + 1 < warp.count else { return a.frame + at - a.at }
        let b = warp[i + 1]; return a.frame + (at - a.at) * (b.frame - a.frame) / (b.at - a.at)
    }
    /// How long the part after point `i` lasts compared with the recording.
    public func warpRatio(after i: Int) -> Double { i >= 0 && i + 1 < warp.count ? (warp[i + 1].at - warp[i].at) / (warp[i + 1].frame - warp[i].frame) : 1 }
    /// Only the points that make a difference to the sound.
    public var soundingWarp: [WarpPoint] {
        guard isWarped else { return [] }
        var out: [WarpPoint] = []
        for (i, p) in warp.enumerated() {
            let before = out.last.map { (p.at - $0.at) / (p.frame - $0.frame) } ?? 1
            if abs(before - warpRatio(after: i)) > 1e-9 { out.append(p) }
        }
        return out
    }

    /// Pins a frame where it is now. Gives the point’s place in the list; one that is already close is used instead.
    @discardableResult
    mutating func pin(_ frame: Double, near: Double = shortestWarp) -> Int {
        if let i = warp.indices.filter({ abs(warp[$0].frame - frame) < near }).min(by: { abs(warp[$0].frame - frame) < abs(warp[$1].frame - frame) }) { return i }
        let p = WarpPoint(frame: frame, at: warped(frame)), i = warp.firstIndex { $0.frame > frame } ?? warp.count
        warp.insert(p, at: i); return i
    }
    /// Moves a point between its neighbours, as far as the sound can be stretched. The ones around it stay.
    mutating func movePoint(_ i: Int, to at: Double) {
        guard i > 0, i + 1 < warp.count else { return }
        let a = warp[i - 1], b = warp[i + 1], l = warp[i].frame - a.frame, r = b.frame - warp[i].frame, least = Self.warpRange.lowerBound, most = Self.warpRange.upperBound
        let lo = max(a.at + l * least, b.at - r * most), hi = min(a.at + l * most, b.at - r * least)
        if lo <= hi { warp[i].at = min(max(at, lo), hi) }
    }
    /// The same points for one take, whose file has its own first frame.
    func warp(for t: Take) -> [WarpPoint] {
        let first = Double(t.start - t.skip), base = warped(first); guard isWarped else { return [] }
        let inside = warp.filter { $0.frame > first }.map { WarpPoint(frame: $0.frame - first, at: $0.at - base) }
        return inside.count < warp.count || !inside.isEmpty ? [WarpPoint(frame: 0, at: 0)] + inside : []
    }
    /// Makes sense of whatever a file holds.
    mutating func tidyWarp() {
        let limit = Double(1 << 40); var out: [WarpPoint] = []
        for var p in warp.sorted(by: { $0.frame < $1.frame }) where p.frame.isFinite && p.at.isFinite && p.frame >= 0 && p.frame <= limit {
            guard let l = out.last else { p.at = p.frame; out.append(p); continue }
            let d = p.frame - l.frame; guard d >= 1 else { continue }
            let r = (p.at - l.at) / d; if r < 1.0 / 64 || r > 64 { p.at = l.at + d }
            out.append(p)
        }
        warp = out
    }
}

extension Project {
    /// The part of the imaginary recording that a clip plays, or that it repeats.
    private func played(_ c: Clip, _ a: AudioContent) -> ClosedRange<Double> { let x = Double(a.offset); return x...(x + max(time(c).frames(c.loopLength ?? c.length) / a.stretch, 1)) }
    private mutating func editWarp(_ id: UUID, _ f: (inout AudioContent) -> Void) {
        guard let c = clip(id), case .audio(var a) = c.content else { return }
        // The clip’s edges are pinned first, so that nothing beyond the points around it ever moves.
        let r = played(c, a); a.pin(a.unwarped(r.lowerBound), near: 240); a.pin(a.unwarped(r.upperBound), near: 240)
        f(&a); withClip(id) { $0.content = .audio(a) }
    }
    /// The points a person can move: those inside the clip.
    public func warpPoints(_ c: Clip) -> [WarpPoint] {
        guard case .audio(let a) = c.content else { return [] }; let r = played(c, a)
        return a.warp.filter { $0.at > r.lowerBound + 240 && $0.at < r.upperBound - 240 }
    }
    public mutating func addWarp(_ id: UUID, frame: Double) { editWarp(id) { $0.pin(frame) } }
    public mutating func moveWarp(_ id: UUID, frame: Double, to at: Double) { editWarp(id) { a in let i = a.pin(frame); a.movePoint(i, to: at) } }
    public mutating func removeWarp(_ id: UUID, frame: Double) { editWarp(id) { a in if let i = a.warp.firstIndex(where: { $0.frame == frame }), i > 0, i + 1 < a.warp.count { a.warp.remove(at: i) } } }
    /// Back to the timing it was recorded with. The clip keeps its start and what it contains.
    public mutating func straighten(_ id: UUID) {
        guard let c = clip(id), case .audio(var a) = c.content, !a.warp.isEmpty else { return }
        let r = played(c, a), from = a.unwarped(r.lowerBound), k = (a.unwarped(r.upperBound) - from) / (r.upperBound - r.lowerBound), t = time(c)
        a.offset = max(0, Int(from.rounded())); a.warp = []
        withClip(id) { c in
            c.content = .audio(a); guard abs(k - 1) > 1e-6 else { return }
            c.length = max(1, t.ticks(t.frames(c.length) * k)); c.loopPhase = t.ticks(t.frames(c.loopPhase) * k); c.loopLength = c.loopLength.map { max(1, t.ticks(t.frames($0) * k)) }
        }
    }
}
