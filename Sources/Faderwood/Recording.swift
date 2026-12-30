import AppKit
import FaderwoodAudio
import FaderwoodCore

extension Studio {
    func toggleRecord() { if isRecording { stopRecording() } else { Task { await startRecording() } } }

    /// Records every armed track. With nothing armed, the selected track is used.
    func startRecording() async {
        guard !isRecording, mastering == nil else { return }
        cancelSampling(); stopPreview()
        // Launching clips is something to record too, so the grid needs no track to be armed.
        var tracks = project.tracks.filter(\.armed), grid = showsGrid || isLaunched
        if tracks.isEmpty, !grid, let t = track, t.kind == .audio || t.playsNotes { tracks = [t] }
        grid = grid && project.tracks.contains { !$0.slots.isEmpty }
        guard !tracks.isEmpty || grid else { notice = Notice(text: "Add a track to record on first."); return }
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
        flush(); _ = engine.takeLaunched(); launches = grid ? [] : nil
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
        if launches != nil { launches! += engine.takeLaunched() }; let launched = launches ?? []; launches = nil
        engine.stop(); isPlaying = false; isRecording = false; recordClock = nil; flush()      // the track is heard again

        var written: Set<UUID> = []
        edit("Recording") { p in
            for id in takeTracks {
                guard let r = notes[engine.slot(id)] else { continue }
                var made = r.notes(clock, project: p)
                if options.tidyNotes > 0 { for i in made.indices { let q = p.quantized(made[i].start, grid: options.tidyNotes); made[i].start = p.cycle.on && made[i].start < p.cycle.end && q >= p.cycle.end ? p.cycle.start : q } }
                Self.add(made, to: id, in: &p)
            }
            if launched.contains(where: { $0.clip != Project.arrangement }) { written = p.write(launched, from: recordStart, length: elapsed) }
            for (_, r) in recordedAutomation { p.writeAutomation(r.0, r.1, recorded: r.2) }
        }
        if let take {
            // Elapsed samples when the first frame was captured, as the performer heard the music.
            let host = Double(take.hostTime), began = elapsed - Int64((Double(now) - host) * Self.hostToSeconds * sampleRate) + Int64(preferences.recordingOffset / 1000 * sampleRate)
            finish(take, began: began, until: elapsed, clock: clock, on: takeTracks.filter { project.channel($0)?.kind == .audio })
        }
        if !written.isEmpty { backToArrangement(); selectedClips = written; notice = Notice(text: "What you launched is in the arrangement now.", action: "Show Arrangement") { [weak self] in self?.showGrid = false; self?.notice = nil } }
        if options.staysWhereItStopped, !project.cycle.on { live.tick = max(live.tick, recordStart); engine.seek(live.tick); return }
        live.tick = project.cycle.on ? project.cycle.start : recordStart; engine.seek(live.tick)
    }
    static let hostToSeconds: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) * 1e-9 }()

    /// Adds to a plain MIDI clip that already covers the notes, otherwise makes a new clip on bar lines.
    static func add(_ notes: [Note], to id: UUID, in p: inout Project) {
        guard let first = notes.map(\.start).min(), let last = notes.map({ $0.start + $0.length }).max() else { return }
        let from = p.bar(at: first), to = p.bar(at: last), end = last > to.start || to.start <= from.start ? to.end : to.start
        p.withChannel(id) { t in
            if let i = t.clips.firstIndex(where: { $0.loopLength == nil && $0.drummer == nil && !$0.isPattern && !$0.isAudio && $0.start <= first && $0.end > notes.map(\.start).max()! }) {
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
                let all = pieces.map { Recorded(file: name, skip: Int($0.elapsed - began), length: Int($0.length), position: $0.position) }; var made: [UUID] = []
                edit("Recording") { p in made = tracks.compactMap { p.addRecording(all, to: $0, name: name.replacingOccurrences(of: ".wav", with: "")) { [engine] in engine.source($0)?.frames } } }
                if let c = made.first.flatMap(project.clip) {
                    let inView = openClip != nil && panel == .editor; if inView { show(.takes); open(c.id) }; selectedClips = Set(made)
                    if case .audio(let a) = c.content, a.takes.count > 1, !inView { notice = Notice(text: "“\(c.name)” has \(a.takes.count) takes. Choose the best parts of each.", action: "Show Takes") { [weak self] in self?.show(.takes); self?.open(c.id) } }
                }
                if take.dropped > 0 { notice = Notice(text: "The Mac was too busy to capture \(take.dropped) samples of that take.", isError: true) }
            } catch { notice = Notice(text: "The take couldn’t be processed. The original is kept in the project’s Audio folder. \(error.localizedDescription)", isError: true) }
        }
    }
}
