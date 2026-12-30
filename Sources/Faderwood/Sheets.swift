import FaderwoodAudio
import FaderwoodCore
import SwiftUI

struct KnobSetup: View {
    @EnvironmentObject var studio: Studio
    @State private var found: [ControlID] = []
    private static let names = ["Volume", "Pan", "Reverb send", "Delay send", "Sound control 1", "Sound control 2", "Sound control 3", "Sound control 4"]
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.pad) {
            Text("Set up your knobs").font(.title2.bold())
            Text(found.count < 8 ? "Turn knob \(found.count + 1) on your controller. Start at the top left and work along each row." : "All eight knobs are ready. They act on whichever track is selected.").font(Theme.body)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(110)), count: 4), spacing: Theme.gap) {
                ForEach(0..<8) { i in
                    VStack(spacing: 5) {
                        ZStack { Circle().fill((i < found.count ? Theme.accent : Theme.control).ui).frame(width: 34, height: 34); if i < found.count { Image(systemName: "checkmark").foregroundStyle(Theme.well.ui) } else { Text("\(i + 1)").foregroundStyle(Theme.text.ui) } }
                            .overlay(Circle().stroke(i == found.count ? Theme.accent.ui : .clear, lineWidth: 2).padding(-3))
                        Text(Self.names[i]).font(Theme.caption).foregroundStyle(Theme.secondary.ui)
                    }.accessibilityElement(children: .combine).accessibilityLabel("Knob \(i + 1), \(Self.names[i]), \(i < found.count ? "ready" : "waiting")")
                }
            }.padding(.vertical, Theme.gap)
            HStack {
                Button("Start Over") { found = [] }.disabled(found.isEmpty)
                Spacer()
                if found.count < 8 { Button("Skip") { close(false) }.keyboardShortcut(.cancelAction) }
                Button("Done") { close(true) }.keyboardShortcut(.defaultAction).disabled(found.count < 8)
            }
            Text("Keys and pads already work. With PROG CHANGE lit, the pads select tracks. You can change any control later by right-clicking it.").font(Theme.caption).foregroundStyle(Theme.faint.ui)
        }.padding(20).frame(width: 520)
        .onAppear { studio.onKnobHeard = { c in if c.number != 1, c.number != 64, !found.contains(c), found.count < 8 { found.append(c) } } }
        .onDisappear { studio.onKnobHeard = nil }
    }
    private func close(_ save: Bool) {
        if save {
            let targets = Set(Preferences.knobOrder)
            var c = studio.preferences.controls.filter { !targets.contains($0.value) && !found.contains($0.key) }
            for (id, t) in zip(found, Preferences.knobOrder) { c[id] = t }; studio.preferences.controls = c
        }
        studio.preferences.knobsAreSetUp = true; studio.showKnobSetup = false
    }
}

struct ExportSheet: View {
    @EnvironmentObject var studio: Studio
    @State private var format = AudioEngine.ExportFormat.wav24
    @State private var cycleOnly = false
    @State private var stems = false
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.pad) {
            Text("Export").font(.title2.bold())
            Form {
                Picker("Format", selection: $format) { ForEach(AudioEngine.ExportFormat.stereo, id: \.self) { Text($0.rawValue).tag($0) }; if studio.project.spatial { Divider(); ForEach(AudioEngine.ExportFormat.spatial, id: \.self) { Text($0.rawValue).tag($0) } }; if studio.project.movie != nil { Divider(); Text(AudioEngine.ExportFormat.movie.rawValue).tag(AudioEngine.ExportFormat.movie) } }
                if format != .movie { Picker("Range", selection: $cycleOnly) { Text("Whole project").tag(false); Text("Cycle range").tag(true) } }
                if !format.isSpatial, format != .movie { Toggle("Export each track as its own file", isOn: $stems) }
                if let n = note { Text(n).font(Theme.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.disabled(studio.exportProgress != nil)
            if let p = studio.exportProgress { ProgressView("Exporting", value: p) }
            HStack { Spacer(); Button("Cancel") { studio.showExport = false }.keyboardShortcut(.cancelAction).disabled(studio.exportProgress != nil); Button("Export…", action: go).keyboardShortcut(.defaultAction).disabled(studio.exportProgress != nil || (format != .movie && studio.project.contentEnd == 0 && !cycleOnly)) }
        }.padding(20).frame(width: 420).onAppear { if studio.project.spatial, studio.panel == .spatial { format = .master } }
    }
    private var note: String? {
        switch format {
        case .master: "Every placed sound keeps its own channel and movement. The file follows the open ADM standard and hasn’t been checked by Dolby. Try it in Logic Pro or the Dolby Atmos Renderer before you send it out. Music services also want the stereo mix, exported separately."
        case .movie: "From the movie’s first picture to its last, with everything you hear in place of its own sound. Music before or after the movie is left out."
        case .headphones: "An ordinary stereo file that sounds three-dimensional on headphones."
        default: nil
        }
    }
    private func go() {
        if format == .movie {
            let p = NSSavePanel(), mp4 = ["mp4", "m4v"].contains(studio.movieURL?.pathExtension.lowercased() ?? ""); p.nameFieldStringValue = (studio.isUntitled ? studio.project.movie?.name ?? "Movie" : studio.file.name) + (mp4 ? ".mp4" : ".mov"); p.allowedContentTypes = [mp4 ? .mpeg4Movie : .quickTimeMovie]
            if p.runModal() == .OK, let u = p.url { studio.exportMovie(to: u) }; return
        }
        let stems = stems && !format.isSpatial, p = NSSavePanel(), base = studio.isUntitled ? "My Song" : studio.file.name
        p.nameFieldStringValue = stems ? base + " tracks" : base + (format == .master ? " Atmos" : format == .headphones ? " 3D" : format == .surround714 ? " 7.1.4" : format == .surround71 ? " 7.1" : format == .surround51 ? " 5.1" : "") + "." + format.fileExtension
        if !stems { p.allowedContentTypes = [format == .m4a ? .mpeg4Audio : .wav] }
        if p.runModal() == .OK, let u = p.url { studio.export(format, cycleOnly: cycleOnly, stems: stems, to: u) }
    }
}

struct SettingsView: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        TabView {
            Form {
                Picker("Output", selection: Binding(get: { studio.preferences.outputUID }, set: { studio.preferences.outputUID = $0; studio.stopForDevices(); studio.engine.start(outputUID: $0); if let e = studio.engine.outputError { studio.notice = Notice(text: e, isError: true) } })) {
                    Text("System default").tag(String?.none); ForEach(studio.devices.filter { $0.outputs > 0 }) { Text($0.name).tag(Optional($0.uid)) } }
                Picker("Input", selection: Binding(get: { studio.preferences.inputUID }, set: { studio.preferences.inputUID = $0; studio.preferences.inputLeft = 0; studio.preferences.inputStereo = false; studio.reopenInput() })) {
                    Text("System default").tag(String?.none); ForEach(studio.devices.filter { $0.inputs > 0 }) { Text($0.name).tag(Optional($0.uid)) } }
                let n = (studio.devices.first { $0.uid == studio.preferences.inputUID } ?? studio.devices.first { $0.id == AudioDevices.defaultInput })?.inputs ?? 1
                Picker("Record from", selection: Binding(get: { [studio.preferences.inputLeft, studio.preferences.inputStereo ? 1 : 0] }, set: { studio.preferences.inputLeft = $0[0]; studio.preferences.inputStereo = $0[1] == 1; studio.reopenInput() })) {
                    ForEach(0..<n, id: \.self) { Text("Input \($0 + 1) (mono)").tag([$0, 0]) }
                    ForEach(Array(stride(from: 0, to: n - 1, by: 2)), id: \.self) { Text("Inputs \($0 + 1) and \($0 + 2) (stereo)").tag([$0, 1]) } }
                LabeledContent("Input level") { HStack { InputLevel(live: studio.live); Button(studio.input.isOpen ? "Stop Test" : "Test Input") { Task { if studio.input.isOpen { studio.input.close() } else { _ = await studio.openInput() }; studio.objectWillChange.send() } }.disabled(studio.isRecording) } }
                LabeledContent("Shift recordings") { HStack { Slider(value: $studio.preferences.recordingOffset, in: -50...50); Text(String(format: "%+.0f ms", studio.preferences.recordingOffset)).font(Theme.value).frame(width: 52) } }
                Text("Faderwood already corrects for the delay your devices report. If takes still sound late, shift them earlier here.").font(Theme.caption).foregroundStyle(.secondary)
            }.disabled(studio.isRecording).padding(20).tabItem { Label("Audio", systemImage: "hifispeaker") }
            VStack(alignment: .leading, spacing: Theme.pad) {
                Text(studio.controllers.isEmpty ? "No MIDI controller is connected." : "Connected: \(studio.controllers.joined(separator: ", "))")
                Button("Set Up Knobs…") { studio.showKnobSetup = true; NSApp.mainWindow?.makeKeyAndOrderFront(nil) }
                if studio.preferences.controls.isEmpty { Text("No controls are assigned. Right-click a knob or fader in the app to assign one.").foregroundStyle(.secondary) }
                else { List { ForEach(studio.preferences.controls.sorted { ($0.key.channel, $0.key.number) < ($1.key.channel, $1.key.number) }, id: \.key) { c, t in HStack { Text("CC \(c.number), channel \(c.channel + 1)").font(Theme.value).frame(width: 130, alignment: .leading); Text(studio.name(t)); Spacer(); Button("Remove") { studio.preferences.controls[c] = nil }.controlSize(.small) } } } }
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).tabItem { Label("Controllers", systemImage: "pianokeys") }
            ScrollView { VStack(alignment: .leading, spacing: Theme.gap) {
                Text("Faderwood is free software under the GNU General Public License, version 3 or later.")
                Text("The Roland set in the Library comes with macOS, © 1997 Roland Corporation. Faderwood plays it from there; Roland and Apple have no part in Faderwood.").foregroundStyle(.secondary)
                ForEach(RemoteInstrument.libraries, id: \.id) { l in VStack(alignment: .leading) { Link(l.title, destination: URL(string: l.page)!); Text("\(l.credit). \(l.licence).").foregroundStyle(.secondary) } }
                VStack(alignment: .leading) { Link("GeneralUser GS by S. Christian Collins", destination: URL(string: "https://www.schristiancollins.com")!); Text("A free SoundFont with a full set of instruments. Download it from the author’s site, then add it with the + button in the Library.").foregroundStyle(.secondary) }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading) }.tabItem { Label("Sounds and Credits", systemImage: "music.note.list") }
        }.font(Theme.body).frame(width: 540, height: 340)
    }
}
private struct InputLevel: View {
    @ObservedObject var live: Live
    var body: some View { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Theme.well.ui); Capsule().fill((live.input > 0.98 ? Theme.record : Theme.play).ui).frame(width: g.size.width * MeterView.scale(live.input)) } }.frame(width: 160, height: 6).accessibilityLabel("Input level") }
}
extension Studio { func stopForDevices() { cancelSampling(); if isRecording { stopRecording() }; if isPlaying { stop() } } }

struct NoticeBar: View {
    @EnvironmentObject var studio: Studio
    let notice: Notice
    var body: some View {
        HStack(spacing: Theme.gap) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "info.circle.fill").foregroundStyle((notice.isError ? Theme.warning : Theme.accent).ui)
            Text(notice.text).font(Theme.body).foregroundStyle(Theme.text.ui).lineLimit(3)
            if let a = notice.action { Button(a) { notice.perform?(); studio.notice = nil }.controlSize(.small) }
            Button { studio.notice = nil; studio.learning = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Dismiss")
        }.padding(.horizontal, Theme.pad).padding(.vertical, Theme.gap).background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised.ui).shadow(color: .black.opacity(0.4), radius: 8, y: 2)).frame(maxWidth: 640).padding(Theme.pad)
        .task(id: notice.id) { if !notice.isError, studio.learning == nil { try? await Task.sleep(nanoseconds: 6_000_000_000); if studio.notice?.id == notice.id { studio.notice = nil } } }
    }
}
