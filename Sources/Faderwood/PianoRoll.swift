import AppKit
import FaderwoodCore
import SwiftUI

/// What the editors with a keyboard down the side share: rows of semitones, bar lines and scrolling.
class PitchView: StudioView {
    override var showsLevels: Bool { false }
    let keys: CGFloat = 52, top: CGFloat = 16, row: CGFloat = 13
    var below: CGFloat { 0 }
    var scrollY: CGFloat = 0
    var plot: NSRect { NSRect(x: keys, y: top, width: bounds.width - keys, height: bounds.height - top - below) }
    override var headX: CGFloat { let v = x(editorTick); return v < keys ? -1 : v }
    func x(_ t: Int) -> CGFloat { keys + span.x(t) }
    func tick(_ x: CGFloat) -> Int { span.tick(x - keys) }
    func y(_ p: Int) -> CGFloat { top + CGFloat(127 - p) * row - scrollY }
    func pitch(_ y: CGFloat) -> Int { min(max(127 - Int(((y - top + scrollY) / row).rounded(.down)), 0), 127) }
    func clamp() { scrollY = min(max(scrollY, 0), max(128 * row - plot.height, 0)) }
    func centre(_ p: CGFloat) { scrollY = (127 - p) * row - plot.height / 2; clamp() }
    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) || abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || e.modifierFlags.contains(.shift) { super.scrollWheel(with: e); return }
        scrollY -= e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12); clamp(); needsDisplay = true
    }
    func drawGrid(_ g: CGContext) {
        g.saveGState(); NSBezierPath(rect: plot).addClip()
        for p in pitch(plot.maxY)...pitch(plot.minY) {
            if ![1, 3, 6, 8, 10].contains(p % 12) { Theme.window.setFill(); NSRect(x: keys, y: y(p), width: plot.width, height: row).fill() }
            (p % 12 == 0 ? Theme.barLine : Theme.hairline).setFill(); NSRect(x: keys, y: y(p) + row - 1, width: plot.width, height: 1).fill()
        }
        g.restoreGState()
        var line = studio.grid > 0 ? studio.grid : 240; while CGFloat(line) * span.pointsPerTick < 8 { line *= 2 }
        var b = studio.project.bar(at: tick(keys))
        while x(b.start) < bounds.width {
            for k in stride(from: b.start, to: b.end, by: line) where x(k) >= keys && x(k) < bounds.width {
                let n = k - b.start, onBeat = n % b.beat == 0
                (n == 0 ? Theme.barLine.withAlphaComponent(0.3) : onBeat ? Theme.barLine : Theme.hairline).setFill(); NSRect(x: x(k).rounded(), y: 0, width: 1, height: bounds.height).fill()
                if onBeat, n == 0 || CGFloat(b.beat) * span.pointsPerTick > 44 { label(n == 0 ? "\(b.index + 1)" : "\(b.index + 1).\(n / b.beat + 1)", NSRect(x: x(k) + 4, y: 1, width: 50, height: 14), Theme.secondary, Theme.nsValue) }
            }
            b = studio.project.bar(at: b.end)
        }
    }
    func drawKeys(_ g: CGContext, _ color: NSColor) {
        Theme.panel.setFill(); NSRect(x: 0, y: 0, width: keys, height: bounds.height).fill()
        g.saveGState(); NSBezierPath(rect: NSRect(x: 0, y: top, width: keys, height: plot.height)).addClip()
        for p in pitch(plot.maxY)...pitch(plot.minY) {
            let black = [1, 3, 6, 8, 10].contains(p % 12), lit = studio.held.contains(p)
            (lit ? color : black ? Theme.ink : Theme.paper).setFill(); NSRect(x: 0, y: y(p), width: keys - 1, height: row - 0.5).fill()
            if p % 12 == 0 { label(pitchName(p), NSRect(x: 26, y: y(p) - 1, width: 26, height: row), Theme.ink, Theme.nsValue) }
        }
        g.restoreGState()
    }
}

final class PianoRollView: PitchView {
    private let velocity: CGFloat = 58
    override var below: CGFloat { velocity }
    private var placed: UUID?
    private enum Drag { case none, move(CGPoint, [Note]), size(CGPoint, [Note]), select(CGPoint, Set<UUID>), velocity, key(Int) }
    private var drag = Drag.none, band: NSRect?
    init(_ s: Studio) { super.init(s, span: s.editorSpan) }
    required init?(coder: NSCoder) { fatalError() }

    private var clip: Clip? { studio.openClip.flatMap(studio.project.clip) }
    private var notes: [Note] { if case .midi(let n)? = clip?.content { return n }; return [] }
    private func rect(_ n: Note, _ c: Clip) -> NSRect { NSRect(x: x(c.start + n.start), y: y(n.pitch), width: max(CGFloat(n.length) * span.pointsPerTick - 1, 3), height: row - 1) }
    private func place() {
        guard let c = clip, placed != c.id, bounds.height > 40 else { return }
        placed = c.id; let p = notes.map(\.pitch), mid = p.isEmpty ? 60 : (p.min()! + p.max()!) / 2
        centre(CGFloat(mid))
    }
    override func layout() { super.layout(); place(); clamp() }

    override func draw(_ d: NSRect) {
        place(); guard let c = clip else { return }
        let g = NSGraphicsContext.current!.cgContext, color = Theme.track(studio.project.track(ofClip: c.id)?.color ?? 0)
        Theme.well.setFill(); bounds.fill()
        drawGrid(g)
        // Outside the clip nothing plays.
        Theme.well.withAlphaComponent(0.6).setFill()
        let end = c.start + min(c.loopLength ?? c.length, c.length)
        NSRect(x: keys, y: top, width: max(x(c.start) - keys, 0), height: bounds.height).fill(); NSRect(x: max(x(end), keys), y: top, width: bounds.width, height: bounds.height).fill()

        g.saveGState(); NSBezierPath(rect: plot).addClip()
        for n in notes where n.start >= 0 {
            let r = rect(n, c), on = studio.selectedNotes.contains(n.id), shade = CGFloat(n.velocity) / 127
            (on ? Theme.isLight ? Theme.ink : .white : color.blended(withFraction: 0.5 * (1 - shade), of: Theme.well) ?? color).setFill()
            let shape = NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5); shape.fill()
            if r.width > 26 { label(pitchName(n.pitch), r.insetBy(dx: 4, dy: -1), on && Theme.isLight ? Theme.paper : Theme.ink, Theme.nsValue) }
        }
        if let b = band { Theme.accent.withAlphaComponent(0.15).setFill(); b.fill(); Theme.accent.setStroke(); NSBezierPath(rect: b).stroke() }
        g.restoreGState()

        let base = bounds.height - velocity
        Theme.panel.setFill(); NSRect(x: 0, y: base, width: bounds.width, height: velocity).fill(); Theme.line.setFill(); NSRect(x: 0, y: base, width: bounds.width, height: 1).fill()
        for n in notes where n.start >= 0 {
            let q = x(c.start + n.start); guard q >= keys else { continue }
            let h = CGFloat(n.velocity) / 127 * (velocity - 12); (studio.selectedNotes.contains(n.id) ? Theme.text : color).setFill()
            NSRect(x: q, y: bounds.height - h - 2, width: 2, height: h).fill(); NSBezierPath(ovalIn: NSRect(x: q - 2, y: bounds.height - h - 5, width: 6, height: 6)).fill()
        }
        drawKeys(g, color)
        label("Velocity", NSRect(x: 5, y: base + 6, width: keys, height: 14), Theme.secondary, Theme.nsValue)
    }

    private func hit(_ q: CGPoint) -> (Note, Bool)? {
        guard let c = clip, plot.contains(q) else { return nil }
        for n in notes.reversed() where n.start >= 0 { let r = rect(n, c); if r.insetBy(dx: -1, dy: 0).contains(q) { return (n, q.x > r.maxX - min(6, r.width / 3)) } }
        return nil
    }
    private func change(_ name: String, _ key: String?, _ f: @escaping (inout [Note]) -> Void) { guard let id = studio.openClip else { return }; studio.edit(name, key: key) { $0.withClip(id) { $0.editNotes(f) } } }
    private func audition(_ p: Int, _ on: Bool) { if let t = clip.flatMap({ studio.project.track(ofClip: $0.id) }) { studio.engine.send(on ? .noteOn(channel: 0, pitch: p, velocity: 90) : .noteOff(channel: 0, pitch: p), to: t.id) } }
    private func grid(_ t: Int, _ e: NSEvent, floor: Bool = false) -> Int {
        let g = e.modifierFlags.contains(.control) ? 0 : studio.grid; return studio.project.snapped(t, to: g, down: floor)
    }
    private var sounding: Int? { didSet { if let o = oldValue, o != sounding { audition(o, false) }; if let n = sounding, n != oldValue { audition(n, true) } } }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); guard let c = clip else { return }; let q = point(e)
        if q.x < keys { if q.y > top, q.y < plot.maxY { sounding = pitch(q.y); drag = .key(0) }; return }
        if q.y < top { studio.seek(snapped(tick(q.x), e)); return }
        if q.y > plot.maxY { drag = .velocity; setVelocity(q); return }
        if let (n, edge) = hit(q) {
            if e.clickCount == 2 { change("Delete Note", nil) { $0.removeAll { $0.id == n.id } }; return }
            if e.modifierFlags.contains(.shift) { studio.selectedNotes.formSymmetricDifference([n.id]) } else if !studio.selectedNotes.contains(n.id) { studio.selectedNotes = [n.id] }
            sounding = n.pitch; drag = edge ? .size(q, notes) : .move(q, notes)
        } else if e.clickCount == 2 || e.modifierFlags.contains(.command) {
            let n = Note(start: max(grid(tick(q.x), e, floor: true) - c.start, 0), length: max(studio.grid, 120), pitch: pitch(q.y))
            guard n.start < c.length else { return }
            change("Add Note", "note\(n.id)") { $0.append(n) }; studio.selectedNotes = [n.id]; sounding = n.pitch; drag = .size(q, notes)
        } else { if !e.modifierFlags.contains(.shift) { studio.selectedNotes = [] }; drag = .select(q, studio.selectedNotes) }
    }
    override func mouseDragged(with e: NSEvent) {
        let q = point(e); guard let c = clip else { return }; let sel = studio.selectedNotes
        switch drag {
        case .move(let s, let before):
            guard hypot(q.x - s.x, q.y - s.y) > 3 else { return }
            let first = before.filter { sel.contains($0.id) }.map(\.start).min() ?? 0
            let d = max(grid(c.start + first + Int((q.x - s.x) / span.pointsPerTick), e) - c.start - first, -first), dp = pitch(q.y) - pitch(s.y)
            change("Move Notes", "notedrag") { n in n = before.map { var m = $0; if sel.contains(m.id) { m.start += d; m.pitch += dp }; return m } }
            if let p = before.first(where: { sel.contains($0.id) })?.pitch { sounding = min(max(p + dp, 0), 127) }
        case .size(let s, let before):
            let d = Int((q.x - s.x) / span.pointsPerTick); guard abs(d) > 0 else { return }
            change("Resize Notes", "notedrag") { n in n = before.map { var m = $0; if sel.contains(m.id) { m.length = max(self.grid(c.start + m.start + m.length + d, e) - c.start - m.start, 30) }; return m } }
        case .select(let s, let had):
            let b = NSRect(x: min(s.x, q.x), y: min(s.y, q.y), width: abs(q.x - s.x), height: abs(q.y - s.y)); band = b
            studio.selectedNotes = had.union(notes.filter { $0.start >= 0 && rect($0, c).intersects(b) }.map(\.id)); needsDisplay = true
        case .velocity: setVelocity(q)
        case .key: sounding = pitch(q.y)
        case .none: break
        }
    }
    private func setVelocity(_ q: CGPoint) {
        guard let c = clip else { return }
        let v = Int((bounds.height - q.y - 4) / (velocity - 12) * 127), sel = studio.selectedNotes
        let near = notes.filter { abs(x(c.start + $0.start) - q.x) < 6 }; guard let one = near.first(where: { sel.contains($0.id) }) ?? near.first else { return }
        let ids = sel.contains(one.id) ? sel : Set(near.map(\.id)), d = v - one.velocity
        change("Velocity", "velocity") { n in for i in n.indices where ids.contains(n[i].id) { n[i].velocity += d } }
    }
    override func mouseUp(with e: NSEvent) { sounding = nil; drag = .none; band = nil; needsDisplay = true; studio.endEdit() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Piano roll, \(notes.count) notes, \(studio.selectedNotes.count) selected" }
}

/// Drum grid. Click or drag to paint steps; drag up or down on a lit step with Option to change how hard it hits.
final class StepView: StudioView {
    override var showsLevels: Bool { false }
    private let names: CGFloat = 118, top: CGFloat = 16
    private var painting: Bool?, shaping: (Int, Int, CGFloat, Int)?
    init(_ s: Studio) { super.init(s, span: s.editorSpan) }
    required init?(coder: NSCoder) { fatalError() }
    private var clip: Clip? { studio.openClip.flatMap(studio.project.clip) }
    private var pattern: DrumPattern? { if case .pattern(let p)? = clip?.content { return p }; return nil }
    private var cell: CGSize { let p = pattern; return CGSize(width: (bounds.width - names - 10) / CGFloat(max(p?.stepCount ?? 16, 1)), height: min((bounds.height - top - 4) / CGFloat(max(p?.lanes.count ?? 1, 1)), 30)) }
    override var headX: CGFloat {
        guard let c = clip, let p = pattern, editorTick >= c.start, editorTick < c.end else { return -1 }
        return names + CGFloat((editorTick - c.start + c.loopPhase) % p.ticks) / CGFloat(DrumPattern.stepTicks) * cell.width
    }
    override func draw(_ d: NSRect) {
        guard let p = pattern, let c = clip else { return }
        let color = Theme.track(studio.project.track(ofClip: c.id)?.color ?? 0), s = cell
        Theme.well.setFill(); bounds.fill()
        for k in 0..<p.stepCount where k % 4 == 0 { label("\(k / 4 + 1)", NSRect(x: names + CGFloat(k) * s.width + 3, y: 1, width: 30, height: 14), Theme.secondary, Theme.nsValue) }
        let kit = studio.project.track(ofClip: c.id)?.instrument.flatMap { $0.isKit ? $0.pads : nil }
        for (i, l) in p.lanes.enumerated() {
            let n = l.pitch - Pad.firstPitch, name = kit.map { $0.indices.contains(n) ? "\(n + 1)  \($0[n].name)" : l.name } ?? l.name
            let y = top + CGFloat(i) * s.height
            Theme.panel.setFill(); NSRect(x: 0, y: y, width: names - 2, height: s.height - 1).fill(); label(name, NSRect(x: 10, y: y + (s.height - 15) / 2, width: names - 16, height: 15), studio.held.contains(l.pitch) ? color : Theme.text)
            for (k, v) in l.steps.enumerated() {
                let r = NSRect(x: names + CGFloat(k) * s.width + 1, y: y, width: s.width - 2, height: s.height - 2), shape = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
                (k / 4 % 2 == 0 ? Theme.raised : Theme.panel).setFill(); shape.fill()
                if v > 0 { NSGraphicsContext.saveGraphicsState(); shape.addClip(); color.withAlphaComponent(0.35).setFill(); r.fill(); let h = r.height * CGFloat(v) / 127; color.setFill(); NSRect(x: r.minX, y: r.maxY - h, width: r.width, height: h).fill(); NSGraphicsContext.restoreGraphicsState() }
            }
        }
    }
    private func at(_ q: CGPoint) -> (Int, Int)? {
        guard let p = pattern, q.x >= names, q.y >= top else { return nil }
        let l = Int((q.y - top) / cell.height), k = Int((q.x - names) / cell.width); return p.lanes.indices.contains(l) && k < p.stepCount ? (l, k) : nil
    }
    private func set(_ l: Int, _ k: Int, _ v: Int) { guard let id = studio.openClip else { return }; studio.edit("Edit Steps", key: "steps") { $0.withClip(id) { $0.editPattern { $0.lanes[l].steps[k] = v } } } }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); let q = point(e); guard let p = pattern, let c = clip else { return }
        if q.x < names { let l = Int((q.y - top) / cell.height); if q.y >= top, p.lanes.indices.contains(l) { studio.engine.send(.noteOn(channel: 9, pitch: p.lanes[l].pitch, velocity: 110), to: studio.project.track(ofClip: c.id)?.id) }; return }
        guard let (l, k) = at(q) else { return }; let v = p.lanes[l].steps[k]
        if e.modifierFlags.contains(.option), v > 0 { shaping = (l, k, q.y, v); return }
        painting = v == 0; set(l, k, painting! ? (e.modifierFlags.contains(.shift) ? 60 : 100) : 0)
        if painting!, !studio.isPlaying { studio.engine.send(.noteOn(channel: 9, pitch: p.lanes[l].pitch, velocity: 100), to: studio.project.track(ofClip: c.id)?.id) }
    }
    override func mouseDragged(with e: NSEvent) {
        let q = point(e)
        if let (l, k, y, v) = shaping { set(l, k, min(max(v + Int((y - q.y) * 1.5), 1), 127)); return }
        if let on = painting, let (l, k) = at(q), (pattern!.lanes[l].steps[k] > 0) != on { set(l, k, on ? 100 : 0) }
    }
    override func mouseUp(with e: NSEvent) { painting = nil; shaping = nil; studio.endEdit() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Step sequencer. " + (pattern?.lanes.map { l in "\(l.name): \(l.steps.enumerated().filter { $0.element > 0 }.map { "\($0.offset + 1)" }.joined(separator: " "))" }.joined(separator: ". ") ?? "") }
}

struct EditorPanel: View {
    @EnvironmentObject var studio: Studio
    static let grids: [(String, Int)] = [("1/4", 960), ("1/8", 480), ("1/8 triplet", 320), ("1/16", 240), ("1/16 triplet", 160), ("1/32", 120), ("Off", 0)]
    var body: some View {
        if let c = studio.openClip.flatMap(studio.project.clip) {
            VStack(spacing: 0) {
                switch c.content {
                case .midi where c.drummer != nil: DrummerPanel(clip: c, drummer: c.drummer!).id(c.id)
                case .midi:
                    PanelHeader(title: c.name) {
                        Picker("Show", selection: $studio.showScore) { Text("Piano Roll").tag(false); Text("Score").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        Spacer()
                        if studio.showScore { ScoreControls(clip: c) } else {
                        Picker("Grid", selection: $studio.grid) { ForEach(Self.grids, id: \.1) { Text($0.0).tag($0.1) } }.frame(width: 140)
                        Labelled("Strength", $studio.strength); Labelled("Swing", $studio.noteSwing)
                        Button("Quantize") { studio.quantize() }.disabled(studio.grid == 0).help(studio.hint("Move notes to the grid", .quantize))
                        }
                    }
                    if studio.showScore { Hosted { ScoreView($0) } } else { Hosted { PianoRollView($0) } }
                case .pattern(let p):
                    PanelHeader(title: c.name) {
                        Spacer(); RepeatControls()
                        Picker("Steps", selection: Binding(get: { p.stepCount }, set: { n in studio.edit("Pattern Length") { $0.withClip(c.id) { $0.editPattern { $0.setStepCount(n) } } } })) { Text("16").tag(16); Text("32").tag(32) }.pickerStyle(.segmented).frame(width: 150)
                        Labelled("Swing", Binding(get: { p.swing }, set: { v in studio.edit("Swing", key: "swing") { $0.withClip(c.id) { $0.editPattern { $0.swing = v } } } }))
                        Button("Clear") { studio.edit("Clear Pattern") { $0.withClip(c.id) { $0.editPattern { for i in $0.lanes.indices { $0.lanes[i].steps = $0.lanes[i].steps.map { _ in 0 } } } } } }
                    }
                    Hosted { StepView($0) }
                case .audio(let a): AudioClipPanel(clip: c, audio: a).id(c.id)
                }
            }.controlSize(.small).font(Theme.body)
        } else {
            if studio.showsGrid { EmptyState(icon: "pianokeys", title: "No clip is open", detail: "Double-click a clip in the grid to edit it, or double-click an empty cell of an instrument track to make one.",
                                             action: studio.track?.playsNotes == true ? ("New Clip", { let t = studio.selectedTrack!; var s = 0; while studio.project[Cell(t, s)] != nil { s += 1 }; if s < Project.mostScenes { studio.newCell(Cell(t, s)) } }) : nil) }
            else { EmptyState(icon: "pianokeys", title: "No clip is open", detail: "Double-click a clip to edit it, or double-click an empty part of an instrument track to make one.",
                       action: studio.track?.playsNotes == true ? ("New Clip at Playhead", { studio.newClip(on: studio.selectedTrack!, at: studio.live.tick) }) : nil) }
        }
    }
}
struct Labelled: View {
    let name: String; @Binding var value: Double
    init(_ n: String, _ v: Binding<Double>) { name = n; _value = v }
    var body: some View { HStack(spacing: 5) { Text(name).foregroundStyle(Theme.secondary.ui).fixedSize(); Slider(value: $value, in: 0...1).frame(width: 80).accessibilityLabel(name); Text("\(Int(value * 100))%").font(Theme.value).frame(width: 32, alignment: .trailing) } }
}
func pitchText(_ a: AudioContent) -> String { a.cents == 0 ? String(format: "%+d st", a.transpose) : String(format: "%+.2f st", Double(a.transpose) + Double(a.cents) / 100) }
func stretchText(_ a: AudioContent) -> String { String(format: abs(a.stretch * 100 - (a.stretch * 100).rounded()) < 0.05 ? "%.0f%%" : "%.1f%%", a.stretch * 100) }

struct AudioClipPanel: View {
    @EnvironmentObject var studio: Studio
    let clip: Clip, audio: AudioContent
    @State private var tempo = ""
    @FocusState private var editing: Bool
    private func set(_ name: String, _ f: @escaping (inout AudioContent) -> Void) { studio.edit(name, key: "audio" + name) { $0.withClip(clip.id) { c in if case .audio(var a) = c.content { f(&a); c.content = .audio(a) } } } }
    /// The tempo the recording was played at, if it now fits the project.
    private var clipTempo: Double { audio.stretch * studio.project.tempo(at: clip.start) }
    private func show() { tempo = String(format: "%.2f", clipTempo).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }
    private func commit() { if let v = Double(tempo.replacingOccurrences(of: ",", with: ".")), v > 0, abs(v - clipTempo) > 0.005 { studio.stretch(clip.id, to: v / studio.project.tempo(at: clip.start)); studio.endEdit() }; show(); editing = false }
    private func reset() {
        studio.edit("Reset Pitch and Time") { p in p.straighten(clip.id); p.stretchClip(clip.id, to: 1); p.setFollowsTempo(clip.id, false); p.withClip(clip.id) { c in if case .audio(var a) = c.content { a.transpose = 0; a.cents = 0; a.tuning = []; c.content = .audio(a) } } }
    }
    var body: some View {
        let seconds = studio.project.duration(clip) / sampleRate, half = max(seconds / 2, 0.01)
        PanelHeader(title: clip.name) {
            Picker("Show", selection: Binding(get: { studio.side(audio) }, set: { studio.show($0) })) { Text("Clip").tag(Studio.ClipSide.clip); if !audio.takes.isEmpty { Text("Takes").tag(Studio.ClipSide.takes) }; Text("Timing").tag(Studio.ClipSide.timing); Text("Notes").tag(Studio.ClipSide.notes) }.pickerStyle(.segmented).labelsHidden().fixedSize().help(audio.takes.isEmpty ? "Change the whole clip, stretch parts of it, or tune single notes" : "Change the whole clip, choose parts of its takes, stretch parts of it, or tune single notes")
            if studio.engine.isPreparing(clip, in: studio.project) { ProgressView().controlSize(.mini); Text("Processing…").font(Theme.caption).foregroundStyle(Theme.secondary.ui) }
            Spacer()
            switch studio.side(audio) {
            case .notes: if audio.takes.isEmpty { TuneControls(clip: clip, audio: audio) }
            case .takes: TakeControls(clip: clip, audio: audio)
            case .timing: TimingControls(clip: clip, audio: audio)
            case .clip: clipControls(seconds)
            }
        }
        switch studio.side(audio) {
        case .notes:
            if audio.takes.isEmpty { Hosted { TuneView($0) } }
            else { EmptyState(icon: "music.note.list", title: "Choose your takes first", detail: "Notes are tuned in one recording at a time. Flatten the takes when you’re happy with them, then tune each part.", action: clip.loopLength == nil ? ("Flatten Takes", { studio.flatten(clip.id) }) : nil) }
        case .takes: Hosted { TakesView($0) }
        case .timing: Hosted { TimingView($0) }
        case .clip: sound(seconds, half)
        }
    }
    @ViewBuilder private func clipControls(_ seconds: Double) -> some View {
            HStack(spacing: 5) {
                Text("Clip tempo").foregroundStyle(Theme.secondary.ui).fixedSize()
                TextField("Clip tempo", text: $tempo).textFieldStyle(.roundedBorder).labelsHidden().frame(width: 58).focused($editing).onSubmit(commit).onChange(of: editing) { if !$0 { commit() } }.onAppear(perform: show).onChange(of: clipTempo) { _ in show() }
            }.help("Type the tempo this was recorded at, and the clip stretches to fit the project")
            Toggle("Follow tempo", isOn: Binding(get: { audio.followsTempo }, set: { v in studio.edit("Follow Tempo") { $0.setFollowsTempo(clip.id, v) } })).fixedSize().help("Stretch this clip wherever the tempo changes, so it stays on the beat")
            Button("Reset") { reset() }.disabled(!audio.isProcessed && !audio.followsTempo).help("Back to the original pitch and length")
            Text(String(format: "%.2f s", seconds)).font(Theme.value).foregroundStyle(Theme.secondary.ui).fixedSize(); Button("Make Instrument") { studio.makeSampler(from: clip) }.disabled(!audio.takes.isEmpty)
    }
    private func sound(_ seconds: Double, _ half: Double) -> some View {
        HStack(spacing: Theme.pad) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(66), spacing: Theme.gap), count: 3), spacing: Theme.pad) {
                Knob(label: "Transpose", value: Double(audio.transpose + 24) / 48, text: audio.transpose == 0 ? "0 st" : String(format: "%+d st", audio.transpose), initial: 0.5, bipolar: true) { v in set("Transpose") { $0.transpose = Int((v * 48).rounded()) - 24 } }
                Knob(label: "Fine tune", value: Double(audio.cents + 50) / 100, text: audio.cents == 0 ? "0 ct" : String(format: "%+d ct", audio.cents), initial: 0.5, bipolar: true) { v in set("Fine Tune") { $0.cents = Int((v * 100).rounded()) - 50 } }
                Knob(label: "Length", value: (log2(audio.stretch) + 2) / 4, text: stretchText(audio), initial: 0.5, bipolar: true) { v in studio.stretch(clip.id, to: (pow(2, v * 4 - 2) * 200).rounded() / 200) }
                Knob(label: "Gain", value: (audio.gain + 24) / 48, text: String(format: "%+.1f dB", audio.gain), initial: 0.5, bipolar: true) { v in set("Gain") { $0.gain = v * 48 - 24 } }
                Knob(label: "Fade in", value: min(audio.fadeIn / half, 1), text: String(format: "%.2f s", audio.fadeIn), initial: 0) { v in set("Fade In") { $0.fadeIn = v * v < 0.0001 ? 0 : v * half } }
                Knob(label: "Fade out", value: min(audio.fadeOut / half, 1), text: String(format: "%.2f s", audio.fadeOut), initial: 0) { v in set("Fade Out") { $0.fadeOut = v * v < 0.0001 ? 0 : v * half } }
            }.frame(width: 214)
            Canvas { g, s in
                let waves = Dictionary(audio.files.map { ($0, studio.waveform($0)) }, uniquingKeysWith: { x, _ in x })
                let whole = studio.project.duration(clip), begin = studio.project.exactSamples(Double(clip.start)), pieces = studio.project.audioPieces(clip); var p = Path()
                for x in stride(from: 0, to: s.width, by: 1) {
                    let at = whole * x / s.width, k = pieces.last { Double($0.start) <= begin + at + 0.5 } ?? pieces.first; guard let k else { break }
                    guard begin + at < Double(k.start + k.length), begin + at >= Double(k.start) - 1, let w = waves[k.content.file] ?? nil else { continue }; let gain = pow(10, k.content.gain / 20)
                    let i = Int(k.recorded(at: begin + at) / 256), j = max(i + 1, Int(k.recorded(at: begin + at + whole / s.width) / 256)); guard i >= 0, i < w.count else { continue }
                    var v = Double(w[i..<min(j, w.count)].max() ?? 0) * gain
                    if audio.fadeIn > 0 { v *= min(at / (audio.fadeIn * sampleRate), 1) }; if audio.fadeOut > 0 { v *= min((whole - at) / (audio.fadeOut * sampleRate), 1) }
                    let h = max(min(v, 1) * s.height / 2, 0.5); p.move(to: CGPoint(x: x, y: s.height / 2 - h)); p.addLine(to: CGPoint(x: x, y: s.height / 2 + h))
                }
                g.stroke(p, with: .color(Theme.track(studio.project.track(ofClip: clip.id)?.color ?? 0).ui))
            }.background(Theme.well.ui).clipShape(RoundedRectangle(cornerRadius: Theme.radius)).id(studio.soundsRevision).accessibilityLabel("Waveform")
        }.padding(Theme.pad).frame(maxHeight: .infinity)
    }
}
