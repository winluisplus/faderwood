import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

/// Recording straight into a pad. The input is already running while a pad is awaited, so nothing of its start is lost.
enum Sampling: Equatable {
    case off, waiting
    case recording(pad: Int, since: UInt64, latched: Bool)      // latched: tapped, not held; the next hit ends it
}

extension Studio {
    /// The sampler the pads play: the selected track's, or else the first one.
    var kitTrack: Track? { if let t = track, t.isKit { return t }; return project.tracks.first(where: \.isKit) }
    var pads: [Pad] { kitTrack?.instrument?.pads ?? [] }
    var pad: Pad? { pads.indices.contains(selectedPad) ? pads[selectedPad] : nil }
    func pitch(ofPad i: Int) -> Int { Pad.firstPitch + i }

    func addKit() {
        edit("Add Pad Track") { p in selectedTrack = p.addTrack(.drums, name: "Pads", instrument: .kit(), after: selectedTrack) }
        selectedPad = 0; flush()
    }
    func editPad(pad i: Int? = nil, _ name: String, key: String? = nil, _ f: (inout Pad) -> Void) {
        guard let id = kitTrack?.id else { return }; let i = i ?? selectedPad
        edit(name, key: key.map { "pad\($0)\(i)" }) { $0.withChannel(id) { t in if t.instrument?.pads?.indices.contains(i) == true { f(&t.instrument!.pads![i]) } } }
    }
    /// From the screen; takes the same way as a controller's pads, so it is recorded and sampled alike.
    func hit(pad i: Int, _ on: Bool, velocity: Int = 110) {
        midi.receive(on ? .noteOn(channel: 9, pitch: pitch(ofPad: i), velocity: velocity) : .noteOff(channel: 9, pitch: pitch(ofPad: i)))
    }

    // MARK: Filling pads

    /// Sounds go to the given pad and the ones after it.
    func load(_ urls: [URL], pad i: Int) {
        guard let id = kitTrack?.id, i < Pad.count else { return }; let f = file
        Task {
            var made: [Pad] = []
            for u in urls.prefix(Pad.count - i) {
                do {
                    try f.create(); let base = u.deletingPathExtension().lastPathComponent, name = f.freshAudioName(base), to = f.audio.appendingPathComponent(name)
                    let n = try await Task.detached { try AudioFiles.convert(u, to: to) }.value
                    made.append(Pad(name: base, file: name, end: n))
                } catch { notice = Notice(text: error.localizedDescription, isError: true) }
            }
            guard f == file, !made.isEmpty else { return }
            edit("Load Pads") { $0.withChannel(id) { t in for (k, p) in made.enumerated() { t.instrument?.pads?[i + k] = p } } }
            selectedPad = i
            if urls.count > Pad.count - i { notice = Notice(text: "Only the first \(Pad.count - i) sounds fit on the pads.") }
        }
    }
    // MARK: Sample packs

    static let packFolder: URL? = [Bundle.main.resourceURL?.appendingPathComponent("Packs"), URL(fileURLWithPath: "Support/Packs")].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("packs.json").path) }
    static let packs = SamplePack.all(in: packFolder)
    private static let packFiles = Set(packs.flatMap { p in p.sounds.map(p.audioName) })
    /// Pads with nothing of the user's own on them can be swapped for others.
    func holdsPack(_ t: Track) -> Bool { t.isKit && t.instrument!.pads!.allSatisfy { $0.file.map(Self.packFiles.contains) ?? true } }
    /// Puts a pack on the selected drum track, whose beats then play with it, or else on a new track.
    func choose(_ pack: SamplePack) {
        let f = file, target = track.flatMap { $0.kind == .drums && (!$0.isKit || holdsPack($0)) ? $0.id : nil }, turn = UUID(); packTurn = turn
        Task {
            do {
                try f.create(); let i = try await kit(pack, into: f.audio)
                guard f == file, packTurn == turn else { return }      // another was chosen meanwhile
                if let id = target, project.channel(id) != nil { edit("Change Sound") { $0.withChannel(id) { t in if t.name == t.instrument?.name { t.name = i.name }; t.instrument = i } } }
                else { edit("Add Track") { p in selectedTrack = p.addTrack(.drums, name: i.name, instrument: i, after: selectedTrack) } }
                selectedPad = 0; if panel == nil || panel == .sound { panel = .pads }
                flush()
            } catch { notice = Notice(text: "“\(pack.name)” couldn’t be loaded. \(error.localizedDescription)", isError: true) }
        }
    }

    static var eights: SamplePack? { packs.first { $0.name == "808 Drums" } }
    /// Drums for the pads and a bass for the keys, in one go. The drums go above any others, because the pads play the first drum track.
    func addEights() {
        guard let pack = Self.eights, let bass = Presets.synths.first(where: { $0.instrument.name == "Classic 808" })?.instrument else { return }
        let f = file, turn = UUID(); packTurn = turn
        Task {
            do {
                try f.create(); let kit = try await kit(pack, into: f.audio); guard f == file, packTurn == turn else { return }
                edit("Add 808 Set") { p in
                    let first = p.tracks.firstIndex { $0.kind == .drums }, d = p.addTrack(.drums, name: kit.name, instrument: kit, after: selectedTrack); if let first { p.moveTrack(d, to: first) }
                    var b = bass; b.id = UUID(); let low = p.addTrack(.instrument, instrument: b, after: d); selectedTrack = low
                    // Measured: a kick on the pads peaks 11 dB above the bass, so they meet halfway.
                    for (id, db) in [(d, -5.0), (low, 5.0)] { p.withChannel(id) { $0.volume = cbrt(pow(10, db / 20) / 2) } }
                }
                selectedPad = 0; flush(); notice = Notice(text: "Your pads play the 808 drums and your keys play the bass. Hold one key and press another to glide.")
            } catch { notice = Notice(text: "“\(pack.name)” couldn’t be loaded. \(error.localizedDescription)", isError: true) }
        }
    }

    /// A pack as an instrument, with its sounds copied to where a project keeps them.
    func kit(_ pack: SamplePack, into audio: URL) async throws -> Instrument {
        guard let folder = Self.packFolder else { throw AudioError.unreadable(pack.name) }
        let lengths = try await Task.detached { try pack.sounds.map { try pack.copy($0, from: folder, to: audio) } }.value
        var i = Instrument.kit(); i.name = pack.name
        for (s, n) in zip(pack.sounds, lengths) where (0..<Pad.count).contains(s.pitch - Pad.firstPitch) { var p = Pad(name: s.name, file: pack.audioName(s), end: n); p.choke = s.choke ?? 0; i.pads![s.pitch - Pad.firstPitch] = p }
        return i
    }

    enum Cut { case hits, parts(Int) }
    /// Spreads one sound over the pads. When other pads are in use, the pieces go to a new track.
    func chop(_ pad: Pad, name: String? = nil, _ how: Cut) {
        guard let f = pad.file, let s = engine.source(f), pad.end > pad.start else { return }
        let r = max(pad.start, 0)..<min(pad.end, s.frames), folder = file
        isSaving = true
        Task {
            defer { isSaving = false }
            let at: [Int]; switch how { case .hits: at = await Task.detached { Chop.hits(in: s, r) }.value; case .parts(let n): at = Chop.parts(r, n) }
            guard folder == file else { return }
            guard at.count > 1 else { notice = Notice(text: "No separate hits were found in “\(pad.name)”. Try equal parts instead."); return }
            let title = name ?? pad.name
            let pieces = at.enumerated().map { k, a -> Pad in var p = pad; p.name = "\(title) \(k + 1)"; p.start = a; p.end = k + 1 < at.count ? at[k + 1] : r.upperBound; p.play = .oneShot; return p }
            edit("Chop") { p in
                var kit = Array(repeating: Pad(), count: Pad.count); for (k, x) in pieces.prefix(Pad.count).enumerated() { kit[k] = x }
                if name == nil, let t = kitTrack, !pads.contains(where: { $0.file != nil && $0.file != f }) { p.withChannel(t.id) { $0.instrument!.pads = kit } }
                else { var i = Instrument.kit(); i.pads = kit; selectedTrack = p.addTrack(.drums, name: title + " pads", instrument: i, after: selectedTrack) }
            }
            selectedPad = 0; flush()
        }
    }
    /// Chops what an audio clip plays, at the recording's own pitch and speed.
    func chopToPads(_ c: Clip) {
        guard case .audio(let a) = c.content else { return }
        let heard = c.loopLength.map { min($0, c.length) } ?? c.length
        let n = Double(project.samples(c.start + heard) - project.samples(c.start)) / max(a.stretch, 0.01), from = Int(a.unwarped(Double(a.offset)).rounded()), to = Int(a.unwarped(Double(a.offset) + n).rounded())
        panel = .pads; chop(Pad(name: c.name, file: a.file, start: from, end: to), name: c.name, .hits)
    }
    func playOnKeys() {
        guard let p = pad, p.file != nil else { return }
        edit("Play on Keys") { x in selectedTrack = x.addTrack(.instrument, name: p.name + " keys", instrument: .keys({ var q = p; q.play = p.play == .loop ? .loop : .hold; q.release = max(q.release, 0.08); return q }()), after: kitTrack?.id) }; flush()
        notice = Notice(text: "“\(p.name)” is on a new track. Play it with your keys; C3 is its own pitch.")
    }

    // MARK: Sampling

    func toggleSampling() { if sampling == .off { Task { await startSampling() } } else { cancelSampling() } }
    func startSampling() async {
        guard sampling == .off, !isRecording else { return }
        if kitTrack == nil { addKit() }
        let open = input.isOpen
        if !open { guard await openInput() else { return } }
        guard sampling == .off, !isRecording else { return }
        do { try listen() } catch { notice = Notice(text: error.localizedDescription, isError: true); if !open { input.close() }; return }
        closeInput = !open; beginSampling()
    }
    /// Also the way in for tests, which have no microphone.
    func beginSampling() { guard let id = kitTrack?.id else { return }; sampledTrack = id; sampling = .waiting; flush() }
    private func listen() throws { try file.create(); try input.beginTake(file.audio.appendingPathComponent(UUID().uuidString + ".recording.wav")); listeningSince = Date() }
    /// Nothing has been hit for a minute: throw the silence away and carry on.
    func refreshSampling() {
        guard sampling == .waiting, input.isOpen, Date().timeIntervalSince(listeningSince) > 60 else { return }
        if let t = try? input.endTake() { try? FileManager.default.removeItem(at: t.file) }
        do { try listen() } catch { cancelSampling(); notice = Notice(text: error.localizedDescription, isError: true) }
    }
    func cancelSampling() {
        guard sampling != .off else { return }
        sampling = .off; midi.sample(nil)
        if let t = try? input.endTake() { try? FileManager.default.removeItem(at: t.file) }
        if closeInput { input.close(); closeInput = false }
    }
    func sampled(pad i: Int, _ on: Bool, at host: UInt64) {
        switch sampling {
        case .off: break
        case .waiting: if on { selectedPad = i; sampling = .recording(pad: i, since: host, latched: false) }
        case .recording(let p, let since, let latched):
            if latched { if on { finishSampling(p, since, host) } }
            else if !on, i == p { if Double(host &- since) * Self.hostToSeconds < 0.35 { sampling = .recording(pad: p, since: since, latched: true) } else { finishSampling(p, since, host) } }
        }
    }
    private func finishSampling(_ i: Int, _ from: UInt64, _ to: UInt64) {
        sampling = .off; midi.sample(nil); isSaving = true
        let id = sampledTrack
        Task {
            // The last of the sound is still on its way from the input.
            try? await Task.sleep(nanoseconds: 80_000_000)
            var take: AudioInput.Take?
            do { take = try input.endTake() } catch { notice = Notice(text: "The sample couldn’t be recorded. \(error.localizedDescription)", isError: true) }
            if closeInput { input.close(); closeInput = false }
            if let take { await place(take, pad: i, on: id, from: from, to: to) } else if notice == nil { notice = Notice(text: "Nothing was recorded. Check the input in Settings.", isError: true) }
            isSaving = false
        }
    }
    /// Cuts the part between two moments out of a take and puts it on a pad, without the silence around it.
    func place(_ take: AudioInput.Take, pad i: Int, on id: UUID?, from: UInt64, to: UInt64) async {
        func frame(_ h: UInt64) -> Double { (Double(h) - Double(take.hostTime)) * Self.hostToSeconds * take.rate }
        var a = Int(max(frame(from) - 0.03 * take.rate, 0)), b = Int(min(frame(to) + 0.02 * take.rate, Double(take.frames)))
        if b <= a { a = 0; b = take.frames }       // better all that was heard than nothing
        let part = a..<b, trims = options.trimsSamples, f = file, name = f.freshAudioName("Sample 1".replacingOccurrences(of: "1", with: "\(nextSample)")), url = f.audio.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: take.file) }
        do {
            let sound = try await Task.detached { () -> (Range<Int>?, Int) in
                let n = try AudioFiles.convert(take.file, to: url, sourceRate: take.rate, part: part); return (Chop.sound(in: try AudioSource(url)).map { trims ? $0 : 0..<n }, n)
            }.value
            guard let r = sound.0 else { try? FileManager.default.removeItem(at: url); notice = Notice(text: "Only silence was recorded, so the pad wasn’t changed. Check the input in Settings.", isError: true); return }
            guard f == file, let id, project.channel(id)?.isKit == true else { return }
            edit("Record Sample") { $0.withChannel(id) { t in
                var p = t.instrument!.pads![i]
                // A new take keeps how the pad was set up.
                p.name = name.replacingOccurrences(of: ".wav", with: ""); p.file = name; p.start = r.lowerBound; p.end = r.upperBound; t.instrument!.pads![i] = p
            } }
            selectedPad = i; flush()
            if take.dropped > 0 { notice = Notice(text: "The Mac was too busy to capture \(take.dropped) samples of that sound.", isError: true) }
        } catch { notice = Notice(text: "The sample couldn’t be saved. \(error.localizedDescription)", isError: true) }
    }
    private var nextSample: Int { (project.tracks.flatMap { $0.instrument?.pads ?? [] }.compactMap { $0.name.hasPrefix("Sample ") ? Int($0.name.dropFirst(7)) : nil }.max() ?? 0) + 1 }
}

// MARK: Panel

struct PadsPanel: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        if let t = studio.kitTrack, let p = studio.pad {
            VStack(spacing: 0) {
                PanelHeader(title: t.name) {
                    SampleButton(live: studio.live)
                    Spacer()
                    if studio.sampling == .off { RepeatControls() }     // a pad being recorded doesn’t repeat
                    Button("Load Sound…") { Commands.loadPad(studio) }.help("Put audio files on this pad and the ones after it. You can also drop them on a pad.")
                    Menu("Chop") {
                        Button("At Each Hit") { studio.chop(p, .hits) }; Divider()
                        ForEach([2, 4, 8, 16], id: \.self) { n in Button("Into \(n) Equal Parts") { studio.chop(p, .parts(n)) } }
                    }.fixedSize().disabled(p.file == nil).help("Spread this sound over the pads")
                    Button("Play on Keys") { studio.playOnKeys() }.disabled(p.file == nil).help("Play this sound at every pitch from the keyboard, on a new track")
                    Button("New Pattern") { studio.newClip(on: t.id, at: studio.live.tick) }.help("Make a step grid for these pads at the playhead")
                }
                HStack(spacing: Theme.pad) {
                    Hosted { PadGridView($0) }.frame(minWidth: 264, idealWidth: 372, maxWidth: 372).layoutPriority(-1)
                    if p.file == nil { empty } else { PadEditor(pad: p) }
                }.padding(Theme.pad)
            }.controlSize(.small).font(Theme.body)
        } else {
            EmptyState(icon: "square.grid.2x2.fill", title: "Sample with your pads", detail: "Record your voice or any sound straight into a pad, chop it up, and play it from your controller’s pads or keys.", action: ("Add Pad Track", { studio.addKit() }))
        }
    }
    private var empty: some View {
        EmptyState(icon: "waveform.badge.plus", title: "Pad \(studio.selectedPad + 1) is empty", detail: "Click Record Sample, then hold this pad while you sing or make a sound. Tap it instead to record until the next tap.", action: ("Load Sound…", { Commands.loadPad(studio) }))
    }
}
extension Commands {
    static func loadPad(_ s: Studio) { let i = s.selectedPad, o = NSOpenPanel(); o.allowedContentTypes = [.audio]; o.allowsMultipleSelection = true; if o.runModal() == .OK { s.load(o.urls, pad: i) } }
}
private struct SampleButton: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var live: Live
    var body: some View {
        let on = studio.sampling != .off
        Button { studio.toggleSampling() } label: { Label(on ? "Cancel" : "Record Sample", systemImage: on ? "xmark" : "record.circle") }.disabled(studio.isRecording || studio.isSaving).help("Record a sound into a pad")
        if on {
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Theme.well.ui); Capsule().fill((live.input > 0.98 ? Theme.record : Theme.play).ui).frame(width: g.size.width * MeterView.scale(live.input)) } }.frame(width: 70, height: 6).accessibilityLabel("Input level")
            Text(state).foregroundStyle(Theme.record.ui).monospacedDigit().lineLimit(1).fixedSize()
        }
    }
    private var state: String {
        switch studio.sampling {
        case .off: return ""
        case .waiting: return "Hold a pad to record, or tap to start and stop"
        case .recording(let p, let since, let latched):
            let s = Double(mach_absolute_time() &- since) * Studio.hostToSeconds
            return "Recording pad \(p + 1)  \(String(format: "%.1f s", max(s, 0)))" + (latched ? "  Tap to stop" : "")
        }
    }
}

/// Note repeat, for pads and drum kits alike.
struct RepeatControls: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Button { studio.padRepeat.toggle() } label: {
            Label("Repeat", systemImage: "repeat").foregroundStyle((studio.padRepeat ? Theme.accent : Theme.text).ui).padding(.horizontal, 8).frame(height: 19)
                .background(RoundedRectangle(cornerRadius: 5).fill(studio.padRepeat ? Theme.accent.ui.opacity(0.25) : Theme.control.ui)).contentShape(Rectangle())
        }.buttonStyle(.plain).fixedSize().accessibilityAddTraits(studio.padRepeat ? .isSelected : []).help(studio.hint("Held pads and drums play again and again, in time with the song", .padRepeat))
        Picker("Repeat every", selection: $studio.repeatRate) { ForEach(RepeatRate.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 104).help("How often a held pad repeats. You can change it while you hold one.")
    }
}

struct PadEditor: View {
    @EnvironmentObject var studio: Studio
    let pad: Pad
    private func knob(_ name: String, _ v: Double, _ text: String, initial: Double, bipolar: Bool = false, _ f: @escaping (inout Pad, Double) -> Void) -> some View {
        Knob(label: name, value: v, text: text, initial: initial, bipolar: bipolar) { x in studio.editPad(name, key: name) { f(&$0, x) } }.frame(width: 62)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack(spacing: Theme.gap) {
                TextField("Pad name", text: Binding(get: { pad.name }, set: { n in studio.editPad("Rename Pad", key: "name") { $0.name = n } })).textFieldStyle(.roundedBorder).frame(minWidth: 70, maxWidth: 170)
                Picker("Play", selection: Binding(get: { pad.play }, set: { v in studio.editPad("Play Mode") { $0.play = v } })) { ForEach(Pad.Play.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("One Shot plays to the end. Hold stops when you let go. Loop repeats until you let go.")
                Toggle("Reverse", isOn: Binding(get: { pad.reversed }, set: { v in studio.editPad("Reverse") { $0.reversed = v } })).fixedSize()
                Picker("Choke", selection: Binding(get: { pad.choke }, set: { v in studio.editPad("Choke Group") { $0.choke = v } })) { Text("Off").tag(0); ForEach(1..<5) { Text("Group \($0)").tag($0) } }.frame(width: 126).help("Pads in the same group cut each other off, like an open and a closed hi-hat")
            }
            Hosted { PadWaveView($0) }.frame(minHeight: 60).clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            HStack(spacing: Theme.small) {
                knob("Tune", Double(pad.tune + 24) / 48, pad.tune == 0 ? "0 st" : String(format: "%+d st", pad.tune), initial: 0.5, bipolar: true) { $0.tune = Int(($1 * 48).rounded()) - 24 }
                knob("Fine tune", Double(pad.cents + 50) / 100, pad.cents == 0 ? "0 ct" : String(format: "%+d ct", pad.cents), initial: 0.5, bipolar: true) { $0.cents = Int(($1 * 100).rounded()) - 50 }
                knob("Gain", (pad.gain + 24) / 48, String(format: "%+.1f dB", pad.gain), initial: 0.5, bipolar: true) { $0.gain = ($1 * 480).rounded() / 10 - 24 }
                knob("Pan", (pad.pan + 1) / 2, panText(pad.pan), initial: 0.5, bipolar: true) { $0.pan = $1 * 2 - 1 }
                knob("Attack", sqrt(pad.attack / 2), String(format: "%.0f ms", pad.attack * 1000), initial: 0) { $0.attack = $1 * $1 * 2 }
                knob("Release", sqrt(pad.release / 4), String(format: "%.0f ms", pad.release * 1000), initial: sqrt(0.005)) { $0.release = $1 * $1 * 4 }
                knob("Velocity", pad.velocity, "\(Int((pad.velocity * 100).rounded()))%", initial: 1) { $0.velocity = $1 }
                Spacer(minLength: 0)
                Text(String(format: "%.2f s", Double(pad.end - pad.start) / sampleRate)).font(Theme.value).foregroundStyle(Theme.secondary.ui).fixedSize().help("How long the pad plays")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Sixteen pads, laid out like an MPC: pad 1 at the bottom left. On an MPK mini, bank A is the two lower rows and bank B the two upper ones.
final class PadGridView: StudioView {
    private var down: Int?, over: Int?
    init(_ s: Studio) { super.init(s); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { fatalError() }
    override var headX: CGFloat { -1 }
    func rect(_ i: Int) -> NSRect {
        let g: CGFloat = 6, w = (bounds.width - g * 3) / 4, h = (bounds.height - g * 3) / 4
        return NSRect(x: CGFloat(i % 4) * (w + g), y: CGFloat(3 - i / 4) * (h + g), width: w, height: h)
    }
    private func at(_ q: CGPoint) -> Int? { (0..<Pad.count).first { rect($0).contains(q) } }
    override func draw(_ d: NSRect) {
        let pads = studio.pads, color = Theme.track(studio.kitTrack?.color ?? 0)
        for (i, p) in pads.enumerated() {
            let r = rect(i), shape = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6), lit = studio.held.contains(studio.pitch(ofPad: i))
            var taking = false; if case .recording(let k, _, _) = studio.sampling { taking = k == i }
            (taking ? Theme.record : lit ? color : p.file == nil ? Theme.panel : color.blended(withFraction: 0.62, of: Theme.well)!).setFill(); shape.fill()
            if studio.sampling == .waiting || over == i { Theme.record.withAlphaComponent(over == i ? 0 : 0.7).setStroke(); if over == i { Theme.accent.setStroke() }; shape.lineWidth = 1.5; shape.stroke() }
            if i == studio.selectedPad { Theme.text.setStroke(); shape.lineWidth = 2; shape.stroke() }
            let ink = lit || taking ? Theme.ink : Theme.text
            label("\(i + 1)", NSRect(x: r.minX + 7, y: r.minY + 5, width: 24, height: 14), lit || taking ? Theme.ink : Theme.secondary, Theme.nsValue)
            if p.file != nil { label(p.name, NSRect(x: r.minX + 7, y: r.maxY - 20, width: r.width - 12, height: 15), ink, Theme.nsCaption) }
            if p.choke > 0 { label("C\(p.choke)", NSRect(x: r.maxX - 24, y: r.minY + 5, width: 20, height: 14), lit || taking ? Theme.ink : Theme.secondary, Theme.nsValue) }
        }
    }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); guard let i = at(point(e)) else { return }; down = i; studio.selectedPad = i; studio.hit(pad: i, true) }
    override func mouseUp(with e: NSEvent) { if let i = down { studio.hit(pad: i, false) }; down = nil }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard let i = at(point(e)) else { return nil }; let s = studio; s.selectedPad = i; let p = s.pads[i], full = p.file != nil
        let free = s.pads.firstIndex { $0.file == nil }
        return menu([("Load Sound…", true, { Commands.loadPad(s) }), ("Duplicate to Empty Pad", full && free != nil, { if let f = free { s.editPad(pad: f, "Duplicate Pad") { $0 = p }; s.selectedPad = f } }), nil,
                     ("Chop at Each Hit", full, { s.chop(p, .hits) }), ("Play on Keys", full, { s.playOnKeys() }), ("Locate File…", p.file.map(s.engine.missingFiles.contains) == true, { s.locate(p.file!) }), nil, ("Clear Pad", full, { s.editPad(pad: i, "Clear Pad") { $0 = Pad() } })])
    }
    private func urls(_ i: NSDraggingInfo) -> [URL] { i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.audio.identifier]]) as? [URL] ?? [] }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { over = urls(i).isEmpty ? nil : at(convert(i.draggingLocation, from: nil)); needsDisplay = true; return over == nil ? [] : .copy }
    override func draggingExited(_ i: NSDraggingInfo?) { over = nil; needsDisplay = true }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool { defer { over = nil; needsDisplay = true }; guard let k = over else { return false }; studio.load(urls(i), pad: k); return true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Pads. " + studio.pads.enumerated().map { "\($0 + 1): \($1.file == nil ? "empty" : $1.name)" }.joined(separator: ", ") }
}

/// The selected pad's recording. Drag either end to trim it; double-click to look closer or see it all.
final class PadWaveView: StudioView {
    private var close = false, grab: Bool?, window_: Range<Double>?      // the part shown stays put during a drag
    init(_ s: Studio) { super.init(s) }
    required init?(coder: NSCoder) { fatalError() }
    override var headX: CGFloat { -1 }
    private var source: AudioSource? { studio.pad?.file.flatMap(studio.engine.source) }
    private func shown(_ p: Pad, _ s: AudioSource) -> Range<Double> {
        if let window_ { return window_ }
        let all = Double(s.frames), room = max(Double(p.end - p.start) * 0.15, 480)
        return close ? max(Double(p.start) - room, 0)..<min(Double(p.end) + room, all) : 0..<max(all, 1)
    }
    override func draw(_ d: NSRect) {
        Theme.well.setFill(); bounds.fill()
        guard let p = studio.pad, let f = p.file else { return }
        guard let s = source else { label("The recording “\(f)” is missing.", NSRect(x: 12, y: bounds.midY - 8, width: bounds.width - 24, height: 16), Theme.warning, Theme.nsCaption); return }
        let r = shown(p, s), per = (r.upperBound - r.lowerBound) / Double(bounds.width), coarse = per >= 256 ? studio.waveform(f) : nil, color = Theme.track(studio.kitTrack?.color ?? 0), gain = Float(pow(10, p.gain / 20))
        if per < 256 || coarse != nil {
            for x in 0..<Int(bounds.width) {
                let a = Int(r.lowerBound + Double(x) * per), b = max(a + 1, Int(r.lowerBound + Double(x + 1) * per)); guard a < s.frames else { break }
                let v = coarse.map { w in w[min(a / 256, w.count - 1)..<min(max(b / 256, a / 256 + 1), w.count)].max() ?? 0 } ?? s.peak(a, b), h = max(CGFloat(min(v * gain, 1)) * (bounds.height / 2 - 4), 0.5)
                (a >= p.start && a < p.end ? color : Theme.control).setFill(); NSRect(x: CGFloat(x), y: bounds.midY - h, width: 1, height: h * 2).fill()
            }
        }
        for (k, f) in [p.start, p.end].enumerated() {
            let x = min(max(CGFloat((Double(f) - r.lowerBound) / per), 0), bounds.width); Theme.text.setFill(); NSRect(x: min(max(x - 1, 0), bounds.width - 2), y: 0, width: 2, height: bounds.height).fill()
            NSRect(x: k == 0 ? x : x - 9, y: 0, width: 9, height: 12).fill()
        }
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); guard let p = studio.pad, let s = source else { return }
        if e.clickCount == 2 { close.toggle(); needsDisplay = true; return }
        let r = shown(p, s), q = r.lowerBound + Double(point(e).x / bounds.width) * (r.upperBound - r.lowerBound); window_ = r
        grab = abs(q - Double(p.start)) <= abs(q - Double(p.end)); move(q)
    }
    private func move(_ f: Double) { guard let g = grab, let n = source?.frames else { return }; studio.editPad("Trim Pad", key: "trim") { if g { $0.trim(start: Int(f), frames: n) } else { $0.trim(end: Int(f), frames: n) } } }
    override func mouseDragged(with e: NSEvent) { guard let r = window_ else { return }; move(r.lowerBound + Double(point(e).x / bounds.width) * (r.upperBound - r.lowerBound)) }
    override func mouseUp(with e: NSEvent) { grab = nil; window_ = nil; needsDisplay = true; studio.endEdit() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { studio.pad.map { String(format: "Waveform. Plays from %.2f to %.2f seconds", Double($0.start) / sampleRate, Double($0.end) / sampleRate) } }
}
