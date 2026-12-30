import Combine
import FaderwoodAudio
import FaderwoodCore
import FaderwoodDSP
import SwiftUI

extension Studio {
    static let spatialTarget = -18.0, spatialCeiling = -1.0          // what Apple Music asks of Atmos masters

    func isPlaced(_ t: Track) -> Bool { project.spatial && t.place != nil }
    /// A placed sound moves from side to side with its pan controls, on screen and on a controller.
    func meant(_ id: UUID, _ a: AutomationTarget) -> AutomationTarget { a == .pan && project.channel(id).map(isPlaced) == true ? .placeX : a }

    /// Moves a sound in the room. Values are 0...1. When it has a recorded movement, or one is being recorded, the move is written at the playhead.
    func place(_ id: UUID, _ to: [AutomationTarget: Double]) {
        guard let t = project.channel(id), t.place != nil else { return }
        let writing = recordingMoves || AutomationTarget.room.contains { t.automation[$0.rawValue] != nil }
        edit("Move Sound", key: "place\(id)") { p in
            for (a, v) in to {
                p.withChannel(id) { $0.set(a, v) }
                if isRecording { recordedAutomation["\(id)\(a.rawValue)", default: (id, a, [])].2.append(AutomationPoint(tick: max(0, live.tick), value: v)); continue }
                guard writing else { continue }
                let point = AutomationPoint(tick: live.tick, value: v), key = "\(id)\(a.rawValue)"
                // Dragging while the song plays replaces what was there from where the drag began.
                if let last = drawnMoves[key]?.last, last.tick <= point.tick, isPlaying { drawnMoves[key]!.append(point) } else { drawnMoves[key] = [point] }
                p.writeAutomation(id, a, recorded: drawnMoves[key]!)
            }
        }
    }
    func endMove() { drawnMoves = [:]; endEdit() }
    func setPlaced(_ id: UUID, _ on: Bool) { edit(on ? "Place in Room" : "Remove from Room") { $0.withChannel(id) { $0.setPlaced(on) } }; selectedTrack = id }
    func clearMoves(_ id: UUID) { edit("Clear Movement") { p in for a in AutomationTarget.room { p.setAutomation(id, a) { $0 = [] } } } }
    /// Over the cycle range when it is on, else the whole song.
    func circle(_ id: UUID, bars: Int) {
        let from = project.cycle.on ? project.cycle.start : 0, to = project.cycle.on ? project.cycle.end : max(project.contentEnd, project.ticksPerBar * bars)
        edit("Circle") { $0.circle(id, from: from, to: to, turn: $0.bar(at: from).length * bars) }
    }

    /// Plays the whole song silently and sets the master fader so that the spatial mix comes out at the level Apple Music asks for.
    func matchSpatial() {
        guard mastering == nil, exportProgress == nil else { return }
        guard project.master.automation["volume"] == nil else { notice = Notice(text: "The master’s volume follows its automation. Clear that first, so the fader can set the loudness."); return }
        if isRecording { stopRecording() }; cancelSampling(); if isPlaying { stop() }
        let p = project; loudness = LoudnessMeter(); masteringProgress = 0
        mastering = Task {
            do {
                let m = try await engine.measureSpatial(p, from: 0, to: p.contentEnd) { f in Task { @MainActor in if self.mastering != nil { self.masteringProgress = f } } }
                guard let now = m.integrated else { throw AudioError.export("There’s no sound to measure yet.") }
                let peak = m.truePeak ?? -.infinity, wanted = Self.spatialTarget - now, room = Self.spatialCeiling - peak, gain = min(wanted, room)
                let volume = min(pow(pow(10, (Track.decibels(p.master.volume) + gain) / 20) / 2, 1 / 3.0), 1), moved = Track.decibels(volume) - Track.decibels(p.master.volume)
                edit("Match Loudness") { $0.master.volume = volume }
                notice = Notice(text: "The spatial mix now measures \(lufsText(now + moved)) LUFS, with peaks at \(String(format: "%.1f", peak + moved)) dB." + (moved < wanted - 0.1 ? " Its peaks keep it from going louder; a compressor on the loudest tracks would help." : ""))
            } catch is CancellationError {} catch { notice = Notice(text: "The loudness couldn’t be measured. \(error.localizedDescription)", isError: true) }
            mastering = nil; flush()
        }
    }
    func listen(onSpeakers on: Bool) { preferences.spatialSpeakers = on; engine.listen(onSpeakers: on) }
}

struct SpatialPanel: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Spatial") {
                Toggle("Spatial mix", isOn: Binding(get: { studio.project.spatial }, set: { on in studio.edit("Spatial Mix") { $0.spatial = on } })).toggleStyle(.switch).disabled(studio.isRecording || studio.mastering != nil).help("Hear the song in three dimensions. The stereo mix stays as it is.")
                if studio.project.spatial { tools } else { Spacer(minLength: 0) }
            }
            if studio.project.spatial { HStack(spacing: 0) { SoundList().frame(width: 224); Theme.line.ui.frame(width: 1); Room().padding(Theme.pad); Theme.line.ui.frame(width: 1); PlaceControls().frame(width: 292) } }
            else { EmptyState(icon: "move.3d", title: "Mix in three dimensions", detail: "Put sounds beside, behind and above the listener, hear them on headphones, and export surround or an Atmos master. Your stereo mix stays as it is.", action: ("Turn On Spatial Mix", { studio.edit("Spatial Mix") { $0.spatial = true } })) }
        }.controlSize(.small).font(Theme.body)
    }
    @ViewBuilder private var tools: some View {
        Picker("Listen on", selection: Binding(get: { studio.engine.spatialSpeakers }, set: { studio.stopForDevices(); studio.listen(onSpeakers: $0) })) { Text("Headphones").tag(false); Text("Speakers").tag(true) }.frame(width: 168).disabled(studio.isRecording)
            .help("Headphones use the 3D sound of macOS. Speakers use every channel of a surround output, or both of a stereo one.")
        if studio.engine.spatialSpeakers { Text(studio.engine.surround.map { [OV_SPATIAL_5_1.rawValue: "5.1", OV_SPATIAL_7_1.rawValue: "7.1"][$0.rawValue] ?? "7.1.4" } ?? "Stereo").foregroundStyle(Theme.secondary.ui) }
        Spacer()
        if studio.mastering != nil {
            ProgressView(value: studio.masteringProgress).frame(width: 90).accessibilityLabel("Measuring the song"); Button("Cancel") { studio.mastering?.cancel() }
        } else {
            Text("\(lufsText(studio.loudness.integrated)) LUFS").monospacedDigit().foregroundStyle(((studio.loudness.integrated ?? -99) > Studio.spatialTarget + 0.05 ? Theme.warning : Theme.secondary).ui).fixedSize().help("Loudness of what has played since the start. Apple Music asks for \(Int(Studio.spatialTarget)) or lower.")
            Button("Match −18 LUFS") { studio.matchSpatial() }.fixedSize().disabled(studio.project.contentEnd == 0 || studio.isRecording || studio.exportProgress != nil).help("Measure the whole song and set the master fader to the level Apple Music asks for")
        }
        Button("Export…") { studio.showExport = true }.fixedSize().disabled(studio.mastering != nil || studio.isRecording)
    }
}

private struct SoundList: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(studio.project.tracks + studio.project.buses) { t in
                    HStack(spacing: Theme.gap) {
                        Circle().fill((t.kind == .bus ? Theme.secondary : Theme.track(t.color)).ui).frame(width: 8, height: 8)
                        Text(t.name).lineLimit(1).foregroundStyle(Theme.text.ui)
                        Spacer(minLength: 0)
                        Toggle("3D", isOn: Binding(get: { t.place != nil }, set: { studio.setPlaced(t.id, $0) })).toggleStyle(.checkbox).foregroundStyle(Theme.secondary.ui).accessibilityLabel("Place \(t.name) in the room").help(t.place == nil ? "Give this sound a place in the room. Without one it plays in stereo at the front." : "Put this sound back in stereo at the front")
                    }.padding(.horizontal, Theme.pad).frame(height: 26).background((studio.selectedTrack == t.id ? Theme.raised : Theme.window).ui).contentShape(Rectangle()).onTapGesture { studio.selectedTrack = t.id }
                }
            }
        }
    }
}

private struct PlaceControls: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.pad) {
            if let t = studio.track, t.kind != .master {
                Text(t.name).font(Theme.strong).foregroundStyle(Theme.text.ui).lineLimit(1)
                if t.place != nil { Places(live: studio.live, track: t) } else { Text("This sound plays in stereo at the front. Turn on 3D beside its name to move it around the room.").foregroundStyle(Theme.secondary.ui).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: Theme.pad) {
                    if t.kind != .bus {
                        Knob(label: "Bass speaker", value: t.low ?? 0, text: "\(Int((t.low ?? 0) * 100))%", initial: 0) { v in studio.edit("Bass Speaker", key: "low\(t.id)") { $0.withChannel(t.id) { $0.low = v > 0.001 ? v : nil } } }.frame(width: 84)
                    }
                    if t.place != nil {
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            Toggle("Record movement", isOn: $studio.recordingMoves).toggleStyle(.checkbox).help("Moves are written at the playhead. Play the song and drag the sound, or stop at several places and move it at each one.")
                            HStack(spacing: Theme.gap) {
                                Menu("Circle") { ForEach([1, 2, 4, 8], id: \.self) { n in Button(n == 1 ? "Once Every Bar" : "Once Every \(n) Bars") { studio.circle(t.id, bars: n) } } }.fixedSize().help("Send the sound around the listener, over the cycle range or the whole song")
                                Button("Clear") { studio.clearMoves(t.id) }.disabled(!AutomationTarget.room.contains { t.automation[$0.rawValue] != nil }).help("Remove this sound’s movement")
                            }
                        }
                    }
                }
            } else { Text("Choose a sound in the list to place it.").foregroundStyle(Theme.secondary.ui) }
        }.padding(Theme.pad).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).disabled(studio.mastering != nil)
    }
}
/// Follows a moving sound while the song plays.
private struct Places: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var live: Live
    let track: Track
    var body: some View {
        let p = track.place(at: Double(live.tick)) ?? Place()
        VStack(alignment: .leading, spacing: Theme.gap) {
            Text(p.text.prefix(1).uppercased() + p.text.dropFirst()).foregroundStyle(Theme.secondary.ui).lineLimit(1)
            HStack(alignment: .top, spacing: 0) {
                knob("Left/right", .placeX, (p.x + 1) / 2, panText(p.x), 0.5, true)
                knob("Front/back", .placeY, (p.y + 1) / 2, abs(p.y) < 0.01 ? "Middle" : "\(p.y > 0 ? "F" : "B")\(Int((abs(p.y) * 100).rounded()))", 1, true)
                knob("Height", .placeZ, p.z, "\(Int((p.z * 100).rounded()))%", 0, false)
                Knob(label: "Spread", value: p.spread, text: p.spread < 0.001 ? "Point" : "\(Int((p.spread * 100).rounded()))%", initial: 0.5) { v in studio.edit("Spread", key: "spread\(track.id)") { $0.withChannel(track.id) { $0.place?.spread = v } } }.frame(maxWidth: .infinity)
            }
        }
    }
    private func knob(_ n: String, _ a: AutomationTarget, _ v: Double, _ text: String, _ start: Double, _ both: Bool) -> some View {
        Knob(label: n, value: v, text: text, initial: start, bipolar: both, target: .track(track.id, a)) { studio.place(track.id, [a: $0]) }.frame(maxWidth: .infinity)
    }
}

private struct Room: NSViewRepresentable {
    @EnvironmentObject var studio: Studio
    func makeNSView(context: Context) -> RoomView { RoomView(studio) }
    func updateNSView(_ v: RoomView, context: Context) { v.needsDisplay = true }
}

/// The room seen from above, with the front at the top. Drag a sound to move it.
final class RoomView: NSView {
    private let studio: Studio
    private var links: [AnyCancellable] = [], held: UUID?, grip = CGPoint.zero
    init(_ s: Studio) {
        studio = s; super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Room seen from above. The knobs beside it move the chosen sound.")
        links = [s.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.needsDisplay = true } }, s.live.$tick.removeDuplicates().sink { [weak self] _ in DispatchQueue.main.async { self?.needsDisplay = true } }]
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    var area: NSRect { let s = max(min(bounds.width, bounds.height) - 36, 40), w = min(bounds.width - 60, s * 1.7); return NSRect(x: bounds.midX - w / 2, y: bounds.midY - s / 2, width: w, height: s) }
    func spot(_ x: Double, _ y: Double) -> CGPoint { let a = area; return CGPoint(x: a.minX + (x + 1) / 2 * a.width, y: a.minY + (1 - y) / 2 * a.height) }
    private var sounds: [(track: Track, at: Place)] { (studio.project.tracks + studio.project.buses).compactMap { t in t.place(at: Double(studio.live.tick)).map { (t, $0) } } }

    override func draw(_ dirty: NSRect) {
        let a = area, room = NSBezierPath(roundedRect: a.insetBy(dx: -14, dy: -14), xRadius: 8, yRadius: 8)
        Theme.well.setFill(); room.fill()
        for k in 1..<4 { let f = CGFloat(k) / 4; (k == 2 ? Theme.barLine : Theme.hairline).setFill(); NSRect(x: a.minX + a.width * f, y: a.minY, width: 1, height: a.height).fill(); NSRect(x: a.minX, y: a.minY + a.height * f, width: a.width, height: 1).fill() }
        for (x, y) in [(-1.0, 1.0), (0, 1), (1, 1), (-1, 0), (1, 0), (-1, -1), (1, -1)] { let c = spot(x, y); Theme.control.setFill(); NSBezierPath(roundedRect: NSRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10), xRadius: 2, yRadius: 2).fill() }
        let me = spot(0, 0); Theme.secondary.setStroke(); let head = NSBezierPath(ovalIn: NSRect(x: me.x - 9, y: me.y - 9, width: 18, height: 18)); head.move(to: NSPoint(x: me.x - 4, y: me.y - 8)); head.line(to: NSPoint(x: me.x, y: me.y - 14)); head.line(to: NSPoint(x: me.x + 4, y: me.y - 8)); head.lineWidth = 1.5; head.stroke()
        write("Front", NSPoint(x: a.minX + 12, y: a.minY - 7), Theme.faint); write("Back", NSPoint(x: a.minX + 12, y: a.maxY - 7), Theme.faint)
        // Higher sounds are drawn over lower ones, and the chosen one over them all.
        let all = sounds.sorted { $0.at.z < $1.at.z }, top = studio.selectedTrack
        for (t, p) in all.filter({ $0.track.id != top }) + all.filter({ $0.track.id == top }) {
            let c = spot(p.x, p.y), chosen = t.id == studio.selectedTrack, color = (t.kind == .bus ? Theme.secondary : Theme.track(t.color)).withAlphaComponent(studio.project.isAudible(t) ? 1 : 0.35), r: CGFloat = 7 + 4 * p.z
            if p.spread > 0.001 { let l = spot(max(p.x - p.spread, -1), p.y), q = spot(min(p.x + p.spread, 1), p.y); color.withAlphaComponent(0.5).setFill(); NSBezierPath(roundedRect: NSRect(x: l.x, y: l.y - 1.5, width: q.x - l.x, height: 3), xRadius: 1.5, yRadius: 1.5).fill(); for e in [l, q] { NSBezierPath(ovalIn: NSRect(x: e.x - 3.5, y: e.y - 3.5, width: 7, height: 7)).fill() } }
            let dot = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)); color.setFill(); dot.fill()
            if p.z > 0.05 { Theme.well.setStroke(); let up = NSBezierPath(); up.move(to: NSPoint(x: c.x - 3.5, y: c.y + 2)); up.line(to: NSPoint(x: c.x, y: c.y - 2.5)); up.line(to: NSPoint(x: c.x + 3.5, y: c.y + 2)); up.lineWidth = 2; up.stroke() }
            if chosen { Theme.text.setStroke(); let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r - 3, y: c.y - r - 3, width: r * 2 + 6, height: r * 2 + 6)); ring.lineWidth = 1.5; ring.stroke() }
            let name = t.name as NSString, w = name.size(withAttributes: [.font: Theme.nsCaption]).width, right = c.x + r + 7 + w < bounds.width
            write(t.name, NSPoint(x: right ? c.x + r + 7 : c.x - r - 7 - w, y: c.y - (p.spread > 0.001 ? 19 : 7)), chosen ? Theme.text : Theme.secondary)
        }
        if sounds.isEmpty { let s = "Turn on 3D for a sound to place it here" as NSString, w = s.size(withAttributes: [.font: Theme.nsCaption]).width; write(s as String, NSPoint(x: a.midX - w / 2, y: a.midY + 26), Theme.secondary) }
    }
    private func write(_ s: String, _ p: NSPoint, _ c: NSColor) { (s as NSString).draw(at: p, withAttributes: [.font: Theme.nsCaption, .foregroundColor: c]) }

    override func mouseDown(with e: NSEvent) {
        let q = convert(e.locationInWindow, from: nil)
        // The chosen sound comes first where several overlap, as it is drawn on top.
        let near = sounds.map { (id: $0.track.id, at: spot($0.at.x, $0.at.y)) }.filter { hypot($0.at.x - q.x, $0.at.y - q.y) < 16 }
        guard studio.mastering == nil, let hit = near.first(where: { $0.id == studio.selectedTrack }) ?? near.min(by: { hypot($0.at.x - q.x, $0.at.y - q.y) < hypot($1.at.x - q.x, $1.at.y - q.y) }) else { return }
        held = hit.id; grip = CGPoint(x: hit.at.x - q.x, y: hit.at.y - q.y); studio.selectedTrack = hit.id
    }
    override func mouseDragged(with e: NSEvent) {
        guard let held else { return }
        let q = convert(e.locationInWindow, from: nil), a = area
        studio.place(held, [.placeX: Double((q.x + grip.x - a.minX) / a.width), .placeY: Double(1 - (q.y + grip.y - a.minY) / a.height)])
    }
    override func mouseUp(with e: NSEvent) { if held != nil { held = nil; studio.endMove() } }
}
