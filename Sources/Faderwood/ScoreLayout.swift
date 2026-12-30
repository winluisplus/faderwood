import AppKit
import FaderwoodCore

/// Places a score on lines of a given width and draws it, on screen and on paper alike. Coordinates run downwards.
final class ScoreLayout {
    struct Column { var tick: Int, x: CGFloat }
    struct Line {
        var measures: Range<Int>, lefts: [CGFloat] = [], rights: [CGFloat] = [], columns: [[Column]] = []
        var top: CGFloat = 0, height: CGFloat = 0, staves: [CGFloat] = []        // the highest line of every staff, from the top of all parts
        var names = false
    }
    struct Mark { var ids: [UUID], rect: CGRect, line: Int, staff: Int, place: Int }
    let score: Score, sp: CGFloat, width: CGFloat
    private(set) var lines: [Line] = [], marks: [Mark] = []
    private(set) var height: CGFloat = 0
    private let signs: [Score.Sign], margin: CGFloat
    private var many: Bool { score.parts.count > 1 }

    /// `sp` is the distance between two lines of a staff.
    init(_ s: Score, sp: CGFloat, width: CGFloat) {
        score = s; self.sp = sp; self.width = width; signs = s.parts.flatMap(\.signs); margin = s.parts.count > 1 ? sp * 11 : s.parts.first.map { $0.signs.count > 1 } == true ? sp * 1.6 : 0
        breakLines(); placeStaves(); for i in lines.indices { mark(i) }
    }

    // MARK: Spacing

    private func staves(_ m: Int) -> [[[Score.Event]]] { score.parts.flatMap { $0.measures[m].staves } }
    private func newTime(_ m: Int) -> Bool { m == 0 || score.bars[m].beatsPerBar != score.bars[m - 1].beatsPerBar || score.bars[m].beatUnit != score.bars[m - 1].beatUnit }
    private var head: CGFloat { sp * (4.2 + CGFloat(abs(score.fifths)) * 0.95) }        // clef and key
    /// How wide each moment of a bar wants to be: `fixed` for accidentals, `free` by how long it lasts.
    private func wishes(_ m: Int) -> [(tick: Int, fixed: CGFloat, free: CGFloat)] {
        let b = score.bars[m], all = staves(m).flatMap { $0.flatMap { $0 } }.filter { !$0.wholeBar }, ticks = Array(Set(all.map(\.start) + [b.start])).sorted()
        var signs: [Int: Int] = [:]; for v in staves(m) { var here: [Int: Int] = [:]; for e in v.flatMap({ $0 }) { here[e.start, default: 0] += e.heads.filter { $0.accidental != nil }.count }; for (t, n) in here { signs[t] = max(signs[t] ?? 0, n) } }
        return ticks.enumerated().map { i, t in
            let d = Double((i + 1 < ticks.count ? ticks[i + 1] : b.end) - t)
            return (t, CGFloat(min(signs[t] ?? 0, 3)) * sp * 1.15, sp * CGFloat(1.5 + 0.95 * log2(max(d, 80) / 60)))
        }
    }
    private func breakLines() {
        var m = 0; let n = score.bars.count
        while m < n {
            let left = margin + head; var x = left, k = m, fixed: CGFloat = 0, free: CGFloat = 0, all: [[(tick: Int, fixed: CGFloat, free: CGFloat)]] = []
            while k < n {
                let w = wishes(k), f = w.map(\.fixed).reduce(0, +) + sp * (1.6 + (newTime(k) ? 2.8 : 0)), r = max(w.map(\.free).reduce(0, +), sp * 6)
                if k > m, x + f + r * 0.72 > width { break }          // a little tighter is still easy to read
                x += f + r; fixed += f; free += r; all.append(w); k += 1
            }
            var scale = max((width - left - fixed) / max(free, 1), 0.1); if k == n { scale = min(scale, 1.35) }
            var l = Line(measures: m..<k, names: many); x = left
            for (i, w) in all.enumerated() {
                l.lefts.append(x); x += sp * (0.9 + (newTime(m + i) ? 2.8 : 0)); let start = x; var c: [Column] = []
                for q in w { x += q.fixed; c.append(Column(tick: q.tick, x: x)); x += q.free * scale }
                x = max(x, start + sp * 6 * scale) + sp * 0.7; l.columns.append(c); l.rights.append(x)
            }
            lines.append(l); m = k
        }
    }
    private func placeStaves() {
        var y: CGFloat = 0
        for i in lines.indices {
            let marked = lines[i].measures.contains { m in score.tempos.keys.contains { $0 >= score.bars[m].start && $0 < score.bars[m].end } }
            var at: CGFloat = marked ? sp * 2 : 0, s = 0; lines[i].top = y; lines[i].staves = []
            for (p, part) in score.parts.enumerated() { for (k, sign) in part.signs.enumerated() {
                var top = sign.bottom + 8, low = sign.bottom
                for m in lines[i].measures { for e in part.measures[m].staves[k].flatMap({ $0 }) { for h in e.heads { top = max(top, h.place); low = min(low, h.place) } } }
                at += sp * (k > 0 ? 2.5 : p > 0 ? 3 : 3.5) + CGFloat(top - sign.bottom - 8) * sp / 2 + sp * 1.8
                lines[i].staves.append(at); at += sp * 4 + CGFloat(sign.bottom - low) * sp / 2 + sp * 1.8; s += 1
            } }
            lines[i].height = at + sp * 1.5; y += lines[i].height
        }
        height = y
    }

    // MARK: Finding places

    func y(_ place: Int, _ line: Int, _ staff: Int) -> CGFloat { lines[line].top + lines[line].staves[staff] + 4 * sp - CGFloat(place - signs[staff].bottom) * sp / 2 }
    func line(ofBar m: Int) -> Int? { lines.firstIndex { $0.measures.contains(m) } }
    func x(_ tick: Int, _ line: Int) -> CGFloat? {
        let l = lines[line]; guard let m = l.measures.last(where: { score.bars[$0].start <= tick }), tick < score.bars[m].end || m == l.measures.upperBound - 1 else { return nil }
        let i = m - l.measures.lowerBound, c = l.columns[i]; guard tick < score.bars[m].end else { return l.rights[i] }
        guard let k = c.lastIndex(where: { $0.tick <= tick }) else { return l.lefts[i] }
        let a = c[k], end = k + 1 < c.count ? c[k + 1] : Column(tick: score.bars[m].end, x: l.rights[i])
        return a.x + (end.x - a.x) * CGFloat(tick - a.tick) / CGFloat(max(end.tick - a.tick, 1))
    }
    /// The line that sounds at a moment, and where on it.
    func head(_ tick: Int) -> (line: Int, x: CGFloat)? {
        guard let f = score.bars.first, let e = score.bars.last, tick >= f.start, tick < e.end, let m = score.bars.lastIndex(where: { $0.start <= tick }), let l = line(ofBar: m), let q = x(tick, l) else { return nil }; return (l, q)
    }
    func line(at y: CGFloat) -> Int? { lines.firstIndex { y >= $0.top && y < $0.top + $0.height } }
    func tick(_ x: CGFloat, _ line: Int) -> Int {
        let l = lines[line], i = l.rights.firstIndex { x < $0 } ?? l.rights.count - 1, m = l.measures.lowerBound + i, c = l.columns[i], b = score.bars[m]
        guard let k = c.lastIndex(where: { $0.x <= x }) else { return b.start }
        let end = k + 1 < c.count ? c[k + 1] : Column(tick: b.end, x: l.rights[i]); return min(c[k].tick + Int((x - c[k].x) / max(end.x - c[k].x, 1) * CGFloat(end.tick - c[k].tick)), b.end - 1)
    }
    func staff(at y: CGFloat, _ line: Int) -> Int { let v = y - lines[line].top - 2 * sp; return lines[line].staves.indices.min { abs(lines[line].staves[$0] - v) < abs(lines[line].staves[$1] - v) } ?? 0 }
    func place(at y: CGFloat, _ line: Int, _ staff: Int) -> Int { signs[staff].bottom + Int(((lines[line].top + lines[line].staves[staff] + 4 * sp - y) / (sp / 2)).rounded()) }

    /// Seconds stand on both sides of the stem.
    private func shifted(_ e: Score.Event, up: Bool) -> [Bool] {
        var out = [Bool](repeating: false, count: e.heads.count); let order = up ? Array(e.heads.indices) : e.heads.indices.reversed()
        for (a, b) in zip(order, order.dropFirst()) where abs(e.heads[a].place - e.heads[b].place) <= 1 && !out[a] { out[b] = true }; return out
    }
    private func size(_ v: Score.Value) -> CGSize { CGSize(width: sp * (v.level == 0 ? 1.65 : 1.22), height: sp * 0.98) }
    private func voiceShift(_ e: Score.Event, _ voice: Int, _ voices: [[Score.Event]]) -> CGFloat {
        guard voice == 1, let o = voices[0].first(where: { $0.start == e.start && !$0.isRest }), let low = o.heads.first?.place, let high = e.heads.last?.place, high >= low - 1 else { return 0 }
        return high == low && (o.value.level >= 2) == (e.value.level >= 2) ? 0 : sp * 1.3        // two lines that meet share a head when it looks the same
    }
    private func stemUp(_ e: [Score.Event], _ sign: Score.Sign, voice: Int, of n: Int) -> Bool {
        if n > 1 { return voice == 0 }; if sign == .drums { return true }
        let p = e.flatMap { $0.heads.map(\.place) }, mid = sign.bottom + 4; guard let a = p.min(), let b = p.max() else { return true }; return mid - a > b - mid
    }
    private struct Shape { var e: Score.Event, x: CGFloat, up: Bool, voice: Int, voices: Int }
    /// Everything on one staff in one bar, with its place and the way its stem points.
    private func shapes(_ line: Int, _ m: Int, _ v: [[Score.Event]], _ sign: Score.Sign) -> [[Shape]] {
        let i = m - lines[line].measures.lowerBound, at = Dictionary(uniqueKeysWithValues: lines[line].columns[i].map { ($0.tick, $0.x) })
        return v.enumerated().map { a, es in es.map { e in
            let group = e.beam.map { b in es.filter { $0.beam == b } } ?? [e]
            return Shape(e: e, x: (at[e.start] ?? lines[line].lefts[i]) + (e.isRest ? 0 : voiceShift(e, a, v)), up: stemUp(group, sign, voice: a, of: v.count), voice: a, voices: v.count)
        } }
    }
    private func mark(_ line: Int) {
        for m in lines[line].measures { for (s, v) in staves(m).enumerated() { for q in shapes(line, m, v, signs[s]).flatMap({ $0 }) where !q.e.isRest {
            let z = size(q.e.value), sh = shifted(q.e, up: q.up)
            for (h, off) in zip(q.e.heads, sh) { marks.append(Mark(ids: h.ids, rect: CGRect(x: q.x + (off ? (q.up ? z.width : -z.width) * 0.94 : 0), y: y(h.place, line, s) - z.height / 2, width: z.width, height: z.height), line: line, staff: s, place: h.place)) }
        } } }
    }

    // MARK: Drawing

    struct Ink { var ink: NSColor, faint: NSColor, chosen: NSColor, isChosen: ([UUID]) -> Bool = { _ in false }, isFaint: (Int) -> Bool = { _ in false } }
    func draw(_ i: Int, _ c: CGContext, _ ink: Ink) {
        let l = lines[i], right = l.rights.last ?? width; c.saveGState(); c.setFillColor(ink.ink.cgColor); c.setStrokeColor(ink.ink.cgColor)
        func rule(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { c.fill(CGRect(x: x, y: y, width: w, height: h)) }
        let hair = max(sp * 0.11, 0.5), low = l.top + l.staves.last! + 4 * sp
        for (s, top) in l.staves.enumerated() {
            c.setFillColor(ink.faint.cgColor); for k in 0..<5 { rule(margin, l.top + top + CGFloat(k) * sp - hair / 2, right - margin, hair) }; c.setFillColor(ink.ink.cgColor)
            clef(signs[s], margin + sp * 0.5, l.top + top, c)
            if signs[s] != .drums, score.fifths != 0 {
                let up = score.fifths > 0, places = up ? [38, 35, 39, 36, 33, 37, 34] : [34, 37, 33, 36, 32, 35, 31]
                for k in 0..<min(abs(score.fifths), 7) { accidental(up ? 1 : -1, margin + sp * (3.7 + 0.95 * CGFloat(k)), y(places[k] - (signs[s] == .bass ? 14 : 0), i, s), c) }
            }
        }
        // Bar lines run through the staves of one instrument; one line at the left joins them all.
        var s = 0
        for p in score.parts {
            let a = l.top + l.staves[s], b = l.top + l.staves[s + p.signs.count - 1] + 4 * sp
            for (k, x) in l.rights.enumerated() {
                let end = l.measures.lowerBound + k == score.bars.count - 1; rule(x - hair / 2, a, hair * 1.3, b - a); if end { rule(x - sp * 0.9, a, hair * 1.3, b - a); rule(x - sp * 0.45, a, sp * 0.45 + hair, b - a) }
            }
            if p.signs.count > 1 { brace(margin - sp * 0.35, a, b, c) }
            if l.names { text(p.name, CGRect(x: 0, y: (a + b) / 2 - sp * 1.2, width: margin - sp * 2, height: sp * 2.4), sp * 1.7, ink.ink, .right) }
            s += p.signs.count
        }
        if l.staves.count > 1 { rule(margin, l.top + l.staves[0], hair * 1.3, low - l.top - l.staves[0]) }
        text("\(score.bars[l.measures.lowerBound].index + 1)", CGRect(x: margin, y: l.top + l.staves[0] - sp * 3.4, width: sp * 6, height: sp * 1.8), sp * 1.3, ink.faint, .left)
        for m in l.measures {
            let k = m - l.measures.lowerBound, b = score.bars[m]
            if newTime(m) { for t in l.staves { for (n, dy) in [(b.beatsPerBar, CGFloat(0)), (b.beatUnit, 2)] { digits("\(n)", l.lefts[k] + sp * 2, l.top + t + dy * sp, c, ink.ink) } } }
            for (t, bpm) in score.tempos where t >= b.start && t < b.end { tempo(bpm, x(t, i) ?? l.lefts[k], l.top + sp * 0.9, c, ink.ink) }
            for (s, v) in staves(m).enumerated() { let q = shapes(i, m, v, signs[s]); for (a, line) in q.enumerated() { voice(line, q, a, i, k, s, c, ink) } }
        }
        c.restoreGState()
    }

    private func voice(_ q: [Shape], _ all: [[Shape]], _ a: Int, _ i: Int, _ k: Int, _ s: Int, _ c: CGContext, _ ink: Ink) {
        let l = lines[i], sign = signs[s], mid = sign.bottom + 4, middle = y(mid, i, s), stem = max(sp * 0.13, 0.6)
        func color(_ e: Score.Event, _ ids: [UUID] = []) { let x = !ids.isEmpty && ink.isChosen(ids) ? ink.chosen : ink.isFaint(e.start) ? ink.faint : ink.ink; c.setFillColor(x.cgColor); c.setStrokeColor(x.cgColor) }
        var tips: [CGFloat?] = Array(repeating: nil, count: q.count)
        func ends(_ e: Score.Event, _ up: Bool) -> (near: CGFloat, far: CGFloat) { let t = y(e.heads.last!.place, i, s), b = y(e.heads.first!.place, i, s); return up ? (t, b) : (b, t) }       // where the stem leaves, and the head at its other end
        func stemX(_ h: Shape) -> CGFloat { h.up ? h.x + size(h.e.value).width - stem : h.x }
        // Beams first: they decide how long the stems are.
        for g in Set(q.compactMap(\.e.beam)) {
            let n = q.indices.filter { q[$0].e.beam == g }; guard let f = n.first, let e = n.last, f != e else { continue }
            let up = q[f].up, dir: CGFloat = up ? -1 : 1, x0 = stemX(q[f]), x1 = stemX(q[e]), deep = CGFloat(n.map { q[$0].e.value.level }.max()! - 3) * sp * 0.75
            let y0 = ends(q[f].e, up).near, y1 = ends(q[e].e, up).near, slope = max(min((y1 - y0) * 0.5, sp), -sp) / max(x1 - x0, 1)
            var base = y0 + dir * sp * 3.4
            for j in n { let want = ends(q[j].e, up).near + dir * (sp * 2.7 + deep), have = base + slope * (stemX(q[j]) - x0); if (want - have) * dir > 0 { base += want - have } }
            if (middle - base) * dir > 0 { base = middle }
            func at(_ x: CGFloat) -> CGFloat { base + slope * (x - x0) }
            for j in n { tips[j] = at(stemX(q[j])) }
            color(q[f].e); let thick = sp * 0.5
            func bar(_ a: CGFloat, _ b: CGFloat, _ level: Int) { let d = -dir * CGFloat(level - 3) * sp * 0.75, t = -dir * thick; c.move(to: CGPoint(x: a, y: at(a) + d)); c.addLine(to: CGPoint(x: b + stem, y: at(b) + d)); c.addLine(to: CGPoint(x: b + stem, y: at(b) + d + t)); c.addLine(to: CGPoint(x: a, y: at(a) + d + t)); c.closePath(); c.fillPath() }
            bar(x0, x1, 3)
            for v in 4...5 { var j = 0; while j < n.count {
                guard q[n[j]].e.value.level >= v else { j += 1; continue }; var z = j; while z + 1 < n.count, q[n[z + 1]].e.value.level >= v { z += 1 }
                let a = stemX(q[n[j]]); if z > j { bar(a, stemX(q[n[z]]), v) } else if j > 0 { bar(a - sp * 1.1, a, v) } else { bar(a, a + sp * 1.1, v) }; j = z + 1
            } }
        }
        for (j, h) in q.enumerated() {
            let e = h.e; color(e)
            guard !e.isRest else {
                var shift: CGFloat = h.voices > 1 ? (a == 0 ? -2 : 2) * sp : 0
                if h.voices > 1 { for o in all[1 - a] where !o.e.isRest && o.e.start < e.end && o.e.end > e.start && abs(o.x - h.x) < sp * 2.5 {      // clear of the other voice
                    if a == 0 { shift = min(shift, y(o.e.heads.last!.place, i, s) - sp * 2.3 - middle) } else { shift = max(shift, y(o.e.heads.first!.place, i, s) + sp * 2.3 - middle) }
                } }
                if e.wholeBar { let w = sp * 1.5; c.fill(CGRect(x: (l.lefts[k] + l.rights[k]) / 2 - w / 2 + (newTime(l.measures.lowerBound + k) ? sp * 1.4 : 0), y: middle - sp, width: w, height: sp * 0.5)) } else { rest(e.value, h.x, middle + shift, c) }
                if e.value.dotted { dot(h.x + sp * 1.7, middle + shift - sp * 0.5, c) }; continue
            }
            let z = size(e.value), off = shifted(e, up: h.up), base = sign.bottom, (near, far) = ends(e, h.up); var signsAt: [CGFloat] = []
            for (n, x) in zip(e.heads.indices, off) {
                let d = e.heads[n], yy = y(d.place, i, s), px = h.x + (x ? (h.up ? z.width : -z.width) * 0.94 : 0)
                c.setFillColor(ink.faint.cgColor)
                if d.place > base + 9 { for p in stride(from: base + 10, through: d.place, by: 2) { c.fill(CGRect(x: px - sp * 0.4, y: y(p, i, s) - sp * 0.07, width: z.width + sp * 0.8, height: sp * 0.14)) } }
                if d.place < base - 1 { for p in stride(from: base - 2, through: d.place, by: -2) { c.fill(CGRect(x: px - sp * 0.4, y: y(p, i, s) - sp * 0.07, width: z.width + sp * 0.8, height: sp * 0.14)) } }
                color(e, d.ids); notehead(e.value, d.cross, CGRect(x: px, y: yy - z.height / 2, width: z.width, height: z.height), c)
                if e.value.dotted { dot(h.x + z.width + sp * (0.7 + (off.contains(true) && h.up ? 1.1 : 0)), yy - ((d.place - base) % 2 == 0 ? sp / 2 : 0), c) }
                if let t = d.accidental {        // signs that would touch step aside
                    var column = 0; for (b, o) in signsAt.enumerated() where abs(o - yy) < sp * 2.6 { column = max(column, b % 3 + 1) }; signsAt.append(yy)
                    accidental(t, h.x - sp * (1.2 + 1.05 * CGFloat(min(column, 2))) - (off.contains(true) && !h.up ? z.width : 0), yy, c)
                }
                if d.tieOut {
                    let from = h.x + z.width + sp * 0.15, next = self.x(e.end, i), last = e.end >= score.bars[l.measures.upperBound - 1].end, to = last ? l.rights.last! - sp * 0.2 : (next ?? l.rights.last!) - sp * 0.2, under = h.voices > 1 ? a == 1 : e.heads.count > 1 ? n < e.heads.count / 2 : h.up
                    tie(from, max(to, from + sp), yy, under, c)
                }
                if d.tieIn, k == 0, e.start == score.bars[l.measures.lowerBound].start { tie(h.x - sp * 1.9, h.x - sp * 0.15, yy, h.voices > 1 ? a == 1 : e.heads.count > 1 ? n < e.heads.count / 2 : h.up, c) }
            }
            color(e)
            guard e.value.level >= 1 else { continue }
            let dir: CGFloat = h.up ? -1 : 1, x = stemX(h); var tip = tips[j] ?? near + dir * sp * (3.4 + CGFloat(max(e.value.level - 4, 0)) * 0.7); if tips[j] == nil, (middle - tip) * dir > 0 { tip = middle }
            let from = far - dir * -sp * 0.12; c.fill(CGRect(x: x, y: min(from, tip), width: stem, height: abs(tip - from)))
            if tips[j] == nil, e.value.level >= 3 { for f in 0..<(e.value.level - 2) { flag(x, tip - dir * CGFloat(f) * sp * 0.8, h.up, c) } }
        }
        for t in Set(q.compactMap(\.e.triplet)) {
            let n = q.indices.filter { q[$0].e.triplet == t }; guard let f = n.first, let z = n.last else { continue }
            let up = h(q, n), x0 = q[f].x, x1 = q[z].x + sp * 1.2, joined = n.count > 1 && n.allSatisfy { q[$0].e.beam != nil && q[$0].e.beam == q[f].e.beam }; color(q[f].e)
            let tops = n.map { j -> CGFloat in q[j].e.isRest ? (up ? middle - sp * 1.5 : middle + sp * 1.5) : tips[j] ?? ends(q[j].e, up).near + (up ? -1 : 1) * sp * 3.4 }, edge = up ? min(tops.min()!, middle - sp * 2) - sp * 1.1 : max(tops.max()!, middle + sp * 2) + sp * 1.1
            text("3", CGRect(x: (x0 + x1) / 2 - sp, y: edge - sp * 0.85, width: sp * 2, height: sp * 1.7), sp * 1.35, ink.isFaint(q[f].e.start) ? ink.faint : ink.ink, .center, italic: true)
            if !joined { let w = max(sp * 0.1, 0.5), d = up ? sp * 0.6 : -sp * 0.6; c.setLineWidth(w); c.move(to: CGPoint(x: x0, y: edge + d)); c.addLine(to: CGPoint(x: x0, y: edge)); c.addLine(to: CGPoint(x: (x0 + x1) / 2 - sp * 0.8, y: edge)); c.move(to: CGPoint(x: (x0 + x1) / 2 + sp * 0.8, y: edge)); c.addLine(to: CGPoint(x: x1, y: edge)); c.addLine(to: CGPoint(x: x1, y: edge + d)); c.strokePath() }
        }
    }
    private func h(_ q: [Shape], _ n: [Int]) -> Bool { n.first { !q[$0].e.isRest }.map { q[$0].up } ?? true }

    // MARK: Symbols

    private func notehead(_ v: Score.Value, _ cross: Bool, _ r: CGRect, _ c: CGContext) {
        if cross { let d = r.insetBy(dx: r.width * 0.1, dy: r.height * 0.06); c.setLineWidth(sp * 0.2); c.move(to: d.origin); c.addLine(to: CGPoint(x: d.maxX, y: d.maxY)); c.move(to: CGPoint(x: d.minX, y: d.maxY)); c.addLine(to: CGPoint(x: d.maxX, y: d.minY)); c.strokePath(); return }
        c.saveGState(); c.translateBy(x: r.midX, y: r.midY); c.rotate(by: v.level == 0 ? 0 : -0.35); let e = CGRect(x: -r.width * (v.level == 0 ? 0.5 : 0.52), y: -r.height * (v.level == 0 ? 0.5 : 0.42), width: r.width * (v.level == 0 ? 1 : 1.04), height: r.height * (v.level == 0 ? 1 : 0.84))
        c.addEllipse(in: e)
        if v.level < 2 { if v.level == 0 { c.rotate(by: 0.9); c.addEllipse(in: CGRect(x: -sp * 0.42, y: -sp * 0.27, width: sp * 0.84, height: sp * 0.54)) } else { c.addEllipse(in: e.insetBy(dx: sp * 0.1, dy: sp * 0.23)) }; c.fillPath(using: .evenOdd) } else { c.fillPath() }
        c.restoreGState()
    }
    private func dot(_ x: CGFloat, _ y: CGFloat, _ c: CGContext) { c.fillEllipse(in: CGRect(x: x - sp * 0.2, y: y - sp * 0.2, width: sp * 0.4, height: sp * 0.4)) }
    private func flag(_ x: CGFloat, _ y: CGFloat, _ up: Bool, _ c: CGContext) {
        let d: CGFloat = up ? 1 : -1; func p(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: x + a * sp, y: y + b * d * sp) }
        c.move(to: p(0, 0)); c.addCurve(to: p(0.85, 2.6), control1: p(0.15, 1.05), control2: p(1.55, 1.35)); c.addCurve(to: p(0, 0.85), control1: p(1.05, 1.65), control2: p(0.35, 1.05)); c.closePath(); c.fillPath()
    }
    private func tie(_ a: CGFloat, _ b: CGFloat, _ y: CGFloat, _ under: Bool, _ c: CGContext) {
        let d: CGFloat = under ? 1 : -1, w = b - a, y0 = y + d * sp * 0.65, h = min(sp * 1.1, sp * 0.45 + w * 0.06)
        c.move(to: CGPoint(x: a, y: y0)); c.addCurve(to: CGPoint(x: b, y: y0), control1: CGPoint(x: a + w * 0.25, y: y0 + d * h), control2: CGPoint(x: b - w * 0.25, y: y0 + d * h)); c.addCurve(to: CGPoint(x: a, y: y0), control1: CGPoint(x: b - w * 0.25, y: y0 + d * (h - sp * 0.22)), control2: CGPoint(x: a + w * 0.25, y: y0 + d * (h - sp * 0.22))); c.fillPath()
    }
    /// `y` is the middle line.
    private func rest(_ v: Score.Value, _ x: CGFloat, _ y: CGFloat, _ c: CGContext) {
        func p(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: x + a * sp, y: y + b * sp) }
        switch v.level {
        case 0: c.fill(CGRect(x: x, y: y - sp, width: sp * 1.5, height: sp * 0.5))
        case 1: c.fill(CGRect(x: x, y: y - sp * 0.5, width: sp * 1.5, height: sp * 0.5))
        case 2:
            c.move(to: p(0.28, -1.5))
            let turns: [[CGFloat]] = [[0.5, -1.2, 0.95, -0.85, 0.98, -0.6], [0.98, -0.4, 0.58, -0.15, 0.58, 0.1], [0.58, 0.35, 0.85, 0.6, 1.08, 0.88], [0.75, 0.7, 0.45, 0.75, 0.45, 1], [0.45, 1.2, 0.6, 1.35, 0.75, 1.5], [0.35, 1.35, 0, 1.05, 0.08, 0.78], [0.15, 0.52, 0.45, 0.48, 0.7, 0.58], [0.45, 0.35, 0.08, 0.05, 0.08, -0.15], [0.12, -0.4, 0.48, -0.6, 0.48, -0.85], [0.48, -1.05, 0.35, -1.3, 0.28, -1.5]]
            for t in turns { c.addCurve(to: p(t[4], t[5]), control1: p(t[0], t[1]), control2: p(t[2], t[3])) }; c.fillPath()
        default:
            let n = v.level - 2, top: CGFloat = n > 2 ? -1.5 : -0.5, low = top + CGFloat(n) + 0.95; c.setLineWidth(sp * 0.14)
            func edge(_ b: CGFloat) -> CGFloat { 1.05 - (b - top) * 0.28 }
            c.move(to: p(edge(top), top - 0.1)); c.addLine(to: p(edge(low), low)); c.strokePath()
            for k in 0..<n { let b = top + CGFloat(k), r = edge(b), l = r - 0.95; c.fillEllipse(in: CGRect(x: x + l * sp, y: y + (b - 0.25) * sp, width: sp * 0.5, height: sp * 0.5)); c.move(to: p(l + 0.2, b + 0.15)); c.addQuadCurve(to: p(r, b - 0.1), control: p(l + 0.65, b + 0.4)); c.strokePath() }
        }
    }
    private static let symbols: (CTFont) = CTFontCreateWithName("Apple Symbols" as CFString, 100, nil)
    private static func glyph(_ u: UInt32) -> CGPath? { var ch = Array(String(UnicodeScalar(u)!).utf16), g = [CGGlyph](repeating: 0, count: ch.count); return CTFontGetGlyphsForCharacters(symbols, &ch, &g, ch.count) ? CTFontCreatePathForGlyph(symbols, g[0], nil) : nil }
    private static let paths: [UInt32: CGPath] = Dictionary(uniqueKeysWithValues: [0x1D11E, 0x1D122, 0x266F, 0x266D, 0x266E, 0x1D12A, 0x1D12B].compactMap { u in glyph(u).map { (u, $0) } })
    /// Draws a symbol `height` tall with its top left corner at a point.
    private func symbol(_ u: UInt32, _ x: CGFloat, _ top: CGFloat, height: CGFloat, _ c: CGContext) {
        guard let p = Self.paths[u] else { return }; let r = p.boundingBoxOfPath, k = height / r.height
        c.saveGState(); c.translateBy(x: x, y: top); c.scaleBy(x: k, y: -k); c.translateBy(x: -r.minX, y: -r.maxY); c.addPath(p); c.fillPath(); c.restoreGState()
    }
    private func accidental(_ a: Int, _ x: CGFloat, _ y: CGFloat, _ c: CGContext) {
        switch a {
        case 1: symbol(0x266F, x, y - sp * 1.35, height: sp * 2.7, c); case -1: symbol(0x266D, x, y - sp * 1.7, height: sp * 2.3, c); case 0: symbol(0x266E, x, y - sp * 1.35, height: sp * 2.7, c)
        case 2...: symbol(0x1D12A, x, y - sp * 0.5, height: sp, c)
        default: symbol(0x266D, x - sp * 0.65, y - sp * 1.7, height: sp * 2.3, c); symbol(0x266D, x, y - sp * 1.7, height: sp * 2.3, c)
        }
    }
    private func clef(_ s: Score.Sign, _ x: CGFloat, _ top: CGFloat, _ c: CGContext) {
        switch s { case .treble: symbol(0x1D11E, x, top - sp * 1.45, height: sp * 7.1, c); case .bass: symbol(0x1D122, x, top, height: sp * 3.2, c)
        case .drums: for k in 0..<2 { c.fill(CGRect(x: x + sp * (0.5 + 0.8 * CGFloat(k)), y: top + sp, width: sp * 0.45, height: sp * 2)) } }
    }
    private func brace(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGContext) {
        let m = (a + b) / 2, w = sp * 0.95
        for (e, _) in [(a, 0), (b, 1)] { c.move(to: CGPoint(x: x, y: e)); c.addCurve(to: CGPoint(x: x - w, y: m), control1: CGPoint(x: x - w * 1.3, y: e + (m - e) * 0.35), control2: CGPoint(x: x + w * 0.35, y: e + (m - e) * 0.75)); c.addCurve(to: CGPoint(x: x, y: e), control1: CGPoint(x: x + w * 0.75, y: e + (m - e) * 0.7), control2: CGPoint(x: x - w * 0.75, y: e + (m - e) * 0.4)); c.fillPath() }
    }
    private func text(_ s: String, _ r: CGRect, _ size: CGFloat, _ color: NSColor, _ side: NSTextAlignment, italic: Bool = false) {
        let p = NSMutableParagraphStyle(); p.alignment = side; p.lineBreakMode = .byTruncatingTail
        let f = italic ? NSFont(name: "Times New Roman Bold Italic", size: size) ?? .systemFont(ofSize: size) : NSFont(name: "Times New Roman", size: size) ?? .systemFont(ofSize: size)
        (s as NSString).draw(in: r, withAttributes: [.font: f, .foregroundColor: color, .paragraphStyle: p])
    }
    private func digits(_ s: String, _ x: CGFloat, _ top: CGFloat, _ c: CGContext, _ color: NSColor) {
        let f = CTFontCreateWithName("Times New Roman Bold" as CFString, sp * 3, nil), k = CTFontGetCapHeight(f), size = sp * 3 * (sp * 1.9 / max(k, 1)), a = NSAttributedString(string: s, attributes: [.font: CTFontCreateWithName("Times New Roman Bold" as CFString, size, nil), .foregroundColor: color]), l = CTLineCreateWithAttributedString(a), w = CTLineGetTypographicBounds(l, nil, nil, nil)
        c.saveGState(); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1); c.textPosition = CGPoint(x: x - w / 2, y: top + sp * 1.95); CTLineDraw(l, c); c.restoreGState()
    }
    private func tempo(_ bpm: Double, _ x: CGFloat, _ y: CGFloat, _ c: CGContext, _ color: NSColor) {
        c.setFillColor(color.cgColor); let k = sp * 0.8; c.saveGState(); c.translateBy(x: x + k * 0.5, y: y + k * 1.75); c.rotate(by: -0.35); c.fillEllipse(in: CGRect(x: -k * 0.55, y: -k * 0.4, width: k * 1.1, height: k * 0.8)); c.restoreGState(); c.fill(CGRect(x: x + k * 0.93, y: y - k * 0.9, width: max(k * 0.13, 0.5), height: k * 2.6))
        text("= " + tempoText(bpm), CGRect(x: x + sp * 1.4, y: y - sp * 0.35, width: sp * 14, height: sp * 2.2), sp * 1.6, color, .left)
    }
}

/// Pages for the printer, as a PDF.
enum ScorePages {
    static func pdf(_ s: Score, title: String, paper: CGSize) -> Data? {
        guard !s.bars.isEmpty, !s.parts.isEmpty else { return nil }
        let edge: CGFloat = 42, foot: CGFloat = 30, first: CGFloat = 46, w = paper.width - edge * 2, h = paper.height - edge * 2 - foot
        var sp: CGFloat = s.parts.count > 4 ? 4.4 : 5.6, l = ScoreLayout(s, sp: sp, width: w)
        while let tall = l.lines.map(\.height).max(), tall > h - first, sp > 1.6 { sp *= 0.85; l = ScoreLayout(s, sp: sp, width: w) }       // even the largest score fits its page
        let data = NSMutableData(); var box = CGRect(origin: .zero, size: paper)
        guard let to = CGDataConsumer(data: data), let c = CGContext(consumer: to, mediaBox: &box, [kCGPDFContextTitle: title, kCGPDFContextCreator: "Faderwood"] as CFDictionary) else { return nil }
        let g = NSGraphicsContext(cgContext: c, flipped: true), ink = ScoreLayout.Ink(ink: .black, faint: NSColor(white: 0.25, alpha: 1), chosen: .black), centre = NSMutableParagraphStyle(); centre.alignment = .center; centre.lineBreakMode = .byTruncatingTail
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g; defer { NSGraphicsContext.restoreGraphicsState() }
        var i = 0, page = 1
        while i < l.lines.count {
            c.beginPDFPage(nil); c.saveGState(); c.translateBy(x: 0, y: paper.height); c.scaleBy(x: 1, y: -1)
            var y = edge
            if page == 1 { (title as NSString).draw(in: CGRect(x: edge, y: edge - 6, width: w, height: 32), withAttributes: [.font: NSFont(name: "Times New Roman", size: 24) ?? .systemFont(ofSize: 24), .paragraphStyle: centre, .foregroundColor: NSColor.black]); y += first }
            repeat { let t = l.lines[i]; c.saveGState(); c.translateBy(x: edge, y: y - t.top); l.draw(i, c, ink); c.restoreGState(); y += t.height; i += 1 } while i < l.lines.count && y + l.lines[i].height <= edge + h
            ("\(page)" as NSString).draw(in: CGRect(x: edge, y: paper.height - edge - 8, width: w, height: 16), withAttributes: [.font: NSFont(name: "Times New Roman", size: 10) ?? .systemFont(ofSize: 10), .paragraphStyle: centre, .foregroundColor: NSColor.black])
            c.restoreGState(); c.endPDFPage(); page += 1
        }
        c.closePDF(); return data as Data
    }
}
