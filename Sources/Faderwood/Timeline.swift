import AppKit
import Combine
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

struct GridLine { var tick: Int, isBar: Bool, isMajor = false, number: Int? }
/// The lines to draw across a view: bars, beats when there is room, and numbers far enough apart to read.
@MainActor func gridLines(_ s: TimelineView_State, _ p: Project, width: CGFloat) -> [GridLine] {
    let bar = CGFloat(p.shortestBar) * s.pointsPerTick
    var every = 1; while bar * CGFloat(every) < 56 { every *= 2 }
    var out: [GridLine] = [], b = p.bar(at: s.tick(0)); let step = max(1, every / 4)
    while s.x(b.start) < width {
        let beat = CGFloat(b.beat) * s.pointsPerTick, major = b.index % every == 0
        if beat > 14 || b.index % step == 0 { out.append(GridLine(tick: b.start, isBar: true, isMajor: major, number: major ? b.index + 1 : nil)) }
        if beat > 14 { let l = beat > 90 ? b.beat / 4 : b.beat; for k in stride(from: b.start + l, to: b.end, by: l) { out.append(GridLine(tick: k, isBar: false, number: nil)) } }
        b = p.bar(at: b.end)
    }
    return out
}
extension NSView {
    func menu(_ items: [(String, Bool, () -> Void)?]) -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        for i in items {
            guard let (t, on, f) = i else { m.addItem(.separator()); continue }
            let item = NSMenuItem(title: t, action: #selector(ClosureTarget.run), keyEquivalent: ""), c = ClosureTarget(f)
            item.target = c; item.representedObject = c; item.isEnabled = on; m.addItem(item)
        }
        return m
    }
}
final class ClosureTarget: NSObject { let f: () -> Void; init(_ f: @escaping () -> Void) { self.f = f }; @objc func run() { f() } }

/// Common base: keeps a drawing view and its playhead in step with the studio.
class StudioView: NSView {
    let studio: Studio, span: TimelineView_State
    private var links: Set<AnyCancellable> = []
    let head = CALayer()
    init(_ s: Studio, span: TimelineView_State? = nil) {
        studio = s; self.span = span ?? s.timeline; super.init(frame: .zero); wantsLayer = true; clipsToBounds_()
        head.backgroundColor = Theme.playhead.cgColor; head.zPosition = 10; layer?.addSublayer(head)
        s.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &links)
        self.span.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.needsDisplay = true; self?.moveHead() }.store(in: &links)
        s.live.frame.sink { [weak self] _ in self?.moveHead(); if s.isRecording { self?.needsDisplay = true } }.store(in: &links)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// Whether it draws anything that a knob or fader changes. If not, it isn’t drawn again for each step of one.
    var showsLevels: Bool { true }
    private var seen = -1
    func refresh() { if showsLevels || seen != studio.changes { seen = studio.changes; needsDisplay = true } }
    private func clipsToBounds_() { layer?.masksToBounds = true }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func layout() { super.layout(); moveHead() }
    var headX: CGFloat { span.x(studio.live.tick) }
    /// The playhead inside the open clip. A clip of the grid has one of its own, and none while it isn’t playing.
    var editorTick: Int {
        guard let id = studio.openClip, let c = studio.project.cell(of: id) else { return studio.live.tick }
        let l = studio.lives[c.track]; return l?.now == id && studio.isPlaying ? Int(l!.beat * Double(ticksPerQuarter)) : -1_000_000
    }
    func moveHead() {
        let x = headX
        CATransaction.begin(); CATransaction.setDisableActions(true)
        head.frame = CGRect(x: x.rounded(), y: 0, width: 1, height: bounds.height); head.isHidden = x < 0 || x > bounds.width; CATransaction.commit()
    }
    func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    func snapped(_ t: Int, _ e: NSEvent?) -> Int {
        studio.project.snapped(t, to: e?.modifierFlags.contains(.control) == true ? 0 : studio.snap)      // Control turns snapping off for one drag
    }
    func label(_ s: String, _ r: NSRect, _ c: NSColor, _ f: NSFont = Theme.nsCaption) {
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        (s as NSString).draw(in: r, withAttributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
    }
    override func scrollWheel(with e: NSEvent) {
        let t = span, scale: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
        if e.modifierFlags.contains(.command) { t.zoom(exp(e.scrollingDeltaY * 0.01 * scale), at: point(e).x); return }
        let dx = e.modifierFlags.contains(.shift) && e.scrollingDeltaX == 0 ? e.scrollingDeltaY : e.scrollingDeltaX
        if abs(dx) > abs(e.scrollingDeltaY) || e.modifierFlags.contains(.shift) { t.scroll = max(0, t.scroll - dx * scale) } else { nextResponder?.scrollWheel(with: e) }
    }
    override func magnify(with e: NSEvent) { span.zoom(1 + e.magnification, at: point(e).x) }
}

final class RulerView: StudioView {
    private var drag: (kind: Int, tick: Int, cycle: Cycle)?, moving: (tick: Int, before: Project, x: CGFloat, moved: Bool)?, ending: (tick: Int, before: Project)?
    private let band: CGFloat = 13
    override var showsLevels: Bool { false }
    private var popover: NSPopover?
    /// Taller by one row when the song has tempo or signature changes.
    static func height(_ p: Project) -> CGFloat { Theme.rulerHeight + (p.changeTicks.isEmpty ? 0 : Theme.changesHeight) }
    /// What a marker says: only what is new from there on.
    static func text(_ p: Project, _ tick: Int) -> String {
        let c = p.tempoChanges.first { $0.tick == tick }, bpm = tick == 0 ? p.tempo : c?.bpm, b = p.bar(at: tick)
        return [bpm.map { ((c?.length ?? 0) > 0 ? "→ " : "") + tempoText($0) + " BPM" }, tick == 0 || p.signatureChanges.contains { $0.tick == tick } ? "\(b.beatsPerBar)/\(b.beatUnit)" : nil].compactMap { $0 }.joined(separator: "  ")
    }
    private func markers() -> [(tick: Int, rect: NSRect)] {
        let p = studio.project, t = studio.timeline, all = [0] + p.changeTicks; guard all.count > 1 else { return [] }
        return all.enumerated().map { i, k in
            let x = t.x(k), w = (Self.text(p, k) as NSString).size(withAttributes: [.font: Theme.nsValue]).width + 12
            return (k, NSRect(x: x, y: Theme.rulerHeight, width: max(min(w, i + 1 < all.count ? t.x(all[i + 1]) - x - 1 : w), 4), height: Theme.changesHeight - 3))
        }
    }
    override func draw(_ d: NSRect) {
        let p = studio.project, t = studio.timeline, base = Theme.rulerHeight
        Theme.panel.setFill(); bounds.fill()
        let a = t.x(p.cycle.start), b = t.x(p.cycle.end), r = NSRect(x: a, y: 1, width: max(b - a, 2), height: band - 2)
        (p.cycle.on ? Theme.cycle : Theme.control).setFill(); NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
        for g in gridLines(t, p, width: bounds.width) {
            let x = t.x(g.tick).rounded(), top = g.isMajor ? band + 4 : base - 6
            Theme.barLine.setFill(); NSRect(x: x, y: top, width: 1, height: base - top).fill()
            if let n = g.number { label("\(n)", NSRect(x: x + 4, y: band + 4, width: 60, height: 14), Theme.secondary, Theme.nsValue) }
        }
        for g in p.glides {       // a wedge that opens as the song speeds up, and closes as it slows down
            let a = t.x(g.lowerBound), b = t.x(g.upperBound); guard b > 0, a < bounds.width else { continue }
            let up = p.tempo(at: g.upperBound - 1) > p.tempo(at: g.lowerBound), low = base + Theme.changesHeight - 3, w = NSBezierPath()
            w.move(to: NSPoint(x: a, y: low)); w.line(to: NSPoint(x: b, y: low)); w.line(to: NSPoint(x: up ? b : a, y: base)); w.close(); Theme.accent.withAlphaComponent(0.35).setFill(); w.fill()
        }
        for m in markers() where m.rect.maxX > 0 && m.rect.minX < bounds.width {
            Theme.control.setFill(); NSBezierPath(roundedRect: m.rect, xRadius: 3, yRadius: 3).fill()
            Theme.accent.setFill(); NSRect(x: m.rect.minX, y: m.rect.minY, width: 2, height: m.rect.height).fill()
            label(Self.text(p, m.tick), NSRect(x: m.rect.minX + 6, y: m.rect.minY + 1, width: max(m.rect.width - 6, 0), height: 13), Theme.text, Theme.nsValue)
        }
        for g in p.glides {       // how far it reaches, and the end to drag, also where a label covers the wedge
            let a = t.x(g.lowerBound), b = t.x(g.upperBound), low = base + Theme.changesHeight - 3
            Theme.accent.setFill(); NSRect(x: a, y: low - 1, width: b - a, height: 2).fill(); let top = markers().contains { $0.rect.minX <= b && $0.rect.maxX > b } ? low - 4 : base; NSRect(x: b - 1, y: top, width: 2, height: low + 1 - top).fill()
        }
        Theme.line.setFill(); NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
    /// The change whose end is under the mouse.
    private func glideEnd(_ q: CGPoint) -> Int? { q.y >= Theme.rulerHeight ? studio.project.glides.first { abs(studio.timeline.x($0.upperBound) - q.x) < 5 }?.lowerBound : nil }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    override func mouseExited(with e: NSEvent) { NSCursor.arrow.set() }
    override func mouseMoved(with e: NSEvent) { (glideEnd(point(e)) != nil ? NSCursor.resizeLeftRight : .arrow).set() }
    override func mouseDown(with e: NSEvent) {
        let q = point(e), t = studio.timeline, c = studio.project.cycle
        if !studio.isRecording, let g = glideEnd(q) { ending = (g, studio.project); return }
        if let m = markers().last(where: { $0.rect.contains(q) }) { if !studio.isRecording { moving = (m.tick, studio.project, q.x, false) }; return }
        if q.y < band, !studio.isRecording {
            let a = t.x(c.start), b = t.x(c.end)
            drag = (abs(q.x - a) < 6 ? 1 : abs(q.x - b) < 6 ? 2 : q.x > a && q.x < b ? 3 : 4, t.tick(q.x), c)
        } else { drag = (0, 0, c); studio.seek(snapped(t.tick(q.x), e)) }
    }
    override func mouseDragged(with e: NSEvent) {
        if let g = ending {
            let to = max(snapped(studio.timeline.tick(point(e).x), e), g.tick + 240)
            studio.edit("Change Tempo Gradually", key: "glide") { p in p = g.before; p.placeChange(at: g.tick, bpm: p.tempoSet(at: g.tick), over: to - g.tick, beats: p.bar(at: g.tick).beatsPerBar, unit: p.bar(at: g.tick).beatUnit) }; return
        }
        if let m = moving {
            let x = point(e).x; guard m.tick > 0, m.moved || abs(x - m.x) > 3 else { return }
            moving?.moved = true
            let to = snapped(max(m.tick + Int((x - m.x) / studio.timeline.pointsPerTick), 1), e)
            studio.edit("Move Tempo or Signature Change", key: "change") { p in p = m.before; p.moveChanges(from: m.tick, to: max(to, 240)) }; return
        }
        guard let g = drag else { return }
        let now = studio.timeline.tick(point(e).x)
        if g.kind == 0 { studio.seek(snapped(now, e)); return }
        studio.edit("Cycle Range", key: "cycle") { p in
            switch g.kind {
            case 1: p.cycle.start = min(self.snapped(now, e), g.cycle.end - 240)
            case 2: p.cycle.end = max(self.snapped(now, e), g.cycle.start + 240)
            case 3: let d = max(self.snapped(now - g.tick, e), -g.cycle.start); p.cycle.start = g.cycle.start + d; p.cycle.end = g.cycle.end + d
            default: let a = self.snapped(g.tick, e), b = self.snapped(now, e); if abs(a - b) >= 240 { p.cycle = Cycle(on: true, start: min(a, b), end: max(a, b)) }
            }
        }
    }
    override func mouseUp(with e: NSEvent) {
        if ending != nil { ending = nil; studio.endEdit(); return }
        if let m = moving { moving = nil; studio.endEdit(); if !m.moved { editChange(m.tick) }; return }
        if let g = drag, g.kind == 3, studio.project.cycle == g.cycle { studio.edit("Cycle") { $0.cycle.on.toggle() } }
        drag = nil; studio.endEdit()
    }
    private func editChange(_ tick: Int) {
        guard window?.isVisible == true, let r = markers().first(where: { $0.tick == tick })?.rect else { return }
        let o = NSPopover(); o.behavior = .transient; o.appearance = Theme.appearance
        o.contentViewController = NSHostingController(rootView: ChangeEditor(existing: tick) { [weak o] in o?.close() }.environmentObject(studio))
        popover = o; o.show(relativeTo: r.intersection(bounds).isEmpty ? NSRect(x: 0, y: r.minY, width: 4, height: r.height) : r.intersection(bounds), of: self, preferredEdge: .maxY)
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard !studio.isRecording else { return nil }
        let q = point(e), s = studio
        if let k = markers().last(where: { $0.rect.contains(q) })?.tick { return menu([("Edit…", true, { [weak self] in self?.editChange(k) }), ("Remove", k > 0, { s.edit("Remove Change") { $0.removeChanges(at: k) } })]) }
        let k = s.project.snapped(s.timeline.tick(q.x), to: -1)
        return menu([("Add Tempo or Signature Change…", true, { s.seek(k); s.addingChange = true })])
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? {
        let p = studio.project
        return "Ruler. Click to move the playhead; drag the top strip to set the cycle range." + (p.changeTicks.isEmpty ? "" : " Changes: " + p.changeTicks.map { k in "bar \(p.bar(at: k).index + 1), \(Self.text(p, k).replacingOccurrences(of: "→", with: "gradually to"))" }.joined(separator: "; "))
    }
}

final class TracksView: StudioView {
    enum Grip { case body, left, right, loop, stretch }
    private enum Drag { case none, clips(start: CGPoint, before: Project, row: Int, copied: Bool), trim(UUID, Grip), select(CGPoint, Set<UUID>), point(UUID, AutomationTarget, UUID) }
    private var drag = Drag.none, band: NSRect?, dropRow: Int?

    init(_ s: Studio) { super.init(s); registerForDraggedTypes([.fileURL, LoopHandle.type]) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let w = window { Keys.window = w; w.initialFirstResponder = self; DispatchQueue.main.async { w.makeFirstResponder(self) } } }   // not the tempo field, which would swallow shortcuts

    override var showsLevels: Bool { !studio.automationShown.isEmpty }
    /// Track rows: automation, when shown, sits below its track.
    static func height(_ s: Studio, _ t: Track) -> CGFloat { Theme.rowHeight + (s.automationShown[t.id] != nil ? Theme.laneHeight : 0) }
    private func rows() -> [(Track, CGFloat)] { var y: CGFloat = 0; return studio.project.tracks.map { t in defer { y += Self.height(studio, t) }; return (t, y) } }
    private func rect(_ c: Clip, _ y: CGFloat) -> NSRect { let t = studio.timeline; return NSRect(x: t.x(c.start), y: y + 2, width: max(CGFloat(c.length) * t.pointsPerTick - 1, 3), height: Theme.rowHeight - 4) }
    private func hit(_ q: CGPoint) -> (Track, Clip, Grip)? {
        for (t, y) in rows() where q.y >= y && q.y < y + Theme.rowHeight {
            for c in t.clips.reversed() {
                let r = rect(c, y); guard r.insetBy(dx: -2, dy: 0).contains(q) else { continue }
                let edge = min(7, r.width / 4)
                let grip: Grip = q.x < r.minX + edge ? .left : q.x > r.maxX - edge ? (q.y < r.midY && r.width > 20 ? .loop : .right) : .body
                return (t, c, grip)
            }
        }
        return nil
    }
    private func row(_ y: CGFloat) -> Int? { rows().firstIndex { y >= $0.1 && y < $0.1 + Self.height(studio, $0.0) } }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        let p = studio.project, t = studio.timeline
        Theme.well.setFill(); bounds.fill()
        for (k, y) in rows() where k.id == studio.selectedTrack { Theme.window.setFill(); NSRect(x: 0, y: y, width: bounds.width, height: Self.height(studio, k)).fill() }
        for g in gridLines(t, p, width: bounds.width) { (g.isBar ? Theme.barLine : Theme.hairline).setFill(); NSRect(x: t.x(g.tick).rounded(), y: 0, width: 1, height: bounds.height).fill() }
        for (i, (tr, y)) in rows().enumerated() {
            Theme.line.setFill(); NSRect(x: 0, y: y + Self.height(studio, tr) - 1, width: bounds.width, height: 1).fill()
            let dim = !p.isAudible(tr)
            for c in tr.clips { let r = rect(c, y); if r.maxX > 0 && r.minX < bounds.width { draw(c, r, Theme.track(tr.color), dim: dim || c.muted) } }
            if studio.isRecording, studio.takeTracks.contains(tr.id) { drawTake(y) }
            if let a = studio.automationShown[tr.id] { drawAutomation(tr, a, y + Theme.rowHeight) }
            if dropRow == i { Theme.accent.withAlphaComponent(0.15).setFill(); NSRect(x: 0, y: y, width: bounds.width, height: Theme.rowHeight).fill() }
        }
        if let b = band { Theme.accent.withAlphaComponent(0.15).setFill(); b.fill(); Theme.accent.setStroke(); NSBezierPath(rect: b).stroke() }
    }
    private func draw(_ c: Clip, _ r: NSRect, _ color: NSColor, dim: Bool) {
        let g = NSGraphicsContext.current!.cgContext, on = studio.selectedClips.contains(c.id), t = studio.timeline
        g.saveGState(); defer { g.restoreGState() }
        if dim { g.setAlpha(0.4) }
        let shape = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        (color.blended(withFraction: 0.45, of: .black) ?? color).setFill(); shape.fill()
        shape.addClip()
        let bar = NSRect(x: r.minX, y: r.minY, width: r.width, height: 15)
        (on ? color.blended(withFraction: 0.35, of: .white) ?? color : color).setFill(); bar.fill()
        let inner = NSRect(x: r.minX, y: r.minY + 17, width: r.width, height: r.height - 19)
        let ink = color.blended(withFraction: 0.65, of: .white) ?? .white
        switch c.content {
        case .audio(let a):
            if a.files.contains(where: studio.engine.missingFiles.contains) { label("File missing. Right-click to locate it.", inner.insetBy(dx: 6, dy: 10), Theme.paper) }
            else { drawWave(a, c, inner, ink) }
            if studio.engine.hasFailed(c, in: studio.project) { label("Couldn’t change pitch or time. Check the free disk space.", inner.insetBy(dx: 6, dy: 10), Theme.paper) }
        case .midi, .pattern:
            let notes = c.soundingNotes; guard let lo = notes.map(\.pitch).min(), let hi = notes.map(\.pitch).max() else { break }
            let span = CGFloat(max(hi - lo, 11) + 1), h = max(inner.height / span, 2); ink.setFill()
            for n in notes {
                let x = r.minX + CGFloat(n.start) * t.pointsPerTick; if x > bounds.width { break }
                NSRect(x: x, y: inner.maxY - (CGFloat(n.pitch - lo) + 1) * inner.height / span, width: max(CGFloat(n.length) * t.pointsPerTick - 0.5, 1.5), height: h).fill()
            }
        }
        let repeats = c.isAudio ? studio.project.audioPieces(c).filter(\.isRepeat).map { studio.project.ticks($0.start) - c.start } : c.passes.filter { $0 > 0 }
        for pass in repeats { Theme.well.setFill(); let x = r.minX + CGFloat(pass) * t.pointsPerTick; NSRect(x: x, y: r.minY, width: 1, height: r.height).fill() }
        if case .audio(let a) = c.content, !a.takes.isEmpty {        // where one take passes to another
            for k in studio.project.audioPieces(c).dropFirst() where !k.isRepeat { Theme.well.withAlphaComponent(0.6).setFill(); NSRect(x: t.x(studio.project.ticks(k.start)).rounded(), y: inner.minY, width: 1, height: inner.height).fill() }
        }
        let name = (c.loopLength != nil && !c.isPattern ? "↻ " : "") + (c.muted ? "Muted: " : "") + c.name + changes(c)
        let left = max(r.minX, 0); label(name, NSRect(x: left + 5, y: r.minY + 1, width: max(r.maxX - left - 8, 0), height: 14), Theme.ink, Theme.nsStrong)
        if on { Theme.text.setStroke(); let o = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4); o.lineWidth = 1; o.stroke() }
    }
    /// What was done to a recording, after its name.
    private func changes(_ c: Clip) -> String {
        guard case .audio(let a) = c.content else { return "" }
        if studio.engine.isPreparing(c, in: studio.project) { return "  Processing…" }
        return (a.transpose != 0 || a.cents != 0 ? "  " + pitchText(a) : "") + (abs(a.stretch - 1) > 0.0005 ? "  " + stretchText(a) : "") + (a.isWarped ? "  Retimed" : "") + (a.isTuned ? "  Tuned" : "") + (a.takes.isEmpty ? "" : "  \(a.takes.count) take" + (a.takes.count == 1 ? "" : "s"))
    }
    private func drawWave(_ a: AudioContent, _ c: Clip, _ r: NSRect, _ ink: NSColor) {
        let p = studio.project, t = studio.timeline, pieces = p.audioPieces(c), begin = p.exactSamples(Double(c.start)), whole = p.duration(c), waves = Dictionary(a.files.map { ($0, studio.waveform($0)) }, uniquingKeysWith: { x, _ in x }), path = NSBezierPath(), mid = r.midY
        func sample(_ x: CGFloat) -> Double { p.exactSamples(Double((x + t.scroll) / t.pointsPerTick)) }
        var n = 0
        for x in stride(from: max(r.minX, 0).rounded(), to: min(r.maxX, bounds.width), by: 1) {
            let s = max(sample(x), begin), at = s - begin
            while n + 1 < pieces.count, Double(pieces[n + 1].start) <= s { n += 1 }
            guard n < pieces.count else { break }
            guard s < Double(pieces[n].start + pieces[n].length), s >= Double(pieces[n].start) - 1, let w = waves[pieces[n].content.file] ?? nil else { continue }
            let gain = Float(pow(10, pieces[n].content.gain / 20))
            let i = Int(pieces[n].recorded(at: s) / 256), j = max(i + 1, Int(pieces[n].recorded(at: sample(x + 1)) / 256)); guard i >= 0, i < w.count else { continue }
            var v = (w[i..<min(j, w.count)].max() ?? 0) * gain
            if a.fadeIn > 0 { v *= Float(min(at / (a.fadeIn * sampleRate), 1)) }
            if a.fadeOut > 0 { v *= Float(min((whole - at) / (a.fadeOut * sampleRate), 1)) }
            let h = max(CGFloat(min(v, 1)) * r.height / 2, 0.5); path.move(to: NSPoint(x: x + 0.5, y: mid - h)); path.line(to: NSPoint(x: x + 0.5, y: mid + h))
        }
        ink.setStroke(); path.lineWidth = 1; path.stroke()
    }
    private func drawTake(_ y: CGFloat) {
        let t = studio.timeline, c = studio.project.cycle, now = studio.live.tick
        let from = c.on && now < studio.recordStart ? c.start : studio.recordStart; guard now > from else { return }
        let r = NSRect(x: t.x(from), y: y + 2, width: t.x(now) - t.x(from), height: Theme.rowHeight - 4)
        Theme.record.withAlphaComponent(0.35).setFill(); NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        label("Recording", NSRect(x: max(r.minX, 0) + 5, y: r.minY + 1, width: max(r.width - 8, 0), height: 14), Theme.text, Theme.nsStrong)
    }
    private func laneY(_ v: Double, _ top: CGFloat) -> CGFloat { top + 6 + CGFloat(1 - v) * (Theme.laneHeight - 13) }
    private func drawAutomation(_ tr: Track, _ a: AutomationTarget, _ top: CGFloat) {
        let pts = tr.automation[a.rawValue] ?? [], color = Theme.track(tr.color), t = studio.timeline, path = NSBezierPath()
        Theme.panel.withAlphaComponent(0.5).setFill(); NSRect(x: 0, y: top, width: bounds.width, height: Theme.laneHeight - 1).fill()
        path.move(to: NSPoint(x: -5, y: laneY(pts.first?.value ?? tr.value(a), top)))
        for p in pts { path.line(to: NSPoint(x: t.x(p.tick), y: laneY(p.value, top))) }
        path.line(to: NSPoint(x: bounds.width + 5, y: laneY(pts.last?.value ?? tr.value(a), top)))
        (pts.isEmpty ? Theme.faint : color).setStroke(); path.lineWidth = 1.5; path.stroke()
        for p in pts { color.setFill(); NSBezierPath(ovalIn: NSRect(x: t.x(p.tick) - 3.5, y: laneY(p.value, top) - 3.5, width: 7, height: 7)).fill() }
        if pts.isEmpty { label("Click to add a point", NSRect(x: 8, y: top + Theme.laneHeight - 18, width: 200, height: 14), Theme.faint) }
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let q = point(e); guard let i = row(q.y) else { studio.selectedClips = []; drag = .select(q, []); return }
        let (tr, y) = rows()[i]; studio.selectedTrack = tr.id
        if q.y >= y + Theme.rowHeight, let a = studio.automationShown[tr.id] { pressLane(tr, a, y + Theme.rowHeight, q, e); return }
        if let (_, c, grip) = hit(q) {
            if e.clickCount == 2 { studio.open(c.id); return }
            if e.modifierFlags.contains(.shift) { studio.selectedClips.formSymmetricDifference([c.id]) } else if !studio.selectedClips.contains(c.id) { studio.selectedClips = [c.id] }
            if studio.openClip != nil, studio.selectedClips.count == 1 { studio.openClip = c.id }
            drag = grip == .body ? .clips(start: q, before: studio.project, row: i, copied: false) : .trim(c.id, grip != .left && c.isAudio && e.modifierFlags.contains(.option) ? .stretch : grip)
        } else {
            if e.clickCount == 2 { studio.newClip(on: tr.id, at: studio.timeline.tick(q.x)); return }
            if !e.modifierFlags.contains(.shift) { studio.selectedClips = [] }
            drag = .select(q, studio.selectedClips)
        }
    }
    private func pressLane(_ tr: Track, _ a: AutomationTarget, _ top: CGFloat, _ q: CGPoint, _ e: NSEvent) {
        let t = studio.timeline
        if let p = (tr.automation[a.rawValue] ?? []).first(where: { hypot(t.x($0.tick) - q.x, laneY($0.value, top) - q.y) < 8 }) {
            if e.clickCount == 2 || e.modifierFlags.contains(.option) { studio.edit("Delete Automation Point") { $0.setAutomation(tr.id, a) { $0.removeAll { $0.id == p.id } } }; drag = .none } else { drag = .point(tr.id, a, p.id) }
        } else {
            let p = AutomationPoint(tick: snapped(t.tick(q.x), e), value: laneValue(q.y, top))
            studio.edit("Add Automation Point", key: "auto\(p.id)") { $0.setAutomation(tr.id, a) { $0.append(p) } }; drag = .point(tr.id, a, p.id)
        }
    }
    private func laneValue(_ y: CGFloat, _ top: CGFloat) -> Double { Double(1 - min(max((y - top - 6) / (Theme.laneHeight - 13), 0), 1)) }
    override func mouseDragged(with e: NSEvent) {
        let q = point(e), t = studio.timeline; autoscroll_(q)
        switch drag {
        case .clips(let s, var before, let r, var copied):
            guard copied || hypot(q.x - s.x, q.y - s.y) > 3 else { return }
            if e.modifierFlags.contains(.option), !copied {
                studio.edit("Copy", key: "clipdrag") { p in for k in p.tracks.indices { for c in p.tracks[k].clips where self.studio.selectedClips.contains(c.id) { p.tracks[k].clips.insert(c.copy(at: c.start), at: 0) } } }
                before = studio.project; copied = true; drag = .clips(start: s, before: before, row: r, copied: true)
            }
            let ids = studio.selectedClips, first = before.tracks.flatMap(\.clips).filter { ids.contains($0.id) }.map(\.start).min() ?? 0
            let raw = Int((q.x - s.x) / t.pointsPerTick), d = snapped(first + raw, e) - first, rowNow = row(max(q.y, 0)) ?? r
            studio.edit("Move", key: "clipdrag") { p in p = before; p.moveClips(ids, by: d, trackDelta: rowNow - r) }
        case .trim(let id, let g):
            let at = snapped(t.tick(q.x), e)
            if g == .stretch { studio.stretch(id, endingAt: at); return }
            studio.edit(g == .loop ? "Loop" : "Trim", key: "trim") { p in
                switch g {
                case .left: p.trimClip(id, start: at)
                case .right: p.trimClip(id, end: at, audioFrames: self.frames(id))
                case .stretch: break
                case .loop: p.loopClip(id, to: at)
                case .body: break
                }
            }
        case .select(let s, let had):
            let b = NSRect(x: min(s.x, q.x), y: min(s.y, q.y), width: abs(q.x - s.x), height: abs(q.y - s.y)); band = b
            studio.selectedClips = had.union(rows().flatMap { tr, y in tr.clips.filter { rect($0, y).intersects(b) }.map(\.id) }); needsDisplay = true
        case .point(let id, let a, let pid):
            guard let (_, y) = rows().first(where: { $0.0.id == id }) else { return }
            studio.edit("Move Automation Point", key: "auto\(pid)") { $0.setAutomation(id, a) { pts in if let i = pts.firstIndex(where: { $0.id == pid }) { pts[i].tick = self.snapped(t.tick(q.x), e); pts[i].value = self.laneValue(q.y, y + Theme.rowHeight) } } }
        case .none: break
        }
    }
    private func frames(_ id: UUID) -> Int? { if case .audio(let a)? = studio.project.clip(id)?.content { return a.takes.isEmpty ? studio.engine.source(a.file)?.frames : a.extent }; return nil }
    private func autoscroll_(_ q: CGPoint) { let t = studio.timeline; if q.x > bounds.width - 12 { t.scroll += 12 } else if q.x < 12, t.scroll > 0 { t.scroll = max(0, t.scroll - 12) } }
    override func mouseUp(with e: NSEvent) { drag = .none; band = nil; needsDisplay = true; studio.endEdit() }

    override func menu(for e: NSEvent) -> NSMenu? {
        let q = point(e), s = studio
        guard let (_, c, _) = hit(q) else {
            guard let i = row(q.y) else { return nil }; let tr = rows()[i].0, at = s.timeline.tick(q.x)
            return menu([("New Clip", tr.playsNotes, { s.newClip(on: tr.id, at: at) }), ("New Drummer Clip", tr.kind == .drums, { s.addDrummer(on: tr.id, at: at) }), ("Paste at Playhead", !s.clipboard.isEmpty, { s.pasteClips() }), ("Import Audio…", tr.kind == .audio, { Commands.importAudio(s, at: self.snapped(at, nil), track: tr.id) })])
        }
        if !s.selectedClips.contains(c.id) { s.selectedClips = [c.id] }
        let inside = s.live.tick > c.start && s.live.tick < c.end
        var items: [(String, Bool, () -> Void)?] = [
            ("Open in Editor", true, { s.open(c.id) }), ("Rename…", true, { Commands.rename(s, c) }), nil,
            ("Copy to Clip Grid", s.options.workspace == .pro, { s.copyToGrid(s.selectedClips) }),
            ("Split at Playhead", inside, { s.splitAtPlayhead() }), ("Duplicate", true, { s.duplicateClips() }),
            (c.loopLength == nil ? "Loop to 4×" : "Stop Looping", !c.isPattern, { s.edit("Loop") { if c.loopLength == nil { $0.loopClip(c.id, to: $0.end(of: c, times: 4)) } else { $0.unloopClip(c.id) } } }),
            (c.muted ? "Unmute" : "Mute", true, { let ids = s.selectedClips; s.edit("Mute Clip") { p in for i in ids { p.withClip(i) { $0.muted = !c.muted } } } })]
        if case .audio(let a) = c.content {
            items += [nil, ("Make Instrument from Clip", a.takes.isEmpty, { s.makeSampler(from: c) }), ("Chop to Pads", a.takes.isEmpty, { s.chopToPads(c) })]
            if !a.takes.isEmpty { items += [("Choose Takes", true, { s.show(.takes); s.open(c.id) }), ("Flatten Takes", c.loopLength == nil, { s.flatten(c.id) })] }
            if let f = a.files.first(where: s.engine.missingFiles.contains) { items.append(("Locate File…", true, { s.locate(f) })) }
        }
        if c.drummer != nil { items += [nil, ("Turn into Notes", true, { s.freeDrummer(c.id) })] }
        if c.isPattern { items += [nil, ("Convert to Piano Roll", true, { s.edit("Convert") { $0.withClip(c.id) { let n = $0.soundingNotes.map { Note(start: $0.start, length: $0.length, pitch: $0.pitch, velocity: $0.velocity) }; $0.loopLength = nil; $0.loopPhase = 0; $0.content = .midi(n) } } })] }
        items += [nil, ("Delete", true, { s.deleteClips() })]
        return menu(items)
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    override func mouseMoved(with e: NSEvent) {
        switch hit(point(e))?.2 { case .left, .right: NSCursor.resizeLeftRight.set(); case .loop: NSCursor.dragCopy.set(); default: NSCursor.arrow.set() }
    }

    // MARK: Dropping files

    private func urls(_ i: NSDraggingInfo) -> [URL] { i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.audio.identifier, UTType.movie.identifier] + Studio.songTypes.map(\.identifier)]) as? [URL] ?? [] }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation {
        guard !studio.isRecording, studio.loop(on: i.draggingPasteboard) != nil || !urls(i).isEmpty else { return [] }
        dropRow = row(convert(i.draggingLocation, from: nil).y); needsDisplay = true; return .copy
    }
    override func draggingExited(_ i: NSDraggingInfo?) { dropRow = nil; needsDisplay = true }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let q = convert(i.draggingLocation, from: nil), r = row(q.y); dropRow = nil
        needsDisplay = true
        if let l = studio.loop(on: i.draggingPasteboard) { studio.add(l, track: r.map { rows()[$0].0.id }, at: studio.project.bar(at: studio.timeline.tick(q.x)).start); return true }
        studio.importAudio(urls(i), track: r.map { studio.project.tracks[$0].id }, at: snapped(studio.timeline.tick(q.x), nil)); return true
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .layoutArea }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Timeline, \(studio.project.tracks.map { "\($0.name): \($0.clips.count) clips" }.joined(separator: ", "))" }
}

struct Hosted<V: StudioView>: NSViewRepresentable {
    @EnvironmentObject var studio: Studio
    let make: (Studio) -> V
    var resized: ((CGFloat) -> Void)? = nil
    func makeNSView(context: Context) -> V { make(studio) }
    func updateNSView(_ v: V, context: Context) { v.refresh() }
}
