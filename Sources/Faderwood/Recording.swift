import AppKit
import FaderwoodAudio
import FaderwoodCore

extension Studio {
    func toggleRecord() { if isRecording { stopRecording() } else { Task { await startRecording() } } }

    /// Records every armed track. With nothing armed, the selected track is used.
    func startRecording() async {
        guard !isRecording, mastering == nil else { return }
        cancelSampling()
        var tracks = project.tracks.filter(\.armed)
        if tracks.isEmpty, let t = track, t.kind == .audio || t.playsNotes { tracks = [t] }
        guard !tracks.isEmpty else { notice = Notice(text: "Add a track to record on first."); return }
        let audio = tracks.filter { $0.kind == .audio }
        if !audio.isEmpty {
            if !input.isOpen { guard await openInput() else { return } }
            if let free = try? file.url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free < 1_000_000_000 {
                notice = Notice(text: "Less than 1 GB of disk space is left. Long recordings may not fit.", isError: true)
            }
            do {
                try file.create()
                try input.beginTake(file.audio.appendingPathComponent(UUID().uuidString + ".recording.wav"))
            } catch { notice = Notice(text: error.localizedDescription, isError: true); return }
        }
        // While playing, recording punches in at the current position with no count-in.
        let punchIn = isPlaying
        if punchIn { live.tick = project.ticks(engine.clock.position) }
        recordStart = live.tick
        let c = project.cycle
        recordClock = RecordClock(start: project.samples(recordStart), cycle: c.on ? (project.samples(c.start), project.samples(c.end)) : nil)
        takeTracks = tracks.map(\.id); recordedAutomation = [:]
        flush()
        midi.beginRecording(slots: Set(tracks.filter(\.playsNotes).map { engine.slot($0.id) }), latency: engine.listeningLatency)
        isRecording = true
        play(countIn: punchIn ? 0 : project.countInBars)
    }

    func stopRecording() {
        guard isRecording, let clock = recordClock else { return }
        let now = mach_absolute_time(), elapsed = engine.elapsedNow(at: now)
        let notes = midi.endRecording(at: elapsed)
        let hasAudio = takeTracks.contains { project.channel($0)?.kind == .audio }
        var take: AudioInput.Take?
        if hasAudio { do { take = try input.endTake() } catch { notice = Notice(text: "The recording stopped early: \(error.localizedDescription) What was captured is kept in the project folder.", isError: true) } }
        engine.stop(); isPlaying = false; isRecording = false; recordClock = nil

        edit("Recording") { p in
            for id in takeTracks {
                guard let r = notes[engine.slot(id)] else { continue }
                Self.add(r.notes(clock, project: p), to: id, in: &p)
            }
            for (_, r) in recordedAutomation { p.writeAutomation(r.0, r.1, recorded: r.2) }
        }
        if let take {
            // Elapsed samples when the first frame was captured, as the performer heard the music.
            let host = Double(take.hostTime), began = elapsed - Int64((Double(now) - host) * Self.hostToSeconds * sampleRate) + Int64(preferences.recordingOffset / 1000 * sampleRate)
            finish(take, began: began, until: elapsed, clock: clock, on: takeTracks.filter { project.channel($0)?.kind == .audio })
        }
        live.tick = project.cycle.on ? project.cycle.start : recordStart; engine.seek(live.tick)
    }
    static let hostToSeconds: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) * 1e-9 }()

    /// Adds to a plain MIDI clip that already covers the notes, otherwise makes a new clip on bar lines.
    static func add(_ notes: [Note], to id: UUID, in p: inout Project) {
        guard let first = notes.map(\.start).min(), let last = notes.map({ $0.start + $0.length }).max() else { return }
        let from = p.bar(at: first), to = p.bar(at: last), end = last > to.start || to.start <= from.start ? to.end : to.start
        p.withChannel(id) { t in
            if let i = t.clips.firstIndex(where: { $0.loopLength == nil && !$0.isPattern && !$0.isAudio && $0.start <= first && $0.end > notes.map(\.start).max()! }) {
                let s = t.clips[i].start
                t.clips[i].editNotes { $0 += notes.map { var n = $0; n.start -= s; return n } }
            } else {
                let s = from.start
                t.clips.append(Clip(name: t.name, start: s, length: end - s, content: .midi(notes.map { var n = $0; n.start -= s; return n })))
            }
        }
    }

    func finish(_ take: AudioInput.Take, began: Int64, until: Int64, clock: RecordClock, on tracks: [UUID]) {
        let f = file, name = f.freshAudioName((project.channel(tracks.first ?? UUID())?.name ?? "Audio") + " take"), to = f.audio.appendingPathComponent(name)
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let frames = try await Task.detached { try AudioFiles.convert(take.file, to: to, sourceRate: take.rate) }.value
                try? FileManager.default.removeItem(at: take.file)
                let pieces = clock.pieces(from: max(began, 0), to: min(began + Int64(frames), until)).filter { $0.length > 4_800 }
                guard !pieces.isEmpty else { notice = Notice(text: "Nothing was recorded: recording stopped during the count-in."); return }
                edit("Recording") { p in
                    for id in tracks {
                        guard let base = p.channel(id)?.name else { continue }
                        for piece in pieces {
                            let c = Clip(name: name.replacingOccurrences(of: ".wav", with: ""), start: p.ticks(piece.position), length: max(p.ticks(piece.position + piece.length) - p.ticks(piece.position), 1), content: .audio(AudioContent(file: name, offset: Int(piece.elapsed - began))))
                            // The newest pass lands on the armed track; earlier passes go to muted tracks below it.
                            if piece.pass == pieces.last!.pass || clock.cycleEnd == nil { p.withChannel(id) { $0.clips.append(c) } }
                            else { let t = p.addTrack(.audio, name: "\(base) pass \(piece.pass + 1)", after: id); p.withChannel(t) { $0.muted = true; $0.clips = [c] } }
                        }
                    }
                }
                if take.dropped > 0 { notice = Notice(text: "The Mac was too busy to capture \(take.dropped) samples of that take.", isError: true) }
            } catch { notice = Notice(text: "The take couldn’t be processed. The original is kept in the project’s Audio folder. \(error.localizedDescription)", isError: true) }
        }
    }
}
