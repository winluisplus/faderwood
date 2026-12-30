import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI

/// The timing of a recording. Click to pin a moment, then drag it: only the parts on either side of it stretch.
final class TimingView: StudioView {
    override var showsLevels: Bool { false }
    private struct Drag { let frame: Double, piece: Int, x: CGFloat, before: Clip, isNew: Bool; var moved = false }
    private var drag: Drag?
    private let top: CGFloat = 16
    init(_ s: Studio) { super.init(s, span: s.editorSpan) }
    required init?(coder: NSCoder) { fatalError() }

    private var clip: Clip? { studio.openClip.flatMap(studio.project.clip) }
    private var audio: AudioContent? { if case .audio(let a)? = clip?.content { return a }; return nil }
    private func x(sample: Double) -> CGFloat { CGFloat(studio.project.exactTicks(sample)) * span.pointsPerTick - span.scroll }
    private func sample(_ x: CGFloat) -> Double { studio.project.exactSamples(Double((x + span.scroll) / span.pointsPerTick)) }
    func x(_ frame: Double, _ k: AudioPiece) -> CGFloat { x(sample: k.sample(of: frame)) }
    /// Where each point is on screen. A loop shows it every time round.
    private func marks(_ c: Clip) -> [(point: WarpPoint, piece: Int, x: CGFloat)] {
        let ks = studio.project.stackPieces(c), points = studio.project.warpPoints(c)
        return ks.indices.flatMap { i in points.compactMap { p in
            let s = ks[i].sample(of: p.frame), end = i + 1 < ks.count ? ks[i + 1].start : ks[i].start + ks[i].length
            return s >= Double(ks[i].start) && s < Double(end) ? (p, i, x(sample: s)) : nil
        } }
    }

    override func draw(_ d: NSRect) {
        guard let c = clip, let a = audio else { return }
        let p = studio.project, color = Theme.track(p.track(ofClip: c.id)?.color ?? 0), pieces = p.audioPieces(c), ks = p.stackPieces(c), low = bounds.height
        Theme.well.setFill(); bounds.fill()
        let from = max(span.x(c.start), 0), to = min(span.x(c.end), bounds.width); guard to > from else { return }
        Theme.raised.setFill(); NSRect(x: from, y: top, width: to - from, height: low - top).fill()
        // The parts that were stretched, and by how much.
        for (n, k) in ks.enumerated() {
            let end = n + 1 < ks.count ? ks[n + 1].start : k.start + k.length
            for i in a.warp.indices.dropLast() {
                let r = a.warpRatio(after: i); guard abs(r - 1) > 0.0005 else { continue }
                let u = max(x(a.warp[i].frame, k), x(sample: Double(k.start))), v = min(x(a.warp[i + 1].frame, k), x(sample: Double(end))); guard v > u else { continue }
                (r > 1 ? Theme.accent : Theme.warning).withAlphaComponent(0.13).setFill(); NSRect(x: u, y: top, width: v - u, height: low - top).fill()
                if v - u > 40 { label("\(Int((r * 100).rounded()))%", NSRect(x: u + 6, y: low - 17, width: v - u - 8, height: 14), Theme.secondary, Theme.nsValue) }
            }
        }
        for l in gridLines(span, p, width: bounds.width) {
            (l.isBar ? Theme.barLine : Theme.hairline).setFill(); NSRect(x: span.x(l.tick).rounded(), y: 0, width: 1, height: low).fill()
            if let n = l.number { label("\(n)", NSRect(x: span.x(l.tick) + 4, y: 1, width: 50, height: 14), Theme.secondary, Theme.nsValue) }
        }
        let waves = Dictionary(a.files.map { ($0, studio.waveform($0)) }, uniquingKeysWith: { x, _ in x }), line = NSBezierPath(), middle = (top + low) / 2; var n = 0
        for px in stride(from: from.rounded(.up), to: to, by: 1) {
            let s = sample(px); while n + 1 < pieces.count, Double(pieces[n + 1].start) <= s { n += 1 }
            guard n < pieces.count, s >= Double(pieces[n].start) - 1, s < Double(pieces[n].start + pieces[n].length), let w = waves[pieces[n].content.file] ?? nil else { continue }
            let i = Int(pieces[n].recorded(at: s) / 256), j = max(i + 1, Int(pieces[n].recorded(at: sample(px + 1)) / 256)); guard i >= 0, i < w.count else { continue }
            let h = max(CGFloat(min(Double(w[i..<min(j, w.count)].max() ?? 0) * pow(10, pieces[n].content.gain / 20), 1)) * (low - top - 44) / 2, 0.5)
            line.move(to: NSPoint(x: px + 0.5, y: middle - h)); line.line(to: NSPoint(x: px + 0.5, y: middle + h))
        }
        color.setStroke(); line.stroke()
        if a.files.contains(where: studio.engine.missingFiles.contains) { label("The audio file is missing.", NSRect(x: from + Theme.pad, y: top + Theme.pad, width: 300, height: 16), Theme.secondary) }
        for m in marks(c) {
            let on = drag?.frame == m.point.frame; (on ? Theme.accent : Theme.text).setFill()
            NSRect(x: m.x.rounded(), y: top, width: 1, height: low - top).fill()
            let h = NSBezierPath(); h.move(to: NSPoint(x: m.x - 5, y: top)); h.line(to: NSPoint(x: m.x + 6, y: top)); h.line(to: NSPoint(x: m.x + 0.5, y: top + 9)); h.close(); h.fill()
        }
    }

    private func mark(_ q: CGPoint) -> (point: WarpPoint, piece: Int, x: CGFloat)? { clip.flatMap { marks($0).filter { abs($0.x - q.x) < 6 }.min { abs($0.x - q.x) < abs($1.x - q.x) } } }
    /// The moment under the mouse, or the hit right beside it.
    private func moment(_ q: CGPoint, _ e: NSEvent?) -> (frame: Double, piece: Int)? {
        guard let c = clip, let a = audio else { return nil }
        let ks = studio.project.stackPieces(c), s = sample(q.x); guard let i = ks.lastIndex(where: { Double($0.start) <= s && s < Double($0.start + $0.length) }) else { return nil }
        let f = ks[i].recorded(at: s); if e?.modifierFlags.contains(.control) == true { return (f, i) }
        let t = a.take(at: Int(f)), into = t.map { $0.start - $0.skip } ?? 0, reach = abs(ks[i].recorded(at: sample(q.x + 8)) - f)
        guard let o = studio.engine.source(t?.file ?? a.file) else { return (f, i) }
        let at = Int(f) - into, r = max(at - 14_400, 0)..<max(min(at + 14_400, o.frames), max(at - 14_400, 0)); guard r.count > 2_400 else { return (f, i) }
        let hit = Chop.hits(in: o, r).filter { $0 > r.lowerBound && abs(Double($0 - at)) < reach }.min { abs($0 - at) < abs($1 - at) }
        return (hit.map { Double(Chop.start(of: $0, in: o) + into) } ?? f, i)
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); guard let c = clip else { return }; let q = point(e)
        if q.y < top { studio.seek(snapped(span.tick(q.x), e)); return }
        if let m = mark(q) {
            if e.clickCount == 2 { studio.edit("Remove Point") { $0.removeWarp(c.id, frame: m.point.frame) }; return }
            drag = Drag(frame: m.point.frame, piece: m.piece, x: q.x - m.x, before: c, isNew: false); needsDisplay = true
        } else if e.clickCount == 1, let m = moment(q, e) {
            studio.edit("Add Point", key: "warp") { $0.addWarp(c.id, frame: m.frame) }
            if let now = clip, let near = studio.project.warpPoints(now).min(by: { abs($0.frame - m.frame) < abs($1.frame - m.frame) }), abs(near.frame - m.frame) < AudioContent.shortestWarp { drag = Drag(frame: near.frame, piece: m.piece, x: 0, before: now, isNew: true) }
        }
    }
    override func mouseDragged(with e: NSEvent) {
        guard var g = drag else { return }; let q = point(e), p = studio.project, ks = p.stackPieces(g.before); guard ks.indices.contains(g.piece) else { return }
        if !g.moved { guard abs(q.x - g.x - x(g.frame, ks[g.piece])) > 3 else { return }; g.moved = true; drag = g }
        let s = p.exactSamples(Double(snapped(span.tick(q.x - g.x), e)))
        // Where the tempo changes, the clip goes on at another speed; a loop that starts over is somewhere else.
        var i = g.piece
        while i + 1 < ks.count, !ks[i + 1].isRepeat, Double(ks[i + 1].start) <= s { i += 1 }
        while i > 0, !ks[i].isRepeat, Double(ks[i].start) > s { i -= 1 }
        let at = (s - Double(ks[i].start) + Double(ks[i].offset)) / ks[i].content.stretch
        studio.edit(g.isNew ? "Stretch Part" : "Move Point", key: "warp") { $0.withClip(g.before.id) { $0 = g.before }; $0.moveWarp(g.before.id, frame: g.frame, to: at) }
    }
    override func mouseUp(with e: NSEvent) { drag = nil; needsDisplay = true; studio.endEdit() }
    override func menu(for e: NSEvent) -> NSMenu? {
        let q = point(e); guard let c = clip, q.y >= top else { return nil }; let s = studio
        if let m = mark(q) { return menu([("Remove Point", true, { s.edit("Remove Point") { $0.removeWarp(c.id, frame: m.point.frame) } })]) }
        guard let m = moment(q, nil) else { return nil }
        return menu([("Add Point", true, { s.edit("Add Point") { $0.addWarp(c.id, frame: m.frame) } })])
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    override func mouseExited(with e: NSEvent) { NSCursor.arrow.set() }
    override func mouseMoved(with e: NSEvent) { (mark(point(e)) != nil ? NSCursor.resizeLeftRight : .arrow).set() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Timing of the clip, \(clip.map { studio.project.warpPoints($0).count } ?? 0) points. Click to pin a moment, drag a point to stretch the parts beside it." }
}

/// The controls above the timing.
struct TimingControls: View {
    @EnvironmentObject var studio: Studio
    let clip: Clip, audio: AudioContent
    var body: some View {
        Text("Click a hit to pin it, then drag it into time. Double-click a point to remove it.").foregroundStyle(Theme.secondary.ui).lineLimit(1)
        Button("Reset") { studio.edit("Reset Timing") { $0.straighten(clip.id) } }.fixedSize().disabled(audio.warp.isEmpty).help("Back to the timing it was recorded with")
    }
}
