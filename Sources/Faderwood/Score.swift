import AppKit
import FaderwoodCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

extension Studio {
    /// What a track plays, ready to be written. Pads and drum kits get a drum staff.
    func scoreSource(_ t: Track, _ clips: [Clip]? = nil) -> Score.Source {
        let notes = (clips ?? t.clips.filter { !$0.muted }).flatMap { c in c.soundingNotes.map { n in var m = n; m.start += c.start; return m } }
        return Score.Source(name: t.name, notes: notes, clef: t.clef ?? .automatic, drums: t.kind == .drums || t.isKit ? { HitsView.name($0, t.instrument) } : nil)
    }
    /// The written part of one track, or of every track that plays notes.
    func score(of id: UUID?) -> Score? {
        let t = project.tracks.filter { id == nil ? $0.playsNotes && $0.clips.contains { !$0.muted && !$0.soundingNotes.isEmpty } : $0.id == id && $0.playsNotes }, end = t.flatMap(\.clips).map(\.end).max() ?? 0
        return t.isEmpty || end == 0 ? nil : Score(t.map { scoreSource($0) }, in: project, from: 0, to: end, step: scoreStep)
    }
    enum ScoreFile { case print, pdf, musicXML }
    func writeScore(_ kind: ScoreFile, of id: UUID?) {
        guard let s = score(of: id) else { notice = Notice(text: "There are no notes to write yet. Scores are made from instrument and drum tracks."); return }
        let song = isUntitled ? "My Song" : file.name, title = id.flatMap(project.channel).map { "\(song) – \($0.name)" } ?? song
        if kind == .print {
            let info = NSPrintInfo.shared; guard let d = ScorePages.pdf(s, title: title, paper: info.paperSize), let doc = PDFDocument(data: d), let op = doc.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: false) else { return }
            op.jobTitle = title; if let w = Keys.window { op.runModal(for: w, delegate: nil, didRun: nil, contextInfo: nil) } else { op.run() }; return
        }
        let p = NSSavePanel(); p.nameFieldStringValue = title.replacingOccurrences(of: "/", with: "-") + (kind == .pdf ? ".pdf" : ".musicxml"); p.allowedContentTypes = [kind == .pdf ? .pdf : UTType(filenameExtension: "musicxml", conformingTo: .xml) ?? .xml]
        guard p.runModal() == .OK, let u = p.url else { return }; save(s, kind, title: title, to: u)
    }
    func save(_ s: Score, _ kind: ScoreFile, title: String, to u: URL) {
        do {
            let d = kind == .pdf ? ScorePages.pdf(s, title: title, paper: NSPrintInfo.shared.paperSize) : Data(s.musicXML(title: title).utf8); guard let d else { return }
            try d.write(to: u, options: .atomic); notice = Notice(text: "Saved “\(u.lastPathComponent)”.")
        } catch { notice = Notice(text: "The score couldn’t be saved. \(error.localizedDescription)", isError: true) }
    }
    /// The length for new notes, and for the ones that are selected.
    func setScoreLength(_ ticks: Int) {
        scoreLength = ticks; let sel = selectedNotes; guard let id = openClip, !sel.isEmpty else { return }
        edit("Note Length") { $0.withClip(id) { $0.editNotes { n in for i in n.indices where sel.contains(n[i].id) { n[i].length = ticks } } } }
    }
}

struct ScoreMenu: View {
    @EnvironmentObject var studio: Studio
    let track: UUID?
    var body: some View {
        Button("Print…") { studio.writeScore(.print, of: track) }; Button("Save as PDF…") { studio.writeScore(.pdf, of: track) }; Button("Save for Notation Apps (MusicXML)…") { studio.writeScore(.musicXML, of: track) }
    }
}
struct ScoreControls: View {
    @EnvironmentObject var studio: Studio
    let clip: Clip
    static let lengths: [(String, Int)] = [("Whole", 3_840), ("Dotted half", 2_880), ("Half", 1_920), ("Dotted quarter", 1_440), ("Quarter", 960), ("Dotted eighth", 720), ("Eighth", 480), ("Eighth triplet", 320), ("Sixteenth", 240), ("Thirty-second", 120)]
    var body: some View {
        let t = studio.project.track(ofClip: clip.id), kit = t?.kind == .drums || t?.isKit == true
        Picker("Note", selection: Binding(get: { studio.scoreLength }, set: { studio.setScoreLength($0) })) { ForEach(Self.lengths, id: \.1) { Text($0.0).tag($0.1) } }.frame(width: 150).help("The length of new notes. Selected notes change to it.")
        if !kit { Picker("Clef", selection: Binding(get: { t?.clef ?? .automatic }, set: { c in if let id = t?.id { studio.edit("Clef") { $0.withChannel(id) { $0.clef = c == .automatic ? nil : c } } } })) { ForEach(Score.Clef.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.frame(width: 128) }
        Picker("Shortest", selection: $studio.scoreStep) { Text("1/8").tag(480); Text("1/16").tag(240); Text("1/32").tag(120) }.frame(width: 118).help("Loose playing is written to the nearest of these. What you hear doesn’t change.")
        Menu("Share") { Section("This Track") { ScoreMenu(track: t?.id) }; Section("Whole Song") { ScoreMenu(track: nil) } }.fixedSize()
    }
}

/// The open clip as sheet music. Click a note to choose it, drag it up or down, double-click an empty place to add one.
final class ScoreView: StudioView {
    override var showsLevels: Bool { false }
    private var layout_: ScoreLayout?, key: (Project, UUID, Int, CGFloat)?, scrollY: CGFloat = 0, followed = -1
    private enum Drag { case none, move(CGPoint, [Note], ScoreLayout.Mark, Int), select(CGPoint, Set<UUID>) }
    private var drag = Drag.none, band: NSRect?
    private var sounding: Int? { didSet { if let o = oldValue, o != sounding { audition(o, false) }; if let n = sounding, n != oldValue { audition(n, true) } } }
    private static let side: CGFloat = 22
    init(_ s: Studio) { super.init(s, span: s.editorSpan) }
    required init?(coder: NSCoder) { fatalError() }
    private var clip: Clip? { studio.openClip.flatMap(studio.project.clip) }
    private var notes: [Note] { if case .midi(let n)? = clip?.content { return n }; return [] }
    var drawn: ScoreLayout? {
        guard let c = clip, !c.isAudio, let t = studio.project.track(ofClip: c.id), bounds.width > 120 else { return nil }
        if let l = layout_, let k = key, k.1 == c.id, k.2 == studio.scoreStep, k.3 == bounds.width, k.0 == studio.project { return l }
        let s = Score([studio.scoreSource(t, [c])], in: studio.project, from: c.start, to: c.end, step: studio.scoreStep), l = ScoreLayout(s, sp: 8, width: bounds.width - Self.side * 2)
        if key?.1 != c.id { scrollY = 0 }; layout_ = l; key = (studio.project, c.id, studio.scoreStep, bounds.width); return l
    }
    private var limit: CGFloat { max((drawn?.height ?? 0) + 12 - bounds.height, 0) }
    private func local(_ q: CGPoint) -> CGPoint { CGPoint(x: q.x - Self.side, y: q.y + scrollY - 6) }
    override func layout() { super.layout(); scrollY = min(scrollY, limit); moveHead() }

    override func moveHead() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        guard let l = drawn, let h = l.head(editorTick) else { head.isHidden = true; return }
        let t = l.lines[h.line]
        if studio.isPlaying, h.line != followed { followed = h.line; if t.top < scrollY || t.top + t.height > scrollY + bounds.height { scrollY = min(max(t.top - 6, 0), limit); needsDisplay = true } }
        head.isHidden = false; head.frame = CGRect(x: (h.x + Self.side).rounded(), y: t.top - scrollY + 6 + t.staves[0] - 14, width: 1, height: t.staves.last! - t.staves[0] + l.sp * 4 + 28)
    }
    override func draw(_ d: NSRect) {
        Theme.well.setFill(); bounds.fill(); guard let l = drawn, let c = clip, let g = NSGraphicsContext.current?.cgContext else { return }
        let sel = studio.selectedNotes, ink = ScoreLayout.Ink(ink: Theme.text, faint: Theme.faint, chosen: Theme.accent, isChosen: { !sel.isDisjoint(with: $0) }, isFaint: { $0 < c.start || $0 >= c.end })
        g.saveGState(); g.translateBy(x: Self.side, y: 6 - scrollY)
        for (i, t) in l.lines.enumerated() where t.top + t.height > scrollY - 10 && t.top < scrollY + bounds.height { l.draw(i, g, ink) }
        g.restoreGState()
        if let b = band { Theme.accent.withAlphaComponent(0.15).setFill(); b.fill(); Theme.accent.setStroke(); NSBezierPath(rect: b).stroke() }
    }
    override func scrollWheel(with e: NSEvent) { scrollY = min(max(scrollY - e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12), 0), limit); needsDisplay = true; moveHead() }
    override func magnify(with e: NSEvent) {}

    private func change(_ name: String, _ key: String?, _ f: @escaping (inout [Note]) -> Void) { guard let id = studio.openClip else { return }; studio.edit(name, key: key) { $0.withClip(id) { $0.editNotes(f) } } }
    private func audition(_ p: Int, _ on: Bool) { if let t = clip.flatMap({ studio.project.track(ofClip: $0.id) }) { studio.engine.send(on ? .noteOn(channel: 0, pitch: p, velocity: 90) : .noteOff(channel: 0, pitch: p), to: t.id) } }
    private func isDrums() -> Bool { clip.flatMap { studio.project.track(ofClip: $0.id) }.map { $0.kind == .drums || $0.isKit } ?? false }
    /// On a drum staff a place stands for the drum that is written there.
    private func drum(at place: Int) -> Int? {
        guard let i = clip.flatMap({ studio.project.track(ofClip: $0.id)?.instrument }) else { return nil }
        var all: [Int] = []
        if let pads = i.pads { for k in pads.indices where pads[k].file != nil { all.append(k + Pad.firstPitch) } } else { all = DrumPattern.standardLanes.map(\.1) }
        var best: (pitch: Int, off: Int)?
        for p in all { let off = abs(Score.drumPlace(HitsView.name(p, i)) - place); if off < best?.off ?? .max { best = (p, off) } }
        return best?.pitch
    }
    private func pitch(_ place: Int, _ l: ScoreLayout) -> Int? { isDrums() ? drum(at: place) : min(max(Score.pitch(of: place, fifths: l.score.fifths), 0), 127) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); guard let l = drawn, let c = clip else { return }; let q = local(point(e))
        var near: ScoreLayout.Mark?
        for m in l.marks where m.rect.insetBy(dx: -3, dy: -1).contains(q) { if near == nil || abs(m.rect.midY - q.y) < abs(near!.rect.midY - q.y) { near = m } }
        if let m = near {
            if e.clickCount == 2 { change("Delete Note", nil) { $0.removeAll { m.ids.contains($0.id) } }; return }
            if e.modifierFlags.contains(.shift) { studio.selectedNotes.formSymmetricDifference(m.ids) } else if studio.selectedNotes.isDisjoint(with: m.ids) { studio.selectedNotes = Set(m.ids) }
            sounding = notes.first { m.ids.contains($0.id) }?.pitch; drag = .move(q, notes, m, 0); return
        }
        if e.clickCount == 2 || e.modifierFlags.contains(.command), let i = l.line(at: q.y) {
            let staff = l.staff(at: q.y, i), place = l.place(at: q.y, i, staff), w = studio.scoreLength
            let step: Int = w == 320 ? 320 : min(w, studio.scoreStep), t: Int = l.tick(q.x + l.sp * 0.6, i), b = studio.project.bar(at: t)
            var at: Int = b.start + (t - b.start) / step * step
            // Above or below a note joins its chord.
            let middle: CGFloat = q.x - l.sp * 0.6; var close: CGFloat = l.sp * 1.2
            for column in l.lines[i].columns { for k in column where abs(k.x - middle) < close { close = abs(k.x - middle); at = k.tick } }
            at -= c.start; guard at >= 0, at < c.length, let p = pitch(place, l) else { return }
            if let r = c.loopLength { at = (at + c.loopPhase) % r }
            let n = Note(start: at, length: w, pitch: p); change("Add Note", nil) { $0.append(n) }; studio.selectedNotes = [n.id]; sounding = p; return
        }
        if !e.modifierFlags.contains(.shift) { studio.selectedNotes = [] }
        if let i = l.line(at: q.y), e.clickCount == 1 { studio.seek(l.tick(q.x, i)) }
        drag = .select(point(e), studio.selectedNotes)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let l = drawn else { return }; let p = point(e), q = local(p), sel = studio.selectedNotes
        switch drag {
        case .move(let from, let before, let m, let last):
            let by = Int(((from.y - q.y) / (l.sp / 2)).rounded()); guard by != last else { return }; drag = .move(from, before, m, by); let fifths = l.score.fifths, drums = isDrums()
            change("Move Notes", "scoredrag") { n in n = before.map { x in
                var y = x; guard sel.contains(x.id) else { return x }
                if by != 0 { if drums { y.pitch = self.drum(at: m.place + by) ?? x.pitch } else { y.pitch = min(max(Score.pitch(of: Score.spell(x.pitch, fifths: fifths).place + by, fifths: fifths), 0), 127) } }; return y
            } }
            sounding = notes.first { m.ids.contains($0.id) }?.pitch
        case .select(let s, let had):
            let b = NSRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y)); guard band != nil || max(b.width, b.height) > 4 else { return }; band = b
            studio.selectedNotes = had.union(l.marks.filter { $0.rect.offsetBy(dx: Self.side, dy: 6 - scrollY).intersects(b) }.flatMap(\.ids)); needsDisplay = true
        case .none: break
        }
    }
    override func mouseUp(with e: NSEvent) { sounding = nil; drag = .none; band = nil; needsDisplay = true; studio.endEdit() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Score, \(notes.count) notes, \(studio.selectedNotes.count) selected. Use the arrow keys to move selected notes." }
}
