import FaderwoodAudio
import FaderwoodCore
import SwiftUI

extension Studio {
    /// At launch. The tour and a new controller go first.
    func welcome() { guard options.showsWelcome else { return }; wantsWelcome = true; welcomeIfWanted() }
    func welcomeIfWanted() { guard wantsWelcome, !showTour, settingUp == nil, !isRecording, !showExport else { return }; wantsWelcome = false; showWelcome = true }
    func welcomeClosed() { if let g = waiting, gear.contains(g) { settingUp = g }; waiting = nil }

    func remember(song u: URL) { preferences.recentSongs = Array(([u.path] + (preferences.recentSongs ?? []).filter { $0 != u.path }).prefix(20)) }
    /// Songs that are still where they were, the latest first. The Mac’s own list has those from before this one was kept.
    var recentSongs: [URL] {
        var seen: Set<String> = []
        let all = (preferences.recentSongs ?? []) + [preferences.lastProject].compactMap { $0 } + (isLive ? NSDocumentController.shared.recentDocumentURLs.map(\.path) : [])
        return all.filter { seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Begins a song from a template. False when the one that is open should stay.
    func begin(_ t: SongTemplate) async -> Bool {
        guard !readingSong, confirmLeaving() else { return false }
        readingSong = true; defer { readingSong = false }
        let f = ProjectFile(root.appendingPathComponent("Untitled/\(UUID().uuidString)/Untitled.faderwood")), was = file
        try? f.create()
        var kit: Instrument?
        if let s = t.style { kit = (try? await self.kit(for: s, f)) ?? Presets.drums[0].instrument }
        guard file == was, !isRecording else { try? FileManager.default.removeItem(at: f.url.deletingLastPathComponent()); return false }
        var o = options; o.newTracks = .none
        adopt(f, t.project(kit: kit, from: Self.starter(o)), untitled: true, dirty: false)
        return true
    }
}

/// The window that greets you: the name and a desk on the left, ways to begin on the right.
struct WelcomeSheet: View {
    @EnvironmentObject var studio: Studio
    @State var pointed: SongTemplate?
    @State var up = false
    @State private var starting: String?
    @State private var problem: String?
    @Environment(\.accessibilityReduceMotion) private var still
    private static let rest = [0.42, 0.66, 0.53, 0.78, 0.36, 0.6]
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Welcome to").font(.system(size: 15)).foregroundStyle(Desk.cream.opacity(0.75))
                Text("Faderwood").font(.system(size: 56, weight: .bold)).tracking(-1.8).foregroundStyle(Desk.cream).padding(.leading, -3)
                Desk(levels: up ? pointed?.mix ?? Self.rest : Self.rest.map { _ in 0 }).padding(.top, 26).padding(.bottom, 24)
                    .animation(still ? nil : .spring(response: 0.55, dampingFraction: 0.74), value: pointed).animation(still ? nil : .spring(response: 0.9, dampingFraction: 0.72), value: up).accessibilityHidden(true)
                Text("Made with love by WinLuisPlus ❤️").font(.system(size: 12)).foregroundStyle(Desk.cream.opacity(0.75))
            }.padding(28).frame(width: 372).frame(maxHeight: .infinity, alignment: .topLeading).background(Desk.ground)
            VStack(alignment: .leading, spacing: 0) {
                heading("Start a song")
                VStack(spacing: 8) { ForEach(0..<4, id: \.self) { row in HStack(spacing: 8) { ForEach(0..<3, id: \.self) { tile(row * 3 + $0) } } } }.padding(.top, 10)
                heading("Recent projects").padding(.top, 22)
                recent.padding(.top, 6)
                if let problem { Text(problem).font(Theme.caption).foregroundStyle(Theme.record.ui).lineLimit(2).padding(.top, 6) }
                HStack { Button("Open…") { if Commands.open(studio) { close() } else { problem = studio.notice.flatMap { $0.isError ? $0.text : nil } } }; Spacer(); Button("Close") { close() }.keyboardShortcut(.cancelAction) }.controlSize(.large).padding(.top, 14)
            }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Theme.panel.ui).disabled(starting != nil)
        }.frame(width: 920, height: 600).onAppear { up = true }
    }
    @ViewBuilder private func tile(_ i: Int) -> some View {
        if i == 0 { TemplateTile(name: "Empty song", detail: "\(tempoText(studio.options.newTempo)) BPM", beat: nil, busy: false) { empty() } } else {
            let t = SongTemplate.all[i - 1]
            TemplateTile(name: t.name, detail: "\(tempoText(t.tempo)) BPM", beat: t.beat, busy: starting == t.id) { begin(t) }
                .onHover { on in if on { pointed = t } else if pointed == t { pointed = nil } }
        }
    }
    private func heading(_ t: String) -> some View { Text(t).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text.ui).accessibilityAddTraits(.isHeader) }

    @ViewBuilder private var recent: some View {
        let songs = studio.recentSongs, unsaved = studio.isUntitled && studio.isDirty
        if songs.isEmpty && !unsaved {
            Text("Songs you save show up here.").font(Theme.body).foregroundStyle(Theme.secondary.ui).padding(.top, 4); Spacer(minLength: 0)
        } else {
            ScrollView {
                VStack(spacing: 1) {
                    if unsaved { SongRow(name: studio.openedName ?? "Unsaved song", detail: "Not saved yet", open: true) { close() } }
                    ForEach(songs, id: \.self) { u in
                        let here = !studio.isUntitled && studio.file.url.standardizedFileURL == u.standardizedFileURL
                        SongRow(name: u.deletingPathExtension().lastPathComponent, detail: Self.place(u), open: here) { if here { close() } else { open(u) } }.help(u.path)
                    }
                }
            }.frame(maxHeight: .infinity).padding(.horizontal, -8)
        }
    }
    static func place(_ u: URL) -> String {
        let when = (try? u.appendingPathComponent("project.json").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return ([when?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 } + [u.deletingLastPathComponent().lastPathComponent]).joined(separator: ", ")
    }
    private func close() { studio.showWelcome = false }
    private func open(_ u: URL) { problem = nil; if studio.openProject(u) { close() } else { problem = studio.notice.flatMap { $0.isError ? $0.text : nil } } }
    private func empty() { let was = studio.file; studio.newProject(); if studio.file != was { close() } }
    private func begin(_ t: SongTemplate) { guard starting == nil else { return }; starting = t.id; Task { if await studio.begin(t) { close() }; starting = nil } }
}

/// A style, with the kick and snare of its first bar.
private struct TemplateTile: View {
    let name, detail: String, beat: (kick: [Bool], snare: [Bool])?, busy: Bool, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) { Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text.ui).lineLimit(1); Spacer(minLength: 0); if busy { ProgressView().controlSize(.mini) } }
                Text(detail).font(Theme.value).foregroundStyle(Theme.secondary.ui)
                Spacer(minLength: 0)
                if let beat { VStack(spacing: 2) { row(beat.snare, Theme.track(0).ui); row(beat.kick, Theme.track(2).ui) }.accessibilityHidden(true) }
            }.padding(.horizontal, 10).padding(.vertical, 8).frame(height: 60).background(RoundedRectangle(cornerRadius: 6).fill((over ? Theme.control : Theme.raised).ui)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel("\(name), \(detail)")
    }
    private func row(_ hits: [Bool], _ c: Color) -> some View {
        HStack(spacing: 2) { ForEach(0..<16, id: \.self) { i in RoundedRectangle(cornerRadius: 1).fill(hits[i] ? c : Theme.control.withAlphaComponent(over ? 0 : 0.45).ui).frame(maxWidth: .infinity) } }.frame(height: 4)
    }
}

private struct SongRow: View {
    let name, detail: String, open: Bool, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(name).font(.system(size: 13)).foregroundStyle(Theme.text.ui).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                if open { Text("Open now").font(Theme.caption).foregroundStyle(Theme.accent.ui).fixedSize() }
                Spacer(minLength: 8); Text(detail).font(Theme.caption).foregroundStyle(Theme.secondary.ui).lineLimit(1)
            }.padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: Theme.radius).fill(over ? Theme.raised.ui : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityElement(children: .combine)
    }
}

/// Six wooden faders, as on the icon. They look the same in every theme.
private struct Desk: View {
    static let ground = Theme.ns(0x1B1C1F).ui, cream = Theme.ns(0xF4F1EC).ui
    private static let colours: [UInt32] = [0x4FA3D9, 0x5DBB75, 0xD9A441, 0xC76BC9, 0xE0705F, 0x4DB8AC]
    let levels: [Double]
    var body: some View {
        let cap = CGSize(width: 38, height: 64), height: CGFloat = 394, way = height - cap.height
            HStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { i in
                    let y = way * min(max(levels[i], 0), 1)
                    ZStack(alignment: .bottom) {
                        HStack(spacing: 30) { ForEach(0..<2, id: \.self) { _ in VStack(spacing: 0) { ForEach(0..<17, id: \.self) { n in Theme.ns(0x45474D).ui.frame(width: 6, height: 1); if n < 16 { Spacer(minLength: 0) } } } } }.padding(.vertical, cap.height / 2)
                        Capsule().fill(Theme.ns(0x0B0C0E).ui).frame(width: 6)
                        Capsule().fill(Theme.ns(Self.colours[i]).ui).frame(width: 6, height: y + cap.height / 2)
                        Cap(grain: i).frame(width: cap.width, height: cap.height).shadow(color: .black.opacity(0.55), radius: 7, y: 5).offset(y: -y)
                    }.frame(maxWidth: .infinity)
                }
            }.frame(height: height).padding(.horizontal, -8)
    }
}
private struct Cap: View {
    let grain: Int
    var body: some View {
        Canvas { c, s in
            let r = CGRect(origin: .zero, size: s)
            c.clip(to: Path(roundedRect: r, cornerRadius: 7))
            c.fill(Path(r), with: .linearGradient(Gradient(stops: [.init(color: Theme.ns(0xA56E3C).ui, location: 0), .init(color: Theme.ns(0xD09A5F).ui, location: 0.38), .init(color: Theme.ns(0xB57C45).ui, location: 0.6), .init(color: Theme.ns(0x7A4C29).ui, location: 1)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
            for g in 0..<8 {
                var l = Path(); let x = s.width * (CGFloat(g) + 0.5) / 8, turn = CGFloat(grain * 7 + g * 3), deep = g % 3 == 0
                l.move(to: CGPoint(x: x + sin(turn) * 2, y: 0)); for q in stride(from: CGFloat(3), through: s.height + 3, by: 3) { l.addLine(to: CGPoint(x: x + sin(q / s.height * 4 + turn) * 2, y: q)) }
                c.stroke(l, with: .color(Theme.ns(0x4A2C16, deep ? 0.5 : 0.26).ui), lineWidth: deep ? 1.2 : 0.7)
            }
            c.fill(Path(CGRect(x: 0, y: s.height / 2 - 1.5, width: s.width, height: 3)), with: .color(Theme.ns(0xFFF3DF).ui))
        }
    }
}
