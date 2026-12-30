import FaderwoodAudio
import FaderwoodCore
import SwiftUI

/// Rotary control. Drag up or down, Shift for fine moves, double-click for the default, right-click to assign a controller.
struct Knob: View {
    @Environment(\.deck) private var deck
    @Environment(\.learning) private var learned
    let label: String, value: Double, text: String
    var initial: Double? = nil, bipolar = false, size: CGFloat = 34, showsText = true
    var target: ControlTarget? = nil
    let change: (Double) -> Void
    @State private var from: Double?

    var body: some View {
        VStack(spacing: 3) {
            if showsText { Text(label).font(Theme.caption).foregroundStyle(Theme.secondary.ui).lineLimit(1) }
            dial.frame(width: size, height: size)
            if showsText { Text(learning ? "Move a knob" : text).font(Theme.value).foregroundStyle((learning ? Theme.warning : Theme.text).ui).lineLimit(1) }
        }
        .contentShape(Rectangle())
        // Measured in the window: a shorter value ("0.0" after "-0.1") moves the knob a little, and measured from the
        // knob that would count as a drag, change the value back, move the knob again, and never end.
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { d in
            if from == nil { from = value }
            let fine = NSEvent.modifierFlags.contains(.shift) ? 800.0 : 160.0
            change(min(max(from! + (d.translation.width - d.translation.height) / fine, 0), 1))
        }.onEnded { _ in from = nil; deck.studio?.endEdit() })
        .onTapGesture(count: 2) { if let initial { change(initial); deck.studio?.endEdit() } }
        .contextMenu { LearnMenu(target: target) }
        .help("\(label): \(text)")
        .accessibilityElement().accessibilityLabel(label).accessibilityValue(text)
        .accessibilityAdjustableAction { change(min(max(value + ($0 == .increment ? 0.05 : -0.05), 0), 1)); deck.studio?.endEdit() }
    }
    private var dial: some View {
        let value = value, start = bipolar ? 0.5 : 0, tint = (learning ? Theme.warning : Theme.accent).ui
        return Canvas { g, s in
            let c = CGPoint(x: s.width / 2, y: s.height / 2), r: CGFloat = s.width / 2 - 2
            let line = StrokeStyle(lineWidth: 3, lineCap: .round)
            func angle(_ v: Double) -> Angle { .degrees(135 + 270 * v) }
            func arc(_ x: Double, _ y: Double) -> Path {
                var p = Path(); p.addArc(center: c, radius: r, startAngle: angle(min(x, y)), endAngle: angle(max(x, y)), clockwise: false); return p
            }
            func rim(_ inset: CGFloat) -> CGPoint { let t = angle(value).radians; return CGPoint(x: c.x + CGFloat(cos(t)) * (r - inset), y: c.y + CGFloat(sin(t)) * (r - inset)) }
            g.stroke(arc(0, 1), with: .color(Theme.well.ui), style: line)
            g.stroke(arc(start, value), with: .color(tint), style: line)
            g.fill(Path(ellipseIn: CGRect(x: c.x, y: c.y, width: 0, height: 0).insetBy(dx: 4 - r, dy: 4 - r)), with: .color(Theme.control.ui))
            var hand = Path(); hand.move(to: rim(11)); hand.addLine(to: rim(5))
            g.stroke(hand, with: .color(Theme.text.ui), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
    private var learning: Bool { target != nil && learned == target }
}
/// The studio, for views that act on it but shouldn’t be drawn again each time it changes.
struct Deck: EnvironmentKey, Equatable { static let defaultValue = Deck(); weak var studio: Studio?; static func == (a: Deck, b: Deck) -> Bool { a.studio === b.studio } }
private struct Learned: EnvironmentKey { static let defaultValue: ControlTarget? = nil }
extension EnvironmentValues {
    var deck: Deck { get { self[Deck.self] } set { self[Deck.self] = newValue } }
    var learning: ControlTarget? { get { self[Learned.self] } set { self[Learned.self] = newValue } }
}

struct LearnMenu: View {
    @EnvironmentObject var studio: Studio
    let target: ControlTarget?
    var body: some View {
        if let target {
            Button("Assign MIDI Control…") { studio.learning = target; studio.notice = Notice(text: "Move the knob or fader you want to use for “\(studio.name(target))”.", action: "Cancel") { studio.learning = nil } }
            if let c = studio.preferences.controls.first(where: { $0.value == target })?.key {
                Button("Remove MIDI Control (CC \(c.number))") { studio.preferences.controls[c] = nil }
            }
        }
    }
}

struct ParamKnob: View {
    let param: Param, value: Double, target: ControlTarget, change: (Double) -> Void
    var body: some View {
        if case .choice(let names) = param.unit {
            VStack(spacing: 6) {
                Text(param.name).font(Theme.caption).foregroundStyle(Theme.secondary.ui)
                Picker("", selection: Binding(get: { Int(value) }, set: { change(Double($0) / Double(max(names.count - 1, 1))) })) { ForEach(names.indices, id: \.self) { Text(names[$0]).tag($0) } }
                    .labelsHidden().controlSize(.small).frame(width: 92).accessibilityLabel(param.name)
            }
        } else {
            Knob(label: param.name, value: param.normalized(value), text: param.text(value), initial: param.normalized(param.initial), bipolar: param.range.lowerBound < 0 && param.range.upperBound > 0, target: target, change: change)
                .frame(width: 78)
        }
    }
}

/// Small lettered switch: mute, solo, record, input.
struct LetterButton: View {
    let letter: String, help: String, on: Bool, color: NSColor, action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(letter).font(.system(size: 11, weight: .bold)).foregroundStyle((on ? Theme.ink : Theme.secondary).ui).frame(width: 22, height: 20)
                .background(RoundedRectangle(cornerRadius: 4).fill((on ? color : Theme.control).ui))
        }.buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct IconButton: View {
    let icon: String, help: String
    var on = false, color = Theme.accent, enabled = true
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle((on ? color : Theme.text).ui.opacity(enabled ? 1 : 0.35)).frame(width: 32, height: Theme.buttonHeight)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill((on ? color.withAlphaComponent(0.2) : hover && enabled ? Theme.control : Theme.raised).ui))
        }.buttonStyle(.plain).disabled(!enabled).onHover { hover = $0 }.help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PanelHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: Theme.gap) { Text(title).font(Theme.title).foregroundStyle(Theme.text.ui).lineLimit(1); trailing }
            .padding(.horizontal, Theme.pad).frame(height: 34).frame(maxWidth: .infinity, alignment: .leading).background(Theme.panel.ui)
            .overlay(alignment: .bottom) { Theme.line.ui.frame(height: 1) }
    }
}
struct EmptyState: View {
    let icon: String, title: String, detail: String
    var action: (String, () -> Void)? = nil
    var body: some View {
        VStack(spacing: Theme.gap) {
            Image(systemName: icon).font(.system(size: 24)).foregroundStyle(Theme.faint.ui)
            Text(title).font(Theme.title).foregroundStyle(Theme.text.ui)
            Text(detail).font(Theme.body).foregroundStyle(Theme.secondary.ui).multilineTextAlignment(.center).frame(maxWidth: 380)
            if let action { Button(action.0, action: action.1).padding(.top, Theme.small) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Level meter, redrawn by the live clock rather than by SwiftUI.
struct Meter: NSViewRepresentable {
    @EnvironmentObject var studio: Studio
    let id: UUID; var vertical = true
    func makeNSView(context: Context) -> MeterView { let v = MeterView(); v.connect(studio.live) ; v.id = id; v.vertical = vertical; return v }
    func updateNSView(_ v: MeterView, context: Context) { v.id = id }
}
import Combine
final class MeterView: NSView {
    var id: UUID?, vertical = true, shown: (Float, Float) = (0, 0)
    private var link: AnyCancellable?
    @MainActor func connect(_ live: Live) {
        link = live.frame.sink { [weak self, weak live] in
            guard let self, let live, let id = self.id else { return }
            let p = live.peaks[id] ?? (0, 0)
            if abs(p.0 - self.shown.0) > 0.0005 || abs(p.1 - self.shown.1) > 0.0005 { self.shown = p; self.needsDisplay = true }
        }
    }
    static func scale(_ x: Float) -> CGFloat { x < 0.001 ? 0 : CGFloat(min(max((20 * log10(x) + 60) / 66, 0), 1)) }    // -60 ... +6 dB
    override func draw(_ dirty: NSRect) {
        for (i, v) in [shown.0, shown.1].enumerated() {
            let t = vertical ? bounds.width : bounds.height, w = (t - 1) / 2, off = CGFloat(i) * (w + 1), len = vertical ? bounds.height : bounds.width
            func bar(_ a: CGFloat, _ b: CGFloat) -> NSRect { vertical ? NSRect(x: off, y: a, width: w, height: b - a) : NSRect(x: a, y: off, width: b - a, height: w) }
            Theme.well.setFill(); bar(0, len).fill()
            let level = Self.scale(v) * len, hot = Self.scale(0.5) * len, over = Self.scale(1) * len
            Theme.play.setFill(); bar(0, min(level, hot)).fill()
            if level > hot { Theme.cycle.setFill(); bar(hot, min(level, over)).fill() }
            if level > over { Theme.record.setFill(); bar(over, level).fill() }
        }
    }
    override func isAccessibilityElement() -> Bool { false }
}
