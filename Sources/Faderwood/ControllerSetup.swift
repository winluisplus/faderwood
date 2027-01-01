import AppKit
import FaderwoodAudio
import FaderwoodCore
import SwiftUI
import UniformTypeIdentifiers

extension Gear: Identifiable { public var id: String { key } }

extension Studio {
    /// The model it was set up as, or the one its name says.
    func model(of g: Gear) -> ControllerModel {
        if let id = preferences.controllerModels?[g.key], let m = ControllerModel.with(id: id) { return m }
        return ControllerModel.find(name: g.name, model: g.model, manufacturer: g.manufacturer) ?? .other(brand: ControllerModel.brand(name: g.name, manufacturer: g.manufacturer) ?? (g.manufacturer.isEmpty ? nil : g.manufacturer), name: g.name)
    }
    func plugged(_ now: [Gear]) {
        let new = now.filter { !gear.contains($0) && $0.isPhysical && preferences.controllerModels?[$0.key] == nil }; gear = now
        guard let g = new.first(where: { model(of: $0).isKnown }) ?? new.first else { return }
        let m = model(of: g)
        if m.isKnown, showTour || showWelcome { waiting = g; return }
        // A sound card with MIDI sockets isn’t worth a window, and nothing should cover a take.
        if m.isKnown, !isPlaying, !isRecording, settingUp == nil, !showExport { settingUp = g }
        else { remember(g, as: m); notice = Notice(text: "\(g.name) is connected and ready to play.", action: "Set Up") { [weak self] in self?.settingUp = g } }
    }
    func remember(_ g: Gear, as m: ControllerModel) { var all = preferences.controllerModels ?? [:]; guard all[g.key] != m.id else { return }; all[g.key] = m.id; preferences.controllerModels = all }

    private func photoFile(_ g: Gear) -> URL { root.appendingPathComponent("Controllers/" + g.key.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()).appendingPathExtension("photo") }
    func photo(of g: Gear) -> NSImage? { NSImage(contentsOf: photoFile(g)) }
    /// Keeps a copy on this Mac only.
    func setPhoto(_ from: URL?, of g: Gear) throws {
        let to = photoFile(g); if let from, NSImage(contentsOf: from) == nil { throw CocoaError(.fileReadCorruptFile) }
        try? FileManager.default.removeItem(at: to); guard let from else { return }
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try FileManager.default.copyItem(at: from, to: to)
    }
}

/// Goes through a controller’s keys, pads, knobs and faders with whoever is holding it.
@MainActor final class ControllerSetup: ObservableObject {
    enum Step: Equatable { case hello, keys, bend, pads, knobs, faders, buttons, done }
    typealias Spot = ControllerDrawing.Spot
    let studio: Studio, gear: Gear
    @Published private(set) var model: ControllerModel
    @Published private(set) var layout: ControllerLayout
    @Published private(set) var step = Step.hello
    @Published private(set) var found: [Step: [ControlID]] = [:]
    @Published private(set) var lit: Set<Spot> = []
    @Published private(set) var values: [ControlID: Int] = [:]
    @Published private(set) var played: Set<Int> = []      // different notes heard in this step
    @Published private(set) var bent: Double?
    @Published private(set) var wheel: Double?            // where the joystick or wheels are: -1...1 and 0...1
    @Published private(set) var touched = false            // somebody is playing, so the drawing stops playing itself
    private var seen: [ControlID: Set<Int>] = [:], byHand = false

    init(_ s: Studio, _ g: Gear) { studio = s; gear = g; let m = s.model(of: g); model = m; layout = m.layout; recall() }
    func open() { studio.midi.onMessage = { [weak self] in self?.receive($0) }; studio.onKnobHeard = { _ in } }       // turning a knob here changes nothing in the song
    func close() { studio.midi.onMessage = nil; studio.onKnobHeard = nil; studio.remember(gear, as: model) }

    var steps: [Step] {
        var s = [Step.hello]
        if model.keys > 0 { s.append(.keys) }; if layout.bender != nil { s.append(.bend) }; if layout.count(.pad) > 0 { s.append(.pads) }
        if !model.knobTargets.isEmpty { s.append(.knobs) }; if !model.faderTargets.isEmpty { s.append(.faders) }
        if !Self.buttons(model).isEmpty { s.append(.buttons) }
        return s + [.done]
    }
    /// Only what a maker’s own guide says.
    static func buttons(_ m: ControllerModel) -> [(String, String)] {
        guard m.id == "akaimpkmini3" else { return [] }
        return [("OCTAVE", "Lower or higher keys. Press both to go back."), ("BANK A/B", "Pads 1 to 8, or 9 to 16."), ("PROG CHANGE", "Pads choose tracks instead of playing drums."),
                ("NOTE REPEAT", "Repeats the pad you hold."), ("ARP", "Plays held keys one after another."), ("TAP TEMPO", "Speed of those two. It doesn’t change your song."), ("FULL LEVEL", "Every pad hit at full strength.")]
    }
    func targets(_ s: Step) -> [ControlTarget] { s == .knobs ? model.knobTargets : s == .faders ? model.faderTargets : [] }
    func choose(_ m: ControllerModel) { model = m; layout = m.layout; step = .hello; found = [:]; fresh(); recall(); studio.remember(gear, as: m) }
    /// Knobs that were set up before are still set up. Those of another controller don’t count.
    private func recall() {
        let all = studio.preferences.controls, own = studio.preferences.controllerControls?[gear.key]
        // Before 0.8 nobody wrote down whose knobs they were: they belong to the first controller seen since.
        guard own != nil || (studio.preferences.controllerControls ?? [:]).isEmpty && (studio.preferences.controllerModels ?? [:]).keys.allSatisfy({ $0 == gear.key }) else { return }
        let by = Dictionary(all.filter { own?.contains($0.key) ?? true }.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        for s in [Step.knobs, .faders] { let c = targets(s).compactMap { by[$0] }; if !c.isEmpty, c.count == targets(s).count { found[s] = c; if own == nil { studio.preferences.controllerControls = [gear.key: (studio.preferences.controllerControls?[gear.key] ?? []) + c] } } }
    }
    func move(_ by: Int) {
        guard let i = steps.firstIndex(of: step), steps.indices.contains(i + by) else { return }
        if by > 0 { keep(step) }
        step = steps[i + by]; fresh()
        studio.onKnobHeard = step == .done ? nil : { _ in }
    }
    private func fresh() { lit = []; seen = [:]; played = []; byHand = false; bent = nil; wheel = nil; touched = false }
    func startOver() { found[step] = []; seen = [:]; byHand = true; touched = false }
    var isComplete: Bool { (found[step] ?? []).count >= targets(step).count }
    var asked: Spot? { guard let k = kind, !isComplete else { return nil }; return Spot(kind: k, index: (found[step] ?? []).count) }
    var ready: Set<Spot> { guard let k = kind else { return [] }; return Set((found[step] ?? []).indices.map { Spot(kind: k, index: $0) }) }
    private var kind: ControllerLayout.Kind? { step == .knobs ? .knob : step == .faders ? .fader : nil }
    var focus: Set<ControllerLayout.Kind> { switch step { case .hello, .done: []; case .keys: [.whiteKey, .blackKey]; case .bend: layout.bender.map { [$0] } ?? []; case .pads: [.pad]; case .knobs: [.knob]; case .faders: [.fader]; case .buttons: [.button, .screen] } }
    var turned: [Spot: Double] {
        var out: [Spot: Double] = [:]
        for (s, k) in [(Step.knobs, ControllerLayout.Kind.knob), (.faders, .fader)] { for (i, c) in (found[s] ?? []).enumerated() { if let v = values[c] { out[Spot(kind: k, index: i)] = Double(v) / 127 } } }
        if step == .bend { place(&out, bent, wheel) }
        return out
    }
    private func place(_ out: inout [Spot: Double], _ bend: Double?, _ wheel: Double?) {
        guard let k = layout.bender else { return }
        if let bend { out[Spot(kind: k, index: 0)] = 0.5 + bend / 2 }; if let wheel { out[Spot(kind: k, index: 1)] = k == .stick ? 0.5 + wheel / 2 : wheel }
    }

    typealias Show = (lit: Set<Spot>, turned: [Spot: Double])
    /// How the drawing plays itself until somebody touches the controller. The same moment always looks the same.
    func demo(at t: Double) -> Show {
        let t = t - 0.7; guard t > 0, !touched else { return ([], [:]) }
        let beat = Int(t / 0.3)
        switch step {
        case .hello:                                        // a light runs across it
            let u = t.truncatingRemainder(dividingBy: 4) / 1.5, w = layout.size.width; guard u < 1.1 else { return ([], [:]) }
            return (Set(layout.parts.filter { [.whiteKey, .blackKey, .pad].contains($0.kind) && abs($0.frame.midX - u * w) < w * 0.05 }.map { Spot(kind: $0.kind, index: $0.index) }), [:])
        case .keys:
            let c = (12 - model.lowest % 12) % 12, base = c + max(0, (model.keys - c - 13) / 24) * 12, i = base + [0, 4, 7, 12, 7, 4, 5, 9, 12, 9, 5, 7][beat % 12]
            guard i < model.keys else { return ([], [:]) }
            return ([Spot(kind: [1, 3, 6, 8, 10].contains((model.lowest + i) % 12) ? .blackKey : .whiteKey, index: i)], [:])
        case .pads:
            let hits = [[36, 42], [42], [38, 42], [42], [36, 42], [36], [38, 42], [46]][beat % 8]
            return (Set(hits.compactMap { model.pad(for: $0) }.map { Spot(kind: .pad, index: $0) }), [:])
        case .knobs, .faders:
            guard let a = asked else { return ([], [:]) }; let rest = a.kind == .knob ? 0.5 : 0.3
            return ([], [a: rest + sin(t * 2.6) * 0.28])
        case .bend:
            var out: [Spot: Double] = [:]; let u = t.truncatingRemainder(dividingBy: 4); place(&out, u < 2 ? sin(u * .pi) : 0, u < 2 ? 0 : sin((u - 2) / 2 * .pi)); return ([], out)
        case .buttons, .done: return ([], [:])
        }
    }
    private func keep(_ s: Step) {
        let t = targets(s), ids = found[s] ?? []; guard !ids.isEmpty else { return }
        var known = studio.preferences.controllerControls ?? [:]; let others = Set(known.filter { $0.key != gear.key }.values.joined())
        var c = studio.preferences.controls.filter { !ids.contains($0.key) && (!t.contains($0.value) || others.contains($0.key)) }
        known[gear.key] = (known[gear.key] ?? []).filter { c[$0] != nil } + ids
        for (id, t) in zip(ids, t) { c[id] = t }
        if c != studio.preferences.controls { studio.preferences.controls = c }; if known != studio.preferences.controllerControls { studio.preferences.controllerControls = known }; studio.preferences.knobsAreSetUp = true
    }

    func receive(_ m: MidiMessage) {
        if !touched { switch m { case .noteOn, .control, .bend: touched = true; default: break } }
        switch m {
        case .noteOn(let c, let p, _): if let s = spot(c, p) { lit.insert(s) }; played.insert(p)
        case .noteOff(let c, let p): if let s = spot(c, p) { lit.remove(s) }
        case .control(let c, let n, let v): control(ControlID(channel: c, number: n), v)
        case .bend(_, let l, let h): let v = (h << 7 | l) - 8192; bent = abs(v) < 80 ? 0 : v < 0 ? Double(v) / 8192 : Double(v) / 8191
        default: break
        }
    }
    private func spot(_ c: Int, _ p: Int) -> Spot? {
        if c == 9 || model.keys == 0 { return model.pad(for: p).map { Spot(kind: .pad, index: $0) } }
        guard let i = model.key(for: p) else { return nil }
        return Spot(kind: [1, 3, 6, 8, 10].contains((model.lowest + i) % 12) ? .blackKey : .whiteKey, index: i)
    }
    private func control(_ id: ControlID, _ v: Int) {
        values[id] = v; if id.number == 1 { wheel = Double(v) / 127 }
        for (s, k) in [(Step.knobs, ControllerLayout.Kind.knob), (.faders, .fader)] { if let i = found[s]?.firstIndex(of: id) { lit = [Spot(kind: k, index: i)] } }
        guard let k = kind, !isComplete, !(found[step] ?? []).contains(id) else { return }
        let factory = step == .knobs ? model.factoryKnobs : model.factoryFaders
        // The joystick and the pedal are not knobs, unless the maker says so. Buttons only ever send two values.
        guard factory.contains(id.number) || id.number != 1 && id.number != 64 else { return }
        seen[id, default: []].insert(v); guard seen[id]!.count >= 3 else { return }
        if (found[step] ?? []).isEmpty, !byHand, factory.count >= targets(step).count, factory.first == id.number { found[step] = factory.prefix(targets(step).count).map { ControlID(channel: id.channel, number: $0) } }
        else {
            // A fader set up as a fader stays one; anything already taken by the other group is ignored.
            guard !(found[step == .knobs ? .faders : .knobs] ?? []).contains(id) || step == .knobs else { return }
            found[step, default: []].append(id)
        }
        lit = [Spot(kind: k, index: found[step]!.firstIndex(of: id) ?? 0)]
    }
}

struct ControllerSheet: View {
    @StateObject private var setup: ControllerSetup
    @ObservedObject private var studio: Studio
    @State private var photo: NSImage?
    @State private var problem: String?
    @State private var since = Date()
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still
    init(_ s: Studio, _ g: Gear) { _setup = StateObject(wrappedValue: ControllerSetup(s, g)); studio = s; _photo = State(initialValue: s.photo(of: g)) }
    init(_ s: Studio, _ setup: ControllerSetup) { _setup = StateObject(wrappedValue: setup); studio = s; _photo = State(initialValue: s.photo(of: setup.gear)) }

    var body: some View {
        HStack(spacing: 0) {
            stage.frame(width: 540)
            VStack(alignment: .leading, spacing: 0) {
                Text(setup.model.brand).font(.system(size: 17, weight: .thin)).foregroundStyle(Theme.text.ui)
                Text(setup.model.name).font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.text.ui).lineLimit(2).minimumScaleFactor(0.6).padding(.bottom, Theme.pad)
                    .accessibilityAddTraits(.isHeader)
                words.id(setup.step).transition(.opacity)
                Spacer(minLength: Theme.pad)
                if !studio.gear.contains(setup.gear) { Label("It’s unplugged. Connect it to carry on.", systemImage: "exclamationmark.triangle.fill").font(Theme.body).foregroundStyle(Theme.warning.ui).padding(.bottom, Theme.gap) }
                if let problem { Text(problem).font(Theme.caption).foregroundStyle(Theme.warning.ui).padding(.bottom, Theme.gap) }
                buttons
            }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 900, height: 500).background(Theme.panel.ui)
        .onAppear { setup.open(); since = Date(); withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { here = true } }.onChange(of: setup.step) { _ in since = Date() }.onDisappear { setup.close() }
    }

    private var stage: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.36), Color(white: 0.2)], startPoint: .top, endPoint: .bottom)
            if setup.step == .hello, let photo { Image(nsImage: photo).resizable().scaledToFit().padding(20).accessibilityLabel("Your photo of the \(setup.model.name)") }
            else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still || setup.touched)) { now in
                    let d: ControllerSetup.Show = still ? ([], [:]) : setup.demo(at: now.date.timeIntervalSince(since))
                    ControllerDrawing(setup.model, layout: setup.layout, lit: setup.lit.union(d.lit), ready: setup.ready, asked: setup.asked, turned: setup.turned.merging(d.turned) { real, _ in real }, focus: setup.focus)
                        .animation(still ? nil : .spring(response: 0.7, dampingFraction: 0.86), value: setup.step)
                }
                    .scaleEffect(here || still ? 1 : 0.9).opacity(here || still ? 1 : 0)
                    .accessibilityElement().accessibilityLabel("Drawing of the \(setup.model.title)")
            }
        }.clipped()
    }

    @ViewBuilder private var words: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            switch setup.step {
            case .hello:
                Text(setup.model.isKnown ? "Connected. Let’s get to know it." : "Connected. This model isn’t in Faderwood’s list, so the drawing is only an example. Everything can still be set up.").font(.system(size: 14))
                Text(contents).foregroundStyle(Theme.secondary.ui)
                if setup.model.isKnown, !setup.model.tested { Text("Nobody has tried this model with Faderwood yet. Each step lets you check that it works.").font(Theme.caption).foregroundStyle(Theme.secondary.ui) }
                menu.padding(.top, Theme.small)
            case .keys:
                title("Play a few keys", done: setup.played.count >= 3)
                Text("They light up here and play the selected track.")
                scene(.roll, "What you record becomes notes you can move, fix and print.")
            case .bend:
                let k = setup.layout.bender
                title(k == .stick ? "Move the joystick" : k == .wheel ? "Try the wheels" : "Try the touch strips", done: setup.bent != nil || setup.wheel != nil)
                Text(k == .stick ? "Left and right bend your notes. Up adds vibrato to synth sounds." : "One bends your notes. The other adds vibrato to synth sounds.")
                scene(.bend, "Hold a key while you move it. A recording keeps the notes, not the bends.")
                if setup.bent != nil || setup.wheel != nil { Text("Bend \(Int(((setup.bent ?? 0) * 100).rounded())) %   Vibrato \(Int(((setup.wheel ?? 0) * 100).rounded())) %").monospacedDigit() }
                else { Text("If nothing moves here, it may be set to something else in its maker’s own app.").font(Theme.caption).foregroundStyle(Theme.secondary.ui) }
            case .pads:
                title("Hit the pads", done: setup.played.count >= 2)
                Text("They play your drum track. In the Pads panel they play and record your own samples.")
                if setup.model.padOrder == nil { Text("You’ll hear them, but they don’t light up here: this model’s pad order isn’t known yet.").font(Theme.caption).foregroundStyle(Theme.secondary.ui) }
                scene(.steps, "Record a beat, then change it step by step.")
            case .knobs, .faders: assign(setup.step == .knobs ? "knob" : "fader")
            case .buttons:
                title("What the buttons do", done: false)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(ControllerSetup.buttons(setup.model), id: \.0) { b, does in
                        HStack(alignment: .firstTextBaseline, spacing: 10) { Text(b).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.secondary.ui).frame(width: 84, alignment: .leading); Text(does).font(Theme.body) }.accessibilityElement(children: .combine)
                    }
                }
                Text("If the pads go quiet, check that CC and PROG CHANGE aren’t lit.").font(Theme.caption).foregroundStyle(Theme.secondary.ui).padding(.top, Theme.small)
            case .done:
                title("Ready to play", done: true)
                Text(summary)
                Text("To move something else with a knob, right-click it anywhere in Faderwood and choose Learn.").foregroundStyle(Theme.secondary.ui)
            }
        }.font(.system(size: 13)).foregroundStyle(Theme.text.ui).fixedSize(horizontal: false, vertical: true)
    }
    private func title(_ s: String, done: Bool) -> some View {
        HStack(spacing: 6) { Text(s).font(.system(size: 17, weight: .semibold)); if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.play.ui).accessibilityLabel("Done") } }
    }
    private func scene(_ k: TourScene.Kind, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 6) { TourScene(kind: k).frame(height: 96); Text(words).foregroundStyle(Theme.secondary.ui) }.padding(.top, Theme.small)
    }
    @ViewBuilder private func assign(_ what: String) -> some View {
        let t = setup.targets(setup.step), n = (setup.found[setup.step] ?? []).count
        title(setup.isComplete ? (n == 1 ? "Your \(what) is ready" : "All \(n) \(what)s are ready") : t.count == 1 ? "Move the \(what)" : "\(what == "knob" ? "Turn knob" : "Move fader") \(n + 1)", done: setup.isComplete)
        Text(setup.isComplete ? "Move any of them to see it here." : "It’s the one with the blue ring.").foregroundStyle(Theme.secondary.ui)
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: t.count > 9 ? 2 : 1), alignment: .leading, spacing: 5) {
                ForEach(t.indices, id: \.self) { i in
                    HStack(spacing: 7) {
                        Image(systemName: i < n ? "checkmark.circle.fill" : i == n ? "circle.circle" : "circle").foregroundStyle((i < n ? Theme.play : i == n ? Theme.accent : Theme.faint).ui)
                        Text(studio.name(t[i]).replacingOccurrences(of: " of the selected track", with: "")).foregroundStyle((i <= n ? Theme.text : Theme.secondary).ui).lineLimit(1)
                    }.font(Theme.body).accessibilityElement(children: .combine).accessibilityLabel("\(what) \(i + 1), \(studio.name(t[i])), \(i < n ? "ready" : "waiting")")
                }
            }
        }.frame(height: min(CGFloat(t.count > 9 ? (t.count + 1) / 2 : t.count) * 21, 172))
        if n > 0 { Button(n == t.count ? "Set Them One by One" : "Start Over") { setup.startOver() }.controlSize(.small) }
    }
    private var contents: String {
        guard setup.model.isKnown else { return "It takes about a minute." }
        let l = setup.layout, k = setup.model.keys
        let parts = [k > 0 ? "\(k) keys" : nil] + [(ControllerLayout.Kind.pad, "pad"), (.knob, "knob"), (.fader, "fader")].map { k, n in let c = l.count(k); return c == 0 ? nil : "\(c) \(n)\(c == 1 ? "" : "s")" }
        return ListFormatter.localizedString(byJoining: parts.compactMap { $0 }) + ". It takes about a minute."
    }
    private var summary: String {
        let k = (setup.found[.knobs] ?? []).count, f = (setup.found[.faders] ?? []).count
        var s = setup.model.keys > 0 ? "The keys play the selected track." : ""
        if setup.layout.count(.pad) > 0 { s += " The pads play drums." }
        if k > 0 { s += setup.model.isMixer ? " Each knob belongs to a track." : " The knobs follow the track you select." }
        if f > 0 { s += f == 1 ? " The fader sets the overall volume." : " The faders set the volume of your tracks." }
        return s.trimmingCharacters(in: .whitespaces)
    }
    private var menu: some View {
        Menu("Change Model or Picture") {
            ForEach(ControllerModel.brands, id: \.self) { b in Menu(b) { ForEach(ControllerModel.all.filter { $0.brand == b }) { m in Button(m.name) { setup.choose(m) } } } }
            Button("Not in This List") { setup.choose(.other(brand: setup.gear.manufacturer.isEmpty ? nil : setup.gear.manufacturer, name: setup.gear.name)) }
            Divider(); Button("Use My Own Photo…", action: pickPhoto); if photo != nil { Button("Use the Drawing") { try? studio.setPhoto(nil, of: setup.gear); photo = nil } }
        }.menuStyle(.borderlessButton).fixedSize().font(Theme.body)
    }
    private func pickPhoto() {
        let o = NSOpenPanel(); o.allowedContentTypes = [.image]; o.message = "Choose a photo of your controller. It stays on this Mac."
        guard o.runModal() == .OK, let u = o.url else { return }
        do { try studio.setPhoto(u, of: setup.gear); photo = studio.photo(of: setup.gear); problem = nil } catch { problem = "That picture couldn’t be used. Try another one." }
    }
    private var buttons: some View {
        HStack(spacing: Theme.gap) {
            HStack(spacing: 5) { ForEach(setup.steps.indices, id: \.self) { i in Circle().fill((setup.steps[i] == setup.step ? Theme.text : Theme.control).ui).frame(width: 6, height: 6) } }
                .accessibilityElement().accessibilityLabel("Step \((setup.steps.firstIndex(of: setup.step) ?? 0) + 1) of \(setup.steps.count)")
            Spacer()
            if setup.step == .hello { Button("Later") { studio.settingUp = nil }.keyboardShortcut(.cancelAction) }
            else { Button("Back") { setup.move(-1) } }
            if setup.step == .done { Button("Start Playing") { studio.settingUp = nil }.keyboardShortcut(.defaultAction) }
            else { Button(!setup.targets(setup.step).isEmpty && (setup.found[setup.step] ?? []).isEmpty ? "Skip" : "Next") { setup.move(1) }.keyboardShortcut(.defaultAction) }
        }.controlSize(.large)
    }
}
