import FaderwoodAudio
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

@main struct FaderwoodApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var studio = Studio.shared
    var body: some Scene {
        Window("Faderwood", id: "main") {
            MainView().environmentObject(studio).frame(minWidth: 1080, minHeight: 640).preferredColorScheme(Theme.scheme)
                .navigationTitle(studio.isUntitled ? "Untitled" : studio.file.name).navigationSubtitle(studio.isDirty ? "Edited" : "")
        }.defaultSize(width: 1440, height: 880).commands { MenuCommands(studio: studio) }
        Settings { SettingsView().environmentObject(studio).preferredColorScheme(Theme.scheme) }
    }
}
extension Studio {
    static let shared: Studio = {
        EarlierName.bringOver(from: support.deletingLastPathComponent().appendingPathComponent("Overdub"), to: support,
                              settings: UserDefaults(suiteName: "org.overdub.Overdub")?.data(forKey: "preferences"), store: .standard)
        return Studio()
    }()
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true); NSWindow.allowsAutomaticWindowTabbing = false
        if !opened { Studio.shared.restore(); Studio.shared.welcome() }
        Keys.install(Studio.shared); Help.shared.install()
    }
    private var opened = false
    func application(_ a: NSApplication, open urls: [URL]) {
        Studio.shared.wantsWelcome = false; Studio.shared.showWelcome = false
        if let p = urls.first(where: { ["faderwood", "overdub"].contains($0.pathExtension) }) { opened = Studio.shared.openProject(p) || opened } else if let u = urls.first(where: Studio.isSong) { opened = Studio.shared.openSong(u) || opened } else { Studio.shared.importAudio(urls) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard Studio.shared.confirmLeaving() else { return .terminateCancel }
        Studio.shared.input.close(); Studio.shared.engine.shutDown(); return .terminateNow
    }
}

struct MainView: View {
    @EnvironmentObject var studio: Studio
    @State private var height: CGFloat = 300
    @State private var from: CGFloat?
    var body: some View {
        VStack(spacing: 0) {
            ControlBar()
            HStack(spacing: 0) {
                if studio.showLibrary { LibraryPanel().frame(width: 224); Theme.line.ui.frame(width: 1) }
                GeometryReader { g in
                    VStack(spacing: 0) {
                        if studio.showsGrid { ClipGrid() } else { TrackArea() }
                        if let p = studio.panel {
                            Theme.line.ui.frame(height: 5).overlay(Theme.control.ui.frame(width: 36, height: 2)).contentShape(Rectangle())
                                .onHover { if $0 { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() } }
                                .gesture(DragGesture(coordinateSpace: .global).onChanged { d in if from == nil { from = height }; height = from! - d.translation.height }.onEnded { _ in from = nil })
                            Group { switch p { case .editor: EditorPanel(); case .sound: if studio.isPro { DeviceRow() } else { SoundPanel() }; case .pads: PadsPanel(); case .mixer: MixerPanel(); case .master: MasterPanel(); case .spatial: SpatialPanel() } }
                                .frame(height: min(max(height, p == .mixer ? 350 : p == .pads ? 280 : p == .master ? 290 : p == .spatial ? 300 : 230), max(g.size.height - 180, 230))).background(Theme.window.ui)
                        }
                    }
                }
            }
        }
        .environment(\.deck, Deck(studio: studio)).environment(\.learning, studio.learning)
        .id(studio.lookTurn).background(Theme.window.ui).overlay(alignment: .bottom) { if let n = studio.notice { NoticeBar(notice: n) } }
        .sheet(isPresented: $studio.showTour, onDismiss: { studio.tourClosed() }) { TourSheet(studio).preferredColorScheme(.dark) }
        .sheet(isPresented: $studio.showWelcome, onDismiss: { studio.welcomeClosed() }) { WelcomeSheet().environmentObject(studio).preferredColorScheme(Theme.scheme) }
        .sheet(item: $studio.settingUp, onDismiss: { studio.welcomeIfWanted() }) { g in ControllerSheet(studio, g).preferredColorScheme(.dark) }
        .sheet(isPresented: $studio.showExport) { ExportSheet().environmentObject(studio) }
    }
}

struct MenuCommands: SwiftUI.Commands {
    @ObservedObject var studio: Studio
    var body: some SwiftUI.Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project") { studio.newProject() }.keyboardShortcut("n")
            Button("New from Template…") { studio.showWelcome = true; Keys.window?.makeKeyAndOrderFront(nil) }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(studio.isRecording || studio.showTour || studio.settingUp != nil || studio.showExport)
            Button("Open…") { Commands.open(studio) }.keyboardShortcut("o")
            Menu("Open Recent") { ForEach(studio.recentSongs, id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { studio.openProject(u) } } }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save") { studio.save() }.keyboardShortcut("s"); Button("Save As…") { studio.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            let earlier = studio.isUntitled ? [] : studio.file.versions
            Menu("Go Back to Earlier Version") { ForEach(earlier, id: \.url) { v in Button(v.date.formatted(date: .abbreviated, time: .standard)) { studio.goBack(to: v) } } }.disabled(earlier.isEmpty || studio.isRecording)
            Divider(); Button("Import Audio…") { Commands.importAudio(studio, at: nil, track: nil) }.keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Import MIDI or FL Studio File…") { Commands.importSong(studio) }.disabled(studio.isRecording || studio.readingSong)
            Button("Import Movie…") { studio.chooseMovie() }.disabled(studio.isRecording || studio.importingMovie)
            Button("Add Instrument or SoundFont…") { Commands.addSound(studio) }; Button("Export…") { studio.showExport = true }.keyboardShortcut("e"); Button("Export MIDI File…") { Commands.exportMidi(studio) }
            Divider(); Menu("Score of This Track") { ScoreMenu(track: studio.track?.playsNotes == true ? studio.selectedTrack : UUID()).environmentObject(studio) }.disabled(studio.track?.playsNotes != true); Menu("Score of Whole Song") { ScoreMenu(track: nil).environmentObject(studio) }
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo \(studio.history.undoName ?? "")") { studio.undo() }.keyboardShortcut("z").disabled(studio.history.undoName == nil || studio.isRecording)
            Button("Redo \(studio.history.redoName ?? "")") { studio.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(studio.history.redoName == nil || studio.isRecording)
        }
        CommandMenu("Track") {
            Button("New Drum Track") { studio.addTrack(.drums) }; Button("New Pad Track") { studio.panel = .pads; studio.addKit() }; Button("New Instrument Track") { studio.addTrack(.instrument) }.keyboardShortcut("t", modifiers: [.command, .option]); Button("New Audio Track") { studio.addTrack(.audio) }.keyboardShortcut("a", modifiers: [.command, .option])
            Divider(); Button("Add Tempo or Signature Change…") { studio.addingChange = true }.disabled(studio.isRecording)
            Divider(); Button("Delete Track") { if let t = studio.selectedTrack { studio.deleteTrack(t) } }.keyboardShortcut(.delete, modifiers: .command).disabled(studio.track == nil)
        }
        CommandMenu("Clip") {
            Button("Split at Playhead") { studio.splitAtPlayhead() }.keyboardShortcut("t"); Button("Duplicate") { studio.duplicateClips() }.keyboardShortcut("d").disabled(studio.selectedClips.isEmpty && !studio.showsGrid)
        }
        CommandGroup(replacing: .help) {
            Button("Faderwood Help") { Help.shared.show() }.keyboardShortcut("?"); Button("Shortcuts") { Help.shared.show(HelpTopic.all.first { $0.title == "Shortcuts" }) }; Divider()
            Button("Welcome Tour") { studio.showTour = true; Keys.window?.makeKeyAndOrderFront(nil) }.disabled(studio.isRecording || studio.settingUp != nil || studio.showExport)
            Button("Controller Tour") { studio.settingUp = studio.gear.first; Keys.window?.makeKeyAndOrderFront(nil) }.disabled(studio.gear.isEmpty || studio.isRecording || studio.showTour || studio.showExport)
        }
        CommandMenu("Play") {
            Button("Play or Stop") { studio.togglePlay() }; Button("Record") { studio.toggleRecord() }; Button("Silence All Notes") { studio.engine.panic() }.keyboardShortcut(".", modifiers: .command)
            Divider(); Toggle("Show Movie Window", isOn: $studio.showMovie).disabled(studio.project.movie == nil)
            Divider(); Toggle("Play Notes with Computer Keyboard", isOn: $studio.typing).keyboardShortcut("k")
        }
    }
}

@MainActor enum Commands {
    @discardableResult static func open(_ s: Studio) -> Bool { let o = NSOpenPanel(); o.allowedContentTypes = [.faderwood, .earlier] + Studio.songTypes; o.treatsFilePackagesAsDirectories = false; guard o.runModal() == .OK, let u = o.url else { return false }; return Studio.isSong(u) ? s.openSong(u) : s.openProject(u) }
    static func importSong(_ s: Studio) { let o = NSOpenPanel(); o.message = "Its tracks are added to this song, from the bar at the playhead"; o.allowedContentTypes = Studio.songTypes; if o.runModal() == .OK, let u = o.url { s.addSong(u) } }
    static func exportMidi(_ s: Studio) {
        let p = NSSavePanel(); p.message = "The notes and tempo, without the sounds. Any music program can open it."; p.allowedContentTypes = [.midi]; p.nameFieldStringValue = s.isUntitled ? "My Song" : s.file.name
        if p.runModal() == .OK, let u = p.url { s.exportMidi(to: u) }
    }
    static func importAudio(_ s: Studio, at tick: Int?, track: UUID?) { let o = NSOpenPanel(); o.allowedContentTypes = [.audio]; o.allowsMultipleSelection = true; if o.runModal() == .OK { s.importAudio(o.urls, track: track, at: tick) } }
    static func addSound(_ s: Studio) { let o = NSOpenPanel(); o.message = "Choose an SFZ instrument or a SoundFont"; o.allowedContentTypes = ["sfz", "sf2", "dls"].compactMap { UTType(filenameExtension: $0) }; if o.runModal() == .OK, let u = o.url { s.addSound(u) } }
    static func rename(_ s: Studio, _ c: Clip) {
        let a = NSAlert(), f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); f.stringValue = c.name; a.messageText = "Rename Clip"; a.accessoryView = f; a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        if a.runModal() == .alertFirstButtonReturn, !f.stringValue.isEmpty { s.edit("Rename Clip") { $0.withClip(c.id) { $0.name = f.stringValue } } }
    }
}

/// Single-key shortcuts, kept out of the way while text is being typed.
@MainActor enum Keys {
    private static var down: [UInt16: Int] = [:], monitor: Any?
    static weak var window: NSWindow?             // the project window; plug-in windows and settings keep their own keys
    private static let piano: [Character: Int] = ["a": 0, "w": 1, "s": 2, "e": 3, "d": 4, "f": 5, "t": 6, "g": 7, "y": 8, "h": 9, "u": 10, "j": 11, "k": 12, "o": 13, "l": 14, "p": 15, ";": 16]
    static func install(_ s: Studio) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in handle(s, e) ? nil : e }
    }
    static func handle(_ s: Studio, _ e: NSEvent) -> Bool {
        if e.type == .keyUp { if let p = down.removeValue(forKey: e.keyCode) { s.midi.receive(.noteOff(channel: 0, pitch: p)); return true }; return false }
        guard let w = e.window, w.attachedSheet == nil, w.sheetParent == nil, w === window, !(w.firstResponder is NSText) else { return false }
        let flags = e.modifierFlags.intersection([.command, .option, .control]), ch = e.charactersIgnoringModifiers?.lowercased().first
        let roll = w.firstResponder is PianoRollView || w.firstResponder is ScoreView, tune = w.firstResponder is TuneView
        if flags == .command {
            switch ch {
            case "c": s.copyClips(); return true
            case "v": s.pasteClips(); return true
            case "x": s.copyClips(); if s.showsGrid { s.clearCell() } else { s.deleteClips() }; return true
            case "a":
                if tune { s.selectedSung = Set((s.openClip.flatMap(s.project.clip).flatMap(s.sungNotes) ?? []).map(\.id)) }
                else if roll, let c = s.openClip.flatMap(s.project.clip), case .midi(let n) = c.content { s.selectedNotes = Set(n.map(\.id)) } else if !s.showsGrid { s.selectedClips = Set(s.project.tracks.flatMap(\.clips).map(\.id)) }
                return true
            default: return false
            }
        }
        guard flags.isEmpty else { return false }
        if s.typing, let ch {
            if ch == "z" || ch == "x" { s.typingOctave = min(max(s.typingOctave + (ch == "z" ? -1 : 1), 0), 8); return true }
            if let k = piano[ch] { if !e.isARepeat { let p = s.playedTrack?.isKit == true ? 48 + k : min(s.typingOctave * 12 + 12 + k, 127);     // on pads, A is always pad 1
                down[e.keyCode] = p; s.midi.receive(.noteOn(channel: 0, pitch: p, velocity: e.modifierFlags.contains(.shift) ? 120 : 92)) }; return true }
        }
        if s.showsGrid, !roll, !tune, s.gridKey(e.keyCode, shift: e.modifierFlags.contains(.shift)) { return true }
        switch e.keyCode {
        case 48: guard s.isPro else { return false }; s.showGrid.toggle(); return true
        case 49: if !e.isARepeat { s.togglePlay() }; return true
        case 36: s.seek(0); return true
        case 51, 117:
            if tune { s.restoreNotes() } else if roll, !s.selectedNotes.isEmpty, let id = s.openClip { let n = s.selectedNotes; s.edit("Delete Notes") { $0.withClip(id) { $0.editNotes { $0.removeAll { n.contains($0.id) } } } }; s.selectedNotes = [] } else { s.deleteClips() }
            return true
        case 123, 124, 125, 126:
            let side = e.keyCode == 123 ? -1 : e.keyCode == 124 ? 1 : 0, up = e.keyCode == 126 ? 1 : e.keyCode == 125 ? -1 : 0
            if tune, up != 0, !s.selectedSung.isEmpty { s.nudgeNotes(up * (e.modifierFlags.contains(.shift) ? 12 : 1)) }
            else if roll, !s.selectedNotes.isEmpty, let id = s.openClip {
                let n = s.selectedNotes, g = max(s.grid, 10), leap = e.modifierFlags.contains(.shift) ? 12 : 1
                s.edit("Move Notes") { $0.withClip(id) { $0.editNotes { a in for i in a.indices where n.contains(a[i].id) { a[i].start = max(0, a[i].start + side * g); a[i].pitch += up * leap } } } }
            } else if side != 0 { s.seek(s.live.tick + side * s.project.bar(at: s.live.tick - (side < 0 ? 1 : 0)).length) }
            else if let i = s.selectedTrack.flatMap(s.project.trackIndex), s.project.tracks.indices.contains(i - up) { s.selectTrack(at: i - up) }
            return true
        default: break
        }
        guard !e.isARepeat else { return false }
        guard let ch, let k = s.options.action(for: String(ch)) ?? (ch == "e" ? .editor : nil) else { return false }
        k.run(s)
        return true
    }
}
