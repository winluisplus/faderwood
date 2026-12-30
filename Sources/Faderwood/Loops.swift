import AppKit
import AVFoundation
import FaderwoodAudio
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

/// One that comes with the app, or a recording of the user's own.
enum LoopItem: Equatable, Identifiable {
    case built(Loop), file(URL)
    var id: String { switch self { case .built(let l): l.id; case .file(let u): u.path } }
    var name: String { switch self { case .built(let l): l.name; case .file(let u): u.deletingPathExtension().lastPathComponent } }
}

extension Studio {
    // MARK: Adding to the song

    /// Puts a loop in the song. Without a place it goes at the bar under the playhead, on a track that already plays its sound if there is one.
    func add(_ item: LoopItem, track wanted: UUID? = nil, at tick: Int? = nil, scene: Int? = nil) {
        guard !isRecording else { return }
        let scene = scene ?? (showsGrid && tick == nil ? selectedCell?.scene ?? selectedScene ?? 0 : nil)
        let f = file, start = scene != nil ? 0 : tick ?? project.bar(at: max(live.tick, 0)).start
        Task {
            do {
                try f.create()
                switch item {
                case .built(let l): try await add(l, track: wanted, at: start, dropped: tick != nil || wanted != nil, f, scene)
                case .file(let u): try await add(u, track: wanted, at: start, dropped: tick != nil || wanted != nil, f, scene)
                }
            } catch { notice = Notice(text: "“\(item.name)” couldn’t be added. \(error.localizedDescription)", isError: true) }
        }
    }
    private func add(_ l: Loop, track wanted: UUID?, at start: Int, dropped: Bool, _ f: ProjectFile, _ scene: Int?) async throws {
        let sound = try await sound(of: l, into: f.audio); guard f == file, !isRecording else { return }
        func plays(_ t: Track) -> Bool { t.instrument?.name == l.sound && (t.kind == .drums) == l.isDrums }
        // Percussion only makes sense with its own sounds; a beat fits any drum kit, and a tune any instrument.
        var target = wanted.flatMap(project.channel).flatMap { t in (l.kind == .percussion ? plays(t) : t.kind == (l.isDrums ? .drums : .instrument)) ? t.id : nil }
        if !dropped { target = track.flatMap { plays($0) ? $0.id : nil } ?? project.tracks.first(where: plays)?.id }
        edit("Add Loop") { p in
            let t = target ?? p.addTrack(l.isDrums ? .drums : .instrument, name: l.sound, instrument: sound, after: wanted ?? selectedTrack)
            if target == nil { p.withChannel(t) { $0.sendA = l.send; $0.volume = l.volume } }
            if let scene { place(l.clip(at: 0, on: p.channel(t)?.instrument, key: p.key), on: t, scene, dropped, &p); return }
            let c = l.clip(at: dropped ? start : p.room(on: t, for: l.length, from: start), on: p.channel(t)?.instrument, key: p.key)
            p.withChannel(t) { $0.clips.append(c) }; selectedTrack = t; selectedClips = [c.id]
        }
        flush()
    }
    private func add(_ u: URL, track wanted: UUID?, at start: Int, dropped: Bool, _ f: ProjectFile, _ scene: Int?) async throws {
        let base = u.deletingPathExtension().lastPathComponent, info = await loopInfo(u); var name = placedLoops[u]
        if name.map({ !FileManager.default.fileExists(atPath: f.audio.appendingPathComponent($0).path) }) ?? true { name = nil }
        let known = name, fresh = f.freshAudioName(base), to = f.audio.appendingPathComponent(known ?? fresh)
        let frames = try await Task.detached { known == nil ? try AudioFiles.convert(u, to: to) : try AudioSource(to).frames }.value
        guard f == file, !isRecording else { return }
        placedLoops[u] = known ?? fresh
        edit("Add Loop") { p in
            let c = p.loopClip(name: base, file: known ?? fresh, frames: frames, info: info ?? LoopInfo(seconds: Double(frames) / sampleRate), at: start)
            let here = wanted.flatMap(p.channel) ?? (dropped ? nil : track)
            let free = here.flatMap { t in t.kind == .audio && (dropped || scene != nil || !t.clips.contains { $0.start < c.end && $0.end > c.start }) ? t.id : nil }
            let t = free ?? p.addTrack(.audio, name: base, after: here?.id ?? selectedTrack)
            if let scene { place(c, on: t, scene, dropped, &p); return }
            p.withChannel(t) { $0.clips.append(c) }; selectedTrack = t; selectedClips = [c.id]
        }
        flush()
    }
    /// The instrument of a loop. A pack's sounds are copied to where they are needed.
    private func sound(of l: Loop, into audio: URL) async throws -> Instrument? {
        guard l.isDrums else { return l.instrument.map { var i = $0; i.id = UUID(); return i } }
        guard let pack = Self.packs.first(where: { $0.name == l.sound }) else { return nil }
        return try await kit(pack, into: audio)
    }

    // MARK: Hearing one first

    /// Plays a loop at the song's tempo and in its key, or stops it if it is the one playing.
    func preview(_ item: LoopItem) {
        if previewing == item { stopPreview(); return }
        previewing = item; startPreview()
    }
    func stopPreview() { previewTurn = UUID(); if previewing != nil { previewing = nil; previewer?.stop() } }
    /// Again from the start of its work: the song began to play, or its tempo or key changed.
    func startPreview() {
        guard let item = previewing else { return }
        let turn = UUID(); previewTurn = turn
        Task {
            do {
                let (b, repeats) = try await sound(of: item); guard previewTurn == turn else { return }
                guard isLive else { return }
                let done: @MainActor @Sendable () -> Void = { [weak self] in if self?.previewTurn == turn { self?.stopPreview() } }
                guard isPlaying, repeats else { previewer?.play(b, repeats: repeats, outputUID: preferences.outputUID, finished: done); return }
                // Join in on the next beat, as if the loop had been going since the song’s first bar.
                let beat = project.bar(at: max(live.tick, 0)).beat, soon = project.ticks(engine.position + Int64(sampleRate * 0.1)), at = (max(soon, 0) / beat + 1) * beat
                let into = Int(Double(at) * project.samplesPerTick(at: at)) % max(Int(b.frameLength), 1)
                previewer?.play(b, repeats: true, into: into, at: engine.hostTime(of: at), outputUID: preferences.outputUID, finished: done)
            } catch {
                guard previewTurn == turn, !(error is CancellationError) else { return }
                stopPreview(); notice = Notice(text: "“\(item.name)” can’t be played. \(error.localizedDescription)", isError: true)
            }
        }
    }
    /// A loop as it would sound in the song right now.
    func sound(of item: LoopItem) async throws -> (AVAudioPCMBuffer, repeats: Bool) {
        let now = project, at = max(live.tick, 0), bpm = now.tempo(at: at), key = "\(item.id)|\(bpm)|\(now.key?.name ?? "")|\(tempoOverride(item) ?? -1)"
        if let c = heardLoops.first(where: { $0.0 == key }) { return (c.1, c.2) }
        if previewer == nil { previewer = LoopPreview(library: library, cache: engine.cache) }
        let maker = previewer!; var p = Project(); p.tempo = bpm; p.key = now.key; p.metronome = false
        var repeats = true
        switch item {
        case .built(let l):
            let i = try await sound(of: l, into: maker.audio), t = p.addTrack(l.isDrums ? .drums : .instrument, instrument: i)
            p.withChannel(t) { $0.sendA = l.send; $0.volume = l.volume; $0.clips = [l.clip(at: 0, on: i, key: now.key)] }
        case .file(let u):
            let name = UUID().uuidString + ".wav", to = maker.audio.appendingPathComponent(name), info = await loopInfo(u)
            let frames = try await Task.detached { try AudioFiles.convert(u, to: to) }.value; repeats = info?.bpm != nil
            let c = p.loopClip(name: item.name, file: name, frames: frames, info: info ?? LoopInfo(seconds: Double(frames) / sampleRate), at: 0), t = p.addTrack(.audio)
            p.withChannel(t) { $0.clips = [c] }
            defer { try? FileManager.default.removeItem(at: to) }
            let b = try await maker.make(p, repeats: repeats); return keep(key, b, repeats)
        }
        return keep(key, try await maker.make(p, repeats: repeats), repeats)
    }
    private func keep(_ key: String, _ b: AVAudioPCMBuffer, _ repeats: Bool) -> (AVAudioPCMBuffer, repeats: Bool) { heardLoops = heardLoops.suffix(11) + [(key, b, repeats)]; return (b, repeats) }

    // MARK: The user's own

    func addLoops(_ urls: [URL]) {
        let had = preferences.loopFolders ?? [], new = urls.map(\.path).filter { !had.contains($0) }
        guard !new.isEmpty else { return }; preferences.loopFolders = had + new; readLoops()
    }
    /// Only takes them off the list; the files are left alone.
    func forgetLoops(_ f: LoopFolder) { preferences.loopFolders?.removeAll { $0 == f.url.path }; loopFolders.removeAll { $0 == f } }
    func readLoops() {
        let paths = preferences.loopFolders ?? []
        Task { let r = await Task.detached { paths.map { LoopFolder.read(URL(fileURLWithPath: $0)) } }.value; if paths == preferences.loopFolders ?? [] { loopFolders = r } }
    }
    func loopInfo(_ u: URL) async -> LoopInfo? {
        if loopInfos[u] == nil { loopInfos[u] = await Task.detached { LoopInfo(file: u) }.value }
        guard var i = loopInfos[u] else { return nil }
        if let t = preferences.loopTempos?[u.path] { i.bpm = t > 0 ? t : nil; i.guessed = false }
        return i
    }
    private func tempoOverride(_ item: LoopItem) -> Double? { if case .file(let u) = item { return preferences.loopTempos?[u.path] }; return nil }
    /// Zero means it should not follow the song at all; nil goes back to what the file says.
    func setLoopTempo(_ u: URL, _ bpm: Double?) {
        var t = preferences.loopTempos ?? [:]; t[u.path] = bpm; preferences.loopTempos = t
        if previewing == .file(u) { startPreview() }
    }
    func setKey(_ k: Scale?) { edit("Key") { $0.key = k } }

    /// What was dragged from the list, if it was a loop.
    func loop(on pasteboard: NSPasteboard) -> LoopItem? {
        guard let id = pasteboard.string(forType: LoopHandle.type) else { return nil }
        return Loop.all.first { $0.id == id }.map(LoopItem.built) ?? (id.hasPrefix("/") ? .file(URL(fileURLWithPath: id)) : nil)
    }
}

struct LoopBrowser: View {
    @EnvironmentObject var studio: Studio
    @State private var search = ""
    @State private var kind: Loop.Kind?
    @State private var opened: Set<String> = []
    private func match(_ s: String...) -> Bool { let w = search.split(separator: " "); return w.allSatisfy { w in s.contains { $0.localizedCaseInsensitiveContains(w) } } }
    var body: some View {
        VStack(spacing: 0) {
            TextField("Search loops", text: $search).textFieldStyle(.roundedBorder).padding([.horizontal, .top], Theme.gap)
            HStack(spacing: Theme.gap) {
                Picker("Kind", selection: $kind) { Text("All kinds").tag(Loop.Kind?.none); Divider(); ForEach(Loop.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Loop.Kind?.some($0)) } }.labelsHidden().accessibilityLabel("Kind of loop")
                Picker("Key", selection: Binding(get: { studio.project.key }, set: { studio.setKey($0) })) { Text("Song key").tag(Scale?.none); Divider(); ForEach(Scale.all, id: \.self) { Text($0.name).tag(Scale?.some($0)) } }.labelsHidden()
                    .help("The key of your song. Loops with notes are moved to fit it when you play or add them.").accessibilityLabel("Key of the song")
            }.controlSize(.small).padding(Theme.gap)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let groups = Loop.Kind.allCases.filter { kind == nil || kind == $0 }.map { k in (k, Loop.all.filter { $0.kind == k && match($0.name, $0.style, $0.sound, k.rawValue) }) }.filter { !$0.1.isEmpty }
                    let own = kind == nil ? studio.loopFolders : []
                    if kind == nil {
                        heading("My loops")
                        if own.isEmpty { Button("Add a Folder…") { Commands.addLoops(studio) }.padding(.horizontal, Theme.pad).padding(.vertical, Theme.small) }
                        ForEach(own) { folder($0) }
                    }
                    ForEach(groups, id: \.0) { k, loops in heading(k.rawValue); ForEach(loops) { LoopRow(item: .built($0), detail: "\($0.style) · \($0.bars) \($0.bars == 1 ? "bar" : "bars")") } }
                    if groups.isEmpty && !own.contains(where: { !shown($0).isEmpty }) { Text("No loops match “\(search)”.").font(Theme.body).foregroundStyle(Theme.secondary.ui).padding(Theme.pad) }
                }.padding(.bottom, Theme.pad)
            }
        }.onAppear { if studio.loopFolders.isEmpty { studio.readLoops() } }.onDisappear { studio.stopPreview() }
    }
    private func shown(_ f: LoopFolder) -> [URL] { search.isEmpty ? f.files : f.files.filter { match($0.lastPathComponent, $0.deletingLastPathComponent().lastPathComponent, f.name) } }
    private func heading(_ s: String) -> some View { Text(s).font(Theme.strong).foregroundStyle(Theme.secondary.ui).padding(.horizontal, Theme.pad).padding(.top, Theme.pad).padding(.bottom, 3) }
    @ViewBuilder private func folder(_ f: LoopFolder) -> some View {
        let files = shown(f), open = !search.isEmpty || opened.contains(f.id)
        if f.files == [f.url] { ForEach(files, id: \.self) { u in LoopRow(item: .file(u), detail: nil).contextMenu { fileMenu(u); Divider(); Button("Remove from Library") { studio.forgetLoops(f) } } } } else if search.isEmpty || !files.isEmpty {
            Button { if opened.contains(f.id) { opened.remove(f.id) } else { opened.insert(f.id) } } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(Theme.caption).foregroundStyle(Theme.faint.ui).frame(width: 14)
                    Text(f.name).font(Theme.body).foregroundStyle(Theme.text.ui).lineLimit(1); Spacer(minLength: 4)
                    Text(f.missing ? "Not found" : files.count == LoopFolder.most ? "\(files.count)+" : "\(files.count)").font(Theme.value).foregroundStyle((f.missing ? Theme.warning : Theme.faint).ui)
                }.padding(.horizontal, Theme.pad).frame(height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).help(f.missing ? "This folder was moved or isn’t connected: \(f.url.path)" : f.url.path).accessibilityLabel("\(f.name), \(files.count) loops").accessibilityValue(open ? "Open" : "Closed")
                .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }.disabled(f.missing); Button("Look Again") { studio.readLoops() }; Divider(); Button("Remove from Library") { studio.forgetLoops(f) } }
            if open { ForEach(files, id: \.self) { u in LoopRow(item: .file(u), detail: nil).contextMenu { fileMenu(u) } } }
        }
    }
    @ViewBuilder private func fileMenu(_ u: URL) -> some View {
        Button("Set Tempo…") { Commands.loopTempo(studio, u) }
        Button("Don’t Match the Song’s Tempo") { studio.setLoopTempo(u, 0) }.disabled(studio.preferences.loopTempos?[u.path] == 0)
        Button("Use the File’s Own Tempo") { studio.setLoopTempo(u, nil) }.disabled(studio.preferences.loopTempos?[u.path] == nil)
        Divider(); Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }
}

private struct LoopRow: View {
    @EnvironmentObject var studio: Studio
    let item: LoopItem, detail: String?
    @State private var read: String?
    private var tempo: Double? { if case .file(let u) = item { return studio.preferences.loopTempos?[u.path] }; return nil }
    var body: some View {
        let on = studio.previewing == item
        HStack(spacing: 6) {
            Button { studio.preview(item) } label: { Image(systemName: on ? "stop.fill" : "play.fill").font(Theme.caption).foregroundStyle((on ? Theme.play : Theme.secondary).ui).frame(width: 20, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(on ? "Stop" : "Hear it at your song’s tempo").accessibilityLabel(on ? "Stop \(item.name)" : "Play \(item.name)")
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).font(Theme.body).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.middle)
                Text(detail ?? read ?? " ").font(Theme.caption).foregroundStyle(Theme.faint.ui).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                .overlay(LoopHandle(item: item) { studio.preview(item) })
            Button { studio.add(item) } label: { Image(systemName: "plus.circle").foregroundStyle(Theme.secondary.ui).frame(width: 22, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(studio.isRecording).help("Add to the song at the playhead").accessibilityLabel("Add \(item.name)")
        }.padding(.horizontal, Theme.gap).frame(height: 36).background((on ? Theme.accent.withAlphaComponent(0.28) : .clear).ui)
            .task(id: tempo) {
                guard case .file(let u) = item else { return }; let i = await studio.loopInfo(u)
                read = i.map { i in ([i.bpm.map { (i.guessed ? "about " : "") + "\(Int($0.rounded())) BPM" } ?? String(format: "%.1f s", i.seconds)] + (i.key.map { [$0.name] } ?? [])).joined(separator: " · ") } ?? "Can’t be read"
            }
    }
}

/// The part of a row that can be dragged to the timeline. A click plays the loop.
struct LoopHandle: NSViewRepresentable {
    static let type = NSPasteboard.PasteboardType("org.faderwood.loop")
    let item: LoopItem, click: () -> Void
    final class Handle: NSView, NSDraggingSource {
        var item: LoopItem?, click: (() -> Void)?; private var from: NSPoint?
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { from = e.locationInWindow }
        override func mouseDragged(with e: NSEvent) {
            guard let f = from, let item, hypot(e.locationInWindow.x - f.x, e.locationInWindow.y - f.y) > 3 else { return }
            from = nil; let d = NSDraggingItem(pasteboardWriter: LoopHandle.writer(item)); d.setDraggingFrame(bounds, contents: picture(item.name)); beginDraggingSession(with: [d], event: e, source: self)
        }
        override func mouseUp(with e: NSEvent) { if from != nil { click?() }; from = nil }
        func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .withinApplication ? .copy : [] }
        private func picture(_ name: String) -> NSImage {
            NSImage(size: bounds.size, flipped: true) { r in
                Theme.accent.withAlphaComponent(0.85).setFill(); NSBezierPath(roundedRect: r, xRadius: Theme.radius, yRadius: Theme.radius).fill()
                (name as NSString).draw(in: r.insetBy(dx: 8, dy: 9), withAttributes: [.font: Theme.nsStrong, .foregroundColor: Theme.well]); return true
            }
        }
    }
    /// Recordings are also offered as files, so they can be dropped on the pads.
    static func writer(_ i: LoopItem) -> NSPasteboardItem {
        let p = NSPasteboardItem(); p.setString(i.id, forType: type); if case .file(let u) = i { p.setString(u.absoluteString, forType: .fileURL) }; return p
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ v: Handle, context: Context) { v.item = item; v.click = click; v.toolTip = item.name; v.setAccessibilityElement(false) }
}

extension Commands {
    static func addLoops(_ s: Studio) {
        let o = NSOpenPanel(); o.message = "Choose folders or files with loops. They stay where they are."; o.prompt = "Add"
        o.canChooseDirectories = true; o.allowsMultipleSelection = true; o.allowedContentTypes = [.audio, .folder]; if o.runModal() == .OK { s.addLoops(o.urls) }
    }
    static func loopTempo(_ s: Studio, _ u: URL) {
        let a = NSAlert(), f = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24)); a.messageText = "Tempo of “\(u.deletingPathExtension().lastPathComponent)”"
        a.informativeText = "In beats per minute, as it was recorded."; a.accessoryView = f; a.addButton(withTitle: "Set Tempo"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if let v = Double(f.stringValue.replacingOccurrences(of: ",", with: ".")), LoopInfo.speeds.contains(v) { s.setLoopTempo(u, v) } else { s.notice = Notice(text: "Type a tempo between 40 and 300.") }
    }
}
