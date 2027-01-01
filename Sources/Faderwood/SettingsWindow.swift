import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI

/// Settings, one page for each part of the app.
struct SettingsView: View {
    enum Page: String, CaseIterable { case general = "General", appearance = "Appearance", audio = "Audio", recording = "Recording", pads = "Pads and Keys", shortcuts = "Shortcuts", controllers = "Controllers", saving = "Saving", export = "Export", credits = "Credits"
        var icon: String { switch self { case .general: "gearshape"; case .appearance: "paintpalette"; case .audio: "hifispeaker"; case .recording: "record.circle"; case .pads: "square.grid.2x2"; case .shortcuts: "keyboard"; case .controllers: "pianokeys"; case .saving: "internaldrive"; case .export: "square.and.arrow.up"; case .credits: "music.note.list" } }
    }
    @EnvironmentObject var studio: Studio
    @State var page = Page.general
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Page.allCases, id: \.self) { p in
                    Button { page = p } label: {
                        HStack(spacing: 8) { Image(systemName: p.icon).frame(width: 18).foregroundStyle((page == p ? Theme.accent : Theme.secondary).ui); Text(p.rawValue).foregroundStyle(Theme.text.ui); Spacer(minLength: 0) }
                            .padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: Theme.radius).fill(page == p ? Theme.raised.ui : .clear)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(page == p ? .isSelected : [])
                }
                Spacer()
            }.padding(10).frame(width: 178).background(Theme.panel.ui)
            Theme.line.ui.frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(page.rawValue).font(.title2.bold()).foregroundStyle(Theme.text.ui).padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 4)
                Group {
                    switch page {
                    case .general: GeneralPage(); case .appearance: AppearancePage(); case .audio: AudioPage(); case .recording: RecordingPage(); case .pads: PadsPage(); case .shortcuts: ShortcutsPage()
                    case .controllers: ControllersPage(); case .saving: SavingPage(); case .export: ExportPage(); case .credits: CreditsPage()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.background(Theme.window.ui)
        }.font(Theme.body).frame(width: 720, height: 500).environment(\.colorScheme, Theme.scheme)
    }
}

private struct Hint: View { let text: String; init(_ t: String) { text = t }; var body: some View { Text(text).font(Theme.caption).foregroundStyle(Theme.secondary.ui).fixedSize(horizontal: false, vertical: true) } }
private struct Page<C: View>: View { @ViewBuilder var content: C; var body: some View { Form { content }.formStyle(.grouped).scrollContentBackground(.hidden) } }

private struct GeneralPage: View {
    @EnvironmentObject var studio: Studio
    @State private var tempo = ""
    var body: some View {
        Page {
            Section {
                Picker("Workspace", selection: $studio.options.workspace) { ForEach(Options.Workspace.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Hint(studio.options.workspace == .pro ? "Pro adds a clip grid you play live, scenes, and a row of devices for each track. It’s made for bigger sessions." : "Standard shows your song along a timeline, with the tools for it below.")
                Picker("When Faderwood opens", selection: $studio.options.opensLastSong) { Text("Open the last song").tag(true); Text("Start a new song").tag(false) }
                Toggle("Show the welcome window", isOn: $studio.options.showsWelcome)
                Toggle("Keep the playhead in view while playing", isOn: $studio.options.followsPlayhead)
            }
            Section("New songs") {
                Picker("Begin with", selection: $studio.options.newTracks) { ForEach(Options.NewTracks.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                LabeledContent("Tempo") { HStack { TextField("Tempo", text: $tempo).labelsHidden().multilineTextAlignment(.trailing).frame(width: 60).onSubmit(set); Text("BPM") } }
                Picker("Time signature", selection: $studio.options.newSignature) { ForEach(signatures, id: \.self) { Text("\($0[0])/\($0[1])").tag($0) } }
                Picker("Count-in", selection: $studio.options.newCountIn) { ForEach(0..<3) { Text(ControlBar.countIn($0)).tag($0) } }
                Picker("Snap to", selection: $studio.options.newSnap) { ForEach(TrackArea.snaps, id: \.1) { Text($0.0).tag($0.1) } }
                Toggle("Metronome on", isOn: $studio.options.newClick)
            }
        }.onAppear { tempo = tempoText(studio.options.newTempo) }.onDisappear(perform: set)
    }
    private func set() { if let v = Double(tempo.replacingOccurrences(of: ",", with: ".")), Project.tempoRange.contains(v) { if v != studio.options.newTempo { studio.options.newTempo = v } }; tempo = tempoText(studio.options.newTempo) }
}

private struct AppearancePage: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Page {
            Section("Theme") {
                HStack(spacing: Theme.pad) { ForEach(Theme.Name.allCases, id: \.self) { n in choice(n.rawValue, studio.options.look.theme == n) { studio.options.look.theme = n } picture: { Sample(palette: Theme.palette(n), accent: Theme.ns(studio.options.look.accent.hex), tracks: Theme.colors(studio.options.look.tracks)) } } }.frame(maxWidth: .infinity)
            }
            Section("Colours") {
                LabeledContent("Highlights") { HStack(spacing: 8) { ForEach(Look.Accent.allCases, id: \.self) { a in
                    Button { studio.options.look.accent = a } label: { Circle().fill(Theme.ns(a.hex).ui).frame(width: 18, height: 18).padding(3).overlay(Circle().stroke(studio.options.look.accent == a ? Theme.text.ui : .clear, lineWidth: 2)) }.buttonStyle(.plain).help(a.rawValue).accessibilityLabel(a.rawValue).accessibilityAddTraits(studio.options.look.accent == a ? .isSelected : [])
                } } }
                Picker("Tracks and clips", selection: $studio.options.look.tracks) { ForEach(Look.Tracks.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                HStack(spacing: 4) { ForEach(0..<8, id: \.self) { RoundedRectangle(cornerRadius: 3).fill(Theme.track($0).ui).frame(height: 12) } }.accessibilityHidden(true)
            }
            Section { Picker("Track height", selection: $studio.options.look.size) { ForEach(Look.Size.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
        }
    }
    private func choice(_ name: String, _ on: Bool, _ pick: @escaping () -> Void, @ViewBuilder picture: () -> some View) -> some View {
        Button(action: pick) { VStack(spacing: 5) { picture().frame(width: 104, height: 64).clipShape(RoundedRectangle(cornerRadius: 6)).padding(3).overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Theme.accent.ui : Theme.line.ui, lineWidth: on ? 2 : 1)); Text(name).font(on ? Theme.strong : Theme.body).foregroundStyle(Theme.text.ui) } }
            .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// The app in miniature.
    private struct Sample: View {
        let palette: Theme.Palette, accent: NSColor, tracks: [NSColor]
        var body: some View {
            Canvas { g, s in
                func box(_ r: CGRect, _ c: NSColor, _ k: CGFloat = 0) { g.fill(Path(roundedRect: r, cornerRadius: k), with: .color(c.ui)) }
                box(CGRect(origin: .zero, size: s), palette.well); box(CGRect(x: 0, y: 0, width: s.width, height: 11), palette.panel); box(CGRect(x: 0, y: 11, width: 30, height: s.height), palette.window)
                box(CGRect(x: s.width / 2 - 12, y: 3, width: 24, height: 5), palette.raised, 2); box(CGRect(x: 6, y: 3, width: 8, height: 5), accent, 2)
                for i in 0..<3 { let y = 16 + CGFloat(i) * 16; box(CGRect(x: 5, y: y + 3, width: 18, height: 2), palette.text, 1); box(CGRect(x: 5, y: y + 8, width: 12, height: 2), palette.secondary, 1); box(CGRect(x: 34 + CGFloat(i * 9), y: y, width: 40, height: 12), tracks[i], 2) }
            }
        }
    }
}

private struct AudioPage: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Page { Section {
                Picker("Output", selection: Binding(get: { studio.preferences.outputUID }, set: { studio.preferences.outputUID = $0; studio.stopForDevices(); studio.engine.start(outputUID: $0); if let e = studio.engine.outputError { studio.notice = Notice(text: e, isError: true) } })) {
                    Text("System default").tag(String?.none); ForEach(studio.devices.filter { $0.outputs > 0 }) { Text($0.name).tag(Optional($0.uid)) } }
                Picker("Input", selection: Binding(get: { studio.preferences.inputUID }, set: { studio.preferences.inputUID = $0; studio.preferences.inputLeft = 0; studio.preferences.inputStereo = false; studio.reopenInput() })) {
                    Text("System default").tag(String?.none); ForEach(studio.devices.filter { $0.inputs > 0 }) { Text($0.name).tag(Optional($0.uid)) } }
                let n = (studio.devices.first { $0.uid == studio.preferences.inputUID } ?? studio.devices.first { $0.id == AudioDevices.defaultInput })?.inputs ?? 1
                Picker("Record from", selection: Binding(get: { [studio.preferences.inputLeft, studio.preferences.inputStereo ? 1 : 0] }, set: { studio.preferences.inputLeft = $0[0]; studio.preferences.inputStereo = $0[1] == 1; studio.reopenInput() })) {
                    ForEach(0..<n, id: \.self) { Text("Input \($0 + 1) (mono)").tag([$0, 0]) }
                    ForEach(Array(stride(from: 0, to: n - 1, by: 2)), id: \.self) { Text("Inputs \($0 + 1) and \($0 + 2) (stereo)").tag([$0, 1]) } }
                LabeledContent("Input level") { HStack { InputLevel(live: studio.live); Button(studio.input.isOpen ? "Stop Test" : "Test Input") { Task { if studio.input.isOpen { studio.input.close() } else { _ = await studio.openInput() }; studio.objectWillChange.send() } }.disabled(studio.isRecording) } }
        } }.disabled(studio.isRecording)
    }
}

private struct RecordingPage: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Page {
            Section("Metronome") {
                LabeledContent("Loudness") { HStack { Slider(value: $studio.options.clickLevel, in: 0.05...1).frame(width: 180).accessibilityLabel("Metronome loudness"); Text("\(Int((studio.options.clickLevel * 100).rounded()))%").font(Theme.value).frame(width: 40, alignment: .trailing) } }
                Toggle("Play it only while recording", isOn: $studio.options.clickOnlyWhileRecording)
            }
            Section("Notes you play") {
                Picker("Move to the grid as you record", selection: $studio.options.tidyNotes) { Text("Off").tag(0); Text("1/8").tag(480); Text("1/16").tag(240); Text("1/16 triplet").tag(160); Text("1/32").tag(120) }
                Hint("Off keeps your own timing. You can always move notes to the grid later in the editor.")
            }
            Section("Takes") {
                Picker("When recording stops", selection: $studio.options.staysWhereItStopped) { Text("Go back to where it began").tag(false); Text("Stay where it stopped").tag(true) }
                LabeledContent("Shift recordings") { HStack { Slider(value: $studio.preferences.recordingOffset, in: -50...50); Text(String(format: "%+.0f ms", studio.preferences.recordingOffset)).font(Theme.value).frame(width: 52) } }
                Text("Faderwood already corrects for the delay your devices report. If takes still sound late, shift them earlier here.").font(Theme.caption).foregroundStyle(.secondary)
            }
        }.disabled(studio.isRecording)
    }
}

private struct PadsPage: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Page {
            Section("Touch") {
                Picker("Pads", selection: $studio.options.padTouch) { ForEach(FaderwoodCore.Touch.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Keys", selection: $studio.options.keyTouch) { ForEach(FaderwoodCore.Touch.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Hint("Soft plays loud with a light touch. Hard needs a firm one. This changes what your controller sends, not what you’ve recorded.")
            }
            Section("Pads") {
                Picker("Note repeat begins at", selection: $studio.options.repeatRate) { ForEach(RepeatRate.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                Toggle("Cut the silence around new samples", isOn: $studio.options.trimsSamples)
            }
        }
    }
}

private struct ShortcutsPage: View {
    @EnvironmentObject var studio: Studio
    @State private var waiting: Shortcut?
    @State private var monitor: Any?
    var body: some View {
        Page {
            ForEach(Shortcut.groups, id: \.0) { g in Section(g.0) { ForEach(g.1, id: \.self) { row($0) } } }
            Section("Always the same") { ForEach(Shortcut.fixed, id: \.0) { f in LabeledContent(f.0) { Text(f.1).foregroundStyle(Theme.secondary.ui) } } }
            Section { HStack { Hint("Click a key, then press the new one. Delete leaves an action without a key. While the computer keyboard plays notes, those keys play instead."); Spacer(); Button("Restore All") { stop(); studio.options.keys = [:] }.disabled(studio.options.keys.isEmpty) } }
        }.onDisappear(perform: stop)
    }
    private func row(_ s: Shortcut) -> some View {
        let k = studio.options.key(s)
        return LabeledContent(s.title) {
            Button { if waiting == s { stop() } else { listen(s) } } label: {
                Text(waiting == s ? "Press a key" : k.isEmpty ? "None" : k.uppercased()).font(Theme.strong).foregroundStyle((waiting == s ? Theme.accent : k.isEmpty ? Theme.faint : Theme.text).ui).frame(minWidth: waiting == s ? 78 : 34).padding(.horizontal, 6).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.raised.ui)).overlay(RoundedRectangle(cornerRadius: 5).stroke(waiting == s ? Theme.accent.ui : Theme.line.ui))
            }.buttonStyle(.plain).accessibilityLabel("Key for \(s.title)").accessibilityValue(k.isEmpty ? "None" : k)
        }
    }
    private func listen(_ s: Shortcut) {
        stop(); waiting = s
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            if [51, 117].contains(e.keyCode) { studio.options.set(s, to: ""); stop(); return nil }
            guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return e }
            if let k = Shortcut.usable(e.charactersIgnoringModifiers ?? "") { studio.options.set(s, to: k); stop() } else { NSSound.beep() }
            return nil
        }
    }
    private func stop() { waiting = nil; if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
}

private struct ControllersPage: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.pad) {
                if studio.gear.isEmpty { Text(studio.controllers.isEmpty ? "No MIDI controller is connected." : "Connected: \(studio.controllers.joined(separator: ", "))") }
                ForEach(studio.gear) { g in HStack { let m = studio.model(of: g); VStack(alignment: .leading, spacing: 1) { Text(m.brand).font(Theme.caption).foregroundStyle(.secondary); Text(m.name).font(Theme.strong) }; Spacer(); Button("Set Up…") { studio.settingUp = g; Keys.window?.makeKeyAndOrderFront(nil) } } }
                if studio.preferences.controls.isEmpty { Text("No controls are assigned. Right-click a knob or fader in the app to assign one.").foregroundStyle(.secondary) }
                else { List { ForEach(studio.preferences.controls.sorted { ($0.key.channel, $0.key.number) < ($1.key.channel, $1.key.number) }, id: \.key) { c, t in HStack { Text("CC \(c.number), channel \(c.channel + 1)").font(Theme.value).frame(width: 130, alignment: .leading); Text(studio.name(t)); Spacer(); Button("Remove") { studio.preferences.controls[c] = nil }.controlSize(.small) } } } }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Asks for a folder, or goes back to the usual one.
private struct FolderRow: View {
    let title: String, usual: String
    @Binding var path: String?
    var body: some View {
        LabeledContent(title) {
            HStack { Text(path.map { FileManager.default.displayName(atPath: $0) } ?? usual).foregroundStyle(Theme.secondary.ui).lineLimit(1).truncationMode(.middle).help(path ?? "")
                if path != nil { Button("Reset") { path = nil } }
                Button("Choose…") { let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true; if o.runModal() == .OK { path = o.url?.path } } }
        }
    }
}
private struct SavingPage: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Page {
            Section("While you work") {
                Picker("Keep a safety copy", selection: $studio.options.autosaveEvery) { Text("After every change").tag(0); Text("Every 10 seconds").tag(10); Text("Every 30 seconds").tag(30); Text("Every minute").tag(60) }
                Hint("If Faderwood or your Mac stops, your song comes back from this copy. Your own file changes only when you save.")
            }
            Section("When you save") {
                Picker("Earlier versions to keep", selection: $studio.options.keptVersions) { Text("None").tag(0); Text("5").tag(5); Text("10").tag(10); Text("25").tag(25) }
                Hint("Go back to one with File, then Go Back to Earlier Version. They hold the arrangement and settings, not extra copies of your recordings.")
                FolderRow(title: "Save new songs in", usual: "The folder used last", path: $studio.options.songsFolder)
            }
        }
    }
}

private struct ExportPage: View {
    @EnvironmentObject var studio: Studio
    private var format: AudioEngine.ExportFormat { AudioEngine.ExportFormat.stereo.first { $0.rawValue == studio.options.exportFormat } ?? .wav24 }
    var body: some View {
        Page { Section {
            Picker("Format", selection: Binding(get: { format.choices[0] }, set: { studio.options.exportFormat = $0.with(bits: min(format.bits ?? 24, $0.isFLAC ? 24 : 32)).rawValue })) { Text("WAV").tag(AudioEngine.ExportFormat.wav16); Text("FLAC").tag(AudioEngine.ExportFormat.flac16); Text("M4A (AAC, 256 kbps)").tag(AudioEngine.ExportFormat.m4a) }
            if format.choices.count > 1 { Picker("Bits", selection: $studio.options.exportFormat) { ForEach(format.choices, id: \.self) { Text("\($0.bits!)-bit").tag($0.rawValue) } }.pickerStyle(.segmented) }
            Toggle("Export each track as its own file", isOn: $studio.options.exportStems)
            Toggle("Show the file in Finder afterwards", isOn: $studio.options.showsExport)
            Hint("The Export window begins with these choices. You can change them there each time.")
        } }
    }
}

private struct CreditsPage: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: Theme.gap) {
                Text("Faderwood is free software under the GNU General Public License, version 3 or later.")
                Text("The Roland set in the Library comes with macOS, © 1997 Roland Corporation. Faderwood plays it from there; Roland and Apple have no part in Faderwood.").foregroundStyle(.secondary)
                ForEach(RemoteInstrument.libraries, id: \.id) { l in VStack(alignment: .leading) { Link(l.title, destination: URL(string: l.page)!); Text("\(l.credit). \(l.licence).").foregroundStyle(.secondary) } }
                VStack(alignment: .leading) { Link("GeneralUser GS by S. Christian Collins", destination: URL(string: "https://www.schristiancollins.com")!); Text("A free SoundFont with a full set of instruments. Download it from the author’s site, then add it with the + button in the Library.").foregroundStyle(.secondary) }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading) }
    }
}
