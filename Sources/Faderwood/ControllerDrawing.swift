import FaderwoodCore
import SwiftUI

/// A controller seen from above. Drawn at every size and closeness from its layout, so it stays sharp when the view moves in.
struct ControllerDrawing: View, Animatable {
    let layout: ControllerLayout, look: ControllerModel.Look, glow: ControllerModel.Glow, darkKeys: Bool
    var lit: Set<Spot> = []                         // being played or turned right now
    var ready: Set<Spot> = []                       // set up
    var asked: Spot?                                // the one to touch next
    var turned: [Spot: Double] = [:]                // 0...1
    var focus: Set<ControllerLayout.Kind> = []      // the others step back
    var camera: CGRect

    struct Spot: Hashable { let kind: ControllerLayout.Kind, index: Int }
    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(camera.minX, camera.minY), .init(camera.width, camera.height)) }
        set { camera = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
    }
    init(_ m: ControllerModel, layout: ControllerLayout? = nil, lit: Set<Spot> = [], ready: Set<Spot> = [], asked: Spot? = nil, turned: [Spot: Double] = [:], focus: Set<ControllerLayout.Kind> = []) {
        let l = layout ?? m.layout
        self.layout = l; look = m.look; glow = m.glow; darkKeys = m.darkKeys
        self.lit = lit; self.ready = ready; self.asked = asked; self.turned = turned; self.focus = focus; camera = Self.camera(l, focus)
    }
    /// All of it, or close to one group of controls.
    static func camera(_ l: ControllerLayout, _ focus: Set<ControllerLayout.Kind>) -> CGRect {
        let all = CGRect(origin: .zero, size: l.size)
        guard !focus.isEmpty, let b = l.bounds(focus) else { return all.insetBy(dx: -l.size.width * 0.06, dy: -0.12) }
        // Never so close that a lone knob fills the view.
        let w = max(b.width * 1.25, 0.8), h = max(b.height * 1.3, 0.55)
        return CGRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
    }

    private struct Paint { let body, edge, control, mark: Color }
    private var paint: Paint {
        switch look {
        case .dark: Paint(body: Color(white: 0.115), edge: Color(white: 0.32), control: Color(white: 0.2), mark: Color(white: 0.78))
        case .grey: Paint(body: Color(white: 0.27), edge: Color(white: 0.42), control: Color(white: 0.14), mark: Color(white: 0.85))
        case .light: Paint(body: Color(white: 0.88), edge: Color(white: 0.98), control: Color(white: 0.74), mark: Color(white: 0.2))
        }
    }
    private func padColor(_ i: Int) -> Color {
        switch glow {
        case .red: Color(red: 0.86, green: 0.2, blue: 0.2); case .blue: Color(red: 0.3, green: 0.56, blue: 1); case .green: Color(red: 0.3, green: 0.8, blue: 0.42)
        case .amber: Color(red: 0.95, green: 0.65, blue: 0.25); case .white: Color(white: 0.75); case .pastel: Color(hue: 0.82 - Double(i % 8) * 0.055, saturation: 0.42, brightness: 0.95)
        }
    }

    var body: some View {
        Canvas { c, size in
            let s = min(size.width / camera.width, size.height / camera.height), p = paint
            let dx = size.width / 2 - camera.midX * s, dy = size.height / 2 - camera.midY * s
            func at(_ r: CGRect) -> CGRect { CGRect(x: r.minX * s + dx, y: r.minY * s + dy, width: r.width * s, height: r.height * s) }
            func round(_ r: CGRect, _ k: Double) -> Path { Path(roundedRect: r, cornerRadius: min(k * s, min(r.width, r.height) / 2)) }
            let body = at(CGRect(origin: .zero, size: layout.size))
            c.drawLayer { l in l.addFilter(.shadow(color: .black.opacity(0.5), radius: 0.05 * s, y: 0.03 * s)); l.fill(round(body, 0.035), with: .color(p.body)) }
            c.fill(round(body, 0.035), with: .linearGradient(Gradient(colors: [.white.opacity(look == .light ? 0.35 : 0.08), .clear, .black.opacity(0.12)]), startPoint: CGPoint(x: 0, y: body.minY), endPoint: CGPoint(x: 0, y: body.maxY)))
            c.stroke(round(body.insetBy(dx: 0.5, dy: 0.5), 0.035), with: .color(p.edge), lineWidth: 1)
            let accent = Theme.accent.ui, done = Theme.play.ui
            // The rest is drawn first and veiled, so what matters stands out.
            let front = focus.isEmpty ? [] : layout.parts.filter { focus.contains($0.kind) }, back = focus.isEmpty ? layout.parts : layout.parts.filter { !focus.contains($0.kind) }
            func mark(_ g: GraphicsContext, _ r: CGRect, _ v: Double) { let h = max(2, r.height * 0.05); g.fill(round(CGRect(x: r.minX, y: r.maxY - h - (r.height - h) * v, width: r.width, height: h), 0.01), with: .color(accent)) }
            func draw(_ list: [ControllerLayout.Part]) { for q in list {
                let r = at(q.frame), spot = Spot(kind: q.kind, index: q.index), on = lit.contains(spot), wanted = asked == spot
                guard r.maxX > -2, r.minX < size.width + 2, r.maxY > -2, r.minY < size.height + 2 else { continue }
                let g = c
                let ring: Color? = wanted ? accent : ready.contains(spot) ? done : nil
                switch q.kind {
                case .whiteKey, .blackKey:
                    let white = q.kind == .whiteKey, light = white ? !darkKeys : darkKeys && layout.size.width < 2.0 && look == .dark && glow == .white
                    let k = white ? r.insetBy(dx: max(0.4, r.width * 0.025), dy: 0) : r, base = light ? Color(white: white ? 0.95 : 0.62) : Color(white: white ? 0.17 : 0.06)
                    let shape = Path(roundedRect: k.offsetBy(dx: 0, dy: -min(2, k.width * 0.1)).union(k), cornerRadius: min(0.012 * s, k.width * 0.2))
                    g.fill(shape, with: .color(on ? accent : base))
                    if !on { g.fill(shape, with: .linearGradient(Gradient(colors: [.black.opacity(light ? 0.16 : 0), .clear]), startPoint: k.origin, endPoint: CGPoint(x: k.minX, y: k.minY + k.height * 0.25))) }
                    if !light { g.stroke(shape, with: .color(Color(white: white ? 0.3 : 0.24)), lineWidth: 0.7) }
                case .pad:
                    let color = padColor(q.index), shape = round(r, 0.012), soft = glow == .pastel
                    if on { g.drawLayer { l in l.addFilter(.shadow(color: color, radius: r.width * 0.3)); l.fill(shape, with: .color(color)) } }
                    else { g.fill(shape, with: .color(soft ? color.opacity(0.55) : look == .light ? Color(white: 0.2) : Color(white: 0.2))) }
                    g.stroke(shape, with: .color(color.opacity(on ? 1 : soft ? 0.9 : 0.75)), lineWidth: max(0.8, r.width * 0.03))
                case .knob, .dial, .stick:
                    let o = Path(ellipseIn: r), shade = look == .light && q.kind != .dial ? Color(white: 0.8) : Color(white: 0.13)
                    if q.kind == .stick {
                        g.fill(o, with: .color(Color(white: 0.07))); g.stroke(o, with: .color(Color(white: 0.35)), lineWidth: max(0.7, r.width * 0.04))
                        let i = r.insetBy(dx: r.width * 0.24, dy: r.width * 0.24).offsetBy(dx: ((turned[Spot(kind: .stick, index: 0)] ?? 0.5) - 0.5) * r.width * 0.4, dy: -((turned[Spot(kind: .stick, index: 1)] ?? 0.5) - 0.5) * r.width * 0.4); g.fill(Path(ellipseIn: i), with: .radialGradient(Gradient(colors: [Color(white: 0.4), Color(white: 0.14)]), center: CGPoint(x: i.midX, y: i.minY + i.height * 0.35), startRadius: 0, endRadius: i.width * 0.7)); break
                    }
                    g.fill(o, with: .linearGradient(Gradient(colors: [shade.opacity(1), Color(white: look == .light ? 0.62 : 0.04)]), startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
                    g.fill(Path(ellipseIn: r.insetBy(dx: r.width * 0.14, dy: r.width * 0.14)), with: .color(look == .light && q.kind != .dial ? Color(white: 0.9) : Color(white: 0.21)))
                    if q.kind == .knob {
                        let v = turned[spot] ?? 0.5, a = (-225 + v * 270) * Double.pi / 180, k = r.width / 2, ax: Double = Foundation.cos(a), ay: Double = Foundation.sin(a)
                        var line = Path(); line.move(to: CGPoint(x: r.midX + ax * k * 0.3, y: r.midY + ay * k * 0.3)); line.addLine(to: CGPoint(x: r.midX + ax * k * 0.85, y: r.midY + ay * k * 0.85))
                        g.stroke(line, with: .color(on ? accent : p.mark), style: StrokeStyle(lineWidth: max(1, r.width * 0.09), lineCap: .round))
                    }
                    if let ring { g.stroke(Path(ellipseIn: r.insetBy(dx: -r.width * 0.12, dy: -r.width * 0.12)), with: .color(ring), lineWidth: max(1.5, r.width * 0.07)) }
                case .fader:
                    let slot = CGRect(x: r.midX - max(1, r.width * 0.06), y: r.minY, width: max(2, r.width * 0.12), height: r.height); g.fill(round(slot, 0.01), with: .color(.black.opacity(look == .light ? 0.55 : 0.8)))
                    let v = turned[spot] ?? 0.3, h = min(r.width * 0.75, r.height * 0.24), cap = CGRect(x: r.minX, y: r.maxY - h - (r.height - h) * v, width: r.width, height: h)
                    g.fill(round(cap, 0.008), with: .color(look == .light ? Color(white: 0.3) : Color(white: 0.42))); g.fill(Path(CGRect(x: cap.minX, y: cap.midY - max(0.5, h * 0.06), width: cap.width, height: max(1, h * 0.12))), with: .color(on ? accent : .white))
                    if let ring { g.stroke(round(r.insetBy(dx: -r.width * 0.16, dy: -r.width * 0.16), 0.02), with: .color(ring), lineWidth: max(1.5, r.width * 0.07)) }
                case .button: let close = focus.contains(.button); g.fill(round(r, 0.01), with: .color(close ? accent.opacity(0.4) : p.control)); g.stroke(round(r, 0.01), with: .color(close ? accent : p.mark.opacity(0.18)), lineWidth: close ? 1.2 : 0.6)
                case .screen, .touchpad:
                    g.fill(round(r, 0.012), with: .color(Color(white: 0.03))); g.stroke(round(r, 0.012), with: .color(Color(white: 0.3)), lineWidth: 0.7)
                    if q.kind == .screen { for (i, w) in [0.5, 0.75, 0.35].enumerated() where r.height > 5 { g.fill(Path(CGRect(x: r.minX + r.width * 0.1, y: r.minY + r.height * (0.2 + Double(i) * 0.22), width: r.width * w, height: max(0.7, r.height * 0.08))), with: .color(accent.opacity(0.65))) } }
                case .wheel:
                    g.fill(round(r, 0.03), with: .color(.black)); let i = r.insetBy(dx: r.width * 0.12, dy: r.height * 0.06)
                    g.fill(round(i, 0.02), with: .linearGradient(Gradient(colors: [Color(white: 0.06), Color(white: 0.34), Color(white: 0.06)]), startPoint: CGPoint(x: 0, y: i.minY), endPoint: CGPoint(x: 0, y: i.maxY)))
                    if let v = turned[spot] { mark(g, i, v) }
                case .strip: g.fill(round(r, 0.01), with: .color(look == .light ? Color(white: 0.78) : Color(white: 0.07))); g.stroke(round(r, 0.01), with: .color(Color(white: look == .light ? 0.6 : 0.3)), lineWidth: 0.7); if let v = turned[spot] { mark(g, r, v) }
                }
            } }
            draw(back)
            if !focus.isEmpty { c.fill(round(body, 0.035), with: .color(p.body.opacity(0.68))); draw(front) }
        }
    }
}
