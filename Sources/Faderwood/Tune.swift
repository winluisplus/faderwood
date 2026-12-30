import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI

extension Studio {
    /// Whether a recording is shown as chords or as one voice. Nil until it is known.
    func showsChords(_ a: AudioContent) -> Bool? { a.tuning.isEmpty ? a.chords ?? engine.chords(a.file)?.isChords : a.isChordTuned }
    /// The notes as they were detected.
    private func foundNotes(_ a: AudioContent) -> [SungNote]? { showsChords(a).flatMap { $0 ? engine.chords(a.file)?.notes : engine.voice(a.file)?.notes } }
    /// The notes in a clip. Nil while they are still being looked for.
    func sungNotes(_ c: Clip) -> [SungNote]? {
        guard case .audio(let a) = c.content else { return nil }
        return a.tuning.isEmpty ? foundNotes(a) : a.tuning
    }
    func tune(_ name: String, key: String? = nil, _ f: (inout [SungNote]) -> Void) {
        guard let id = openClip, let c = project.clip(id), case .audio(let a) = c.content, let found = foundNotes(a) ?? (a.tuning.isEmpty ? nil : a.tuning) else { return }
        edit(name, key: key) { $0.editTuning(id, found: found, f) }
    }
    /// The chosen notes, or all of them when none is chosen.
    func isTarget(_ n: SungNote) -> Bool { selectedSung.isEmpty || selectedSung.contains(n.id) }
    /// Puts notes on the closest note of the scale, as heard after the clip’s own transposition.
    func tuneNotes() {
        guard let c = openClip.flatMap(project.clip), case .audio(let a) = c.content else { return }; let t = a.transposition, s = tuneScale
        tune("Tune Notes") { n in for i in n.indices where isTarget(n[i]) { n[i].shift = Scale.nearest(n[i].pitch + t, in: s) - t - n[i].pitch } }
    }
    func nudgeNotes(_ by: Int) {
        guard let c = openClip.flatMap(project.clip), case .audio(let a) = c.content, !selectedSung.isEmpty else { return }; let t = a.transposition, s = selectedSung
        tune("Move Notes") { n in for i in n.indices where s.contains(n[i].id) { n[i].shift = (n[i].pitch + n[i].shift + t).rounded() + Double(by) - t - n[i].pitch } }
    }
    func restoreNotes() { let s = selectedSung; tune("Back to Original") { n in for i in n.indices where s.contains(n[i].id) { n[i].shift = 0; n[i].steady = 0 } } }
    func splitNote(_ id: Int, at frame: Int) {
        guard let c = openClip.flatMap(project.clip), case .audio(let a) = c.content, let chords = showsChords(a) else { return }; let v = chords ? nil : engine.voice(a.file)
        tune("Split Note") { n in
            guard let i = n.firstIndex(where: { $0.id == id }), frame - n[i].start >= 2_400, n[i].end - frame >= 2_400 else { return }
            var b = n[i]; b.start = frame; b.pitch = v?.middle(frame, b.end) ?? b.pitch; n[i].end = frame; n[i].pitch = v?.middle(n[i].start, frame) ?? n[i].pitch; n.insert(b, at: i + 1)
        }
    }
    func joinNote(_ id: Int) {
        guard let c = openClip.flatMap(project.clip), case .audio(let a) = c.content, let chords = showsChords(a) else { return }; let v = chords ? nil : engine.voice(a.file)
        tune("Join Notes") { n in
            guard let i = n.firstIndex(where: { $0.id == id }), let k = Self.next(n, i) else { return }
            n[i].end = n[k].end; n[i].pitch = v?.middle(n[i].start, n[i].end) ?? n[i].pitch; n.remove(at: k)
        }
    }
    /// The note that comes after one: of the same voice, or on the same key inside chords.
    static func next(_ n: [SungNote], _ i: Int) -> Int? { n[(i + 1)...].firstIndex { $0.key == n[i].key } }
    /// A note the search missed. It lasts as long as what sounds with it.
    func addNote(_ pitch: Double, at frame: Int) {
        let key = Int(pitch.rounded()); guard (0...127).contains(key) else { return }
        tune("Add Note") { n in
            let near = n.filter { $0.start <= frame && $0.end > frame }.min { abs($0.pitch - pitch) < abs($1.pitch - pitch) }
            n.append(SungNote(start: near?.start ?? max(0, frame - 2_400), end: near?.end ?? frame + 24_000, pitch: Double(key), key: key))
        }
    }
    func removeNotes() { let s = selectedSung; tune("Remove Note") { $0.removeAll { s.contains($0.id) } }; selectedSung = [] }
}

/// The notes of a recorded voice or of chords, drawn where they are heard. Drag one up or down to retune it.
final class TuneView: PitchView {
    private enum Drag { case none, move(CGPoint, Int, [SungNote]), select(CGPoint, Set<Int>) }
    private var drag = Drag.none, band: NSRect?, placed: UUID?
    private var drawn: ([SungNote], [Float]) = ([], [])
    init(_ s: Studio) { super.init(s, span: s.editorSpan) }
    required init?(coder: NSCoder) { fatalError() }

    private var clip: Clip? { studio.openClip.flatMap(studio.project.clip) }
    private var audio: AudioContent? { if case .audio(let a)? = clip?.content { return a }; return nil }
    private func height(_ p: Double) -> CGFloat { top + (127 - CGFloat(p)) * row - scrollY + row / 2 }
    /// Where a clip shows each part of its recording: one stretch of sound after another, repeats included.
    private struct Part { let piece: AudioPiece, end: Int64 }
    private func parts(_ c: Clip) -> [Part] { let p = studio.project.audioPieces(c); return p.indices.map { Part(piece: p[$0], end: $0 + 1 < p.count ? p[$0 + 1].start : p[$0].start + p[$0].length) } }
    private func x(_ frame: Double, _ k: Part) -> CGFloat { x(sample: k.piece.sample(of: frame)) }
    private func x(sample: Double) -> CGFloat { keys + CGFloat(studio.project.exactTicks(sample)) * span.pointsPerTick - span.scroll }
    private func sample(_ x: CGFloat) -> Double { studio.project.exactSamples(Double((x - keys + span.scroll) / span.pointsPerTick)) }
    /// The boxes a note has on screen, one in every part that plays it.
    private func boxes(_ n: SungNote, _ ks: [Part], _ t: Double) -> [NSRect] {
        ks.compactMap { k in
            let a = max(x(Double(n.start), k), x(sample: Double(k.piece.start))), b = min(x(Double(n.end), k), x(sample: Double(k.end)))
            return b - a > 0.5 ? NSRect(x: a, y: height(n.pitch + n.shift + t) - row / 2, width: max(b - a - 1, 2), height: row - 1) : nil
        }
    }
    private func place() {
        guard let c = clip, placed != c.id, bounds.height > 40, let n = studio.sungNotes(c), let a = audio else { return }
        placed = c.id; let p = n.map { $0.pitch + $0.shift + a.transposition }.sorted(); centre(CGFloat(p.isEmpty ? 60 : p[p.count / 2]))
    }
    override func layout() { super.layout(); place(); clamp() }

    override func draw(_ d: NSRect) {
        place(); guard let c = clip, let a = audio else { return }
        let g = NSGraphicsContext.current!.cgContext, color = Theme.track(studio.project.track(ofClip: c.id)?.color ?? 0), t = a.transposition
        Theme.well.setFill(); bounds.fill(); drawGrid(g)
        let from = max(x(c.start), keys), to = max(x(c.end), keys)
        Theme.well.withAlphaComponent(0.6).setFill(); NSRect(x: keys, y: top, width: from - keys, height: bounds.height).fill(); NSRect(x: to, y: top, width: bounds.width, height: bounds.height).fill()
        let chords = studio.showsChords(a), v = chords == false ? studio.engine.voice(a.file) : nil
        guard let notes = studio.sungNotes(c), chords == true || v != nil else {
            message(studio.engine.missingFiles.contains(a.file) ? "The audio file is missing." : "Finding the notes…"); drawKeys(g, color); return
        }
        if notes.isEmpty { message(chords == true ? "No notes found. Chords need a clear sound, like a piano or guitar without drums." : "No notes found. Choose Chords if several notes sound at once."); drawKeys(g, color); return }
        g.saveGState(); NSBezierPath(rect: plot).addClip()
        let ks = parts(c)
        for n in notes {
            let on = studio.selectedSung.contains(n.id)
            for r in boxes(n, ks, t) where r.maxX > keys && r.minX < bounds.width {
                if abs(n.shift) > 0.3 {         // where it was sung
                    let o = NSBezierPath(roundedRect: r.offsetBy(dx: 0, dy: CGFloat(n.shift) * row).insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5); color.withAlphaComponent(0.5).setStroke(); o.setLineDash([3, 2], count: 2, phase: 0); o.stroke()
                }
                (on ? NSColor.white : n.isChanged ? color : color.blended(withFraction: 0.45, of: Theme.well) ?? color).setFill(); NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5).fill()
                let left = max(r.minX, keys); if r.maxX - left > 30 { label(name(n.pitch + n.shift + t), NSRect(x: left + 1, y: r.minY - 15, width: r.maxX - left, height: row), on ? Theme.text : Theme.secondary, Theme.nsValue) }     // above, clear of the line
            }
        }
        if let v { drawLine(v, notes, ks, t) }
        if let b = band { Theme.accent.withAlphaComponent(0.15).setFill(); b.fill(); Theme.accent.setStroke(); NSBezierPath(rect: b).stroke() }
        g.restoreGState(); drawKeys(g, color)
    }
    /// The line of the voice itself, as it will be heard.
    private func drawLine(_ v: VoiceTrack, _ notes: [SungNote], _ ks: [Part], _ t: Double) {
        if drawn.0 != notes || drawn.1.count != v.pitch.count { drawn = (notes, v.shifts(notes)) }
        let line = NSBezierPath(), hop = VoiceTrack.hop; line.lineWidth = 1.5; line.lineJoinStyle = .round
        for k in ks {
            let i0 = max(0, Int(k.piece.recorded(at: max(Double(k.piece.start), sample(keys)))) / hop), i1 = min(v.pitch.count - 1, Int(k.piece.recorded(at: min(Double(k.end), sample(bounds.width)))) / hop); guard i1 > i0 else { continue }
            let each = max(1, Int(CGFloat(i1 - i0) / max(plot.width * 2, 1))); var pen = false
            for i in stride(from: i0, through: i1, by: each) {
                guard v.pitch[i] > 0 else { pen = false; continue }
                let q = CGPoint(x: x(Double(i * hop), k), y: height(Double(v.pitch[i] + drawn.1[i]) + t)); if pen { line.line(to: q) } else { line.move(to: q) }; pen = true
            }
        }
        Theme.well.setStroke(); line.lineWidth = 3.5; line.stroke(); Theme.text.setStroke(); line.lineWidth = 1.5; line.stroke()
    }
    private func message(_ s: String) { label(s, NSRect(x: keys + Theme.pad, y: top + Theme.pad, width: plot.width - Theme.pad * 2, height: 16), Theme.secondary) }
    /// The nearest note, and how far off it is when that matters.
    private func name(_ p: Double) -> String { let c = Int(((p - p.rounded()) * 100).rounded()); return pitchName(Int(p.rounded())) + (abs(c) < 2 ? "" : String(format: " %+d", c)) }

    private func hit(_ q: CGPoint) -> SungNote? {
        guard let c = clip, let a = audio, plot.contains(q), let n = studio.sungNotes(c) else { return nil }; let ks = parts(c)
        return n.last { boxes($0, ks, a.transposition).contains { $0.insetBy(dx: -1, dy: -2).contains(q) } }
    }
    private func frame(_ q: CGPoint) -> Int? { let s = sample(q.x); return clip.flatMap { parts($0).first { Double($0.piece.start) <= s && s < Double($0.end) } }.map { Int($0.piece.recorded(at: s)) } }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); guard let c = clip else { return }; let q = point(e)
        if q.x < keys { return }
        if q.y < top { studio.seek(snapped(tick(q.x), e)); return }
        if let n = hit(q) {
            if e.modifierFlags.contains(.shift) { studio.selectedSung.formSymmetricDifference([n.id]) } else if !studio.selectedSung.contains(n.id) { studio.selectedSung = [n.id] }
            if e.clickCount == 2 { studio.restoreNotes(); return }
            drag = .move(q, n.id, studio.sungNotes(c) ?? [])
        } else { if !e.modifierFlags.contains(.shift) { studio.selectedSung = [] }; drag = .select(q, studio.selectedSung) }
    }
    override func mouseDragged(with e: NSEvent) {
        let q = point(e); guard let c = clip, let a = audio else { return }; let sel = studio.selectedSung, t = a.transposition
        switch drag {
        case .move(let s, let id, let before):
            guard abs(q.y - s.y) > 3, let one = before.first(where: { $0.id == id }), sel.contains(id) else { return }
            // The note under the mouse lands on a note of the scale and takes the others along. Control moves freely.
            let was = one.pitch + one.shift + t, aim = was + Double((s.y - q.y) / row), d = (e.modifierFlags.contains(.control) ? aim : Scale.nearest(aim, in: studio.tuneScale)) - was
            studio.tune("Move Notes", key: "tunedrag") { n in n = before.map { var m = $0; if sel.contains(m.id) { m.shift += d }; return m } }
        case .select(let s, let had):
            let b = NSRect(x: min(s.x, q.x), y: min(s.y, q.y), width: abs(q.x - s.x), height: abs(q.y - s.y)), ks = parts(c); band = b
            studio.selectedSung = had.union((studio.sungNotes(c) ?? []).filter { boxes($0, ks, t).contains { $0.intersects(b) } }.map(\.id)); needsDisplay = true
        case .none: break
        }
    }
    override func mouseUp(with e: NSEvent) { drag = .none; band = nil; needsDisplay = true; studio.endEdit() }
    override func menu(for e: NSEvent) -> NSMenu? {
        let q = point(e), chords = audio.flatMap(studio.showsChords) == true
        if chords, hit(q) == nil, plot.contains(q), let f = frame(q), let a = audio { let s = studio, p = 127 - Double((q.y - top + scrollY - row / 2) / row) - a.transposition; return menu([("Add Note Here", true, { s.addNote(p, at: f) })]) }
        guard let n = hit(q), let c = clip, let all = studio.sungNotes(c), let i = all.firstIndex(of: n), let f = frame(q) else { return nil }
        if !studio.selectedSung.contains(n.id) { studio.selectedSung = [n.id] }
        let s = studio, changed = all.contains { s.selectedSung.contains($0.id) && $0.isChanged }, next = Studio.next(all, i).map { all[$0].start - n.end < 4_800 } ?? false
        return menu([("Back to Original", changed, { s.restoreNotes() }), nil,
                     ("Split Here", f - n.start >= 2_400 && n.end - f >= 2_400, { s.splitNote(n.id, at: f) }), ("Join with Next Note", next, { s.joinNote(n.id) })] + (chords ? [nil, ("Not a Note", true, { s.removeNotes() })] : []))
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Notes in the recording, \(clip.flatMap(studio.sungNotes)?.count ?? 0) found, \(studio.selectedSung.count) selected" }
}

/// The controls above the notes.
struct TuneControls: View {
    @EnvironmentObject var studio: Studio
    let clip: Clip, audio: AudioContent
    private var targets: [SungNote] { (studio.sungNotes(clip) ?? []).filter(studio.isTarget) }
    var body: some View {
        let some = targets, steady = some.map(\.steady).max() ?? 0
        let chords = studio.showsChords(audio)
        Picker("Sound", selection: Binding(get: { chords ?? false }, set: { v in studio.edit("Notes") { $0.setChords(clip.id, v) }; studio.selectedSung = [] })) { Text("One Voice").tag(false); Text("Chords").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(chords == nil).help("One note at a time, or several at once")
        Picker("Scale", selection: $studio.tuneScale) {
            Text("Any note").tag(Scale?.none); Divider()
            ForEach(Scale.all.filter { !$0.minor }, id: \.self) { Text($0.name).tag(Optional($0)) }; Divider()
            ForEach(Scale.all.filter(\.minor), id: \.self) { Text($0.name).tag(Optional($0)) }
        }.frame(width: 150).help("The notes that tuning lands on")
        Button(studio.selectedSung.isEmpty ? "Tune All" : "Tune Selected") { studio.tuneNotes() }.fixedSize().disabled(some.isEmpty).help("Move notes to the closest one in the scale")
        if chords != true { Labelled("Steady", Binding(get: { steady }, set: { v in studio.tune("Steady", key: "steady") { n in for i in n.indices where studio.isTarget(n[i]) { n[i].steady = v < 0.01 ? 0 : v } } })).disabled(some.isEmpty).help("Take out vibrato and wavering within notes") }
        Button("Reset") { studio.edit("Reset Tuning") { $0.editTuning(clip.id, found: []) { $0 = [] } }; studio.selectedSung = [] }.disabled(audio.tuning.isEmpty).help("Back to the notes as they were recorded")
    }
}
