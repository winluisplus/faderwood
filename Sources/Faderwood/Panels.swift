import CoreAudioKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI

// MARK: Control bar

struct ControlBar: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        HStack(spacing: Theme.gap) {
            IconButton(icon: "books.vertical", help: studio.hint("Library", .library), on: studio.showLibrary) { studio.showLibrary.toggle() }
            ForEach(BottomPanel.allCases, id: \.self) { p in
                IconButton(icon: p.icon, help: studio.hint(p.rawValue, p.shortcut), on: studio.panel == p) { studio.panel = studio.panel == p ? nil : p }
            }
            if studio.isPro { WorkspaceSwitch() }
            Spacer(minLength: Theme.gap)
            IconButton(icon: "backward.end.fill", help: "Go to start (Return)", enabled: !studio.isRecording) { studio.seek(0) }
            IconButton(icon: "stop.fill", help: "Stop") { studio.stop() }
            IconButton(icon: "play.fill", help: "Play or stop (Space)", on: studio.isPlaying && !studio.isRecording, color: Theme.play) { if !studio.isPlaying { studio.play() } }
            IconButton(icon: "circle.fill", help: studio.hint("Record", .record), on: studio.isRecording, color: Theme.record) { studio.toggleRecord() }
            IconButton(icon: "repeat", help: studio.hint("Cycle", .cycle), on: studio.project.cycle.on, color: Theme.cycle, enabled: !studio.isRecording) { studio.edit("Cycle") { $0.cycle.on.toggle() } }
            Display(live: studio.live)
            IconButton(icon: "metronome", help: studio.hint("Metronome", .click), on: studio.project.metronome) { studio.edit("Metronome") { $0.metronome.toggle() } }
            Menu { ForEach(0..<3) { n in Button { studio.edit("Count-in") { $0.countInBars = n } } label: { if studio.project.countInBars == n { Label(Self.countIn(n), systemImage: "checkmark") } else { Text(Self.countIn(n)) } } } } label: { Text(Self.countIn(studio.project.countInBars)).font(Theme.caption) }
                .menuStyle(.borderlessButton).frame(width: 106).help("Bars counted before recording starts").disabled(studio.isRecording)
            Spacer(minLength: Theme.gap)
            Status(live: studio.live)
        }
        .padding(.horizontal, Theme.pad).frame(height: 52).background(Theme.panel.ui).overlay(alignment: .bottom) { Theme.line.ui.frame(height: 1) }
    }
    static func countIn(_ n: Int) -> String { n == 0 ? "No count-in" : "\(n)-bar count-in" }
}
private struct Display: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var live: Live
    @State private var tempo = ""
    @State private var part = 0                   // where the playhead was when typing began
    @FocusState private var editing: Bool
    private var here: String { let p = studio.project; return p.isGliding(at: live.tick) ? "\(Int(p.tempo(at: live.tick).rounded()))" : tempoText(p.tempo(at: live.tick)) }
    var body: some View {
        let bar = studio.project.bar(at: live.tick), gliding = studio.project.isGliding(at: live.tick)
        HStack(spacing: Theme.pad) {
            VStack(alignment: .leading, spacing: 0) { Text(studio.project.positionText(live.tick)).font(Theme.display).foregroundStyle((studio.isRecording ? Theme.record : Theme.text).ui); Text("Position").font(Theme.caption).foregroundStyle(Theme.faint.ui) }.frame(width: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                TextField("Tempo", text: $tempo).textFieldStyle(.plain).font(Theme.display).foregroundStyle(Theme.text.ui).focused($editing).disabled(studio.isRecording || gliding && !editing)
                    .onSubmit(commit).onChange(of: editing) { if $0 { part = live.tick } else { commit() } }.onAppear(perform: show).onChange(of: here) { _ in if !editing { show() } }
                Text("Tempo").font(Theme.caption).foregroundStyle(Theme.faint.ui)
            }.frame(width: 66).help(gliding ? "The tempo is changing here. Click the change under the ruler to edit it." : "Beats per minute at the playhead. Type a value from 30 to 300.")
            VStack(alignment: .leading, spacing: 0) {
                Menu("\(bar.beatsPerBar)/\(bar.beatUnit)") { ForEach(signatures, id: \.self) { s in Button("\(s[0])/\(s[1])") { studio.edit("Time Signature") { $0.setSignature(s[0], s[1], at: live.tick) } } } }
                    .menuStyle(.borderlessButton).font(Theme.title).frame(height: 24).disabled(studio.isRecording)
                Text("Signature").font(Theme.caption).foregroundStyle(Theme.faint.ui)
            }.frame(width: 62)
            Button { studio.addingChange = true } label: { Image(systemName: "plus").font(Theme.body).foregroundStyle(Theme.secondary.ui).frame(width: 18, height: Theme.buttonHeight).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(studio.isRecording).help("Change the tempo or time signature partway through the song").accessibilityLabel("Add tempo or signature change")
                .popover(isPresented: $studio.addingChange, arrowEdge: .bottom) { ChangeEditor(existing: nil) { studio.addingChange = false }.environmentObject(studio) }
        }.padding(.horizontal, Theme.pad).padding(.vertical, 3).background(RoundedRectangle(cornerRadius: 6).fill(Theme.well.ui))
    }
    private func show() { tempo = here }
    private func commit() { if let v = Double(tempo.replacingOccurrences(of: ",", with: ".")), abs(v - studio.project.tempo(at: part)) > 0.01, tempo != tempoText(studio.project.tempo(at: part)) { studio.edit("Tempo") { $0.setTempo(v, at: part) } }; show(); editing = false }
}
let signatures = [[2, 4], [3, 4], [4, 4], [5, 4], [6, 8], [7, 8], [12, 8]]
func tempoText(_ t: Double) -> String { String(format: "%.2f", t).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }

/// Adds a tempo or signature change, or edits one that is there.
struct ChangeEditor: View {
    @EnvironmentObject var studio: Studio
    let existing: Int?
    let close: () -> Void
    @State private var place = ""
    @State private var tempo = ""
    @State private var signature = [4, 4]
    @State private var gradual = false
    @State private var until = ""
    @State private var shown = (text: "", tick: 0)      // an end between two beats shows rounded; it stays exact until it is typed over
    init(existing: Int?, close: @escaping () -> Void) { self.existing = existing; self.close = close }
    private var tick: Int? { existing == 0 ? 0 : studio.project.tick(position: place).flatMap { $0 > 0 ? $0 : nil } }
    private var bpm: Double? { Double(tempo.replacingOccurrences(of: ",", with: ".")).flatMap { Project.tempoRange.contains($0) ? $0 : nil } }
    private var end: Int? { until == shown.text ? shown.tick : studio.project.tick(position: until) }
    private var onBar: Bool { tick.map { studio.project.bar(at: $0).start == $0 } ?? true }
    private var problem: String? {
        guard let t = tick else { return "Type a bar after the first, such as 5, or a bar and beat, such as 5.3." }
        guard let v = bpm else { return "The tempo can be from 30 to 300." }
        if gradual, existing != 0 {
            guard let e = end else { return "Type the bar where the new tempo is reached, such as 9." }
            if e <= t { return "The new tempo has to be reached after bar \(place)." }
        }
        let b = studio.project.bar(at: t)
        if !onBar { return existing == nil && v == studio.project.tempo(at: t) ? "Choose a different tempo. The time signature can only change at the start of a bar." : nil }
        if existing == nil, !studio.project.changeTicks.contains(t), v == studio.project.tempo(at: t), signature == [b.beatsPerBar, b.beatUnit] { return "Choose a tempo or time signature that differs from what plays there now." }
        return nil
    }
    private var hint: String {
        guard gradual, existing != 0, let t = tick, let e = end else { return "Applies until the next change." }
        if let n = studio.project.tempoChanges.first(where: { $0.tick > t && $0.tick < e && $0.tick != existing })?.tick { return "The change at bar \(studio.project.bar(at: n).index + 1) comes first and cuts this one short." }
        return "Speeds up or slows down evenly, then stays there until the next change."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.pad) {
            Text(existing == nil ? "Add a change" : existing == 0 ? "Start of the song" : "Change").font(Theme.title)
            Grid(alignment: .leading, horizontalSpacing: Theme.pad, verticalSpacing: Theme.gap) {
                if existing != 0 { GridRow { Text("From bar"); TextField("Bar", text: $place).labelsHidden().frame(width: 70) } }
                GridRow { Text("Tempo"); TextField("Tempo", text: $tempo).labelsHidden().frame(width: 70) }
                if existing != 0 {
                    GridRow {
                        Toggle("Gradual", isOn: $gradual).toggleStyle(.checkbox).help("Speed up or slow down bit by bit instead of at once")
                        HStack(spacing: Theme.gap) { Text("until bar"); TextField("Until bar", text: $until).labelsHidden().frame(width: 54) }.opacity(gradual ? 1 : 0.4).disabled(!gradual)
                    }
                }
                GridRow {
                    Text("Signature")
                    Picker("Signature", selection: $signature) { ForEach(signatures.contains(signature) ? signatures : signatures + [signature], id: \.self) { Text("\($0[0])/\($0[1])").tag($0) } }.labelsHidden().frame(width: 78).disabled(!onBar)
                }
            }.textFieldStyle(.roundedBorder).onSubmit(apply)
            Text(problem ?? hint).font(Theme.caption).foregroundStyle(Theme.secondary.ui).fixedSize(horizontal: false, vertical: true).frame(minHeight: 28, alignment: .top)
            HStack {
                if let e = existing, e > 0 { Button("Remove") { studio.edit("Remove Change") { $0.removeChanges(at: e) }; close() } }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Add" : "Save", action: apply).keyboardShortcut(.defaultAction).disabled(problem != nil)
            }
        }
        .font(Theme.body).padding(Theme.pad).frame(width: 270).onAppear(perform: fill)
    }
    private func fill() {
        let p = studio.project, near = p.snapped(studio.live.tick, to: p.bar(at: studio.live.tick).beat), t = existing ?? (near > 0 ? near : p.barStart(1)), b = p.bar(at: t)
        place = "\(b.index + 1)" + (t == b.start ? "" : ".\((t - b.start) / b.beat + 1)"); tempo = tempoText(p.tempoSet(at: t)); signature = [b.beatsPerBar, b.beatUnit]
        let length = p.tempoChanges.first { $0.tick == t }?.length ?? 0, e = length > 0 ? t + length : p.barStart(b.index + 4), k = p.bar(at: e); gradual = length > 0
        until = "\(k.index + 1)" + (e == k.start ? "" : ".\((e - k.start) / k.beat + 1)"); shown = (until, e)
    }
    private func apply() {
        guard problem == nil, let t = tick, let v = bpm else { return }
        studio.edit(existing == nil ? "Add Change" : "Edit Change") { p in
            if let e = existing, e != t, studio.project.positionText(e) != studio.project.positionText(t) { p.moveChanges(from: e, to: t) }
            let now = p.tempoSet(at: t)     // shown rounded; keep it exact when it was not touched
            p.placeChange(at: t, bpm: tempo == tempoText(now) ? now : v, over: gradual && t > 0 ? (end ?? t) - t : 0, beats: signature[0], unit: signature[1])
        }
        close()
    }
}
private struct Status: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var live: Live
    var body: some View {
        HStack(spacing: Theme.gap) {
            if studio.isSaving { ProgressView().controlSize(.small).help("Processing the recording") }
            VStack(alignment: .trailing, spacing: 2) {
                Button { studio.settingUp = studio.gear.first } label: { HStack(spacing: 4) { Circle().fill((studio.controllers.isEmpty ? Theme.faint : Theme.play).ui).frame(width: 6, height: 6); Text(studio.controllers.first ?? "No controller").lineLimit(1) }.contentShape(Rectangle()) }.buttonStyle(.plain).disabled(studio.gear.isEmpty || studio.isRecording)
                    .help(studio.controllers.isEmpty ? "Connect a MIDI controller; it works as soon as it’s plugged in" : studio.controllers.joined(separator: ", ") + ". Click to set it up.")
                Text("CPU \(Int(min(live.load, 9.99) * 100))%" + (studio.engine.plugInDelay >= 240 ? "  Delay \(milliseconds(studio.engine.plugInDelay))" : "")).foregroundStyle((live.load > 0.8 ? Theme.record : Theme.secondary).ui).monospacedDigit().lineLimit(1)
                    .help(studio.engine.plugInDelay >= 240 ? "Plug-ins delay the mix by \(milliseconds(studio.engine.plugInDelay)). Tracks, recordings and exports are kept in time." : "How hard the audio engine is working")
            }.font(Theme.caption).foregroundStyle(Theme.secondary.ui)
        }.frame(width: 142, alignment: .trailing)
    }
}

// MARK: Track headers

/// Only drawn again when something it shows has changed. With many tracks, one moving knob would otherwise redraw them all.
struct TrackHeader: View {
    @EnvironmentObject var studio: Studio
    let track: Track
    var body: some View {
        let s = studio, i = track.instrument?.id
        TrackHeaderRow(studio: s, track: track, look: .init(index: s.project.trackIndex(track.id) ?? 0, count: s.project.tracks.count, selected: s.selectedTrack == track.id, loading: i.map(s.engine.isLoading) ?? false,
                                                            failure: i.flatMap { s.engine.failures[$0] }, lane: s.automationShown[track.id], placed: s.isPlaced(track), keys: s.options.keys)).equatable()
    }
}
@MainActor private struct TrackHeaderRow: View, Equatable {
    struct Look: Equatable { var index, count: Int, selected, loading: Bool, failure: String?, lane: AutomationTarget?, placed: Bool, keys: [String: String] }
    let studio: Studio, track: Track, look: Look
    nonisolated static func == (a: Self, b: Self) -> Bool { a.look == b.look && a.track == b.track }
    @State private var name: String?
    @FocusState private var naming: Bool
    var body: some View {
        let id = track.id, selected = look.selected
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Theme.track(track.color).ui.frame(width: 5)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("\((studio.project.trackIndex(id) ?? 0) + 1)").font(Theme.caption).monospacedDigit().foregroundStyle(Theme.secondary.ui).frame(minWidth: 13, alignment: .trailing).help("Track number. In program change mode, a controller’s pads select tracks by number.")
                        Image(systemName: track.kind == .audio ? "waveform" : track.isKit ? "square.grid.2x2.fill" : track.kind == .drums ? "circle.grid.3x3.fill" : "pianokeys").font(.system(size: 11)).foregroundStyle(Theme.secondary.ui).frame(width: 16)
                        if name != nil {
                            TextField("Track name", text: Binding(get: { name ?? "" }, set: { name = $0 })).textFieldStyle(.roundedBorder).controlSize(.small).focused($naming).onSubmit(rename).onAppear { naming = true }.onChange(of: naming) { if !$0 { rename() } }
                        } else { Text(track.name).font(Theme.strong).foregroundStyle(Theme.text.ui).lineLimit(1).onTapGesture(count: 2) { name = track.name } }
                        Spacer(minLength: 0)
                        if let i = track.instrument, studio.engine.isLoading(i.id) { ProgressView().controlSize(.mini) }
                        if let f = track.instrument.flatMap({ studio.engine.failures[$0.id] }) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning.ui).font(.system(size: 11)).help(f) }
                        Menu {
                            ForEach(AutomationTarget.allCases.filter { $0 == .pan ? !studio.isPlaced(track) : !AutomationTarget.room.contains($0) || studio.isPlaced(track) }, id: \.self) { a in Button { studio.automationShown[id] = studio.automationShown[id] == a ? nil : a } label: { if studio.automationShown[id] == a { Label(a.title, systemImage: "checkmark") } else { Text(a.title) } } }
                            if studio.automationShown[id] != nil { Divider(); Button("Hide Automation") { studio.automationShown[id] = nil } }
                        } label: { Image(systemName: "point.topleft.down.curvedto.point.bottomright.up") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20).help("Show automation").accessibilityLabel("Show automation")
                    }
                    HStack(spacing: 4) {
                        LetterButton(letter: "M", help: studio.hint("Mute", .mute), on: track.muted, color: Theme.mute) { studio.edit("Mute") { $0.withChannel(id) { $0.muted.toggle() } } }
                        LetterButton(letter: "S", help: studio.hint("Solo", .solo), on: track.soloed, color: Theme.solo) { studio.edit("Solo") { $0.withChannel(id) { $0.soloed.toggle() } } }
                        LetterButton(letter: "R", help: "Record on this track", on: track.armed, color: Theme.record) { studio.setArmed(id, !track.armed) }
                        if track.kind == .audio { LetterButton(letter: "I", help: "Hear the input. Use headphones to avoid feedback.", on: track.monitoring, color: Theme.warning) { studio.setMonitoring(id, !track.monitoring) } }
                        VStack(spacing: 3) {
                            Slider(value: Binding(get: { track.volume }, set: { studio.apply(.track(id, .volume), $0, key: "vol\(id)") }), in: 0...1) { if !$0 { studio.endEdit() } }.controlSize(.mini).help("Volume \(Track.faderText(track.volume)) dB").accessibilityLabel("Volume").contextMenu { LearnMenu(target: .track(id, .volume)) }
                            Meter(id: id, vertical: false).frame(height: 5)
                        }
                        Knob(label: "Pan", value: track.value(studio.meant(id, .pan)), text: panText(track.value(studio.meant(id, .pan)) * 2 - 1), initial: 0.5, bipolar: true, size: 24, showsText: false, target: .track(id, .pan)) { studio.apply(.track(id, .pan), $0, key: "pan\(id)") }
                    }
                }.padding(.horizontal, Theme.gap)
            }.frame(height: Theme.rowHeight - 1)
            if let a = studio.automationShown[id] {
                HStack { Text(a.title).font(Theme.caption); Spacer(); Button("Clear") { studio.edit("Clear Automation") { $0.setAutomation(id, a) { $0 = [] } } }.controlSize(.mini).disabled(track.automation[a.rawValue] == nil) }.foregroundStyle(Theme.secondary.ui).padding(.leading, 34).padding(.trailing, Theme.gap).frame(height: Theme.laneHeight)
            }
            Theme.line.ui.frame(height: 1)
        }
        .frame(width: Theme.headerWidth, height: TracksView.height(studio, track)).background((selected ? Theme.raised : Theme.panel).ui).contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { studio.selectedTrack = id })
        .contextMenu {
            Button("Rename") { name = track.name }; Button("Duplicate Track") { studio.edit("Duplicate Track") { studio.selectedTrack = $0.duplicateTrack(id) } }
            let i = studio.project.trackIndex(id) ?? 0
            Button("Move Up") { studio.edit("Move Track") { $0.moveTrack(id, to: i - 1) } }.disabled(i == 0); Button("Move Down") { studio.edit("Move Track") { $0.moveTrack(id, to: i + 1) } }.disabled(i == studio.project.tracks.count - 1)
            Menu("Colour") { ForEach(0..<8) { c in Button(["Blue", "Green", "Amber", "Violet", "Coral", "Teal", "Indigo", "Olive"][c]) { studio.edit("Track Colour") { $0.withChannel(id) { $0.color = c } } } } }
            Divider(); Button("Delete Track", role: .destructive) { studio.deleteTrack(id) }
        }
    }
    @MainActor private func rename() { if let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { studio.edit("Rename Track") { $0.withChannel(track.id) { $0.name = n } } }; name = nil }
}
func milliseconds(_ frames: Int) -> String { let ms = Double(frames) / sampleRate * 1000; return ms < 10 ? String(format: "%.1f ms", ms) : "\(Int(ms.rounded())) ms" }
func panText(_ p: Double) -> String { abs(p) < 0.01 ? "C" : p < 0 ? "L\(Int(-p * 100))" : "R\(Int(p * 100))" }

struct AddTrackMenu: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Menu { Button("Drummer") { studio.addDrummer() }.disabled(studio.isRecording); Button("Drums") { studio.addTrack(.drums) }; Button("Pads") { studio.panel = .pads; studio.addKit() }; Button("Instrument") { studio.addTrack(.instrument) }; Button("Audio") { studio.addTrack(.audio) } } label: { Label("Add Track", systemImage: "plus") }.menuStyle(.borderlessButton).frame(width: 104)
    }
}
struct TrackArea: View {
    @EnvironmentObject var studio: Studio
    static let snaps: [(String, Int)] = [("Bar", -1), ("Beat", 960), ("1/8", 480), ("1/16", 240), ("Off", 0)]
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: Theme.gap) {
                    AddTrackMenu()
                    Spacer()
                    Picker("Snap", selection: $studio.snap) { ForEach(Self.snaps, id: \.1) { Text($0.0).tag($0.1) } }.controlSize(.small).frame(width: 110).help("Clips and the playhead move in these steps. Hold Control to move freely.")
                }.font(Theme.body).padding(.horizontal, Theme.gap).frame(width: Theme.headerWidth, height: RulerView.height(studio.project)).background(Theme.panel.ui)
                Hosted { RulerView($0) }.frame(height: RulerView.height(studio.project))
            }
            if let m = studio.project.movie { MovieRow(movie: m) }
            GeometryReader { geo in
                ScrollViewReader { scroller in ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) { ForEach(studio.project.tracks) { TrackHeader(track: $0) } }.frame(width: Theme.headerWidth, alignment: .top)
                        Hosted { TracksView($0) }.frame(height: max(studio.project.tracks.reduce(0) { $0 + TracksView.height(studio, $1) }, geo.size.height))
                    }.frame(minHeight: geo.size.height, alignment: .top)
                }.onReceive(studio.reveal) { scroller.scrollTo($0) } }.onAppear { studio.timeline.width = geo.size.width - Theme.headerWidth }.onChange(of: geo.size.width) { studio.timeline.width = $0 - Theme.headerWidth }
                if studio.project.tracks.isEmpty { EmptyState(icon: "square.stack.3d.up", title: "No tracks yet", detail: "Add a drum, instrument or audio track to begin. You can also drop audio files here.", action: ("Add Instrument Track", { studio.addTrack(.instrument) })) }
            }.background(Theme.well.ui)
        }
    }
}

// MARK: Mixer

struct MixerPanel: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Mixer") { EmptyView() }
            HStack(spacing: 0) {
                ScrollView(.horizontal) { HStack(spacing: 1) { ForEach(studio.project.tracks) { Strip(track: $0) } }.padding(.trailing, 1) }
                Theme.line.ui.frame(width: 2)
                HStack(spacing: 1) { ForEach(studio.project.buses) { Strip(track: $0) }; Strip(track: studio.project.master) }
            }.frame(maxHeight: .infinity).background(Theme.well.ui)
        }
    }
}
struct Strip: View {
    @EnvironmentObject var studio: Studio
    let track: Track
    var body: some View { StripBody(studio: studio, track: track, selected: studio.selectedTrack == track.id, placed: studio.isPlaced(track)).equatable() }
}
@MainActor private struct StripBody: View, Equatable {
    let studio: Studio, track: Track, selected, placed: Bool
    nonisolated static func == (a: Self, b: Self) -> Bool { a.selected == b.selected && a.placed == b.placed && a.track == b.track }
    var body: some View {
        let id = track.id, normal = track.kind != .bus && track.kind != .master
        VStack(spacing: 6) {
            EffectSlots(track: track).frame(maxHeight: .infinity, alignment: .top)
            if normal {
                HStack(spacing: Theme.gap) {
                    Knob(label: "Reverb", value: track.sendA, text: "\(Int(track.sendA * 100))%", initial: 0, size: 24, target: .track(id, .sendA)) { studio.apply(.track(id, .sendA), $0, key: "sa\(id)") }
                    Knob(label: "Delay", value: track.sendB, text: "\(Int(track.sendB * 100))%", initial: 0, size: 24, target: .track(id, .sendB)) { studio.apply(.track(id, .sendB), $0, key: "sb\(id)") }
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                if track.kind != .master { Knob(label: "Pan", value: track.value(studio.meant(id, .pan)), text: panText(track.value(studio.meant(id, .pan)) * 2 - 1), initial: 0.5, bipolar: true, size: 26, target: .track(id, .pan)) { studio.apply(.track(id, .pan), $0, key: "pan\(id)") } }
                Fader(track: track); Meter(id: id).frame(width: 9)
            }.frame(height: 112)
            Text("\(Track.faderText(track.volume)) dB").font(Theme.value).foregroundStyle((track.automation["volume"] == nil ? Theme.text : Theme.cycle).ui).help(track.automation["volume"] == nil ? "Volume" : "This track’s volume follows its automation")
            HStack(spacing: 4) {
                LetterButton(letter: "M", help: "Mute", on: track.muted, color: Theme.mute) { studio.edit("Mute") { $0.withChannel(id) { $0.muted.toggle() } } }
                if normal { LetterButton(letter: "S", help: "Solo", on: track.soloed, color: Theme.solo) { studio.edit("Solo") { $0.withChannel(id) { $0.soloed.toggle() } } } }
            }
            Text(track.name).font(Theme.strong).foregroundStyle((normal ? Theme.paper : Theme.text).ui).lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 3).background((normal ? Theme.track(track.color).blended(withFraction: 0.45, of: .black)! : Theme.control).ui)
        }
        .padding(.top, 6).frame(width: 104).background((selected ? Theme.raised : Theme.panel).ui).contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { studio.selectedTrack = id })
    }
}
struct Fader: View {
    @Environment(\.deck) private var deck
    private var studio: Studio { deck.studio! }
    let track: Track
    @State private var from: Double?
    var body: some View {
        GeometryReader { g in
            let h = g.size.height - 22, y = h * (1 - track.volume)
            ZStack(alignment: .top) {
                Capsule().fill(Theme.well.ui).frame(width: 4).frame(maxWidth: .infinity)
                Theme.secondary.ui.frame(width: 14, height: 1).offset(y: h * (1 - Track.unity) + 11)
                RoundedRectangle(cornerRadius: 3).fill(Theme.control.ui).overlay(Theme.text.ui.frame(height: 1)).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line.ui)).frame(width: 22, height: 22).offset(y: y)
            }.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                if from == nil { from = track.volume }
                let fine = NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1
                studio.apply(.track(track.id, .volume), min(max(from! - d.translation.height / h * fine, 0), 1), key: "vol\(track.id)")
            }.onEnded { _ in from = nil; studio.endEdit() })
            .onTapGesture(count: 2) { studio.apply(.track(track.id, .volume), Track.unity, key: "vol0"); studio.endEdit() }
        }.frame(width: 26).contextMenu { LearnMenu(target: .track(track.id, .volume)) }
        .accessibilityElement().accessibilityLabel("\(track.name) volume").accessibilityValue("\(Track.faderText(track.volume)) decibels")
        .accessibilityAdjustableAction { studio.apply(.track(track.id, .volume), track.volume + ($0 == .increment ? 0.03 : -0.03), key: "vol"); studio.endEdit() }
    }
}

struct EffectSlots: View {
    @EnvironmentObject var studio: Studio
    let track: Track
    @State private var open: UUID?
    private static let units = PlugIns.available(instruments: false)
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                ForEach(track.effects) { e in
                    let bad = studio.engine.failures[e.id]
                    Button { if e.kind == .audioUnit, bad == nil { PlugInWindows.show(studio, e.id, e.title) } else { open = e.id } } label: {
                        HStack(spacing: 3) { if bad != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning.ui) }; Text(e.title).lineLimit(1) }.font(Theme.caption).foregroundStyle((e.bypassed ? Theme.faint : Theme.text).ui).frame(maxWidth: .infinity).frame(height: 19).background(RoundedRectangle(cornerRadius: 3).fill((e.bypassed ? Theme.well : Theme.control).ui))
                    }.buttonStyle(.plain).help(bad ?? e.title + (studio.engine.delay(of: e.id) > 0 ? ". Adds \(milliseconds(studio.engine.delay(of: e.id))) of delay, which other tracks make up for." : ""))
                    .popover(isPresented: Binding(get: { open == e.id }, set: { if !$0 { open = nil } }), arrowEdge: .trailing) { EffectEditor(track: track.id, effect: e).environmentObject(studio).padding(Theme.pad) }
                    .contextMenu {
                        Button(e.bypassed ? "Turn On" : "Bypass") { change("Bypass") { $0.bypassed.toggle() } on: { $0.id == e.id } }
                        let i = track.effects.firstIndex { $0.id == e.id } ?? 0
                        Button("Move Up") { studio.edit("Move Effect") { $0.withChannel(track.id) { $0.effects.swapAt(i, i - 1) } } }.disabled(i == 0)
                        Button("Move Down") { studio.edit("Move Effect") { $0.withChannel(track.id) { $0.effects.swapAt(i, i + 1) } } }.disabled(i == track.effects.count - 1)
                        Divider(); Button("Remove", role: .destructive) { studio.edit("Remove Effect") { $0.withChannel(track.id) { $0.effects.removeAll { $0.id == e.id } } } }
                    }
                }
                if track.effects.count < 8 {
                    Menu {
                        ForEach(EffectKind.allCases.filter { $0 != .audioUnit }, id: \.self) { k in Button(k.title) { add(Effect(k)) } }
                        Divider(); Menu("Audio Units") { ForEach(Self.units, id: \.self) { u in Button(u.name) { add(Effect(audioUnit: u)) } } }
                    } label: { Text("Add Effect").font(Theme.caption) }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(height: 19).foregroundStyle(Theme.secondary.ui)
                }
            }.padding(.horizontal, 6)
        }
    }
    private func add(_ e: Effect) { studio.edit("Add Effect") { $0.withChannel(track.id) { $0.effects.append(e) } }; if e.kind != .audioUnit { open = e.id } }
    private func change(_ n: String, _ f: @escaping (inout Effect) -> Void, on m: @escaping (Effect) -> Bool) { studio.edit(n) { $0.withChannel(track.id) { t in for i in t.effects.indices where m(t.effects[i]) { f(&t.effects[i]) } } } }
}
struct EffectEditor: View {
    @EnvironmentObject var studio: Studio
    let track: UUID, effect: Effect
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack { Text(effect.title).font(Theme.title); Spacer(); Toggle("On", isOn: Binding(get: { !effect.bypassed }, set: { v in studio.edit("Bypass") { $0.withChannel(track) { t in if let i = t.effects.firstIndex(where: { $0.id == effect.id }) { t.effects[i].bypassed = !v } } } })).toggleStyle(.switch).controlSize(.mini) }
            if let f = studio.engine.failures[effect.id] { Text(f).font(Theme.body).foregroundStyle(Theme.warning.ui).frame(maxWidth: 260); Button("Try Again") { studio.engine.retry(effect.id) } }
            else if effect.kind == .audioUnit { Button("Open Plug-in Window") { PlugInWindows.show(studio, effect.id, effect.title) } }
            else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(82)), count: effect.values.count > 10 ? 6 : min(effect.values.count, 5)), spacing: Theme.gap) {
                    ForEach(effect.kind.params.indices, id: \.self) { i in ParamKnob(param: effect.kind.params[i], value: effect.values[i], target: .effect(effect.id, i)) { studio.apply(.effect(effect.id, i), $0, key: "fx\(effect.id)\(i)") } }
                }.fixedSize()
            }
        }
    }
}

// MARK: Sound

struct SoundPanel: View {
    @EnvironmentObject var studio: Studio
    static let groups: [(String, Range<Int>)] = [("Oscillators", 0..<7), ("Filter", 7..<10), ("Volume envelope", 10..<14), ("Filter envelope", 14..<18), ("Movement", 18..<22), ("Output", 22..<27), ("Character", 27..<37)]
    var body: some View {
        if let t = studio.track {
            VStack(spacing: 0) {
                PanelHeader(title: t.instrument?.name ?? t.name) { Spacer(); if t.kind == .drums { RepeatControls() } else if t.instrument != nil { Text("Knobs 5–8 on your controller move the first controls of each sound").font(Theme.caption).foregroundStyle(Theme.faint.ui) } }
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.pad) {
                        if let i = t.instrument { instrument(i) }
                        Text("Effects").font(Theme.strong).foregroundStyle(Theme.secondary.ui)
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: Theme.gap) {
                                ForEach(t.effects) { EffectEditor(track: t.id, effect: $0).padding(Theme.pad).background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.panel.ui)) }
                                EffectSlots(track: t).frame(width: 140, height: 110)
                            }
                        }
                    }.padding(Theme.pad).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else { EmptyState(icon: "dial.medium", title: "No track selected", detail: "Select a track to shape its sound.") }
    }
    @ViewBuilder private func instrument(_ i: Instrument) -> some View {
        if let f = studio.engine.failures[i.id] { HStack { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning.ui); Text(f).font(Theme.body); Button("Try Again") { studio.engine.retry(i.id) } } }
        else if i.kind == .audioUnit { Button("Open Plug-in Window") { PlugInWindows.show(studio, i.id, i.name) } }
        else if i.isSoundBank { Text("This sound plays as recorded. Shape it with the effects below.").font(Theme.body).foregroundStyle(Theme.secondary.ui) }
        else if i.kind == .synth {
            Flow(spacing: Theme.pad) { ForEach(Self.groups, id: \.0) { g in VStack(alignment: .leading, spacing: 6) { Text(g.0).font(Theme.strong).foregroundStyle(Theme.secondary.ui); HStack(spacing: 2) { ForEach(g.1, id: \.self) { knob(i, $0) } } } } }
        } else { HStack(spacing: 2) { ForEach(i.params.indices, id: \.self) { knob(i, $0) } } }
    }
    private func knob(_ i: Instrument, _ n: Int) -> some View { ParamKnob(param: i.params[n], value: i.values[n], target: .instrument(i.id, n)) { studio.apply(.instrument(i.id, n), $0, key: "in\(i.id)\(n)") } }
}
/// Lays groups left to right and wraps.
struct Flow: Layout {
    var spacing: CGFloat
    private func run(_ w: CGFloat, _ s: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0, out: [CGPoint] = []
        for v in s { let z = v.sizeThatFits(.unspecified); if x > 0, x + z.width > w { x = 0; y += h + spacing; h = 0 }; out.append(CGPoint(x: x, y: y)); x += z.width + spacing * 1.5; h = max(h, z.height) }
        return (CGSize(width: w, height: y + h), out)
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { run(p.width ?? 800, subviews).0 }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) { for (v, q) in zip(subviews, run(b.width, subviews).1) { v.place(at: CGPoint(x: b.minX + q.x, y: b.minY + q.y), proposal: .unspecified) } }
}

@MainActor enum PlugInWindows {
    private static var open: [UUID: NSWindow] = [:]
    static func show(_ s: Studio, _ id: UUID, _ title: String) {
        if let w = open[id] { w.makeKeyAndOrderFront(nil); return }
        guard let unit = s.engine.audioUnit(id) else { return }
        unit.requestViewController { c in DispatchQueue.main.async {
            let v = c ?? { let g = AUGenericViewController(); g.auAudioUnit = unit; return g }()
            let w = NSWindow(contentViewController: v); w.title = title; w.styleMask = [.titled, .closable, .resizable]; w.isReleasedWhenClosed = false; w.level = .floating
            if w.frame.width < 200 { w.setContentSize(NSSize(width: 480, height: 360)) }
            w.center(); w.makeKeyAndOrderFront(nil); open[id] = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in Task { @MainActor in open[id] = nil } }
        } }
    }
    static func closeAll() { for w in open.values { w.close() }; open = [:] }
}

// MARK: Library

struct LibraryPanel: View {
    @EnvironmentObject var studio: Studio
    @State var search = ""
    @State private var origin = Origin.all
    @State private var open: Set<String> = ["My sounds", "Sample packs", "808", "Keys"]
    private static let units = PlugIns.available(instruments: true).filter { !$0.name.hasPrefix("Apple: ") }
    private static let order = ["808", "My sounds", "Drum kits", "Keys", "Organs", "Bass", "Guitar", "Lead", "Pads", "Plucks", "Synth strings", "Synth brass", "Bells and mallets", "Sequences", "Orchestra", "World", "Percussion", "Effects"]
    private enum Origin: String, CaseIterable { case all = "All Sounds", own = "Faderwood", mac = "Roland Set in macOS", free = "Free Downloads" }
    private struct Section: Identifiable { let id: String; let sounds: [Instrument], downloads: [RemoteInstrument]; var count: Int { sounds.count + downloads.count } }
    private var sections: [Section] {
        var sounds: [String: [Instrument]] = [:], downloads: [String: [RemoteInstrument]] = [:]; let there = Set(studio.installed.map(\.folder))
        func add(_ c: String, _ i: Instrument, _ words: String = "") { if match(i.name) || match(c) || !words.isEmpty && match(words) { sounds[c, default: []].append(i) } }
        for k in studio.installed where origin == .all || origin == .free && !k.credit.isEmpty { add(k.category, studio.instrument(k)) }
        if origin == .all || origin == .own { for p in Presets.drums + Presets.synths { add(p.category, p.instrument, "Synth") } }
        if origin == .all || origin == .mac { for p in Presets.system { add(p.category, p.instrument, "Roland") } }
        if origin == .all || origin == .free { for r in RemoteInstrument.catalog where (there.isEmpty || !there.contains(r.folder)) && (match(r.name) || match(r.category)) { downloads[r.category, default: []].append(r) } }
        return Self.order.map { Section(id: $0, sounds: sounds[$0] ?? [], downloads: downloads[$0] ?? []) }.filter { $0.count > 0 }
    }
    private func match(_ s: String) -> Bool { search.isEmpty || s.localizedCaseInsensitiveContains(search) }
    var body: some View {
        VStack(spacing: 0) {
            let loops = studio.showLoops, help = loops ? "Add a folder of your own loops" : "Add an SFZ instrument or SoundFont"
            PanelHeader(title: "Library") { Spacer(); Button { if loops { Commands.addLoops(studio) } else { Commands.addSound(studio) } } label: { Image(systemName: "plus") }.buttonStyle(.borderless).help(help).accessibilityLabel(help) }
            Picker("Show", selection: $studio.showLoops) { Text("Sounds").tag(false); Text("Loops").tag(true) }.pickerStyle(.segmented).labelsHidden().padding([.horizontal, .top], Theme.gap)
            if loops { LoopBrowser() } else { sounds }
        }.background(Theme.window.ui)
    }
    private var sounds: some View {
        VStack(spacing: 0) {
            TextField("Search sounds", text: $search).textFieldStyle(.roundedBorder).padding([.horizontal, .top], Theme.gap)
            Picker("From", selection: $origin) { ForEach(Origin.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().padding(Theme.gap).help("Where the sounds come from")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let packs = origin == .all || origin == .own ? Studio.packs.filter { match($0.name) || match("Sample packs") } : [], units = origin == .all ? Self.units.filter { match($0.name) } : [], groups = sections
                    if !packs.isEmpty { heading("Sample packs", packs.count); if shows("Sample packs") { ForEach(packs) { p in item(p.name, studio.track?.instrument?.name == p.name) { studio.choose(p) }.help(p.credit) } } }
                    ForEach(groups) { g in
                        heading(g.id, g.count)
                        if g.id == "808", shows(g.id) { eights }
                        if shows(g.id) { ForEach(g.sounds, id: \.id) { row($0) }; ForEach(g.downloads, id: \.name) { Download(item: $0) } }
                    }
                    if !units.isEmpty { heading("Plug-in instruments", units.count); if shows("Plug-in instruments") { ForEach(units, id: \.self) { u in row({ var i = Instrument(.audioUnit, name: u.name); i.audioUnit = u; return i }()) } } }
                    if packs.isEmpty && groups.isEmpty && units.isEmpty { Text(search.isEmpty ? "Nothing here yet." : "No sounds match “\(search)”.").font(Theme.body).foregroundStyle(Theme.secondary.ui).padding(Theme.pad) }
                }.padding(.bottom, Theme.pad)
            }
        }
    }
    @ViewBuilder private var eights: some View {
        Button { studio.addEights() } label: {
            HStack(spacing: 7) { Image(systemName: "plus.circle.fill").foregroundStyle(Theme.accent.ui); VStack(alignment: .leading, spacing: 1) { Text("808 Set").font(Theme.strong); Text("Drums on pads, bass on keys").font(Theme.caption).foregroundStyle(Theme.secondary.ui) }; Spacer(minLength: 0) }
                .foregroundStyle(Theme.text.ui).padding(.horizontal, Theme.gap).frame(height: 38).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Adds two tracks: 808 drums for your pads and a gliding 808 bass for your keys")
        if let p = Studio.eights { item(p.name, studio.track?.instrument?.name == p.name) { studio.choose(p) }.help(p.credit) }
    }
    /// A search opens every section it finds something in.
    private func shows(_ s: String) -> Bool { !search.isEmpty || open.contains(s) }
    private func heading(_ s: String, _ count: Int) -> some View {
        Button { if open.contains(s) { open.remove(s) } else { open.insert(s) } } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(shows(s) ? 90 : 0)).frame(width: 10)
                Text(s).font(Theme.strong); Spacer(); Text("\(count)").font(Theme.caption).foregroundStyle(Theme.faint.ui)
            }.foregroundStyle(Theme.secondary.ui).padding(.horizontal, Theme.gap).frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!search.isEmpty).accessibilityLabel("\(s), \(count) sounds").accessibilityValue(shows(s) ? "Open" : "Closed")
    }
    private func item(_ name: String, _ on: Bool, _ choose: @escaping () -> Void) -> some View {
        Button(action: choose) { Text(name).font(Theme.body).foregroundStyle(Theme.text.ui).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, Theme.gap + 16).padding(.trailing, Theme.pad).frame(height: 24).background((on ? Theme.accent.withAlphaComponent(0.28) : .clear).ui).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func row(_ i: Instrument) -> some View {
        let mine = studio.installed.first { k in switch i.source { case .sfz(let f, _), .soundBank(let f, _, _, _): return f == k.folder; default: return false } }, now = studio.track?.instrument
        return item(i.name, now?.name == i.name && now?.source == i.source) { studio.choose(i) }
            .help(mine?.credit ?? (i.isSoundBank ? "From the sound set that comes with macOS, © 1997 Roland Corporation" : ""))
            .contextMenu { if let k = mine { if !k.credit.isEmpty { Text(k.credit) }; Button("Move to Trash") { try? studio.library.remove(k); studio.installed = studio.library.installed() } } }
    }
    private struct Download: View {
        @EnvironmentObject var studio: Studio
        let item: RemoteInstrument
        var body: some View {
            HStack(spacing: 6) {
                Text(item.name).font(Theme.body).foregroundStyle(Theme.secondary.ui).lineLimit(1); Spacer(); Text("\(item.megabytes) MB").font(Theme.caption).foregroundStyle(Theme.faint.ui).fixedSize()
                if let p = studio.downloads[item.id] { ProgressView(value: p).frame(width: 40).accessibilityLabel("Downloading") } else { Button { studio.download(item) } label: { Image(systemName: "arrow.down.circle") }.buttonStyle(.borderless).help("Download \(item.name), \(item.megabytes) MB").accessibilityLabel("Download \(item.name)") }
            }.padding(.leading, Theme.gap + 16).padding(.trailing, Theme.gap).frame(height: 24).help("\(item.library.title) by \(item.library.credit), \(item.library.licence)")
        }
    }
}
