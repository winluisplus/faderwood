import CoreGraphics
import Foundation

/// How the front of a controller is arranged: groups of controls, side by side or on top of each other, with their share of the room.
public indirect enum ControlBlock: Sendable {
    case pads(Int, Int), knobs(Int, Int), faders(Int), buttons(Int, Int)      // rows, columns
    case screen, touchpad, wheels, strips, stick, dial, space
    case row([(Double, ControlBlock)]), stack([(Double, ControlBlock)])
}

public struct ControllerModel: Identifiable, Sendable {
    public enum Look: Sendable { case dark, light, grey }
    public enum Glow: Sendable { case red, pastel, blue, white, green, amber }
    /// Which pad is number one. Nil where the maker’s order isn’t known, so the app doesn’t light the wrong pad.
    public enum PadOrder: Sendable { case fromBottom, fromTop, launchkey }
    public let id, brand, name: String
    public let keys, lowest: Int                // lowest = the note of the first key, at the usual octave
    public let width, panel, side: Double       // the body is 1 high; `panel` is above the keys and `side` left of them
    public let above, beside: ControlBlock
    public let look: Look, glow: Glow, darkKeys: Bool
    public let padOrder: PadOrder?
    let words: [[String]]                       // any of these, with all its words, is this model
    /// Numbers the knobs and faders send when nobody has changed them.
    public let factoryKnobs, factoryFaders: [Int]
    public let isMixer: Bool                    // one knob and fader for each track
    public let tested: Bool                     // with a real one

    public var layout: ControllerLayout { ControllerLayout(self) }
    public var title: String { "\(brand) \(name)" }
}

public struct ControllerLayout: Sendable {
    public enum Kind: Sendable, Hashable { case whiteKey, blackKey, pad, knob, fader, button, screen, touchpad, wheel, strip, stick, dial }
    public struct Part: Sendable, Equatable { public let kind: Kind, index: Int, frame: CGRect }
    public private(set) var parts: [Part] = []
    public let size: CGSize
    public func count(_ k: Kind) -> Int { parts.reduce(0) { $0 + ($1.kind == k ? 1 : 0) } }
    /// What bends notes: a joystick, wheels or touch strips.
    public var bender: Kind? { [.stick, .wheel, .strip].first { count($0) > 0 } }
    /// The room a kind of control takes up, for a closer look.
    public func bounds(_ kinds: Set<Kind>) -> CGRect? { let r = parts.filter { kinds.contains($0.kind) }.map(\.frame); return r.first.map { r.dropFirst().reduce($0) { $0.union($1) } } }

    init(_ m: ControllerModel) {
        size = CGSize(width: m.width, height: 1)
        let edge = 0.045, hasKeys = m.keys > 0, top = hasKeys ? m.panel : 1
        if top > 0 { place(m.above, CGRect(x: edge, y: edge, width: m.width - edge * 2, height: top - edge * (hasKeys ? 1.6 : 2))) }
        guard hasKeys else { return }
        let y = max(top, 0.08)
        if m.side > 0 { place(m.beside, CGRect(x: edge, y: y, width: m.side - edge * 1.6, height: 1 - y - edge)) }
        let bed = CGRect(x: max(m.side, 0.03), y: y, width: m.width - max(m.side, 0.03) - 0.03, height: 1 - y - 0.03)
        let isBlack = { (p: Int) in [1, 3, 6, 8, 10].contains(p % 12) }, notes = Array(m.lowest..<m.lowest + m.keys)
        let one = bed.width / Double(notes.filter { !isBlack($0) }.count)
        var white = 0, black: [Part] = []
        for (i, p) in notes.enumerated() {
            if isBlack(p) { black.append(Part(kind: .blackKey, index: i, frame: CGRect(x: bed.minX + Double(white) * one - one * 0.3, y: bed.minY, width: one * 0.6, height: bed.height * 0.62))) }
            else { parts.append(Part(kind: .whiteKey, index: i, frame: CGRect(x: bed.minX + Double(white) * one, y: bed.minY, width: one, height: bed.height))); white += 1 }
        }
        parts += black
    }
    private mutating func add(_ k: Kind, _ r: CGRect) { parts.append(Part(kind: k, index: count(k), frame: r)) }
    private mutating func grid(_ k: Kind, _ rows: Int, _ cols: Int, _ r: CGRect, fill: Double, square: Bool) {
        let w = r.width / Double(cols), h = r.height / Double(rows), s = min(w, h)
        // Square controls stay close together when there is more room than they need.
        let stepX = square ? min(w, s * 1.35) : w, stepY = square ? min(h, s * 1.35) : h
        let x = r.midX - stepX * Double(cols) / 2, y = r.midY - stepY * Double(rows) / 2
        for a in 0..<rows { for b in 0..<cols {
            let cell = CGRect(x: x + Double(b) * stepX, y: y + Double(a) * stepY, width: stepX, height: stepY)
            let cw = square ? s * fill : min(w * 0.8, 0.09), ch = square ? s * fill : min(h * 0.6, 0.04)
            add(k, CGRect(x: cell.midX - cw / 2, y: cell.midY - ch / 2, width: cw, height: ch))
        } }
    }
    private mutating func place(_ b: ControlBlock, _ r: CGRect) {
        switch b {
        case .pads(let a, let c): grid(.pad, a, c, r, fill: 0.88, square: true)
        case .knobs(let a, let c): grid(.knob, a, c, r, fill: 0.68, square: true)
        case .buttons(let a, let c): grid(.button, a, c, r, fill: 0, square: false)
        case .faders(let n): let w = r.width / Double(n); for i in 0..<n { let f = min(w * 0.6, 0.075); add(.fader, CGRect(x: r.minX + (Double(i) + 0.5) * w - f / 2, y: r.minY + r.height * 0.04, width: f, height: r.height * 0.92)) }
        case .screen: add(.screen, r.insetBy(dx: r.width * 0.06, dy: r.height * 0.08))
        case .touchpad: add(.touchpad, r.insetBy(dx: r.width * 0.06, dy: r.height * 0.04))
        case .wheels, .strips: let w = min(r.width * 0.3, 0.075), h = min(r.height * 0.86, 0.36); for x in [r.midX - w * 1.3, r.midX + w * 0.3] { add({ if case .wheels = b { return .wheel } else { return .strip } }(), CGRect(x: x, y: r.midY - h / 2, width: w, height: h)) }
        case .stick, .dial: let s = min(r.width, r.height) * 0.72, k: Kind = { if case .stick = b { return .stick } else { return .dial } }(); add(k, CGRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s))
        case .space: break
        case .row(let l): let all = l.reduce(0) { $0 + $1.0 }; var x = r.minX; for (w, b) in l { let d = r.width * w / all; place(b, CGRect(x: x, y: r.minY, width: d, height: r.height).insetBy(dx: 0.012, dy: 0)); x += d }
        case .stack(let l): let all = l.reduce(0) { $0 + $1.0 }; var y = r.minY; for (h, b) in l { let d = r.height * h / all; place(b, CGRect(x: r.minX, y: y, width: r.width, height: d)); y += d }
        }
    }
}

extension ControllerModel {
    /// The key that sent a note. Octave buttons move the keyboard, so notes outside it are brought back by octaves.
    public func key(for pitch: Int) -> Int? {
        guard keys >= 12 else { return nil }
        var i = pitch - lowest; while i < 0 { i += 12 }; while i >= keys { i -= 12 }; return i
    }
    /// How its pads are arranged.
    public var padGrid: (rows: Int, columns: Int)? { columns.map { (layout.count(.pad) / $0, $0) } }
    /// The pad that sent a note, counted the way `layout` counts them: along each row from the top left.
    public func pad(for pitch: Int) -> Int? {
        guard let padOrder, let c = columns, pitch >= 36 else { return nil }
        let count = layout.count(.pad), rows = count / c, n = (pitch - 36) % count
        switch padOrder {
        case .fromTop: return n
        case .fromBottom: return (rows - 1 - n / c) * c + n % c
        case .launchkey: let half = n / 8, k = n % 8; return (k >= 4 ? 0 : 8) + half * 4 + k % 4       // 36–39 bottom left, 40–43 above them, 44–47 to their right
        }
    }
    private var columns: Int? {
        func find(_ b: ControlBlock) -> Int? { switch b { case .pads(_, let c): return c; case .row(let l), .stack(let l): return l.lazy.compactMap { find($0.1) }.first; default: return nil } }
        return find(above) ?? find(beside)
    }
    /// What each knob and fader starts out doing.
    public var knobTargets: [ControlTarget] {
        let n = layout.count(.knob)
        if isMixer { return n == 24 ? (0..<24).map { .strip($0 % 8, [.sendA, .sendB, .pan][$0 / 8]) } : (0..<min(n, 8)).map { .strip($0, .pan) } }
        return Array((Self.knobOrder + (0..<8).map { .strip($0, .volume) }).prefix(n == 9 ? 8 : n))
    }
    public var faderTargets: [ControlTarget] {
        let n = layout.count(.fader)
        return n == 1 ? [.master(.volume)] : (0..<n).map { $0 == 8 ? .master(.volume) : .strip($0, .volume) }
    }
    public static let knobOrder: [ControlTarget] = [.selected(.volume), .selected(.pan), .selected(.sendA), .selected(.sendB), .macro(0), .macro(1), .macro(2), .macro(3)]

    // MARK: Recognising one

    static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "+" }.replacingOccurrences(of: "mkiii", with: "mk3").replacingOccurrences(of: "mkii", with: "mk2") }
    /// The most exact match for the names a controller gives itself, or nil.
    public static func find(name: String, model: String = "", manufacturer: String = "") -> ControllerModel? {
        let said = [plain(name), plain(model)]
        var best: (Int, ControllerModel)?
        for m in all { for w in m.words {
            guard said.contains(where: { s in w.allSatisfy(s.contains) }) else { continue }
            let score = w.joined().count
            // “SE49” or “A-49” could be part of many names, so the maker has to fit too.
            if score < 5, !said.contains(w.joined()), !plain(manufacturer + name).contains(plain(m.brand)) { continue }
            if score > best?.0 ?? 0 { best = (score, m) }
        } }
        return best?.1
    }
    /// The maker of a controller whose model isn’t in the list.
    public static func brand(name: String, manufacturer: String) -> String? {
        let s = plain(manufacturer + name); return brands.first { s.contains(plain($0)) } ?? (s.contains("focusrite") ? "Novation" : s.contains("maudio") ? "M-Audio" : nil)
    }
    public static var brands: [String] { var seen: [String] = []; for m in all where !seen.contains(m.brand) { seen.append(m.brand) }; return seen }
    public static func with(id: String) -> ControllerModel? { all.first { $0.id == id } }
    /// Stands in for anything else.
    public static func other(brand: String?, name: String) -> ControllerModel {
        ControllerModel(id: "other", brand: brand ?? "MIDI controller", name: name, keys: 49, lowest: 36, width: 3.2, panel: 0.42, side: 0.34, above: .row([(3, .faders(8)), (0.8, .screen), (2.6, .knobs(2, 4)), (1.8, .pads(2, 4))]), beside: .wheels,
                        look: .dark, glow: .white, darkKeys: false, padOrder: nil, words: [], factoryKnobs: [], factoryFaders: [], isMixer: false, tested: false)
    }
    public var isKnown: Bool { id != "other" }

    // MARK: The list

    private static func make(_ brand: String, _ name: String, _ words: [[String]], keys: Int = 0, low: Int? = nil, width: Double, panel: Double = 0, side: Double = 0, _ above: ControlBlock = .space, beside: ControlBlock = .wheels,
                             look: Look = .dark, glow: Glow = .white, darkKeys: Bool = false, pads: PadOrder? = nil, knobs: [Int] = [], faders: [Int] = [], mixer: Bool = false, tested: Bool = false) -> ControllerModel {
        let first = low ?? (keys >= 88 ? 21 : keys >= 49 ? 36 : 48)
        return ControllerModel(id: plain(brand + name), brand: brand, name: name, keys: keys, lowest: first, width: width, panel: panel, side: side, above: above, beside: beside, look: look, glow: glow, darkKeys: darkKeys,
                               padOrder: pads, words: words, factoryKnobs: knobs, factoryFaders: faders, isMixer: mixer, tested: tested)
    }
    public static let all: [ControllerModel] = akai + novation + arturia + roland + korg + native + maudio + nektar

    private static let akai: [ControllerModel] = {
        let mpk2: ControlBlock = .row([(0.8, .wheels), (0.7, .buttons(3, 1)), (2, .pads(4, 4)), (1.5, .stack([(1.2, .screen), (1, .buttons(3, 4))])), (2.6, .stack([(1, .knobs(1, 8)), (1.7, .faders(8)), (0.6, .buttons(1, 8))]))])
        return [
            make("Akai", "MPK mini 3", [["mpkmini3"], ["mpkminimk3"]], keys: 25, width: 1.79, panel: 0.5, .row([(0.8, .stack([(1.2, .stick), (1.3, .buttons(3, 2))])), (2.3, .pads(2, 4)), (2.1, .stack([(0.6, .row([(1, .screen), (1.6, .buttons(1, 4))])), (2, .knobs(2, 4))]))]), glow: .red, darkKeys: true, pads: .fromBottom, knobs: Array(70...77), tested: true),
            make("Akai", "MPK mini IV", [["mpkminiiv"], ["mpkmini4"], ["mpkminimk4"]], keys: 25, width: 1.76, panel: 0.52, .stack([(4, .row([(0.9, .wheels), (2.3, .pads(2, 4)), (0.8, .stack([(0.7, .screen), (1, .dial)])), (2.1, .knobs(2, 4))])), (0.7, .buttons(1, 13))]), glow: .red, pads: .fromBottom),
            make("Akai", "MPK mini Plus", [["mpkminiplus"]], keys: 37, width: 2.3, panel: 0.46, .row([(0.7, .wheels), (0.7, .buttons(4, 2)), (2.2, .pads(2, 4)), (0.9, .stack([(1, .screen), (1, .buttons(2, 3))])), (2.1, .knobs(2, 4))]), glow: .red, pads: .fromBottom),
            make("Akai", "MPK mini", [["mpkmini"], ["mpkmini2"], ["mpkminimk2"]], keys: 25, width: 1.75, panel: 0.48, .row([(0.8, .stack([(1.2, .stick), (1.3, .buttons(3, 2))])), (2.4, .pads(2, 4)), (2.1, .knobs(2, 4))]), glow: .red, pads: .fromBottom),
            make("Akai", "MPK225", [["mpk225"]], keys: 25, width: 1.65, panel: 0.5, .row([(0.8, .wheels), (1.7, .stack([(0.8, .screen), (1, .buttons(3, 4))])), (1.9, .knobs(2, 4)), (2.1, .pads(2, 4))]), glow: .red, pads: .fromBottom),
            make("Akai", "MPK249", [["mpk249"]], keys: 49, width: 2.35, panel: 0.5, mpk2, glow: .red, pads: .fromBottom),
            make("Akai", "MPK261", [["mpk261"]], keys: 61, width: 2.8, panel: 0.5, mpk2, glow: .red, pads: .fromBottom),
            make("Akai", "MPD218", [["mpd218"]], width: 1.2, .row([(1, .stack([(2.6, .knobs(3, 2)), (1, .buttons(3, 2))])), (2.4, .pads(4, 4))]), glow: .red, pads: .fromBottom),
            make("Akai", "MPD226", [["mpd226"]], width: 1.24, .row([(1.6, .stack([(0.8, .screen), (2.1, .pads(4, 4))])), (0.35, .buttons(4, 1)), (1.4, .stack([(0.8, .row([(1, .buttons(1, 2)), (1, .dial)])), (0.6, .knobs(1, 4)), (1.2, .faders(4)), (0.6, .buttons(2, 4))]))]), glow: .red, pads: .fromBottom),
            make("Akai", "MPD232", [["mpd232"]], width: 1.6, .row([(1.6, .stack([(0.8, .buttons(3, 4)), (2.1, .pads(4, 4))])), (2.1, .stack([(0.8, .row([(1.4, .screen), (0.7, .dial), (0.9, .buttons(2, 3))])), (0.6, .knobs(1, 8)), (1.2, .faders(8)), (0.6, .buttons(2, 8))]))]), glow: .red, pads: .fromBottom),
            make("Akai", "LPD8", [["lpd8"]], width: 2.0, .row([(1.1, .pads(2, 4)), (1, .knobs(2, 4))]), glow: .red, pads: .fromBottom),
        ]
    }()
    private static let novation: [ControllerModel] = {
        let play: ControlBlock = .stack([(0.8, .knobs(1, 8)), (1.7, .pads(2, 8))]), small: ControlBlock = .row([(1.2, .stack([(1, .screen), (1, .buttons(2, 2))])), (4, play), (0.8, .buttons(3, 2))])
        let big4: ControlBlock = .row([(0.8, .wheels), (0.4, .buttons(3, 1)), (3, .stack([(3, .faders(9)), (0.6, .buttons(1, 9))])), (1, .stack([(1, .screen), (1, .buttons(2, 2))])), (3.2, play), (0.9, .buttons(3, 2))])
        let big3: ControlBlock = .row([(0.8, .wheels), (1, .stack([(1, .screen), (1, .buttons(2, 2))])), (3.2, play), (0.9, .buttons(3, 2)), (3, .stack([(3, .faders(9)), (0.6, .buttons(1, 9))]))])
        let mini: ControlBlock = .row([(0.8, .strips), (0.9, .buttons(3, 2)), (4.2, play), (0.5, .buttons(3, 1))])
        return [
            make("Novation", "Launchkey 25 MK4", [["launchkey", "mk4"], ["launchkey", "mk4", "25"]], keys: 25, width: 2.15, panel: 0.42, side: 0.32, small, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey 37 MK4", [["launchkey", "mk4", "37"]], keys: 37, width: 2.9, panel: 0.42, side: 0.32, small, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey 49 MK4", [["launchkey", "mk4", "49"]], keys: 49, width: 2.75, panel: 0.42, big4, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey 61 MK4", [["launchkey", "mk4", "61"]], keys: 61, width: 3.4, panel: 0.42, big4, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey 25 MK3", [["launchkey", "mk3"], ["launchkey", "mk3", "25"]], keys: 25, width: 2.15, panel: 0.42, side: 0.32, small, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey 37 MK3", [["launchkey", "mk3", "37"]], keys: 37, width: 2.9, panel: 0.42, side: 0.32, small, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey 49 MK3", [["launchkey", "mk3", "49"]], keys: 49, width: 2.95, panel: 0.42, big3, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey 61 MK3", [["launchkey", "mk3", "61"]], keys: 61, width: 3.5, panel: 0.42, big3, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey Mini 25", [["launchkeymini"], ["launchkeymini", "25"]], keys: 25, width: 1.9, panel: 0.47, mini, glow: .pastel, pads: .launchkey),
            make("Novation", "Launchkey Mini 37", [["launchkeymini", "37"]], keys: 37, width: 2.65, panel: 0.47, mini, glow: .pastel, pads: .launchkey),
            make("Novation", "SL MkIII", [["slmk3"]], keys: 49, width: 2.75, panel: 0.5, side: 0.3, .row([(0.8, .buttons(4, 2)), (3, .stack([(0.8, .knobs(1, 8)), (0.8, .screen), (1.8, .pads(2, 8))])), (0.6, .buttons(4, 1)), (2.2, .faders(8))]), glow: .pastel),
            make("Novation", "Launch Control XL", [["launchcontrolxl"], ["lcxl"]], width: 1.02, .row([(4, .stack([(2.4, .knobs(3, 8)), (2, .faders(8)), (0.9, .buttons(2, 8))])), (0.7, .buttons(8, 1))]), mixer: true),
        ]
    }()
    private static let arturia: [ControllerModel] = {
        let lab3: ControlBlock = .row([(0.9, .buttons(3, 2)), (1.9, .pads(2, 4)), (1.5, .buttons(3, 4)), (0.9, .stack([(1.2, .screen), (1, .dial)])), (0.9, .buttons(3, 2)), (3, .stack([(0.8, .knobs(1, 9)), (1.7, .faders(9))]))])
        func lab(_ rows: Int) -> ControlBlock { .row([(0.8, .buttons(3, 2)), (1.8, .pads(rows, 4)), (1.5, .buttons(3, 5)), (1, .stack([(1.2, .screen), (1, .dial)])), (0.7, .buttons(3, 2)), (3, .stack([(0.8, .knobs(1, 9)), (1.7, .faders(9))]))]) }
        var l = [
            make("Arturia", "MiniLab 3", [["minilab3"], ["minilabmk3"]], keys: 25, width: 1.62, panel: 0.52, .row([(0.9, .stack([(0.7, .buttons(2, 2)), (1.6, .strips)])), (4, .stack([(1.6, .row([(0.7, .stack([(1, .screen), (1, .dial)])), (2.3, .knobs(2, 4)), (1.7, .faders(4))])), (1, .pads(1, 8))]))]), look: .light, glow: .blue, pads: .fromBottom, knobs: [74, 71, 76, 77, 93, 18, 19, 16], faders: [82, 83, 85, 17]),
            make("Arturia", "MiniLab mkII", [["minilabmk2"], ["minilab"]], keys: 25, width: 1.62, panel: 0.5, .row([(0.8, .stack([(0.6, .buttons(1, 3)), (1.6, .strips)])), (4, .stack([(1.7, .knobs(2, 8)), (1, .pads(1, 8))]))]), look: .light, glow: .blue),
        ]
        for (k, w) in [(49, 2.75), (61, 3.35), (88, 4.4)] {
            l.append(make("Arturia", "KeyLab Essential \(k) mk3", [["keylabessential", "\(k)", "mk3"], ["klessential", "\(k)", "mk3"]] + (k == 49 ? [["klessential", "mk3"], ["keylabessential", "mk3"]] : []), keys: k, width: w, panel: 0.42, side: 0.3, lab3, look: .light, glow: .blue))
            l.append(make("Arturia", "KeyLab \(k) mk3", [["keylab", "\(k)", "mk3"], ["kl", "\(k)", "mk3"]], keys: k, width: w, panel: 0.44, side: 0.3, lab(3), look: .light, glow: .blue))
            l.append(make("Arturia", "KeyLab \(k) mkII", [["keylab", "\(k)", "mk2"], ["keylabmk2", "\(k)"]], keys: k, width: w, panel: 0.46, side: 0.3, lab(4), look: .light, glow: .blue))
            l.append(make("Arturia", "KeyLab Essential \(k)", [["keylabessential", "\(k)"]] + (k == 49 ? [["keylabessential"]] : []), keys: k, width: w, panel: 0.42, side: 0.3, lab3, look: .light, glow: .blue))
        }
        return l + [
            make("Arturia", "KeyStep", [["keystep"], ["arturiakeystep32"]], keys: 32, width: 3.1, panel: 0.36, .row([(0.7, .strips), (5, .buttons(2, 12))]), look: .light, glow: .blue),
            make("Arturia", "BeatStep", [["beatstep"]], width: 2.4, .row([(0.9, .stack([(1, .dial), (1, .buttons(3, 2))])), (4, .stack([(1.4, .knobs(2, 8)), (2, .pads(2, 8))]))]), look: .light, glow: .blue),
        ]
    }()
    private static let roland: [ControllerModel] = {
        let pro: ControlBlock = .row([(0.9, .stack([(1, .screen), (1, .buttons(2, 3))])), (2.7, .stack([(1.2, .knobs(1, 9)), (0.7, .buttons(1, 9))])), (2, .faders(9)), (1.6, .pads(2, 4)), (1.5, .space)])
        let hand: ControlBlock = .stack([(1.2, .buttons(4, 3)), (1, .stick)])
        return [
            make("Roland", "A-88MKII", [["a88mk2"]], keys: 88, width: 5.6, panel: 0, side: 0.78, beside: .stack([(1.2, .pads(2, 4)), (1.2, .knobs(2, 4)), (0.9, .row([(1, .buttons(2, 2)), (1, .stick)]))]), glow: .pastel),
            make("Roland", "A-49", [["a49"]], keys: 49, width: 4.2, panel: 0, side: 0.62, beside: .stack([(0.8, .buttons(1, 3)), (1.1, .knobs(1, 2)), (0.7, .buttons(1, 3)), (1.4, .stick)])),
            make("Roland", "A-300PRO", [["a300pro"], ["apro"]], keys: 32, low: 41, width: 2.15, panel: 0.42, side: 0.32, pro, beside: hand, glow: .red),
            make("Roland", "A-500PRO", [["a500pro"]], keys: 49, width: 3.2, panel: 0.42, side: 0.36, pro, beside: hand, glow: .red),
            make("Roland", "A-800PRO", [["a800pro"]], keys: 61, width: 3.8, panel: 0.42, side: 0.36, pro, beside: hand, glow: .red),
        ]
    }()
    private static let korg: [ControllerModel] = {
        var l = [
            make("Korg", "nanoKONTROL2", [["nanokontrol2"]], width: 3.9, .row([(1.1, .buttons(3, 5)), (4, .row((0..<8).map { _ in (1, .row([(0.5, .buttons(3, 1)), (1, .stack([(0.75, .knobs(1, 1)), (1.6, .faders(1))]))])) }))]), knobs: Array(16...23), faders: Array(0...7), mixer: true),
            make("Korg", "nanoKEY Studio", [["nanokeystudio"]], keys: 25, width: 1.72, panel: 0.52, .stack([(4, .row([(1.7, .knobs(2, 4)), (1.3, .touchpad), (1.7, .pads(2, 4))])), (0.6, .buttons(1, 12))]), darkKeys: true),
            make("Korg", "nanoPAD2", [["nanopad2"]], width: 3.9, .row([(1.1, .touchpad), (0.5, .buttons(3, 1)), (4, .pads(2, 8))])),
            make("Korg", "nanoKEY2", [["nanokey2"]], keys: 25, width: 3.9, panel: 0, side: 0.42, beside: .buttons(3, 2), darkKeys: true),
        ]
        for (k, w) in [(25, 2.8), (37, 3.9), (49, 4.6), (61, 5.4)] { l.append(make("Korg", "microKEY \(k)", [["microkey", "\(k)"], ["microkey2", "\(k)"]] + (k == 25 ? [["microkey"]] : []), keys: k, width: w, panel: 0, side: k == 25 ? 0.3 : 0.42, beside: k == 25 ? .stack([(1, .stick), (1, .buttons(2, 1))]) : .wheels)) }
        return l
    }()
    private static let native: [ControllerModel] = {
        let a: ControlBlock = .row([(1.6, .buttons(3, 4)), (0.7, .screen), (3.2, .knobs(1, 8)), (1.4, .row([(1, .buttons(3, 2)), (0.8, .dial)]))])
        let s: ControlBlock = .row([(1.6, .buttons(4, 3)), (3.6, .stack([(1.5, .row([(1, .screen), (1, .screen)])), (0.9, .knobs(1, 8))])), (1.4, .row([(0.8, .buttons(3, 2)), (1, .dial)]))])
        var l: [ControllerModel] = []
        for (k, w) in [(25, 1.75), (49, 3.0), (61, 3.6)] { l.append(make("Native Instruments", "Komplete Kontrol A\(k)", [["kompletekontrola\(k)"]], keys: k, width: w, panel: 0.38, side: 0.32, a, knobs: Array(14...21))) }
        l.append(make("Native Instruments", "Komplete Kontrol M32", [["kompletekontrolm32"]], keys: 32, low: 41, width: 2.85, panel: 0.46, .row([(0.7, .strips), (1.3, .buttons(3, 4)), (0.7, .screen), (3, .knobs(1, 8)), (0.8, .dial)]), knobs: Array(14...21)))
        for (k, w) in [(49, 2.8), (61, 3.35), (88, 4.4)] { l.append(make("Native Instruments", "Kontrol S\(k)", [["kompletekontrols\(k)"], ["kontrols\(k)"]], keys: k, width: w, panel: 0.44, side: 0.32, s)) }
        return l + [make("Native Instruments", "Maschine Mikro", [["maschinemikro"]], width: 1.75, .row([(1.2, .stack([(1, .row([(1, .screen), (0.8, .dial)])), (0.4, .strips), (1.4, .buttons(5, 4))])), (1.1, .pads(4, 4))]), glow: .pastel)]
    }()
    private static let maudio: [ControllerModel] = {
        let play: ControlBlock = .stack([(0.8, .knobs(1, 8)), (1.7, .pads(2, 8))])
        let pro: ControlBlock = .row([(2.8, .stack([(3, .faders(9)), (0.6, .buttons(1, 9))])), (1.6, .stack([(1.2, .screen), (1, .buttons(2, 5))])), (3.2, play)]), five: ControlBlock = .row([(2.7, .stack([(3, .faders(9)), (0.6, .buttons(1, 9))])), (1.3, .stack([(1, .screen), (1, .buttons(2, 4))])), (1.8, .knobs(2, 4)), (1.8, .pads(2, 4))])
        var l = [make("M-Audio", "Oxygen Pro Mini", [["oxygenpromini"]], keys: 32, low: 41, width: 2.15, panel: 0.47, .row([(0.7, .wheels), (1.2, .stack([(1, .screen), (1, .buttons(2, 3))])), (1.8, .stack([(1, .knobs(1, 4)), (1.7, .faders(4))])), (2.2, .pads(2, 4))]), glow: .pastel),
                 make("M-Audio", "Oxygen Pro 25", [["oxygenpro25"]], keys: 25, width: 1.9, panel: 0.45, side: 0.32, .row([(1.4, .stack([(1, .screen), (1, .buttons(2, 4))])), (3.2, play)]), glow: .pastel),
                 make("M-Audio", "Oxygen 25", [["oxygen25"]], keys: 25, width: 1.9, panel: 0.42, side: 0.32, .row([(0.4, .faders(1)), (1.2, .stack([(1, .screen), (1, .buttons(2, 3))])), (1.8, .knobs(2, 4)), (1.8, .pads(2, 4))]), glow: .red)]
        for (k, w) in [(49, 2.95), (61, 3.55)] {
            l.append(make("M-Audio", "Oxygen Pro \(k)", [["oxygenpro\(k)"]], keys: k, width: w, panel: 0.43, side: 0.32, pro, glow: .pastel))
            l.append(make("M-Audio", "Oxygen \(k)", [["oxygen\(k)"]], keys: k, width: w, panel: 0.42, side: 0.32, five, glow: .red))
        }
        for (k, w) in [(49, 4.3), (61, 5), (88, 6)] { l.append(make("M-Audio", "Keystation \(k)", [["keystation\(k)"]], keys: k, width: w, panel: 0, side: 0.72, beside: .row([(0.5, .faders(1)), (1, .stack([(1, .buttons(3, 2)), (1.2, .wheels)]))]))) }
        return l
    }()
    private static let nektar: [ControllerModel] = {
        let lx: ControlBlock = .row([(2.9, .stack([(3, .faders(9)), (0.7, .buttons(1, 9))])), (1.2, .stack([(1.2, .screen), (1, .buttons(2, 4))])), (1.8, .stack([(3, .knobs(2, 4)), (0.7, .buttons(1, 6))])), (1.8, .pads(2, 4))])
        var l = [make("Nektar", "Impact LX25+", [["impactlx25"], ["lx25"]], keys: 25, width: 1.85, panel: 0.46, side: 0.32, .row([(0.4, .faders(1)), (1.2, .stack([(1.2, .screen), (1, .buttons(2, 3))])), (1.8, .knobs(2, 4)), (1.8, .pads(2, 4))]), look: .grey, glow: .green)]
        for (k, w) in [(49, 2.9), (61, 3.5), (88, 4.6)] { l.append(make("Nektar", "Impact LX\(k)+", [["impactlx\(k)"], ["lx\(k)"]], keys: k, width: w, panel: 0.44, side: 0.32, lx, look: .grey, glow: .green)) }
        for (k, w) in [(49, 4.2), (61, 5)] { l.append(make("Nektar", "Impact GX\(k)", [["impactgx\(k)"], ["gx\(k)"]], keys: k, width: w, panel: 0.26, side: 0.38, .row([(0.5, .knobs(1, 1)), (3, .buttons(1, 8)), (3, .space)]))) }
        for (k, w) in [(25, 2.4), (49, 4.3), (61, 5.1)] { l.append(make("Nektar", "SE\(k)", [["se\(k)"]], keys: k, width: w, panel: 0, side: 0.58, beside: .row([(0.5, .faders(1)), (1, .stack([(0.7, .buttons(2, 2)), (1.2, .wheels)]))]))) }
        return l
    }()
}
