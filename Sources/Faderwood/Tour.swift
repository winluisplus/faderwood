import FaderwoodAudio
import FaderwoodCore
import SwiftUI

struct TourPage: Identifiable {
    let id: Int, scene: TourScene.Kind, title, text: String, keys: [(String, String)]
    private typealias Words = (String, TourScene.Kind, String, [(String, String)])
    private static let words: [Words] = [
        ("Welcome to Faderwood", .song, "Everything you need to make a song, in one window. Here’s a one-minute look around.", [("Space", "Play or stop"), ("Y", "Library")]),
        ("Record every take", .takes, "Sing or play as many times as you like. Every take is kept, and you put the best parts of each together.", [("R", "Record"), ("C", "Repeat a section")]),
        ("Build a beat", .beat, "Click in steps, play the pads, start from one of 65 loops, or let the drummer write a part that follows your bass.", [("P", "Editor"), ("O", "Loops")]),
        ("Sample anything", .sample, "Hold a pad to record into it. Chop the recording over sixteen pads and play it back as something new.", [("G", "Pads"), ("N", "Repeat held pads")]),
        ("Shape the sound", .sound, "120 synth sounds to change as you like, the Roland set that comes with your Mac, and over 100 free instruments to download.", [("B", "Sound")]),
        ("Fix timing and tuning", .edit, "Move notes onto the beat. Tune a voice note by note, or a single note inside a recorded chord.", [("Q", "Put notes on the beat"), ("P", "Editor")]),
        ("Mix and master", .mix, "Faders, effects and moves you can draw or record from a knob. Finish with loudness meters and a maximizer.", [("X", "Mixer"), ("L", "Master")]),
        ("Put sound around you", .room, "Place each sound in a room and let it move. Hear it on ordinary headphones, and make an Atmos master.", [("D", "Spatial")]),
        ("See it as notes, or with a movie", .score, "Turn any part into sheet music you can print. Put a movie beside your song and write to the picture.", [("V", "Movie window")]),
        ("Choose your workspace", .grid, "Standard keeps to the timeline. Pro is made for bigger sessions: it adds a grid of clips you start live, from the screen or your pads, and a row of devices for each track.", []),
        ("Share it", .share, "Export the whole song or each track, for speakers, headphones or a film. Your work saves itself along the way.", [("⌘ E", "Export")]),
    ]
    static let all = words.enumerated().map { i, w in TourPage(id: i, scene: w.1, title: w.0, text: w.2, keys: w.3) }
}

struct TourSheet: View {
    @ObservedObject var studio: Studio
    @State var page = 0
    @Environment(\.accessibilityReduceMotion) private var still
    init(_ s: Studio, page: Int = 0) { studio = s; _page = State(initialValue: page) }
    private var last: Bool { page == TourPage.all.count - 1 }
    var body: some View {
        let p = TourPage.all[page]
        HStack(spacing: 0) {
            ZStack {
                LinearGradient(colors: [Color(white: 0.26), Color(white: 0.15)], startPoint: .top, endPoint: .bottom)
                TourScene(kind: p.scene).id(p.id).transition(still ? .opacity : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))
            }.frame(width: 540).clipped()
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Theme.pad) {
                    Text(p.title).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text(p.text).font(.system(size: 14)).foregroundStyle(Theme.secondary.ui).lineSpacing(3)
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        ForEach(p.keys, id: \.0) { k, does in
                            HStack(spacing: Theme.gap) { Text(k).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 8).frame(minWidth: 28, minHeight: 24).background(RoundedRectangle(cornerRadius: 5).fill(Theme.control.ui)); Text(does).font(.system(size: 13)) }.accessibilityElement(children: .combine)
                        }
                        if p.scene == .grid {
                            Picker("Workspace", selection: $studio.options.workspace) { ForEach(Options.Workspace.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().controlSize(.large).frame(width: 220)
                            Text("You can switch at any time in Settings.").font(Theme.body).foregroundStyle(Theme.secondary.ui)
                        }
                    }.padding(.top, Theme.gap)
                }.foregroundStyle(Theme.text.ui).fixedSize(horizontal: false, vertical: true).id(p.id).transition(.opacity)
                Spacer(minLength: Theme.pad)
                HStack(spacing: 5) { ForEach(TourPage.all) { i in Circle().fill((i.id == page ? Theme.text : Theme.control).ui).frame(width: 6, height: 6) } }.padding(.bottom, 14).accessibilityElement().accessibilityLabel("Page \(page + 1) of \(TourPage.all.count)")
                HStack(spacing: Theme.gap) {
                    if !last { Button("Skip Tour") { studio.showTour = false }.keyboardShortcut(.cancelAction) }
                    Spacer()
                    if page > 0 { Button("Back") { go(-1) } }
                    Button(!last ? "Next" : studio.waiting == nil ? "Start Making Music" : "Set Up Controller") { if last { studio.showTour = false } else { go(1) } }.keyboardShortcut(.defaultAction)
                }.controlSize(.large)
            }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(width: 900, height: 500).background(Theme.panel.ui)
    }
    private func go(_ by: Int) { withAnimation(.easeOut(duration: 0.3)) { page = min(max(page + by, 0), TourPage.all.count - 1) } }
}

extension Studio {
    /// The tour is over: it won’t come back by itself, and a controller that was waiting gets its turn.
    func tourClosed() {
        if preferences.tourSeen != true { preferences.tourSeen = true }
        if let g = waiting, gear.contains(g) { settingUp = g }; waiting = nil; welcomeIfWanted()
    }
}
