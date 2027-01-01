import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI

/// What people choose in Settings. Saved one choice at a time: one that is missing or can’t be read takes its first value, and the others stay.
struct Options: Codable, Equatable {
    // General
    var workspace = Workspace.standard
    var opensLastSong = true
    var showsWelcome = true
    var newTracks = NewTracks.band
    var newTempo = 120.0, newSignature = [4, 4]
    var newCountIn = 1, newClick = true, newSnap = 240
    // Appearance
    var look = Look()
    var followsPlayhead = true
    // Recording
    var clickLevel = 0.35, clickOnlyWhileRecording = false
    var tidyNotes = 0                    // ticks; 0 keeps the timing as it was played
    var staysWhereItStopped = false
    // Pads and keys
    var padTouch = Touch.normal, keyTouch = Touch.normal
    var repeatRate = RepeatRate.sixteenth.rawValue
    var trimsSamples = true
    // Saving
    var autosaveEvery = 0                // seconds; 0 = as soon as a change is finished
    var keptVersions = 10
    var songsFolder: String?
    // Export
    var exportFormat = AudioEngine.ExportFormat.wav24.rawValue, exportStems = false, showsExport = false
    // Shortcuts, only those that were changed
    var keys: [String: String] = [:]

    enum Workspace: String, Codable, CaseIterable { case standard = "Standard", pro = "Pro" }
    enum NewTracks: String, Codable, CaseIterable { case band = "Drums, piano and audio", pads = "Pads and a synth", none = "No tracks" }

    static func load() -> Options { read(Preferences.store.data(forKey: "options")) }
    static func read(_ d: Data?) -> Options {
        func fields(_ d: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: d) as? [String: Any] }
        func make(_ f: [String: Any]) -> Options? { (try? JSONSerialization.data(withJSONObject: f)).flatMap { try? JSONDecoder().decode(Options.self, from: $0) } }
        guard let d, let saved = fields(d), var all = (try? JSONEncoder().encode(Options())).flatMap(fields) else { return Options() }
        for (k, v) in saved { var with = all; with[k] = v; if make(with) != nil { all = with } }
        var o = make(all) ?? Options()
        o.newTempo = o.newTempo.isFinite ? min(max(o.newTempo, Project.tempoRange.lowerBound), Project.tempoRange.upperBound) : 120
        if !signatures.contains(o.newSignature) { o.newSignature = [4, 4] }
        o.clickLevel = min(max(o.clickLevel, 0), 1); o.newCountIn = min(max(o.newCountIn, 0), 2); o.keptVersions = min(max(o.keptVersions, 0), 50); o.autosaveEvery = min(max(o.autosaveEvery, 0), 600)
        return o
    }
    func save() { Preferences.store.set(try? JSONEncoder().encode(self), forKey: "options") }

    func key(_ s: Shortcut) -> String { keys[s.rawValue] ?? s.initial }
    /// Gives a key to one action. Whatever had it before is left without one.
    mutating func set(_ s: Shortcut, to key: String) {
        for o in Shortcut.allCases where o != s && !key.isEmpty && self.key(o) == key { keys[o.rawValue] = "" }
        keys[s.rawValue] = key == s.initial ? nil : key
    }
    func action(for key: String) -> Shortcut? { key.isEmpty ? nil : Shortcut.allCases.first { self.key($0) == key } }
}

/// Everything a single key can do.
enum Shortcut: String, Codable, CaseIterable {
    case record, cycle, click, mute, solo, quantize, padRepeat, padLaunch, editor, sound, pads, mixer, master, spatial, library, loops, movie
    var title: String {
        switch self {
        case .record: "Record"; case .cycle: "Turn the cycle on or off"; case .click: "Turn the metronome on or off"; case .mute: "Mute the selected track"; case .solo: "Solo the selected track"
        case .quantize: "Move notes to the grid"; case .padRepeat: "Turn note repeat on or off"; case .padLaunch: "Launch clips from the pads, in Pro"; case .editor: "Show the editor"; case .sound: "Show the sound controls"; case .pads: "Show the pads"
        case .mixer: "Show the mixer"; case .master: "Show mastering"; case .spatial: "Show spatial audio"; case .library: "Show the Library"; case .loops: "Show the loops"; case .movie: "Show the movie window"
        }
    }
    var initial: String {
        switch self { case .record: "r"; case .cycle: "c"; case .click: "k"; case .mute: "m"; case .solo: "s"; case .quantize: "q"; case .padRepeat: "n"; case .padLaunch: "h"; case .editor: "p"; case .sound: "b"; case .pads: "g"
        case .mixer: "x"; case .master: "l"; case .spatial: "d"; case .library: "y"; case .loops: "o"; case .movie: "v" }
    }
    static let groups: [(String, [Shortcut])] = [("Playing and recording", [.record, .cycle, .click, .padRepeat, .padLaunch]), ("Tracks and notes", [.mute, .solo, .quantize]), ("Panels", [.editor, .sound, .pads, .mixer, .master, .spatial, .library, .loops, .movie])]
    /// These do the same everywhere and can’t be changed.
    static let fixed: [(String, String)] = [("Play or stop", "Space"), ("Go to the start", "Return"), ("Delete", "Delete"), ("Move by a bar, or choose a track", "Arrow keys"), ("Arrangement or clip grid, in Pro", "Tab")]
    /// A letter, digit or mark that no other key already means something with.
    static func usable(_ s: String) -> String? {
        guard let c = s.lowercased().first, s.count == 1, c.isLetter || c.isNumber || c.isPunctuation || c.isSymbol else { return nil }
        return String(c)
    }
    @MainActor func run(_ s: Studio) {
        func toggle(_ p: BottomPanel) { s.panel = s.panel == p ? nil : p }
        switch self {
        case .record: s.toggleRecord()
        case .cycle: if !s.isRecording { s.edit("Cycle") { $0.cycle.on.toggle() } }
        case .click: s.edit("Metronome") { $0.metronome.toggle() }
        case .mute: if let t = s.selectedTrack { s.edit("Mute") { $0.withChannel(t) { $0.muted.toggle() } } }
        case .solo: if let t = s.selectedTrack { s.edit("Solo") { $0.withChannel(t) { $0.soloed.toggle() } } }
        case .quantize: s.quantize()
        case .padRepeat: s.padRepeat.toggle()
        case .padLaunch: if s.isPro { s.padsLaunch.toggle() }
        case .editor: toggle(.editor); case .sound: toggle(.sound); case .pads: toggle(.pads); case .mixer: toggle(.mixer); case .master: toggle(.master); case .spatial: toggle(.spatial)
        case .library: s.showLibrary.toggle()
        case .loops: let there = s.showLibrary && s.showLoops; s.showLoops = !there; s.showLibrary = true
        case .movie: if s.project.movie != nil { s.showMovie.toggle() }
        }
    }
}

extension Studio {
    /// What a button does, with the key that does the same.
    func hint(_ text: String, _ s: Shortcut) -> String { let k = options.key(s); return k.isEmpty ? text : "\(text) (\(k.uppercased()))" }

    func optionsChanged(from old: Options) {
        guard options != old else { return }
        options.save(); applyOptions()
        if options.look != old.look { lookTurn += 1; objectWillChange.send() }
        if options.repeatRate != old.repeatRate { repeatRate = RepeatRate(rawValue: options.repeatRate) ?? .sixteenth }
        if !isPro { showGrid = false; padsLaunch = false; if isLaunched { backToArrangement() } }
        if options.newSnap != old.newSnap { snap = options.newSnap }
        flush()
    }
    func applyOptions() {
        Theme.use(options.look); if isLive { NSApplication.shared.appearance = Theme.appearance }
        midi.touch(pads: options.padTouch, keys: options.keyTouch)
        engine.clickLevel = Float(options.clickLevel)
    }

    // MARK: Earlier versions

    /// Goes back to how the song was when it was saved then. It can be undone.
    func goBack(to v: ProjectFile.Version) {
        guard !isRecording else { return }
        do { let p = try file.load(v); edit("Go Back to Earlier Version") { $0 = p }; flush(); notice = Notice(text: "This is the song as it was saved \(v.date.formatted(date: .abbreviated, time: .shortened)). Undo brings back what you had.") }
        catch { notice = Notice(text: error.localizedDescription, isError: true) }
    }
}
