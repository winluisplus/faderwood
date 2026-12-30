import AppKit
import SwiftUI

/// Faderwood Help: topics on the left, found by typing, and the one that is open on the right.
struct HelpView: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var help: Help
    @FocusState private var searching: Bool
    var body: some View {
        let found = HelpTopic.search(help.typed), looking = !help.typed.trimmingCharacters(in: .whitespaces).isEmpty
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TextField("Search help", text: $help.typed).textFieldStyle(.roundedBorder).focused($searching).padding(10).onSubmit { if let f = found.first { help.topic = f } }
                    .onChange(of: help.typed) { t in if let f = HelpTopic.search(t).first { help.topic = f } }
                ScrollViewReader { place in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            if looking {
                                if found.isEmpty { Text("Nothing found for “\(help.typed)”. Try one word, such as record, tempo or export.").font(Theme.body).foregroundStyle(Theme.secondary.ui).padding(10) }
                                ForEach(found) { row($0, under: $0.section) }
                            } else {
                                ForEach(HelpTopic.sections, id: \.0) { s, all in
                                    Text(s).font(Theme.strong).foregroundStyle(Theme.secondary.ui).padding(.leading, 8).padding(.top, 12).padding(.bottom, 3).accessibilityAddTraits(.isHeader)
                                    ForEach(all) { row($0, under: nil) }
                                }
                            }
                        }.padding(.horizontal, 8).padding(.bottom, 12)
                    }.onAppear { place.scrollTo(help.topic.id) }.onChange(of: help.topic) { t in if !looking { place.scrollTo(t.id) } }
                }
            }.frame(width: 268).background(Theme.panel.ui)
            Theme.line.ui.frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(help.topic.title).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text.ui).accessibilityAddTraits(.isHeader)
                    ForEach(Array(help.topic.text(studio.options).split(separator: "\n").enumerated()), id: \.offset) { line(String($0.element)) }
                    if let p = help.topic.show { Button("Show the \(p.rawValue) Panel") { studio.panel = p; Keys.window?.makeKeyAndOrderFront(nil) }.padding(.top, 4) }
                }.frame(maxWidth: 560, alignment: .leading).padding(28).frame(maxWidth: .infinity, alignment: .leading)
            }.id(help.topic.id).background(Theme.window.ui)
        }.frame(minWidth: 660, minHeight: 380).environment(\.colorScheme, Theme.scheme).id(studio.lookTurn).onAppear { searching = true }
    }
    private func row(_ t: HelpTopic, under: String?) -> some View {
        let on = help.topic == t
        return Button { help.topic = t } label: {
            VStack(alignment: .leading, spacing: 1) { Text(t.title).font(Theme.body).foregroundStyle(Theme.text.ui).multilineTextAlignment(.leading); if let under { Text(under).font(Theme.caption).foregroundStyle(Theme.secondary.ui) } }
                .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: Theme.radius).fill(on ? Theme.accent.withAlphaComponent(0.25).ui : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).id(t.id).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func line(_ s: String) -> some View {
        let dot = s.hasPrefix("- "), step = s.firstMatch(of: #/^(\d)\. /#), body = dot ? String(s.dropFirst(2)) : step != nil ? String(s.dropFirst(3)) : s
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if dot { Text("•").foregroundStyle(Theme.secondary.ui) } else if let step { Text(String(step.1)).fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.accent.ui).frame(width: 14) }
            Text((try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(body)).foregroundStyle(Theme.text.ui).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 13)).textSelection(.enabled)
    }
}

/// Keeps the help window, and answers the search field of the Mac’s Help menu.
@MainActor final class Help: NSObject, ObservableObject, NSUserInterfaceItemSearching {
    static let shared = Help()
    @Published var topic = HelpTopic.all[0]
    @Published var typed = ""
    private(set) var window: NSWindow?
    func install() { NSApp.registerUserInterfaceItemSearchHandler(self) }
    func show(_ t: HelpTopic? = nil, _ s: Studio? = nil) {
        if let t { topic = t; typed = "" }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 560), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Faderwood Help"; w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: HelpView(help: self).environmentObject(s ?? Studio.shared)); w.setContentSize(NSSize(width: 820, height: 560)); w.center(); w.setFrameAutosaveName("Help"); window = w
        }
        window?.appearance = Theme.appearance; window?.makeKeyAndOrderFront(nil)
    }
    // The system asks from any thread it likes.
    nonisolated func searchForItems(withSearch s: String, resultLimit n: Int, matchedItemHandler done: @escaping ([Any]) -> Void) { done(HelpTopic.search(s).prefix(max(n, 1)).map(\.title)) }
    nonisolated func localizedTitles(forItem item: Any) -> [String] { [item as? String ?? ""] }
    nonisolated func performAction(forItem item: Any) { let t = HelpTopic.all.first { $0.title == item as? String }; DispatchQueue.main.async { Help.shared.show(t) } }
    nonisolated func showAllHelpTopics(forSearch s: String) { DispatchQueue.main.async { Help.shared.show(); Help.shared.typed = s } }
}
