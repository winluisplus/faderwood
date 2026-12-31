import AppKit
import FaderwoodAudio
import FaderwoodCore
import UniformTypeIdentifiers

/// MIDI files and FL Studio projects.
extension Studio {
    static let songTypes: [UTType] = [.midi] + [UTType(filenameExtension: "flp")].compactMap { $0 }
    nonisolated static func isSong(_ u: URL) -> Bool { ReadSong.types.contains(u.pathExtension.lowercased()) }

    /// Opens the file as a new song.
    @discardableResult func openSong(_ url: URL) -> Bool {
        guard !readingSong, confirmLeaving() else { return false }
        let f = ProjectFile(root.appendingPathComponent("Untitled/\(UUID().uuidString)/Untitled.faderwood"))
        read(url, into: f, stillWanted: { [file] in self.file == file && !self.isRecording }) { s in
            self.adopt(read: s.project, in: f, name: url.deletingPathExtension().lastPathComponent)
        } abandoned: { try? FileManager.default.removeItem(at: f.url.deletingLastPathComponent()) }
        return true
    }
    /// Adds the file’s tracks to this song, on the bar line at or before `tick`.
    func addSong(_ url: URL, at tick: Int? = nil) {
        guard !readingSong, !isRecording else { return }
        let f = file, at = project.bar(at: max(tick ?? live.tick, 0)).start
        read(url, into: f, at: at, stillWanted: { self.file == f && !self.isRecording }) { s in
            self.edit("Import “\(url.lastPathComponent)”") { p in
                for t in s.project.tracks {
                    let id = p.addTrack(t.kind, name: t.name, instrument: t.instrument), new = p.channel(id)!
                    p.withChannel(id) { c in c = t; c.id = id; c.name = new.name; c.color = new.color }
                }
            }
            self.flush()
        } abandoned: {}
    }

    private func read(_ url: URL, into f: ProjectFile, at tick: Int = 0, stillWanted: @escaping () -> Bool, done: @escaping (ReadSong) -> Void, abandoned: @escaping () -> Void) {
        readingSong = true; let busy = Notice(text: "Opening “\(url.lastPathComponent)”…"); notice = busy
        let time = tick > 0 ? project : nil
        Task {
            defer { readingSong = false; if notice == busy { notice = nil } }
            do {
                let (s, lost) = try await Task.detached { try Self.load(url, into: f, at: tick, in: time) }.value
                guard stillWanted() else { abandoned(); return }
                done(s)
                var parts: [String] = []
                if url.pathExtension.lowercased() == "flp" { parts.append("FL Studio’s own instruments and effects don’t come along, so similar sounds play the notes.") }
                if !s.missing.isEmpty { parts.append("Not brought over: \(s.missing.joined(separator: ", ")).") }
                if !lost.isEmpty { parts.append("\(lost.count == 1 ? "One sound file wasn’t" : "\(lost.count) sound files weren’t") found: \(lost.prefix(3).joined(separator: ", "))\(lost.count > 3 ? "…" : ""). Put them next to the project and open it again.") }
                notice = Notice(text: (["Opened “\(url.lastPathComponent)”."] + parts).joined(separator: " "))
            } catch { abandoned(); notice = Notice(text: error.localizedDescription, isError: true) }
        }
    }

    /// Reads the file, and copies the sounds it uses into the project. Gives back the names of those that aren’t there.
    nonisolated static func load(_ url: URL, into f: ProjectFile, at tick: Int = 0, in song: Project? = nil) throws -> (ReadSong, [String]) {
        let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size < 200_000_000 else { throw SongFileError.tooBig }
        var s = try ReadSong(Data(contentsOf: url), type: url.pathExtension), lost: [String] = [], made: [String: (name: String, frames: Int)] = [:]
        try f.create()
        let shift = tick, clock = song ?? s.project
        for t in s.project.tracks.indices { for c in s.project.tracks[t].clips.indices { s.project.tracks[t].clips[c].start += shift } }
        var finder = SoundFinder(beside: url)
        for x in s.sounds {
            let base = String(x.path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last ?? "Sound"), title = (base as NSString).deletingPathExtension
            var got = made[x.path]
            if got == nil, let u = finder.find(x.path) {
                let name = f.freshAudioName(title)
                if let n = try? AudioFiles.convert(u, to: f.audio.appendingPathComponent(name)) { got = (name, n); made[x.path] = got }
            }
            guard let got else {
                if !lost.contains(base) { lost.append(base) }
                s.project.withChannel(x.track) { $0.standIn(for: title) }; continue
            }
            s.project.withChannel(x.track) { t in
                if t.kind == .audio {
                    t.clips = x.clips.map { c in
                        // No longer than the recording.
                        let start = c.start + shift, full = clock.ticks(clock.samples(start) + Int64(got.frames)) - start
                        var clip = Clip(name: title, start: start, length: max(min(c.length, full), 1), content: .audio(AudioContent(file: got.name))); clip.muted = c.muted; return clip
                    }
                } else { t.kind = .instrument; t.instrument = .keys(Pad(name: title, file: got.name, end: got.frames)) }
            }
        }
        // An audio track without its recording has nothing to play.
        s.project.tracks.removeAll { t in t.kind == .audio && t.clips.isEmpty }
        return (s, lost)
    }

    func exportMidi(to url: URL) {
        guard project.tracks.contains(where: { t in t.playsNotes && t.clips.contains { !$0.muted && !$0.soundingNotes.isEmpty } }) else { notice = Notice(text: "There are no notes to export yet.", isError: true); return }
        do { try MidiFile.write(project).write(to: url, options: .atomic); notice = Notice(text: "Exported “\(url.lastPathComponent)”. It has the notes and tempo, not the sounds.") }
        catch { notice = Notice(text: "Export failed. \(error.localizedDescription)", isError: true) }
    }
}

/// Finds the sound files of a project that may come from another computer: where it says, in FL Studio’s own folder, or near the project.
struct SoundFinder {
    let folder: URL
    private var near: [String: URL]?
    init(beside u: URL) { folder = u.deletingLastPathComponent() }

    mutating func find(_ path: String) -> URL? {
        let p = path.replacingOccurrences(of: "\\", with: "/"), fm = FileManager.default
        guard let name = p.split(separator: "/").last.map(String.init) else { return nil }
        if p.hasPrefix("/"), fm.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        if p.hasPrefix("%"), let end = p.dropFirst().firstIndex(of: "%") {
            let rest = p[p.index(after: end)...]
            for app in ((try? fm.contentsOfDirectory(atPath: "/Applications")) ?? []).filter({ $0.hasPrefix("FL Studio") }).sorted().reversed() {
                let u = URL(fileURLWithPath: "/Applications/\(app)/Contents/Resources/FL" + rest); if fm.fileExists(atPath: u.path) { return u }
            }
        }
        if near == nil {
            var all: [String: URL] = [:], seen = 0
            if let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                for case let u as URL in e { seen += 1; if seen > 5_000 { break }; if e.level > 3 { e.skipDescendants() }; let k = u.lastPathComponent.lowercased(); if all[k] == nil { all[k] = u } }
            }
            near = all
        }
        return near?[name.lowercased()]
    }
}
