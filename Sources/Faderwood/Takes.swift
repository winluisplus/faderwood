import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI

extension Studio {
    /// Which side of an audio clip the editor shows.
    enum ClipSide { case clip, takes, timing, notes }
    func side(_ a: AudioContent) -> ClipSide { tuning ? .notes : timing ? .timing : !a.takes.isEmpty && comping ? .takes : .clip }
    func show(_ s: ClipSide) { tuning = s == .notes; timing = s == .timing; if s == .clip || s == .takes { comping = s == .takes } }

    func useTake(_ clip: UUID, _ take: UUID) { edit("Use Take") { $0.editTakes(clip) { a in if let t = a.takes.first(where: { $0.id == take }) { a.choose(take, from: t.start, to: t.end, snapping: false) } } } }
    func deleteTake(_ clip: UUID, _ take: UUID) { edit("Delete Take") { $0.removeTake(take, from: clip) } }
    func flatten(_ clip: UUID) { edit("Flatten Takes") { p in let made = p.flattenTakes(clip); if !made.isEmpty { selectedClips = made; if openClip == clip { openClip = p.track(ofClip: made.first!)?.clips.filter { made.contains($0.id) }.min { $0.start < $1.start }?.id } } } }
    /// While a track records, what is already there stays quiet, so a new take isn’t sung against the last one.
    var heardProject: Project {
        var p = project; if options.clickOnlyWhileRecording, recordClock == nil { p.metronome = false }
        guard recordClock != nil else { return p }
        for id in takeTracks where p.channel(id)?.kind == .audio { p.withChannel(id) { for i in $0.clips.indices { $0.clips[i].muted = true } } }
        return p
    }
}

/// The takes of a clip, one above the other. Drag across a take to hear that part of it; click to swap a whole part.
final class TakesView: StudioView {
    override var showsLevels: Bool { false }
    private enum Drag { case none, swipe(UUID, AudioPiece, Int, CGFloat, AudioContent, Bool), cut(Int, AudioPiece, AudioContent) }
    private var drag = Drag.none, scrollY: CGFloat = 0, shown: (UUID, Int)?
    private let names: CGFloat = 108, top: CGFloat = 16
    init(_ s: Studio) { super.init(s, span: s.editorSpan) }
    required init?(coder: NSCoder) { fatalError() }

    private var clip: Clip? { studio.openClip.flatMap(studio.project.clip) }
    private var audio: AudioContent? { if case .audio(let a)? = clip?.content, !a.takes.isEmpty { return a }; return nil }
    private var row: CGFloat { max(36, min(76, (bounds.height - top) / CGFloat(max(audio?.takes.count ?? 1, 1)))) }
    override var headX: CGFloat { let v = names + span.x(editorTick); return v < names ? -1 : v }
    private func x(sample: Double) -> CGFloat { names + CGFloat(studio.project.exactTicks(sample)) * span.pointsPerTick - span.scroll }
    private func sample(_ x: CGFloat) -> Double { studio.project.exactSamples(Double((x - names + span.scroll) / span.pointsPerTick)) }
    /// Where a frame of the stack is drawn, in one stretch of the clip.
    func x(_ frame: Int, _ k: AudioPiece) -> CGFloat { x(sample: k.sample(of: Double(frame))) }
    func rowRect(_ i: Int) -> NSRect { NSRect(x: names, y: top + CGFloat(i) * row - scrollY, width: bounds.width - names, height: row - 1) }
    private func clamp() { scrollY = min(max(scrollY, 0), max(CGFloat(audio?.takes.count ?? 0) * row - (bounds.height - top), 0)) }
    override func layout() { super.layout(); clamp() }
    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) || abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || e.modifierFlags.contains(.shift) { super.scrollWheel(with: e); return }
        scrollY -= e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12); clamp(); needsDisplay = true
    }

    override func draw(_ d: NSRect) {
        guard let c = clip, let a = audio else { return }
        if shown?.0 != c.id || shown!.1 < a.takes.count { scrollY = .greatestFiniteMagnitude }; shown = (c.id, a.takes.count); clamp()       // the newest take comes into view
        let g = NSGraphicsContext.current!.cgContext, p = studio.project, color = Theme.track(p.track(ofClip: c.id)?.color ?? 0), ks = p.stackPieces(c)
        Theme.well.setFill(); bounds.fill()
        g.saveGState(); NSBezierPath(rect: NSRect(x: names, y: 0, width: bounds.width - names, height: bounds.height)).addClip(); g.translateBy(x: names, y: 0)
        for l in gridLines(span, p, width: bounds.width - names) {
            (l.isBar ? Theme.barLine : Theme.hairline).setFill(); NSRect(x: span.x(l.tick).rounded(), y: 0, width: 1, height: bounds.height).fill()
            if let n = l.number { label("\(n)", NSRect(x: span.x(l.tick) + 4, y: 1, width: 50, height: 14), Theme.secondary, Theme.nsValue) }
        }
        g.translateBy(x: -names, y: 0); NSBezierPath(rect: NSRect(x: names, y: top, width: bounds.width - names, height: bounds.height)).addClip()
        for (i, t) in a.takes.enumerated() {
            let r = rowRect(i); guard r.maxY > top, r.minY < bounds.height else { continue }
            Theme.line.setFill(); NSRect(x: 0, y: r.maxY, width: bounds.width, height: 1).fill()
            let w = studio.waveform(t.file), gain = Float(pow(10, (a.gain + t.gain) / 20)), missing = studio.engine.missingFiles.contains(t.file)
            for k in ks {
                let from = max(x(t.start, k), x(sample: Double(k.start))), to = min(x(t.end, k), x(sample: Double(k.start + k.length))); guard to > from else { continue }
                let box = NSRect(x: from, y: r.minY + 2, width: to - from, height: r.height - 3)
                Theme.raised.setFill(); NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
                for q in a.parts.indices where a.parts[q].take == t.id {
                    let u = max(x(a.parts[q].from, k), from), v = min(q + 1 < a.parts.count ? x(a.parts[q + 1].from, k) : to, to); guard v > u else { continue }
                    (color.blended(withFraction: 0.35, of: .black) ?? color).setFill(); NSBezierPath(roundedRect: NSRect(x: u, y: box.minY, width: v - u, height: box.height), xRadius: 3, yRadius: 3).fill()
                }
                if missing { label("File missing", box.insetBy(dx: 6, dy: 4), Theme.paper); continue }
                guard let w else { continue }
                let quiet = NSBezierPath(), heard = NSBezierPath()
                for px in stride(from: max(from, names).rounded(), to: min(to, bounds.width), by: 1) {
                    let f = Int(k.recorded(at: sample(px))), n = f - t.start + t.skip, j = max(n / 256 + 1, (Int(k.recorded(at: sample(px + 1))) - t.start + t.skip) / 256)
                    guard n >= 0, n / 256 < w.count else { continue }
                    let h = max(CGFloat(min((w[n / 256..<min(j, w.count)].max() ?? 0) * gain, 1)) * (box.height - 6) / 2, 0.5), path = a.take(at: f)?.id == t.id ? heard : quiet
                    path.move(to: NSPoint(x: px + 0.5, y: box.midY - h)); path.line(to: NSPoint(x: px + 0.5, y: box.midY + h))
                }
                Theme.faint.setStroke(); quiet.stroke(); (color.blended(withFraction: 0.65, of: .white) ?? .white).setStroke(); heard.stroke()
            }
        }
        for k in ks { for q in a.parts.dropFirst() where isInside(q.from, k) { Theme.text.withAlphaComponent(0.7).setFill(); NSRect(x: x(q.from, k).rounded(), y: top, width: 1, height: CGFloat(a.takes.count) * row).fill() } }
        g.restoreGState()
        Theme.panel.setFill(); NSRect(x: 0, y: 0, width: names, height: bounds.height).fill()
        g.saveGState(); NSBezierPath(rect: NSRect(x: 0, y: top, width: names, height: bounds.height)).addClip()
        for (i, t) in a.takes.enumerated() {
            let r = rowRect(i), on = ks.contains { k in a.parts.indices.contains { q in a.parts[q].take == t.id && a.parts[q].from < Int(k.recorded(at: Double(k.start + k.length))) && (q + 1 == a.parts.count || a.parts[q + 1].from > Int(k.recorded(at: Double(k.start)))) } }
            if on { color.setFill(); NSRect(x: 0, y: r.minY + 2, width: 3, height: r.height - 3).fill() }
            label(t.name, NSRect(x: 10, y: r.midY - 8, width: names - 14, height: 16), on ? Theme.text : Theme.secondary, on ? Theme.nsStrong : Theme.nsCaption)
            Theme.line.setFill(); NSRect(x: 0, y: r.maxY, width: names, height: 1).fill()
        }
        g.restoreGState()
    }
    private func isInside(_ frame: Int, _ k: AudioPiece) -> Bool { let s = k.sample(of: Double(frame)); return s > Double(k.start) && s < Double(k.start + k.length) }

    private func piece(_ q: CGPoint) -> AudioPiece? { let s = sample(q.x); return clip.flatMap { studio.project.stackPieces($0).last { Double($0.start) <= s && s < Double($0.start + $0.length) } } }
    private func take(_ q: CGPoint) -> Take? { guard let a = audio, q.y >= top else { return nil }; let i = Int((q.y - top + scrollY) / row); return a.takes.indices.contains(i) ? a.takes[i] : nil }
    /// A cut can be moved from either of the takes it joins.
    private func cut(_ q: CGPoint) -> (Int, AudioPiece)? {
        guard let a = audio, let c = clip, let t = take(q), q.x >= names else { return nil }
        for k in studio.project.stackPieces(c) { for i in a.parts.indices.dropFirst() where isInside(a.parts[i].from, k) && abs(x(a.parts[i].from, k) - q.x) < 5 && [a.parts[i].take, a.parts[i - 1].take].contains(t.id) { return (i, k) } }
        return nil
    }
    private func frame(_ q: CGPoint, _ k: AudioPiece) -> Int { Int(k.recorded(at: min(max(sample(q.x), Double(k.start)), Double(k.start + k.length)))) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); guard let a = audio else { return }; let q = point(e)
        if q.x < names { return }
        if q.y < top { studio.seek(snapped(span.tick(q.x - names), e)); return }
        if let (i, k) = cut(q) { drag = .cut(i, k, a) } else if let t = take(q), let k = piece(q) { drag = .swipe(t.id, k, frame(q, k), q.x, a, false) }
    }
    override func mouseDragged(with e: NSEvent) {
        let q = point(e); guard let id = clip?.id else { return }
        switch drag {
        case .cut(let i, let k, let before): studio.edit("Move Cut", key: "takes") { $0.editTakes(id) { $0 = before; $0.moveCut(i, to: self.frame(q, k)) } }
        case .swipe(let t, let k, let from, let x0, let before, let moved):
            guard moved || abs(q.x - x0) > 3 else { return }
            drag = .swipe(t, k, from, x0, before, true); let to = frame(q, k)
            studio.edit("Choose Part", key: "takes") { $0.editTakes(id) { $0 = before; $0.choose(t, from: min(from, to), to: max(from, to)) } }
        case .none: break
        }
    }
    override func mouseUp(with e: NSEvent) {
        if case .swipe(let t, _, let f, _, let before, false) = drag, let id = clip?.id { let r = before.part(at: f); studio.edit("Choose Part") { $0.editTakes(id) { $0.choose(t, from: r.lowerBound, to: r.upperBound) } } }
        drag = .none; studio.endEdit()
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard let c = clip, let a = audio, let t = take(point(e)) else { return nil }; let s = studio
        return menu([("Use All of \(t.name)", true, { s.useTake(c.id, t.id) }), nil, ("Delete \(t.name)", a.takes.count > 1, { s.deleteTake(c.id, t.id) })])
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    override func mouseMoved(with e: NSEvent) { (cut(point(e)) != nil ? NSCursor.resizeLeftRight : .arrow).set() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Takes: " + (audio?.takes.map(\.name).joined(separator: ", ") ?? "none") + ". Drag across a take to choose a part of it. The Use Take menu chooses a whole one." }
}

/// The controls above the takes.
struct TakeControls: View {
    @EnvironmentObject var studio: Studio
    let clip: Clip, audio: AudioContent
    var body: some View {
        Text("Drag across a take to use that part. Click to swap a part.").foregroundStyle(Theme.secondary.ui).lineLimit(1)
        Menu("Use Take") { ForEach(audio.takes) { t in Button(t.name) { studio.useTake(clip.id, t.id) } } }.fixedSize().help("Hear one take from start to end")
        Button("Flatten") { studio.flatten(clip.id) }.fixedSize().disabled(clip.loopLength != nil).help(clip.loopLength == nil ? "Turn the chosen parts into ordinary clips. Undo brings the takes back." : "Stop looping the clip first")
    }
}
