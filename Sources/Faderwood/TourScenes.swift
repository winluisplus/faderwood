import FaderwoodCore
import SwiftUI

/// Small moving pictures of what Faderwood does. Each is drawn from the time alone, so any moment can be shown on its own.
struct TourScene: View {
    enum Kind: CaseIterable { case song, takes, beat, sample, sound, edit, mix, room, score, share, roll, bend, steps, chop, grid }
    let kind: Kind
    var at: Double?                                 // one still moment
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || at != nil)) { c in
            let t = at ?? (still ? Self.best : c.date.timeIntervalSince(start))
            Canvas { g, size in Stage(g: g, t: t).draw(kind, CGRect(origin: .zero, size: size)) }
        }.accessibilityHidden(true)
    }
    /// A moment when every scene has something to show.
    static let best = 5.0

    struct Stage {
        let g: GraphicsContext, t: Double

        func draw(_ k: Kind, _ all: CGRect) {
            let r = all.insetBy(dx: all.width * 0.08, dy: all.height * 0.14)
            switch k {
            case .song: song(r)
            case .grid: grid(r)
            case .takes: takes(r)
            case .beat: steps(CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.46)); pads(CGRect(x: r.midX - r.height * 0.25, y: r.minY + r.height * 0.5, width: r.height * 0.5, height: r.height * 0.5))
            case .sample: chop(CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.4)); pads(CGRect(x: r.midX - r.height * 0.28, y: r.minY + r.height * 0.44, width: r.height * 0.56, height: r.height * 0.56), slices: true)
            case .sound: sound(r)
            case .edit: roll(CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.47)); tune(CGRect(x: r.minX, y: r.minY + r.height * 0.53, width: r.width, height: r.height * 0.47))
            case .mix: mix(r)
            case .room: room(r)
            case .score: score(r)
            case .share: share(r)
            case .roll: roll(all); case .bend: bend(all); case .steps: steps(all); case .chop: chop(all)
            }
        }

        // MARK: Pieces

        private func ease(_ x: Double) -> Double { let x = min(max(x, 0), 1); return 1 - pow(1 - x, 3) }
        private func turn(_ length: Double) -> Double { t.truncatingRemainder(dividingBy: length) }
        private func color(_ i: Int) -> Color { Theme.track(i).ui }
        private func box(_ r: CGRect, _ c: Color, _ k: Double = 6) { g.fill(Path(roundedRect: r, cornerRadius: k), with: .color(c)) }
        private func panel(_ r: CGRect) { box(r, Theme.well.ui, 8); g.stroke(Path(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8), with: .color(.white.opacity(0.09)), lineWidth: 1) }
        private func text(_ s: String, _ p: CGPoint, _ size: Double, _ c: Color = Theme.text.ui, _ w: Font.Weight = .medium) { g.draw(Text(s).font(.system(size: size, weight: w)).foregroundColor(c), at: p) }
        /// Always the same for the same number, between 0 and 1.
        private func noise(_ i: Int) -> Double { let x = sin(Double(i) * 127.1 + 11.7) * 43758.5453; return x - x.rounded(.down) }
        private func loud(_ i: Int, _ seed: Int) -> Double { let a = Double(i) / 9; return (0.25 + 0.75 * abs(sin(a + Double(seed)) * sin(a * 0.37 + Double(seed) * 2))) * (0.55 + 0.45 * noise(i + seed * 97)) }
        private func wave(_ r: CGRect, _ c: Color, seed: Int, upTo: Double = 1, gap: Double = 3) {
            var p = Path(); let n = Int(r.width / gap)
            for i in 0..<max(n, 0) where Double(i) / Double(n) <= upTo { let x = r.minX + (Double(i) + 0.5) * gap, h = r.height * 0.46 * loud(i, seed); p.move(to: CGPoint(x: x, y: r.midY - h)); p.addLine(to: CGPoint(x: x, y: r.midY + h)) }
            g.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: gap * 0.6, lineCap: .round))
        }
        private func playhead(_ x: Double, _ r: CGRect) { box(CGRect(x: x - 0.75, y: r.minY, width: 1.5, height: r.height), Theme.playhead.ui, 0) }

        /// Clips starting in time, one scene after another.
        private func grid(_ r: CGRect) {
            let columns = 4, rows = 5, w = (r.width - 74) / Double(columns), h = r.height / Double(rows), full: [[Int]] = [[0, 1], [0, 1, 2], [0, 1, 2, 3], [1, 3], [0, 2, 3]]
            let turn = turn(8), scene = Int(turn / 1.6) % rows, into = (turn / 1.6).truncatingRemainder(dividingBy: 1), blink = into > 0.72 && Int(t * 6) % 2 == 0
            for y in 0..<rows {
                for x in 0..<columns {
                    let c = CGRect(x: r.minX + Double(x) * w, y: r.minY + Double(y) * h, width: w - 4, height: h - 4)
                    guard full[y].contains(x) else { box(c, Theme.well.ui, 4); continue }
                    let on = y == scene, next = y == (scene + 1) % rows && blink
                    box(c, color(x).opacity(on || next ? 1 : 0.45), 4)
                    if on { box(CGRect(x: c.minX, y: c.maxY - 4, width: c.width * into, height: 4), .white, 0); box(CGRect(x: c.minX + 10, y: c.midY - 5, width: 10, height: 10), Theme.ink.ui, 1) }
                    else { g.fill(Path { p in p.move(to: CGPoint(x: c.minX + 10, y: c.midY - 6)); p.addLine(to: CGPoint(x: c.minX + 20, y: c.midY)); p.addLine(to: CGPoint(x: c.minX + 10, y: c.midY + 6)); p.closeSubpath() }, with: .color(Theme.ink.ui)) }
                }
                let s = CGRect(x: r.maxX - 66, y: r.minY + Double(y) * h, width: 66, height: h - 4); box(s, (y == scene ? Theme.control : Theme.raised).ui, 4); text(["Intro", "Verse", "Drop", "Break", "Outro"][y], CGPoint(x: s.midX, y: s.midY), 13)
            }
        }
        private func song(_ r: CGRect) {
            panel(r); let top = 26.0, rows = 6, h = (r.height - top - 10) / Double(rows), head = r.width * 0.17, lane = r.width - head - 20, bars = 8.0
            for b in 0...Int(bars) { let x = r.minX + head + 10 + lane * Double(b) / bars; box(CGRect(x: x, y: r.minY + 8, width: 1, height: r.height - 16), .white.opacity(0.07), 0) }
            let parts: [[(Double, Double)]] = [[(0, 4), (4, 4)], [(1, 3), (4, 4)], [(2, 6)], [(0, 2), (3, 2), (6, 2)], [(4, 4)], [(2, 2), (5, 3)]], cycle = turn(12)
            for i in 0..<rows {
                let y = r.minY + top + Double(i) * h, on = ease((cycle - Double(i) * 0.28) / 0.7), out = 1 - ease((cycle - 11.3) / 0.6); var g = g; g.opacity = on * out
                g.fill(Path(roundedRect: CGRect(x: r.minX + 8, y: y + 3, width: head - 6, height: h - 6), cornerRadius: 5), with: .color(Theme.raised.ui)); g.fill(Path(roundedRect: CGRect(x: r.minX + 8, y: y + 3, width: 4, height: h - 6), cornerRadius: 2), with: .color(color(i)))
                for (k, c) in parts[i].enumerated() {
                    let since: Double = cycle - 0.5 - Double(i) * 0.28 - Double(k) * 0.35, w: Double = lane * c.1 / bars * ease(since / 0.6), x: Double = r.minX + head + 11 + lane * c.0 / bars
                    let q = CGRect(x: x, y: y + 3, width: max(w - 2, 0), height: h - 6); guard q.width > 3 else { continue }
                    g.fill(Path(roundedRect: q, cornerRadius: 4), with: .color(color(i).opacity(0.38))); g.stroke(Path(roundedRect: q, cornerRadius: 4), with: .color(color(i)), lineWidth: 1)
                    var s = Stage(g: g, t: t); s.clip(q); if i % 2 == 0, i > 0 { s.wave(q.insetBy(dx: 4, dy: 4), color(i), seed: i + k) } else { for n in 0..<Int(q.width / 13) { s.box(CGRect(x: q.minX + 6 + Double(n) * 13, y: q.minY + 5 + (q.height - 13) * (i == 0 ? Double(n % 2) : noise(n + i * 31)), width: 9, height: 3), color(i), 1.5) } }
                }
            }
            if cycle > 2.6, cycle < 11.4 { playhead(r.minX + head + 10 + lane * (cycle - 2.6) / 8.8, r.insetBy(dx: 0, dy: 8)) }
        }
        private mutating func clip(_ r: CGRect) { var c = g; c.clip(to: Path(roundedRect: r, cornerRadius: 4)); self = Stage(g: c, t: t) }

        private func takes(_ r: CGRect) {
            let c = turn(11), h = r.height * 0.19, gap = r.height * 0.05, best = CGRect(x: r.minX, y: r.minY, width: r.width, height: h * 1.35), pick = [(0.0, 0.3, 1), (0.3, 0.55, 0), (0.55, 0.8, 2), (0.8, 1.0, 1)]
            panel(best); let chosen = (c - 6.4) / 0.45
            for i in 0..<3 {
                let q = CGRect(x: r.minX, y: r.minY + h * 1.35 + gap * 1.4 + Double(i) * (h + gap), width: r.width, height: h), upTo = min(max((c - Double(i) * 2) / 1.8, 0), 1); panel(q); guard upTo > 0 else { continue }
                wave(q.insetBy(dx: 8, dy: 4), chosen > 0 ? Theme.faint.ui.opacity(0.6) : color(i + 1), seed: i + 3, upTo: upTo)
                if upTo < 1 { let x = q.minX + 8 + (q.width - 16) * upTo; box(CGRect(x: x, y: q.minY, width: 2, height: q.height), Theme.record.ui, 0); g.fill(Path(ellipseIn: CGRect(x: q.maxX - 18, y: q.minY + 8, width: 8, height: 8)), with: .color(Theme.record.ui.opacity(turn(1) < 0.6 ? 1 : 0.35))) }
            }
            for (k, p) in pick.enumerated() where chosen > Double(k) {
                let on = ease(chosen - Double(k)), inside = r.insetBy(dx: 8, dy: 0), x = inside.minX + inside.width * p.0, w = inside.width * (p.1 - p.0), from = r.minY + h * 1.35 + gap * 1.4 + Double(p.2) * (h + gap)
                box(CGRect(x: x + 1, y: from + 2, width: w - 2, height: h - 4), color(p.2 + 1).opacity(0.25), 4)
                var s = Stage(g: g, t: t); let y = from + (best.minY - from) * on, height = h + (best.height - h) * on; s.clip(CGRect(x: x, y: y, width: w, height: height)); s.wave(CGRect(x: inside.minX, y: y + 4, width: inside.width, height: height - 8), color(p.2 + 1), seed: p.2 + 3)
            }
        }

        private static let beat: [[Int]] = [[0, 6, 8, 14], [4, 12], [0, 2, 4, 6, 8, 10, 12, 14], [3, 7, 11, 15]]
        private var step: Int { Int(turn(2) / 0.125) }
        private func steps(_ r: CGRect) {
            panel(r); let q = r.insetBy(dx: 10, dy: 10), w = q.width / 16, h = q.height / 4, shown = turn(14) / 0.16
            for a in 0..<4 { for b in 0..<16 {
                let on = Self.beat[a].contains(b) && Double(a * 6 + b) < shown + 6, hot = on && b == step, cell = CGRect(x: q.minX + Double(b) * w, y: q.minY + Double(a) * h, width: w, height: h).insetBy(dx: min(2.5, w * 0.12), dy: min(3, h * 0.12))
                box(cell, on ? color(a).opacity(hot ? 1 : 0.75) : Color.white.opacity(b / 4 % 2 == 0 ? 0.1 : 0.06), 3); if hot { box(cell, .white.opacity(0.35), 3) }
            } }
            playhead(q.minX + q.width * turn(2) / 2, r)
        }
        private func pads(_ r: CGRect, slices: Bool = false) {
            let s = min(r.width, r.height) / 4, c = turn(9)
            for i in 0..<16 {
                let row = 3 - i / 4, q = CGRect(x: r.minX + Double(i % 4) * s, y: r.minY + Double(row) * s, width: s, height: s).insetBy(dx: 4, dy: 4)
                let tint = slices ? color(i / 2) : color(i % 4), filled = !slices || c > 2.6 + Double(i) * 0.1
                let now = slices ? (c > 4.6 && Int((c - 4.6) / 0.25) * 5 % 16 == i) : i < 4 && Self.beat[i].contains(step)
                if now { g.drawLayer { l in l.addFilter(.shadow(color: tint, radius: 12)); l.fill(Path(roundedRect: q, cornerRadius: 7), with: .color(tint)) } }
                else { box(q, filled ? tint.opacity(slices ? 0.42 : 0.22) : Theme.raised.ui, 7); g.stroke(Path(roundedRect: q, cornerRadius: 7), with: .color(filled ? tint.opacity(0.8) : .white.opacity(0.1)), lineWidth: 1) }
            }
        }
        private func chop(_ r: CGRect) {
            panel(r); let q = r.insetBy(dx: 10, dy: 8), c = turn(9), upTo = min(c / 1.4, 1), w = q.width / 16
            wave(q, Theme.accent.ui, seed: 8, upTo: upTo); if upTo < 1 { box(CGRect(x: q.minX + q.width * upTo, y: r.minY, width: 2, height: r.height), Theme.record.ui, 0) }
            for i in 0..<16 where c > 1.8 + Double(i) * 0.05 {
                let now = c > 4.6 && Int((c - 4.6) / 0.25) * 5 % 16 == i; box(CGRect(x: q.minX + Double(i) * w, y: r.minY + 1, width: w, height: r.height - 2), color(i / 2).opacity(now ? 0.6 : 0.16), 0); if i > 0 { box(CGRect(x: q.minX + Double(i) * w, y: r.minY + 1, width: 1, height: r.height - 2), .white.opacity(0.7), 0) }
            }
        }
        private func sound(_ r: CGRect) {
            let top = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.42); panel(top)
            let morph = (sin(t * 0.7) + 1) / 2, open = (sin(t * 0.7 + 1) + 1) / 2; var p = Path()
            for i in 0...160 { let x = Double(i) / 160, ph = (x * 3 + t * 0.35) * 2 * .pi; var y = 0.0; for h in 1...12 { y += sin(ph * Double(h)) / Double(h) * (h == 1 ? 1 : morph * exp(-Double(h) * (0.5 - open * 0.45))) }
                let q = CGPoint(x: top.minX + 12 + (top.width - 24) * x, y: top.midY - y * top.height * 0.22); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } }
            g.stroke(p, with: .color(Theme.accent.ui), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            let names = ["Wave", "Cutoff", "Release", "Chorus"], y = r.minY + r.height * 0.57, k = min(r.width / 4 * 0.52, r.height * 0.17)
            for i in 0..<4 {
                let v = [morph, open, 0.35, 0.6][i], c = CGPoint(x: r.minX + r.width * (Double(i) + 0.5) / 4, y: y); knob(c, k / 2, v); text(names[i], CGPoint(x: c.x, y: c.y + k * 0.78), 11, Theme.secondary.ui)
            }
            keys(CGRect(x: r.minX, y: r.minY + r.height * 0.77, width: r.width, height: r.height * 0.23), lit: [[0, 4, 7], [5, 9, 12], [7, 11, 14], [4, 7, 12]][Int(turn(8) / 2)])
        }
        private func knob(_ c: CGPoint, _ k: Double, _ v: Double) {
            g.fill(Path(ellipseIn: CGRect(x: c.x - k * 0.78, y: c.y - k * 0.78, width: k * 1.56, height: k * 1.56)), with: .color(Theme.raised.ui))
            for (to, c2) in [(1.0, Theme.well.ui), (v, Theme.accent.ui)] { var a = Path(); a.addArc(center: c, radius: k, startAngle: .degrees(135), endAngle: .degrees(135 + 270 * to), clockwise: false); g.stroke(a, with: .color(c2), style: StrokeStyle(lineWidth: 3.5, lineCap: .round)) }
            let a = (135 + 270 * v) * Double.pi / 180; var l = Path(); l.move(to: CGPoint(x: c.x + Foundation.cos(a) * k * 0.25, y: c.y + Foundation.sin(a) * k * 0.25)); l.addLine(to: CGPoint(x: c.x + Foundation.cos(a) * k * 0.65, y: c.y + Foundation.sin(a) * k * 0.65)); g.stroke(l, with: .color(Theme.text.ui), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        private func keys(_ r: CGRect, lit: [Int]) {
            let w = r.width / 14; var n = 0, black: [(Int, Double)] = []
            for p in 0..<24 { let left: Double = r.minX + Double(n) * w; if [1, 3, 6, 8, 10].contains(p % 12) { black.append((p, left)) } else { let x = left + 1; box(CGRect(x: x, y: r.minY, width: w - 2, height: r.height), lit.contains(p) ? Theme.accent.ui : Color(white: 0.9), 3); n += 1 } }
            for (p, x) in black { box(CGRect(x: x - w * 0.3, y: r.minY, width: w * 0.6, height: r.height * 0.6), lit.contains(p) ? Theme.accent.ui : Color(white: 0.08), 2) }
        }
        private static let tuneful: [(Double, Double, Int)] = [(0.03, 0.9, 5), (1.12, 0.8, 7), (1.9, 1.0, 9), (3.08, 0.7, 7), (4.1, 1.2, 4), (4.95, 0.9, 5), (6.12, 0.8, 9), (6.9, 1, 7)]
        private func roll(_ r: CGRect) {
            panel(r); let q = r.insetBy(dx: 8, dy: 8), c = turn(7), snap = ease((c - 2.4) / 0.5), h = q.height / 9
            for i in 0...8 { box(CGRect(x: q.minX + q.width * Double(i) / 8, y: q.minY, width: 1, height: q.height), .white.opacity(0.1), 0) }
            for (i, n) in Self.tuneful.enumerated() where c > Double(i) * 0.2 { let off = (noise(i + 4) - 0.5) * 0.5 * (1 - snap), at = n.0.rounded() + off, x = q.minX + q.width * at / 8, now = c > 3 && Int((c - 3) / 0.5) == i
                box(CGRect(x: x, y: q.minY + q.height - Double(n.2 - 1) * h, width: q.width * n.1 * 0.9 / 8, height: h * 0.85), color(0).opacity(now ? 1 : 0.7), 3) }
            if c > 3 { playhead(q.minX + q.width * (c - 3) / 4, r) }
        }
        private func tune(_ r: CGRect) {
            panel(r); let q = r.insetBy(dx: 8, dy: 8), c = turn(7), n = [2, 3, 5, 4, 3], h = q.height / 6
            for i in 0..<6 { box(CGRect(x: q.minX, y: q.minY + (Double(i) + 0.5) * h, width: q.width, height: 1), .white.opacity(0.08), 0) }
            for (i, p) in n.enumerated() {
                let right = ease((c - 1.8 - Double(i) * 0.4) / 0.4), w = q.width / 5, off = (noise(i + 40) - 0.4) * 1.1 * (1 - right), y = q.minY + q.height - (Double(p) + 0.5 + off) * h, x = q.minX + Double(i) * w + 3, tint = right > 0.9 ? Theme.play.ui : Theme.warning.ui
                box(CGRect(x: x, y: y - h * 0.42, width: w - 6, height: h * 0.84), tint.opacity(0.35), h * 0.4); var l = Path(); for k in 0...30 { let u = Double(k) / 30, z = CGPoint(x: x + 4 + (w - 14) * u, y: y + sin(u * 22) * h * 0.13 * min(u * 3, 1)); if k == 0 { l.move(to: z) } else { l.addLine(to: z) } }; g.stroke(l, with: .color(tint), lineWidth: 2)
            }
        }
        private func bend(_ r: CGRect) {
            panel(r); let q = r.insetBy(dx: 10, dy: 10); box(CGRect(x: q.minX, y: q.midY, width: q.width, height: 1), .white.opacity(0.12), 0); var l = Path()
            for i in 0...120 { let u = Double(i) / 120, s = t - (1 - u) * 4, c = (s + 80).truncatingRemainder(dividingBy: 6), y = c < 2.4 ? sin(c / 2.4 * .pi) : c > 3.2 ? sin((s + 80) * 26) * 0.24 * sin((c - 3.2) / 2.8 * .pi) : 0, z = CGPoint(x: q.minX + q.width * u, y: q.midY - y * q.height * 0.45); if i == 0 { l.move(to: z) } else { l.addLine(to: z) } }
            g.stroke(l, with: .color(Theme.accent.ui), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }
        private func mix(_ r: CGRect) {
            let n = 7, w = r.width / Double(n), pulse = pow(1 - turn(0.5) / 0.5, 1.5)
            for i in 0..<n {
                let last = i == n - 1, q = CGRect(x: r.minX + Double(i) * w, y: r.minY, width: w, height: r.height).insetBy(dx: 4, dy: 0); box(q, (last ? Theme.raised : Theme.panel).ui, 7); box(CGRect(x: q.minX, y: q.maxY - 5, width: q.width, height: 5), last ? Theme.text.ui : color(i), 2)
                knob(CGPoint(x: q.midX, y: q.minY + 28), min(w * 0.24, 15), 0.5 + sin(t * 0.5 + Double(i) * 1.7) * (last ? 0 : 0.35))
                let run = CGRect(x: q.minX, y: q.minY + 62, width: q.width, height: q.height - 84), v = last ? 0.74 : 0.62 + sin(t * 0.8 + Double(i) * 1.3) * 0.16, level = min(v * (0.55 + 0.45 * pulse * (0.6 + 0.4 * noise(Int(t * 8) + i * 19))) * (last ? 1.15 : 1), 0.97)
                let m = CGRect(x: run.minX + q.width * 0.66, y: run.minY, width: q.width * 0.14, height: run.height); box(m, Theme.well.ui, 2); box(CGRect(x: m.minX, y: m.maxY - m.height * level, width: m.width, height: m.height * level), level > 0.9 ? Theme.warning.ui : Theme.play.ui, 2)
                box(CGRect(x: run.minX + q.width * 0.34 - 1.5, y: run.minY, width: 3, height: run.height), .black.opacity(0.6), 1.5); let cap = CGRect(x: run.minX + q.width * 0.16, y: run.maxY - run.height * v - 9, width: q.width * 0.36, height: 18); box(cap, Theme.control.ui, 3); box(CGRect(x: cap.minX, y: cap.midY - 1, width: cap.width, height: 2), .white, 0)
            }
        }
        private func room(_ r: CGRect) {
            let s = min(r.width, r.height), q = CGRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s); panel(q)
            for k in [0.32, 0.62, 0.92] { let d = s * k; g.stroke(Path(ellipseIn: CGRect(x: q.midX - d / 2, y: q.midY - d / 2, width: d, height: d)), with: .color(.white.opacity(0.09)), lineWidth: 1) }
            let head = CGRect(x: q.midX - 17, y: q.midY - 17, width: 34, height: 34); for x in [head.minX - 5, head.maxX - 3] { box(CGRect(x: x, y: q.midY - 9, width: 8, height: 18), Theme.secondary.ui, 4) }; g.fill(Path(ellipseIn: head), with: .color(Theme.control.ui))
            var nose = Path(); nose.move(to: CGPoint(x: q.midX - 6, y: head.minY + 2)); nose.addLine(to: CGPoint(x: q.midX, y: head.minY - 7)); nose.addLine(to: CGPoint(x: q.midX + 6, y: head.minY + 2)); g.fill(nose, with: .color(Theme.control.ui))
            let sounds: [(Double, Double, Double)] = [(0.36, 0.55, 0), (0.42, -0.3, 2.4), (0.22, 0.9, 4), (0.4, 0.2, 5.2)]
            for (i, o) in sounds.enumerated() {
                func at(_ t: Double) -> CGPoint { let a = o.2 + t * o.1; return CGPoint(x: q.midX + Foundation.cos(a) * s * o.0, y: q.midY + Foundation.sin(a) * s * o.0) }
                for k in 1...16 { let p = at(t - Double(k) * 0.07), d = 13.0 * (1 - Double(k) / 18); g.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)), with: .color(color(i).opacity(0.3 * (1 - Double(k) / 17)))) }
                let p = at(t); g.drawLayer { l in l.addFilter(.shadow(color: color(i), radius: 10)); l.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)), with: .color(color(i))) }
            }
        }
        private func score(_ r: CGRect) {
            let page = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.52), film = CGRect(x: r.minX, y: r.minY + r.height * 0.6, width: r.width, height: r.height * 0.4), c = turn(8); box(page, Color(white: 0.95), 5)
            for s in 0..<2 {
                let y = page.minY + page.height * (0.2 + Double(s) * 0.42), d = page.height * 0.055; for i in 0..<5 { box(CGRect(x: page.minX + 14, y: y + Double(i) * d, width: page.width - 28, height: 1), Color(white: 0.45), 0) }
                for i in 0..<8 { let k = s * 8 + i, x = page.minX + 40 + (page.width - 80) * Double(i) / 7, pos = [6, 5, 3, 4, 2, 3, 5, 4, 1, 3, 4, 6, 5, 3, 2, 4][k], ny = y + Double(pos) * d / 2 + d * 0.5, now = Int(c * 2) == k, ink = now ? Theme.accent.ui : Color(white: 0.1), up = pos >= 4
                    g.fill(Path(ellipseIn: CGRect(x: x - d * 0.65, y: ny - d * 0.45, width: d * 1.3, height: d * 0.9)), with: .color(ink)); box(CGRect(x: up ? x + d * 0.5 : x - d * 0.6, y: up ? ny - d * 3 : ny, width: 1.6, height: d * 3), ink, 0) }
            }
            box(film, .black, 5); let w = film.height * 1.15, shift = (t * 26).truncatingRemainder(dividingBy: w); var s = Stage(g: g, t: t); s.clip(film)
            for i in -1...Int(film.width / w) + 1 {
                let id = Int(t * 26 / w) + i + 40, f = CGRect(x: film.minX + Double(i) * w - shift, y: film.minY, width: w, height: film.height), pic = f.insetBy(dx: 4, dy: film.height * 0.16)
                s.g.fill(Path(roundedRect: pic, cornerRadius: 3), with: .linearGradient(Gradient(colors: [Color(hue: 0.62 + 0.05 * noise(id), saturation: 0.5, brightness: 0.45), Color(hue: 0.07, saturation: 0.55, brightness: 0.8)]), startPoint: pic.origin, endPoint: CGPoint(x: pic.minX, y: pic.maxY)))
                let sun = pic.width * 0.2; s.g.fill(Path(ellipseIn: CGRect(x: pic.minX + pic.width * 0.6, y: pic.minY + pic.height * (0.25 + 0.03 * Double(id % 12)), width: sun, height: sun)), with: .color(Color(white: 1, opacity: 0.85))); s.box(CGRect(x: pic.minX, y: pic.minY + pic.height * 0.72, width: pic.width, height: pic.height * 0.28), Color(white: 0.12), 0)
                for k in 0..<5 { for y in [film.minY + film.height * 0.05, film.maxY - film.height * 0.11] { s.box(CGRect(x: f.minX + (Double(k) + 0.3) * w / 5, y: y, width: w * 0.08, height: film.height * 0.06), Color(white: 0.75), 1) } }
            }
        }
        private func share(_ r: CGRect) {
            let c = turn(7), wide = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.34); panel(wide); let p = min(c / 2.2, 1); wave(wide.insetBy(dx: 10, dy: 10), Theme.faint.ui.opacity(0.5), seed: 5); wave(wide.insetBy(dx: 10, dy: 10), Theme.accent.ui, seed: 5, upTo: p)
            let names = ["WAV", "FLAC", "Atmos", "Tracks", "Score", "Movie"], icons = ["waveform", "music.note", "move.3d", "square.stack.3d.up.fill", "music.quarternote.3", "film"], w = r.width / 3, h = r.height * 0.3
            for i in 0..<6 {
                let on = ease((c - 1.9 - Double(i) * 0.16) / 0.55), out = 1 - ease((c - 6.5) / 0.4), q = CGRect(x: r.minX + Double(i % 3) * w, y: r.minY + r.height * 0.4 + Double(i / 3) * h + (1 - on) * -40, width: w, height: h).insetBy(dx: 7, dy: 6); var g = g; g.opacity = on * out
                g.fill(Path(roundedRect: q, cornerRadius: 9), with: .color(Theme.raised.ui)); g.stroke(Path(roundedRect: q, cornerRadius: 9), with: .color(color(i).opacity(0.7)), lineWidth: 1)
                g.draw(Text(Image(systemName: icons[i])).font(.system(size: 24)).foregroundColor(color(i)), at: CGPoint(x: q.midX, y: q.midY - 12)); g.draw(Text(names[i]).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.text.ui), at: CGPoint(x: q.midX, y: q.midY + 22))
            }
        }
    }
}
