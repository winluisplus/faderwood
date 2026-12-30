import AppKit
import AVFoundation
import FaderwoodAudio
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

extension Studio {
    static let movieTypes: [UTType] = [.movie]
    static func isMovie(_ u: URL) -> Bool { UTType(filenameExtension: u.pathExtension)?.conforms(to: .movie) ?? false }
    var movieURL: URL? { project.movie.map { file.movies.appendingPathComponent($0.file) } }
    var movieIsMissing: Bool { movieURL.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false }

    func chooseMovie() { let o = NSOpenPanel(); o.allowedContentTypes = Self.movieTypes; o.message = "Choose the movie to make music for"; if o.runModal() == .OK, let u = o.url { importMovie(u) } }
    /// Copies the movie into the project and puts its own sound on a track. A project has one; a new one takes the place of the old.
    func importMovie(_ url: URL, at tick: Int = 0) {
        guard !isRecording, !importingMovie else { return }
        let f = file; importingMovie = true; let busy = Notice(text: "Importing “\(url.lastPathComponent)”…"); notice = busy
        Task {
            var made: [URL] = []
            defer { importingMovie = false; if notice == busy { notice = nil } }
            do {
                guard let info = try await MovieFile.info(url) else { importSound([url], at: tick); return }
                try f.create(); try FileManager.default.createDirectory(at: f.movies, withIntermediateDirectories: true)
                let name = f.freshMovieName(url), base = url.deletingPathExtension().lastPathComponent, to = f.movies.appendingPathComponent(name), sound = f.freshAudioName(base), wav = f.audio.appendingPathComponent(sound)
                made = [to, wav]
                try await Task.detached { try FileManager.default.copyItem(at: url, to: to) }.value
                let frames = info.hasSound ? (try? await Task.detached { try await MovieFile.takeSound(to, to: wav) }.value) : 0
                if (frames ?? 0) == 0 { try? FileManager.default.removeItem(at: wav) }
                guard f == file, !isRecording else { made.forEach { try? FileManager.default.removeItem(at: $0) }; return }
                edit("Import Movie") { p in
                    var m = Movie(file: name, name: base, seconds: info.seconds, fps: info.fps, start: tick)
                    if let n = frames, n > 0 {
                        let c = Clip(name: base, start: tick, length: p.ticks(p.samples(tick) + Int64(n)) - tick, content: .audio(AudioContent(file: sound))), t = p.addTrack(.audio, name: "Movie Sound"); m.sound = c.id
                        p.withChannel(t) { $0.clips = [c] }
                    }
                    p.movie = m
                }
                flush(); showMovie = true
                if frames == nil { notice = Notice(text: "The movie is in, but its sound couldn’t be read.", isError: true) }
            } catch { made.forEach { try? FileManager.default.removeItem(at: $0) }; notice = Notice(text: "The movie couldn’t be imported. \(error.localizedDescription)", isError: true) }
        }
    }
    func removeMovie() { edit("Remove Movie") { $0.movie = nil } }
    /// Movies are large. Ones the project no longer uses go to the Trash when it is opened, never while they could still be undone.
    func clearOldMovies() {
        for u in (try? FileManager.default.contentsOfDirectory(at: file.movies, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] where u.lastPathComponent != project.movie?.file && Self.isMovie(u) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
    }
    /// Keeps the picture with the song. Called with every frame.
    func followMovie() {
        let u = showMovie ? movieURL : nil; if u != moviePlayer.url { moviePlayer.open(u) }
        if project.movie == nil, showMovie { showMovie = false }
        guard u != nil, let m = project.movie else { return }
        let at = isPlaying ? engine.position : project.samples(live.tick), t = project.movieSeconds(atSample: at)!
        moviePlayer.follow(t >= m.from - 1e-6 && t < m.from + m.shown ? max(t, 0) : nil, playing: isPlaying && exportProgress == nil)
    }
    func movieWindowChanged() {
        if showMovie, isLive { if movieWindow == nil { movieWindow = MovieWindow(self) }; movieWindow?.title = project.movie?.name ?? "Movie"; movieWindow?.orderFront(nil) } else { movieWindow?.orderOut(nil) }
    }
    func exportMovie(to url: URL) {
        guard mastering == nil else { notice = Notice(text: "Wait until the loudness has been measured, or cancel it first."); return }
        guard let u = movieURL, !movieIsMissing else { notice = Notice(text: "The movie file is missing from this project. Import it again first.", isError: true); return }
        guard url.standardizedFileURL != u.standardizedFileURL else { return }
        stop(); if isPlaying { stop() }; cancelSampling(); exportProgress = 0; let p = project
        Task {
            do {
                let loud = try await engine.exportMovie(p, movie: u, to: url) { f in Task { @MainActor in if self.exportProgress != nil { self.exportProgress = f } } }
                notice = Notice(text: "Exported “\(url.lastPathComponent)”." + (loud.integrated == nil ? "" : " Its sound measures \(lufsText(loud.integrated)) LUFS."))
            } catch { notice = Notice(text: "Export failed. \(error.localizedDescription)", isError: true) }
            exportProgress = nil; showExport = false
        }
    }
}

/// Floats beside the project and leaves the keyboard to it. Double-click fills the screen it is on.
final class MovieWindow: NSPanel, NSWindowDelegate {
    private let studio: Studio, before = NSView()
    private var small: NSRect?
    init(_ s: Studio) {
        studio = s
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 270), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        isFloatingPanel = true; hidesOnDeactivate = false; isReleasedWhenClosed = false; appearance = NSAppearance(named: .darkAqua); backgroundColor = .black; contentMinSize = NSSize(width: 160, height: 90); delegate = self
        let v = MoviePicture(s.moviePlayer.layer) { [weak self] in self?.fill() }; contentView = v
        if !setFrameUsingName("Movie"), let r = (Keys.window ?? NSApp.mainWindow)?.frame { setFrameTopLeftPoint(NSPoint(x: r.maxX - frame.width - 24, y: r.maxY - 120)) }
        setFrameAutosaveName("Movie")
    }
    override var canBecomeKey: Bool { false }
    func windowWillClose(_ n: Notification) { studio.showMovie = false }
    func fill() {
        if let r = small { small = nil; setFrame(r, display: true) } else if let s = screen { small = frame; setFrame(s.visibleFrame, display: true) }
    }
}
final class MoviePicture: NSView {
    private let picture: CALayer, twice: () -> Void
    init(_ l: CALayer, twice: @escaping () -> Void) { picture = l; self.twice = twice; super.init(frame: .zero); wantsLayer = true; layer?.backgroundColor = NSColor.black.cgColor; layer?.addSublayer(l) }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); picture.frame = bounds; CATransaction.commit() }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { twice() } }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { "Movie. Double-click to fill the screen." }
}

/// The row above the tracks: name, time and pictures of the movie.
struct MovieRow: View {
    @EnvironmentObject var studio: Studio
    let movie: Movie
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Theme.gap) {
                Image(systemName: "film").foregroundStyle(Theme.secondary.ui).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) { Text(movie.name).font(Theme.strong).lineLimit(1).truncationMode(.middle); MovieTime(live: studio.live, movie: movie) }
                Spacer(minLength: 0)
                Button { studio.showMovie.toggle() } label: { Image(systemName: studio.showMovie ? "rectangle.inset.filled" : "rectangle") }.buttonStyle(.plain).foregroundStyle((studio.showMovie ? Theme.accent : Theme.secondary).ui).help(studio.hint("Show or hide the movie window", .movie)).accessibilityLabel(studio.showMovie ? "Hide movie window" : "Show movie window")
                Menu { MovieMenu() } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Movie options")
            }.font(Theme.body).padding(.horizontal, Theme.gap).frame(width: Theme.headerWidth, height: Theme.movieHeight).background(Theme.panel.ui).contextMenu { MovieMenu() }
            Hosted { MovieStrip($0) }.frame(height: Theme.movieHeight)
        }.overlay(alignment: .bottom) { Theme.line.ui.frame(height: 1) }
    }
}
private struct MovieTime: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var live: Live
    let movie: Movie
    var body: some View {
        let t = studio.project.movieSeconds(atSample: studio.project.samples(live.tick)) ?? 0, on = t >= movie.from - 1e-6 && t < movie.from + movie.shown
        Text(on ? Movie.timecode(t, fps: movie.fps) : "--:--:--:--").font(Theme.value).foregroundStyle(Theme.secondary.ui).help("Hours, minutes, seconds and frames of the movie").accessibilityLabel("Movie time")
    }
}
private struct MovieMenu: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Button("Move to Start of Song") { studio.edit("Move Movie") { $0.moveMovie(to: 0) } }; Button("Move to Playhead") { let t = studio.live.tick; studio.edit("Move Movie") { $0.moveMovie(to: t) } }
        Divider(); Button("Replace Movie…") { studio.chooseMovie() }.disabled(studio.importingMovie || studio.isRecording); Button("Remove Movie", role: .destructive) { studio.removeMovie() }
    }
}

final class MovieStrip: StudioView {
    override var showsLevels: Bool { false }
    private enum Grip { case body, left, right }
    private var drag: (grip: Grip, tick: Int, before: Project)?
    init(_ s: Studio) { super.init(s); s.movieFrames.onChange = { [weak self] in self?.needsDisplay = true } }
    required init?(coder: NSCoder) { fatalError() }
    private var box: NSRect? { studio.project.movie.map { m in let a = span.x(m.start); return NSRect(x: a, y: 2, width: max(span.x(studio.project.movieEnd) - a - 1, 3), height: bounds.height - 5) } }
    override func draw(_ d: NSRect) {
        Theme.well.setFill(); bounds.fill()
        for g in gridLines(span, studio.project, width: bounds.width) where g.isBar { Theme.barLine.setFill(); NSRect(x: span.x(g.tick).rounded(), y: 0, width: 1, height: bounds.height).fill() }
        guard let m = studio.project.movie, let r = box, let c = NSGraphicsContext.current?.cgContext, r.maxX > 0, r.minX < bounds.width else { return }
        c.saveGState(); NSBezierPath(roundedRect: r, xRadius: Theme.radius, yRadius: Theme.radius).addClip(); Theme.control.setFill(); r.fill()
        if studio.movieIsMissing { label("The movie file is missing. Choose Replace Movie to add it again.", NSRect(x: max(r.minX, 0) + 6, y: r.midY - 7, width: max(min(r.maxX, bounds.width) - max(r.minX, 0) - 12, 0), height: 16), Theme.text) }
        else {
            let p = studio.project, f = studio.movieFrames; f.open(studio.movieURL)
            // Steps of 1, 2, 4… so that zooming and scrolling use the same pictures again.
            let wide = r.height * f.aspect, perSecond = max(r.width / max(m.shown, 0.01), 0.0001), step = pow(2, log2(Double(wide / perSecond)).rounded(.up))
            func x(_ t: Double) -> CGFloat { p.movieTick(t).map(span.x) ?? 0 }
            let first = max(p.movieSeconds(atSample: p.samples(span.tick(max(r.minX, 0)))) ?? 0, m.from)
            var t = (first / step).rounded(.down) * step, count = 0
            while t < m.from + m.shown, x(t) < bounds.width, count < 400 {
                let a = x(t), w = max(x(t + step) - a, 1); count += 1
                if let i = f.picture(min(max(t, m.from), m.seconds - 0.01)) {
                    let h = max(r.height, w / f.aspect), size = CGSize(width: h * f.aspect, height: h)
                    c.saveGState(); c.clip(to: CGRect(x: a, y: r.minY, width: w - 1, height: r.height)); c.translateBy(x: a + w / 2, y: r.midY); c.scaleBy(x: 1, y: -1)
                    c.draw(i, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)); c.restoreGState()
                }
                t += step
            }
        }
        c.restoreGState()
    }
    private func grip(_ q: CGPoint) -> Grip? { guard let r = box, r.insetBy(dx: -3, dy: -3).contains(q) else { return nil }; let e = min(7, r.width / 4); return q.x < r.minX + e ? .left : q.x > r.maxX - e ? .right : .body }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    override func mouseMoved(with e: NSEvent) { switch grip(point(e)) { case .left, .right: NSCursor.resizeLeftRight.set(); default: NSCursor.arrow.set() } }
    override func mouseExited(with e: NSEvent) { NSCursor.arrow.set() }
    override func mouseDown(with e: NSEvent) {
        let q = point(e); guard !studio.isRecording, let g = grip(q) else { return }
        if e.clickCount == 2 { studio.showMovie = true; return }
        drag = (g, span.tick(q.x), studio.project)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let g = drag, let m = g.before.movie else { return }
        let now = Int((point(e).x + span.scroll) / span.pointsPerTick)
        studio.edit(g.grip == .body ? "Move Movie" : "Trim Movie", key: "movie") { p in
            p = g.before
            switch g.grip {
            case .body: p.moveMovie(to: self.snapped(max(m.start + now - g.tick, 0), e))
            case .left: p.trimMovie(start: self.snapped(max(now, 0), e))
            case .right: p.trimMovie(end: self.snapped(max(now, 0), e))
            }
        }
    }
    override func mouseUp(with e: NSEvent) { drag = nil; studio.endEdit() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .layoutArea }
    override func accessibilityLabel() -> String? { studio.project.movie.map { "Movie \($0.name), from bar \(studio.project.bar(at: $0.start).index + 1), \(Movie.timecode($0.shown, fps: $0.fps)) long. Drag to move it, drag its ends to trim it." } }
}
