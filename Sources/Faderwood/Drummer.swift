import FaderwoodCore
import SwiftUI

extension Studio {
    /// A drummer for the song from the bar under the playhead: to the end of what is there, or for eight bars.
    /// On `track` it plays those drums; otherwise it brings its own.
    func addDrummer(_ style: Drummer.Style = .pop, on track: UUID? = nil, at tick: Int? = nil) {
        guard !isRecording else { return }
        let f = file, start = project.bar(at: max(tick ?? live.tick, 0)).start
        Task {
            var kit: Instrument?
            if track == nil {
                do { try f.create(); kit = try await self.kit(for: style, f) } catch { notice = Notice(text: "The drummer’s kit couldn’t be loaded. \(error.localizedDescription)", isError: true); return }
            }
            guard f == file, !isRecording else { return }
            edit("Add Drummer") { p in
                let end = track == nil && p.contentEnd > start ? p.contentEnd : start, last = p.bar(at: end), eight = p.barStart(p.bar(at: start).index + 8)
                let to = end > start ? (end == last.start ? end : last.end) : eight
                let id = track ?? p.addTrack(.drums, name: "Drummer", instrument: kit, after: selectedTrack)
                if track == nil { p.withChannel(id) { $0.volume = Loop.volume(of: style.pack) } }
                var c = Clip(name: "Drummer", start: start, length: to - start, content: .midi([])); c.drummer = Drummer(style)
                p.withChannel(id) { $0.clips.append(c) }; selectedTrack = id; selectedClips = [c.id]; openClip = c.id
            }
            flush(); if let c = openClip { open(c) }
        }
    }
    private func kit(for s: Drummer.Style, _ f: ProjectFile) async throws -> Instrument? {
        guard let pack = Self.packs.first(where: { $0.name == s.pack }) else { return Presets.drums[0].instrument }
        return try await kit(pack, into: f.audio)
    }
    func editDrummer(_ clip: UUID, _ name: String, key: String? = nil, _ body: (inout Drummer) -> Void) {
        edit(name, key: key.map { "drummer\($0)\(clip)" }) { $0.withClip(clip) { c in if c.drummer != nil { body(&c.drummer!) } } }
    }
    /// The drums change with the style, unless the user chose others.
    func setStyle(_ clip: UUID, _ s: Drummer.Style) {
        guard let t = project.track(ofClip: clip), let was = project.clip(clip)?.drummer?.style, was != s else { return }
        let f = file, ours = holdsPack(t) && t.instrument?.name == was.pack && was.pack != s.pack
        Task {
            let kit = ours ? try? await self.kit(for: s, f) : nil; guard f == file else { return }
            edit("Drummer Style") { p in
                p.withClip(clip) { $0.drummer?.change(to: s) }
                if let kit { p.withChannel(t.id) { if $0.instrument?.id == t.instrument?.id { $0.instrument = kit; if abs($0.volume - Loop.volume(of: was.pack)) < 1e-9 { $0.volume = Loop.volume(of: s.pack) } } } }
            }
            flush()
        }
    }
    /// Leaves what is played as ordinary notes.
    func freeDrummer(_ clip: UUID) { edit("Turn into Notes") { $0.withClip(clip) { $0.drummer = nil } } }
}

struct DrummerPanel: View {
    @EnvironmentObject var studio: Studio
    let clip: Clip, drummer: Drummer
    private func bind<T: Equatable>(_ name: String, _ path: WritableKeyPath<Drummer, T>, key: String? = nil) -> Binding<T> { Binding(get: { drummer[keyPath: path] }, set: { v in studio.editDrummer(clip.id, name, key: key) { $0[keyPath: path] = v } }) }
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: clip.name) {
                Picker("Style", selection: Binding(get: { drummer.style }, set: { studio.setStyle(clip.id, $0) })) { ForEach(Drummer.Style.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.fixedSize()
                Spacer()
                Button("New Take") { studio.editDrummer(clip.id, "New Take") { $0.take += 1 } }.help("Play it a little differently, with the same settings")
                Button("Turn into Notes") { studio.freeDrummer(clip.id) }.help("Edit every hit yourself. The drummer’s controls go away.")
            }
            HStack(alignment: .top, spacing: Theme.pad * 1.5) {
                FeelPad(x: drummer.complexity, y: drummer.loudness) { x, y in studio.editDrummer(clip.id, "Drummer", key: "pad") { $0.complexity = x; $0.loudness = y } } ended: { studio.endEdit() }
                    .frame(minWidth: 150, maxWidth: 210, maxHeight: 210)
                Grid(alignment: .leading, horizontalSpacing: Theme.gap, verticalSpacing: Theme.gap) {
                    slider("Fills", \.fills, drummer.fills < 0.05 ? "None" : drummer.fills < 0.35 ? "At the end" : drummer.fills < 0.7 ? "Every 8 bars" : "Every 4 bars")
                    slider("Swing", \.swing, "\(Int((drummer.swing * 100).rounded()))%")
                    slider("Feel", \.feel, drummer.feel < 0.05 ? "Exact" : drummer.feel < 0.5 ? "Natural" : "Loose")
                    GridRow {
                        Text("Cymbals").foregroundStyle(Theme.secondary.ui)
                        Picker("Cymbals", selection: bind("Cymbals", \.cymbal)) { ForEach(Drummer.Cymbal.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().pickerStyle(.segmented).gridCellColumns(2)
                    }
                    GridRow {
                        Text("Plays").foregroundStyle(Theme.secondary.ui)
                        HStack(spacing: Theme.gap) { Toggle("Kick", isOn: bind("Kick", \.kick)); Toggle("Snare", isOn: bind("Snare", \.snare)); Toggle("Extras", isOn: bind("Extras", \.extras)).help("Toms, rim and shaker") }.fixedSize().gridCellColumns(2)
                    }
                    GridRow {
                        Text("Kick follows").foregroundStyle(Theme.secondary.ui).fixedSize()
                        let own = studio.project.track(ofClip: clip.id)?.id, others = studio.project.tracks.filter { $0.playsNotes && $0.id != own }
                        Picker("Kick follows", selection: Binding(get: { drummer.follows.flatMap { f in others.first { $0.id == f }?.id } }, set: { v in studio.editDrummer(clip.id, "Kick Follows") { $0.follows = v } })) {
                            Text("Its own beat").tag(UUID?.none); if !others.isEmpty { Divider() }; ForEach(others) { Text($0.name).tag(UUID?.some($0.id)) }
                        }.labelsHidden().gridCellColumns(2).help("The kick plays along with the notes of another track, like the bass")
                    }
                }.frame(width: 310)
                HitsView(clip: clip).frame(maxWidth: .infinity, maxHeight: .infinity)
            }.padding(Theme.pad)
        }
    }
    @ViewBuilder private func slider(_ name: String, _ path: WritableKeyPath<Drummer, Double>, _ text: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(Theme.secondary.ui)
            Slider(value: bind(name, path, key: name), in: 0...1) { if !$0 { studio.endEdit() } }.accessibilityLabel(name).accessibilityValue(text)
            Text(text).font(Theme.value).foregroundStyle(Theme.text.ui).frame(width: 78, alignment: .leading)
        }
    }
}

/// Drag the dot: right is busier, up is louder.
private struct FeelPad: View {
    let x: Double, y: Double, change: (Double, Double) -> Void, ended: () -> Void
    var body: some View {
        GeometryReader { g in
            let r = CGRect(origin: .zero, size: g.size).insetBy(dx: 14, dy: 14)
            ZStack {
                RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.well.ui)
                Path { p in p.move(to: CGPoint(x: g.size.width / 2, y: 0)); p.addLine(to: CGPoint(x: g.size.width / 2, y: g.size.height)); p.move(to: CGPoint(x: 0, y: g.size.height / 2)); p.addLine(to: CGPoint(x: g.size.width, y: g.size.height / 2)) }.stroke(Theme.hairline.ui)
                VStack { Text("Loud"); Spacer(); Text("Soft") }.padding(.vertical, 5)
                HStack { Text("Simple"); Spacer(); Text("Busy") }.padding(.horizontal, 7)
                Circle().fill(Theme.accent.ui).overlay(Circle().stroke(Theme.text.ui, lineWidth: 1.5)).frame(width: 18, height: 18).position(x: r.minX + x * r.width, y: r.maxY - y * r.height)
            }.font(Theme.caption).foregroundStyle(Theme.faint.ui).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in change(min(max((d.location.x - r.minX) / r.width, 0), 1), min(max((r.maxY - d.location.y) / r.height, 0), 1)) }.onEnded { _ in ended() })
        }.accessibilityElement(children: .ignore).accessibilityLabel("How it plays").accessibilityValue("\(Int(x * 100))% busy, \(Int(y * 100))% loud")
            .accessibilityAction(named: "Busier") { change(min(x + 0.1, 1), y); ended() }.accessibilityAction(named: "Simpler") { change(max(x - 0.1, 0), y); ended() }
            .accessibilityAction(named: "Louder") { change(x, min(y + 0.1, 1)); ended() }.accessibilityAction(named: "Softer") { change(x, max(y - 0.1, 0)); ended() }
    }
}

/// What the drummer plays: a row for each drum, up to eight bars around the playhead.
struct HitsView: View {
    @EnvironmentObject var studio: Studio
    let clip: Clip
    @State private var bars = 0          // the first bar shown, from the start of the clip
    var body: some View {
        let p = studio.project, kit = p.track(ofClip: clip.id)?.instrument, notes = clip.soundingNotes, first = p.bar(at: clip.start).index + bars
        let from = max(p.barStart(first), clip.start), to = min(p.barStart(first + 8), clip.end), rows = Array(Set(notes.map(\.pitch))).sorted(by: >)
        Canvas { g, size in
            let names: CGFloat = 76, w = size.width - names, h = min((size.height - 14) / CGFloat(max(rows.count, 1)), 22), span = CGFloat(max(to - from, 1))
            func x(_ t: Int) -> CGFloat { names + CGFloat(t - from) / span * w }
            g.fill(Path(CGRect(x: names, y: 14, width: w, height: h * CGFloat(rows.count))), with: .color(Theme.well.ui))
            var b = p.bar(at: from)
            while b.start < to {
                if b.start >= from { g.fill(Path(CGRect(x: x(b.start), y: 14, width: 1, height: h * CGFloat(rows.count))), with: .color(Theme.barLine.ui)); g.draw(Text("\(b.index + 1)").font(Theme.value).foregroundColor(Theme.faint.ui), at: CGPoint(x: x(b.start) + 3, y: 6), anchor: .leading) }
                b = p.bar(at: b.end)
            }
            for (i, r) in rows.enumerated() {
                let y = 14 + CGFloat(i) * h; g.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Theme.hairline.ui))
                g.draw(Text(Self.name(r, kit)).font(Theme.caption).foregroundColor(Theme.secondary.ui), at: CGPoint(x: names - 8, y: y + h / 2), anchor: .trailing)
            }
            for n in notes where clip.start + n.start >= from && clip.start + n.start < to {
                guard let i = rows.firstIndex(of: n.pitch) else { continue }
                g.fill(Path(roundedRect: CGRect(x: x(clip.start + n.start), y: 14 + CGFloat(i) * h + 2, width: max(w * 100 / span, 2.5), height: h - 3), cornerRadius: 1.5), with: .color(Theme.accent.ui.opacity(0.3 + 0.7 * Double(n.velocity) / 127)))
            }
        }.accessibilityElement().accessibilityLabel("What the drummer plays: \(notes.count) hits on \(rows.map { Self.name($0, kit) }.joined(separator: ", "))")
            .onReceive(studio.live.$tick.removeDuplicates()) { t in
                guard t >= clip.start, t < clip.end else { return }
                let now = (studio.project.bar(at: t).index - studio.project.bar(at: clip.start).index) / 8 * 8; if now != bars { bars = now }
            }
    }
    static func name(_ pitch: Int, _ i: Instrument?) -> String {
        if let p = i?.pads, p.indices.contains(pitch - Pad.firstPitch) { let n = p[pitch - Pad.firstPitch].name; return n.isEmpty ? "Pad \(pitch - Pad.firstPitch + 1)" : n }
        return DrumPattern.standardLanes.first { $0.1 == pitch }?.0 ?? "Note \(pitch)"
    }
}
