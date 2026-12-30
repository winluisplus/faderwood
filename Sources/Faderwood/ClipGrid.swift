import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

/// The clip grid of Pro: a column for each track, a row for each scene, and the mix right under it.
struct ClipGrid: View {
    @EnvironmentObject var studio: Studio
    static let steps: [(String, Double)] = [("At Once", 0), ("1/4", 1), ("1/2", 2), ("1 Bar", -1), ("2 Bars", -2), ("4 Bars", -4)]
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.pad) {
                AddTrackMenu()
                Picker("Start clips on", selection: $studio.launchEvery) { ForEach(Self.steps, id: \.1) { Text($0.0).tag($0.1) } }.controlSize(.small).fixedSize()
                    .help("Clips wait for this step of the song, so they always start in time")
                Spacer(minLength: 0)
                Toggle(isOn: $studio.padsLaunch) { Label("Launch from Pads", systemImage: "square.grid.2x2.fill") }.toggleStyle(.button).controlSize(.small)
                    .help(studio.hint("The outlined clips are on your controller’s pads. Press a pad to start or stop one.", .padLaunch))
                Button { studio.backToArrangement() } label: { Label("Back to Arrangement", systemImage: "arrow.uturn.backward") }.controlSize(.small).disabled(!studio.isLaunched)
                    .help("Every track plays what is on the timeline again")
            }.font(Theme.body).padding(.horizontal, Theme.gap).frame(height: 34).background(Theme.panel.ui).overlay(alignment: .bottom) { Theme.line.ui.frame(height: 1) }
            if studio.project.tracks.isEmpty {
                EmptyState(icon: "square.grid.3x3", title: "No tracks yet", detail: "Add a track, then fill its column with loops and parts you can start whenever you like.", action: ("Add Instrument Track", { studio.addTrack(.instrument) })).background(Theme.well.ui)
            } else {
                Hosted { GridView($0) }
                Theme.line.ui.frame(height: 1)
                GridStrips(span: studio.gridSpan)
            }
        }
    }
}

/// Mute, solo, record and volume for each column. Moves sideways with the grid.
private struct GridStrips: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var span: TimelineView_State
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 1) { ForEach(studio.project.tracks) { strip($0) } }.fixedSize().offset(x: -span.scroll).frame(maxWidth: .infinity, alignment: .leading).clipped()
            VStack(alignment: .leading, spacing: 6) {
                Button { studio.stopAllClips() } label: { Label("Stop All Clips", systemImage: "stop.fill").frame(maxWidth: .infinity) }.controlSize(.small).disabled(!studio.isLaunched).help("Stop every clip (Escape)")
                Meter(id: studio.project.master.id, vertical: false).frame(height: 5)
            }.padding(.horizontal, Theme.gap).frame(width: GridView.sceneWidth)
        }.frame(height: 56).background(Theme.window.ui)
    }
    private func strip(_ t: Track) -> some View {
        let id = t.id
        return VStack(spacing: 5) {
            HStack(spacing: 4) {
                LetterButton(letter: "M", help: studio.hint("Mute", .mute), on: t.muted, color: Theme.mute) { studio.edit("Mute") { $0.withChannel(id) { $0.muted.toggle() } } }
                LetterButton(letter: "S", help: studio.hint("Solo", .solo), on: t.soloed, color: Theme.solo) { studio.edit("Solo") { $0.withChannel(id) { $0.soloed.toggle() } } }
                LetterButton(letter: "R", help: "Record on this track", on: t.armed, color: Theme.record) { studio.setArmed(id, !t.armed) }
                Spacer(minLength: 0)
                Text(Track.faderText(t.volume)).font(Theme.value).foregroundStyle(Theme.secondary.ui)
            }
            VStack(spacing: 2) {
                Slider(value: Binding(get: { t.volume }, set: { studio.apply(.track(id, .volume), $0, key: "vol\(id)") }), in: 0...1) { if !$0 { studio.endEdit() } }.controlSize(.mini)
                    .help("Volume \(Track.faderText(t.volume)) dB").accessibilityLabel("\(t.name) volume")
                Meter(id: id, vertical: false).frame(height: 4)
            }
        }.padding(.horizontal, 6).frame(width: GridView.columnWidth - 1, height: 56).background((studio.selectedTrack == id ? Theme.raised : Theme.panel).ui).contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { studio.selectedTrack = id })
    }
}

/// Names on top, clips in the middle, a stop button under each column, and the scenes on the right.
final class GridView: StudioView {
    override var showsLevels: Bool { false }
    static let columnWidth: CGFloat = 136, sceneWidth: CGFloat = 136
    static let head: CGFloat = 26, row: CGFloat = 26, foot: CGFloat = 24
    enum Place: Equatable { case name(Int), cell(Int, Int), stop(Int), scene(Int), outside }
    private var down: CGFloat = 0                // how far the rows are scrolled
    private var press: (at: CGPoint, from: Cell)?, ghost: CGPoint?, target: Place?, seen: Cell?, seenScene: Int?, busy: [NSRect] = []
    init(_ s: Studio) { super.init(s, span: s.gridSpan); head.isHidden = true; registerForDraggedTypes([.fileURL, LoopHandle.type]) }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Where things are

    private var tracks: [Track] { studio.project.tracks }
    private var right: CGFloat { bounds.width - Self.sceneWidth }
    private var bottom: CGFloat { bounds.height - Self.foot }
    private var deepest: CGFloat { max(0, CGFloat(studio.project.sceneCount) * Self.row - (bottom - Self.head)) }
    private var widest: CGFloat { max(0, CGFloat(tracks.count) * Self.columnWidth - right) }
    private func x(_ c: Int) -> CGFloat { CGFloat(c) * Self.columnWidth - span.scroll }
    private func y(_ s: Int) -> CGFloat { Self.head + CGFloat(s) * Self.row - down }
    func rect(_ c: Int, _ s: Int) -> NSRect { NSRect(x: x(c), y: y(s), width: Self.columnWidth - 1, height: Self.row - 1) }
    func rect(scene s: Int) -> NSRect { NSRect(x: right + 1, y: y(s), width: Self.sceneWidth - 1, height: Self.row - 1) }
    func rect(stop c: Int) -> NSRect { NSRect(x: x(c), y: bottom, width: Self.columnWidth - 1, height: Self.foot) }
    private var body: NSRect { NSRect(x: 0, y: Self.head, width: max(right, 0), height: max(bottom - Self.head, 0)) }
    func place(_ q: CGPoint) -> Place {
        if q.x >= right { let s = Int((q.y - Self.head + down) / Self.row); return q.y >= Self.head && q.y < bottom && s < studio.project.sceneCount ? .scene(s) : .outside }
        let c = Int((q.x + span.scroll) / Self.columnWidth); guard tracks.indices.contains(c) else { return .outside }
        if q.y < Self.head { return .name(c) }; if q.y >= bottom { return .stop(c) }
        let s = Int((q.y - Self.head + down) / Self.row); return s < studio.project.sceneCount ? .cell(c, s) : .outside
    }

    // MARK: Following the music

    /// Only what plays or waits is drawn again.
    override func moveHead() {
        head.isHidden = true
        if studio.selectedCell != seen || studio.selectedScene != seenScene {
            seen = studio.selectedCell; seenScene = studio.selectedScene
            if let s = seen?.scene ?? seenScene { let t = Self.head, b = bottom, top = y(s); if top < t { down = max(down - (t - top), 0) } else if top + Self.row > b { down += top + Self.row - b } }
            if let c = seen.flatMap({ studio.project.trackIndex($0.track) }) { let l = x(c), over = l + Self.columnWidth - right; if l < 0 { scroll(to: span.scroll + l) } else if over > 0 { scroll(to: span.scroll + over) } }
            needsDisplay = true
        }
        if down > deepest { down = deepest; needsDisplay = true }
        var now: [NSRect] = []
        for (i, t) in tracks.enumerated() { let l = studio.live(t.id); if l.now != Project.arrangement || l.next != nil { now.append(NSRect(x: x(i), y: Self.head, width: Self.columnWidth, height: bounds.height - Self.head)) } }
        if !now.isEmpty { now.append(NSRect(x: right, y: Self.head, width: Self.sceneWidth, height: bounds.height)) }
        for r in now + busy { setNeedsDisplay(r) }; busy = now
    }
    private func scroll(to v: CGFloat) { let n = min(max(v, 0), widest); if n != span.scroll { span.scroll = n } }
    override func layout() { super.layout(); if bounds.width > 0, span.scroll > widest { DispatchQueue.main.async { [weak self] in guard let self else { return }; self.scroll(to: self.span.scroll) } } }
    override func scrollWheel(with e: NSEvent) {
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12, side = e.modifierFlags.contains(.shift) && e.scrollingDeltaX == 0
        scroll(to: span.scroll - (side ? e.scrollingDeltaY : e.scrollingDeltaX) * k)
        if !side { down = min(max(down - e.scrollingDeltaY * k, 0), deepest); needsDisplay = true }
    }
    override func magnify(with e: NSEvent) {}

    // MARK: Drawing

    private func triangle(_ r: NSRect, _ c: NSColor) { let p = NSBezierPath(); p.move(to: NSPoint(x: r.minX, y: r.minY)); p.line(to: NSPoint(x: r.maxX, y: r.midY)); p.line(to: NSPoint(x: r.minX, y: r.maxY)); p.close(); c.setFill(); p.fill() }
    private func icon(_ r: NSRect) -> NSRect { NSRect(x: r.minX + 8, y: r.midY - 4.5, width: 9, height: 9) }
    override func draw(_ d: NSRect) {
        let p = studio.project, scenes = p.sceneCount, blink = Int(CACurrentMediaTime() * 4) % 2 == 0, playing = studio.isPlaying
        Theme.well.setFill(); d.fill()
        NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: right, height: bounds.height)).addClip()
        for (i, t) in tracks.enumerated() where x(i) < right && x(i) + Self.columnWidth > 0 {
            let color = Theme.track(t.color), l = studio.live(t.id), column = NSRect(x: x(i), y: 0, width: Self.columnWidth, height: bounds.height)
            guard column.intersects(d) else { continue }
            NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: body).addClip()
            for s in 0..<scenes {
                let r = rect(i, s); guard r.maxY > Self.head, r.minY < bottom, r.intersects(d) else { continue }
                let picked = studio.selectedCell == Cell(t.id, s)
                guard let c = t.slots[s] else {
                    (studio.selectedScene == s ? Theme.raised : Theme.window).setFill(); r.fill()
                    if l.now != Project.arrangement || l.next != nil { Theme.faint.setFill(); icon(r).insetBy(dx: 1.5, dy: 1.5).fill() }
                    if picked { ring(r) }; continue
                }
                let on = l.now == c.id && playing, waits = l.next == c.id, face = c.muted ? Theme.control : on || waits ? color : color.blended(withFraction: Theme.isLight ? 0.25 : 0.35, of: Theme.window)!
                face.setFill(); r.fill()
                if on, l.next == nil || !blink {
                    let part = min(max(l.beat / p.beats(c), 0), 1); Theme.ink.withAlphaComponent(0.55).setFill(); NSRect(x: r.minX, y: r.maxY - 3, width: r.width, height: 3).fill()
                    Theme.paper.setFill(); NSRect(x: r.minX, y: r.maxY - 3, width: r.width * CGFloat(part), height: 3).fill()
                }
                let ink = c.muted ? Theme.secondary : Theme.ink
                if on { ink.setFill(); icon(r).insetBy(dx: 0.5, dy: 0.5).fill() } else if !waits || blink { triangle(icon(r), ink) }
                label(c.name, NSRect(x: r.minX + 24, y: r.minY + 5, width: r.width - (c.once == true ? 42 : 28), height: 15), ink, on ? Theme.nsStrong : Theme.nsCaption)
                if c.once == true { label("1×", NSRect(x: r.maxX - 17, y: r.minY + 6, width: 16, height: 13), ink, Theme.nsValue) }
                if picked { ring(r) }
            }
            NSGraphicsContext.restoreGraphicsState()
            // The name, and the stop button with where the clip is.
            let selected = studio.selectedTrack == t.id, h = NSRect(x: x(i), y: 0, width: Self.columnWidth - 1, height: Self.head - 1)
            (selected ? Theme.raised : Theme.panel).setFill(); h.fill(); color.setFill(); NSRect(x: h.minX, y: 0, width: h.width, height: 3).fill()
            label("\(i + 1)", NSRect(x: h.minX + 7, y: 7, width: 18, height: 14), Theme.secondary, Theme.nsValue); label(t.name, NSRect(x: h.minX + 25, y: 6, width: h.width - 30, height: 15), Theme.text, Theme.nsStrong)
            let f = rect(stop: i), inGrid = l.now != Project.arrangement; Theme.panel.setFill(); f.fill()
            let going = t.slots.values.first { $0.id == l.now }
            (l.next == Project.silence && !blink ? Theme.faint : going != nil || l.next != nil ? Theme.text : Theme.faint).setFill(); icon(f).insetBy(dx: 0.5, dy: 0.5).fill()
            let round = going.map { c -> String in let n = p.beats(c); return "\(Int(l.beat) + 1) / \(Int(n.rounded(.up)))" }
            label(!playing && l.next == nil ? "" : round ?? (inGrid ? "Stopped" : "Arrangement"), NSRect(x: f.minX + 24, y: f.minY + 6, width: f.width - 28, height: 13), going != nil ? Theme.text : Theme.faint, Theme.nsValue)
        }
        if studio.padsLaunch { pads() }
        if case .cell(let c, let s)? = target, ghost != nil || press == nil { Theme.accent.setStroke(); let b = NSBezierPath(rect: rect(c, s).insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.stroke() }
        if let g = ghost, let from = press?.from, let c = p[from] {
            let r = NSRect(x: g.x - 40, y: g.y - 12, width: Self.columnWidth - 1, height: Self.row - 1); Theme.track(p.channel(from.track)?.color ?? 0).withAlphaComponent(0.75).setFill(); r.fill(); label(c.name, r.insetBy(dx: 24, dy: 5), Theme.ink)
        }
        NSGraphicsContext.restoreGraphicsState()
        drawScenes(d, scenes, blink)
    }
    private func ring(_ r: NSRect) { Theme.text.setStroke(); let b = NSBezierPath(rect: r.insetBy(dx: 0.75, dy: 0.75)); b.lineWidth = 1.5; b.stroke() }
    /// What the controller’s pads reach.
    private func pads() {
        guard let c = studio.project.trackIndex(studio.padCorner.track) else { return }
        let n = studio.padReach, one = studio.padShape.rows, s = studio.padCorner.scene, columns = min(n.columns, tracks.count - c)
        NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: body).addClip()
        for b in 0..<studio.padShape.banks {
            let first = s + b * one, last = min(first + one, studio.project.sceneCount); guard first < last else { continue }
            let r = rect(c, first).union(rect(c + columns - 1, last - 1)).insetBy(dx: 1, dy: 1), p = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
            p.lineWidth = 2; if b > 0 { p.setLineDash([5, 4], count: 2, phase: 0) }; Theme.warning.setStroke(); p.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    private func drawScenes(_ d: NSRect, _ scenes: Int, _ blink: Bool) {
        let p = studio.project, area = NSRect(x: right, y: 0, width: Self.sceneWidth, height: bounds.height); guard area.intersects(d) else { return }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: area).addClip(); Theme.well.setFill(); area.fill()
        for s in 0..<scenes {
            let r = rect(scene: s); guard r.maxY > Self.head, r.minY < bottom else { continue }
            let mine = p.tracks.filter { $0.slots[s] != nil }, waits = mine.contains { studio.live($0.id).next == $0.slots[s]!.id }, on = studio.isPlaying && !mine.isEmpty && mine.allSatisfy { studio.live($0.id).now == $0.slots[s]!.id }
            (studio.selectedScene == s ? Theme.raised : Theme.panel).setFill(); r.fill()
            if !waits || blink { triangle(icon(r), mine.isEmpty ? Theme.control : on ? Theme.play : Theme.text) }
            label(p.sceneName(s), NSRect(x: r.minX + 24, y: r.minY + 5, width: r.width - 28, height: 15), mine.isEmpty ? Theme.secondary : Theme.text, on ? Theme.nsStrong : Theme.nsCaption)
            if studio.selectedScene == s { ring(r) }
        }
        Theme.panel.setFill(); NSRect(x: right + 1, y: 0, width: Self.sceneWidth, height: Self.head - 1).fill(); label("Scenes", NSRect(x: right + 9, y: 6, width: 100, height: 15), Theme.secondary, Theme.nsStrong)
        Theme.panel.setFill(); NSRect(x: right + 1, y: bottom, width: Self.sceneWidth, height: Self.foot).fill()
        Theme.line.setFill(); NSRect(x: right, y: 0, width: 1, height: bounds.height).fill()
    }

    // MARK: Mouse

    private func cell(_ p: Place) -> Cell? { if case .cell(let c, let s) = p, tracks.indices.contains(c) { return Cell(tracks[c].id, s) }; return nil }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); let q = point(e), p = place(q); press = nil; ghost = nil; target = nil
        switch p {
        case .name(let c): studio.selectedTrack = tracks[c].id; if e.clickCount == 2 { renameTrack(tracks[c]) }
        case .stop(let c): studio.stopTrack(tracks[c].id)
        case .scene(let s):
            studio.selectedCell = nil; studio.selectedClips = []; studio.selectedScene = s
            if q.x < right + 24 { studio.launchScene(s) } else if e.clickCount == 2 { renameScene(s) }
        case .cell(let c, _):
            let at = cell(p)!; if e.clickCount < 2 || studio.selectedCell != at { studio.select(at) }
            if q.x < x(c) + 24 { studio.press(at); return }
            if e.clickCount == 2 { if let clip = studio.project[at] { studio.open(clip.id) } else { studio.newCell(at) }; return }
            if studio.project[at] != nil { press = (q, at) }
        case .outside: studio.selectedCell = nil; studio.selectedScene = nil; studio.selectedClips = []
        }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let from = press, !studio.isRecording else { return }; let q = point(e)
        if ghost == nil, hypot(q.x - from.at.x, q.y - from.at.y) < 4 { return }
        ghost = q; let p = place(q); if let c = cell(p), let clip = studio.project[from.from], studio.project.channel(c.track)?.accepts(clip) == true { target = p; NSCursor.arrow.set() } else { target = nil; NSCursor.operationNotAllowed.set() }
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        defer { press = nil; ghost = nil; target = nil; NSCursor.arrow.set(); needsDisplay = true }
        guard ghost != nil, let from = press?.from, let to = target.flatMap(cell), to != from, let clip = studio.project[from] else { return }
        if e.modifierFlags.contains(.option) { studio.edit("Copy Clip") { $0.put(clip, in: to) } } else { studio.edit("Move Clip") { $0.move(from, to: to) } }
        studio.select(to)
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        let s = studio, idle = !s.isRecording
        switch place(point(e)) {
        case .name(let c):
            let t = tracks[c]; s.selectedTrack = t.id
            return menu([("Rename…", true, { [weak self] in self?.renameTrack(t) }), ("Duplicate Track", idle, { s.edit("Duplicate Track") { s.selectedTrack = $0.duplicateTrack(t.id) } }), nil,
                         ("Move Left", c > 0 && idle, { s.edit("Move Track") { $0.moveTrack(t.id, to: c - 1) } }), ("Move Right", c + 1 < tracks.count && idle, { s.edit("Move Track") { $0.moveTrack(t.id, to: c + 1) } }), nil,
                         ("Delete Track", idle, { s.deleteTrack(t.id) })])
        case .scene(let i):
            s.selectedCell = nil; s.selectedScene = i; let more = s.project.sceneCount < Project.mostScenes
            return menu([("Launch", s.project.tracks.contains { $0.slots[i] != nil }, { s.launchScene(i) }), ("Rename…", true, { [weak self] in self?.renameScene(i) }), nil,
                         ("Insert Scene Above", more, { s.edit("Insert Scene") { $0.insertScene(at: i) } }), ("Insert Scene Below", more, { s.edit("Insert Scene") { $0.insertScene(at: i + 1) } }),
                         ("New Scene from What’s Playing", more && s.isLaunched, { s.sceneFromPlaying() }), ("Duplicate Scene", more, { s.duplicateCell() }), nil, ("Delete Scene", s.project.sceneCount > 1, { s.clearCell() })])
        case .cell(let c, let i):
            let at = Cell(tracks[c].id, i); s.select(at)
            guard let clip = s.project[at] else {
                return menu([("New Clip", tracks[c].playsNotes, { s.newCell(at) }), ("Import Audio…", tracks[c].kind == .audio, { let o = NSOpenPanel(); o.allowedContentTypes = [.audio]; o.allowsMultipleSelection = true; if o.runModal() == .OK { s.importAudio(o.urls, track: at.track, scene: i) } }),
                             ("Paste", !s.clipboardIsEmpty, { s.pasteCell() })])
            }
            return menu([("Launch", !clip.muted, { s.launch(at) }), ("Open in Editor", true, { s.open(clip.id) }), ("Rename…", true, { Commands.rename(s, clip) }), nil,
                         (clip.once == true ? "Repeat Until Stopped" : "Play Once", true, { s.edit("Play Once") { $0.withClip(clip.id) { $0.once = $0.once == true ? nil : true } } }),
                         (clip.muted ? "Turn On" : "Turn Off", true, { s.edit(clip.muted ? "Turn On Clip" : "Turn Off Clip") { $0.withClip(clip.id) { $0.muted.toggle() } } }), nil,
                         ("Copy", true, { s.copyCell() }), ("Paste", !s.clipboardIsEmpty, { s.pasteCell() }), ("Duplicate", true, { s.duplicateCell() }), ("Copy to Arrangement at Playhead", idle, { s.copyToArrangement(at) }), nil, ("Delete", true, { s.clearCell() })])
        default: return nil
        }
    }
    private func ask(_ title: String, _ now: String) -> String? {
        let a = NSAlert(), f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); f.stringValue = now; a.messageText = title; a.accessoryView = f; a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        let n = a.runModal() == .alertFirstButtonReturn ? f.stringValue.trimmingCharacters(in: .whitespaces) : ""; return n.isEmpty ? nil : n
    }
    private func renameTrack(_ t: Track) { if let n = ask("Rename Track", t.name) { studio.edit("Rename Track") { $0.withChannel(t.id) { $0.name = n } } } }
    private func renameScene(_ i: Int) { if let n = ask("Rename Scene", studio.project.sceneName(i)) { studio.edit("Rename Scene") { $0.renameScene(i, n) } } }

    // MARK: Dropping loops and files

    private func urls(_ i: NSDraggingInfo) -> [URL] { i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.audio.identifier]]) as? [URL] ?? [] }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation {
        guard !studio.isRecording, studio.loop(on: i.draggingPasteboard) != nil || !urls(i).isEmpty else { return [] }
        target = place(convert(i.draggingLocation, from: nil)); needsDisplay = true; return .copy
    }
    override func draggingExited(_ i: NSDraggingInfo?) { target = nil; needsDisplay = true }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let q = convert(i.draggingLocation, from: nil), p = place(q); target = nil; needsDisplay = true
        // Beside the last column a track is made for it.
        let row = min(max(Int((q.y - Self.head + down) / Self.row), 0), studio.project.sceneCount - 1), c = cell(p)
        if let l = studio.loop(on: i.draggingPasteboard) { studio.add(l, track: c?.track, scene: c?.scene ?? row); return true }
        studio.importAudio(urls(i), track: c?.track, scene: c?.scene ?? row); return true
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .layoutArea }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? {
        let p = studio.project, picked = studio.selectedCell.map { c in " Selected: \(p.channel(c.track)?.name ?? ""), \(p.sceneName(c.scene)), \(p[c]?.name ?? "empty")." } ?? studio.selectedScene.map { " Selected: \(p.sceneName($0))." } ?? ""
        return "Clip grid. Arrow keys move, Return starts or stops." + picked + p.tracks.map { t in let l = studio.live(t.id); return t.slots.values.first { $0.id == l.now }.map { " \(t.name) plays \($0.name)." } ?? "" }.joined()
    }
}

/// The switch between the timeline and the clip grid, and the badge that says which workspace this is.
struct WorkspaceSwitch: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        HStack(spacing: Theme.small) {
            IconButton(icon: "rectangle.split.1x2", help: "Arrangement (Tab)", on: !studio.showGrid) { studio.showGrid = false }
            IconButton(icon: "square.grid.3x3.fill", help: "Clip Grid (Tab)", on: studio.showGrid) { studio.showGrid = true }
            ViewThatFits(in: .horizontal) { Text("PRO").fixedSize().font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.ink.ui).padding(.horizontal, 5).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 3).fill(Theme.cycle.ui)).help("The Pro workspace. Switch to Standard in Settings."); Color.clear.frame(width: 0, height: 1) }
        }.padding(.leading, Theme.small)
    }
}

/// The sound of the selected track in Pro: its instrument and effects in one row, in the order the sound passes through them.
struct DeviceRow: View {
    @EnvironmentObject var studio: Studio
    private static let units = PlugIns.available(instruments: false)
    var body: some View {
        if let t = studio.track {
            VStack(spacing: 0) {
                PanelHeader(title: t.name) { Text(t.instrument != nil ? "Sound passes from left to right" : "").font(Theme.caption).foregroundStyle(Theme.faint.ui); Spacer(); if t.kind == .drums { RepeatControls() } }
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Theme.small) {
                        if let i = t.instrument { device(i.name, color: Theme.track(t.color), nil) { instrument(i) } menu: { EmptyView() } }
                        ForEach(Array(t.effects.enumerated()), id: \.element.id) { n, e in effect(t, n, e) }
                        if t.effects.count < 8 {
                            Menu {
                                ForEach(EffectKind.allCases.filter { $0 != .audioUnit }, id: \.self) { k in Button(k.title) { add(Effect(k), t.id) } }
                                Divider(); Menu("Audio Units") { ForEach(Self.units, id: \.self) { u in Button(u.name) { add(Effect(audioUnit: u), t.id) } } }
                            } label: { Label("Add Effect", systemImage: "plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, Theme.pad).frame(minWidth: 120, maxHeight: .infinity)
                                .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.control.ui, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        }
                    }.padding(Theme.gap).frame(maxHeight: .infinity, alignment: .top)
                }.background(Theme.well.ui)
            }
        } else { EmptyState(icon: "dial.medium", title: "No track selected", detail: "Select a track to shape its sound.") }
    }
    private func add(_ e: Effect, _ t: UUID) { studio.edit("Add Effect") { $0.withChannel(t) { $0.effects.append(e) } } }
    private func change(_ name: String, _ t: UUID, _ e: UUID, _ f: @escaping (inout Effect) -> Void) { studio.edit(name) { $0.withChannel(t) { t in if let i = t.effects.firstIndex(where: { $0.id == e }) { f(&t.effects[i]) } } } }

    private func device<C: View, M: View>(_ title: String, color: NSColor, _ on: Binding<Bool>?, @ViewBuilder _ content: () -> C, @ViewBuilder menu: () -> M) -> some View {
        let lit = on?.wrappedValue ?? true
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let on { Toggle("On", isOn: on).toggleStyle(.checkbox).labelsHidden().controlSize(.mini).help("Turn this effect on or off") }
                Text(title).font(Theme.strong).foregroundStyle((lit ? Theme.text : Theme.faint).ui).lineLimit(1).fixedSize()
                Spacer(minLength: Theme.gap); menu()
            }.padding(.horizontal, Theme.gap).frame(height: 24).background(Theme.raised.ui).overlay(alignment: .top) { (lit ? color : Theme.control).ui.frame(height: 2) }
            content().padding(Theme.gap).opacity(lit ? 1 : 0.5).frame(maxHeight: .infinity, alignment: .top)
        }.fixedSize(horizontal: true, vertical: false).background(Theme.panel.ui).clipShape(RoundedRectangle(cornerRadius: Theme.radius))
    }
    private func effect(_ t: Track, _ n: Int, _ e: Effect) -> some View {
        device(e.title, color: Theme.accent, Binding(get: { !e.bypassed }, set: { v in change("Bypass", t.id, e.id) { $0.bypassed = !v } })) {
            if let f = studio.engine.failures[e.id] { VStack(alignment: .leading) { Text(f).font(Theme.body).foregroundStyle(Theme.warning.ui).frame(width: 200, alignment: .leading); Button("Try Again") { studio.engine.retry(e.id) } } }
            else if e.kind == .audioUnit { Button("Open Plug-in Window") { PlugInWindows.show(studio, e.id, e.title) } }
            else { rows(Array(e.kind.params.indices)) { i in ParamKnob(param: e.kind.params[i], value: e.values[i], target: .effect(e.id, i)) { studio.apply(.effect(e.id, i), $0, key: "fx\(e.id)\(i)") } } }
        } menu: {
            Menu {
                Button("Move Left") { studio.edit("Move Effect") { $0.withChannel(t.id) { $0.effects.swapAt(n, n - 1) } } }.disabled(n == 0)
                Button("Move Right") { studio.edit("Move Effect") { $0.withChannel(t.id) { $0.effects.swapAt(n, n + 1) } } }.disabled(n == t.effects.count - 1)
                Divider(); Button("Remove", role: .destructive) { studio.edit("Remove Effect") { $0.withChannel(t.id) { $0.effects.removeAll { $0.id == e.id } } } }
            } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 18).accessibilityLabel("Move or remove \(e.title)")
        }
    }
    @ViewBuilder private func instrument(_ i: Instrument) -> some View {
        if let f = studio.engine.failures[i.id] { VStack(alignment: .leading) { Text(f).font(Theme.body).frame(width: 220, alignment: .leading); Button("Try Again") { studio.engine.retry(i.id) } } }
        else if i.kind == .audioUnit { Button("Open Plug-in Window") { PlugInWindows.show(studio, i.id, i.name) } }
        else if i.isSoundBank { Text("This sound plays as recorded. Shape it with effects.").font(Theme.body).foregroundStyle(Theme.secondary.ui).frame(width: 170, alignment: .leading) }
        else if i.kind == .synth {
            HStack(alignment: .top, spacing: Theme.pad) { ForEach(SoundPanel.groups, id: \.0) { g in VStack(alignment: .leading, spacing: 4) { Text(g.0).font(Theme.caption).foregroundStyle(Theme.faint.ui); rows(Array(g.1)) { knob(i, $0) } } } }
        } else if i.params.isEmpty { Text("Shape each sound in Pads.").font(Theme.body).foregroundStyle(Theme.secondary.ui); }
        else { rows(Array(i.params.indices)) { knob(i, $0) } }
    }
    private func knob(_ i: Instrument, _ n: Int) -> some View { ParamKnob(param: i.params[n], value: i.values[n], target: .instrument(i.id, n)) { studio.apply(.instrument(i.id, n), $0, key: "in\(i.id)\(n)") } }
    /// Two rows, filled from the left.
    private func rows<V: View>(_ all: [Int], @ViewBuilder _ one: @escaping (Int) -> V) -> some View {
        let half = (all.count + 1) / 2
        return Grid(horizontalSpacing: 2, verticalSpacing: 6) { GridRow { ForEach(all.prefix(half), id: \.self) { one($0) } }; if all.count > 1 { GridRow { ForEach(all.dropFirst(half), id: \.self) { one($0) } } } }.fixedSize()
    }
}
