import Foundation

public struct SFZRegion: Codable, Equatable, Sendable {
    public var sample = ""
    public var lokey = 0, hikey = 127, lovel = 0, hivel = 127
    public var root = 60.0, tune = 0.0, volume = 0.0, pan = 0.0
    public var attack = 0.0, hold = 0.0, decay = 0.0, sustain = 100.0, release = 0.001
    public var keytrack = 100.0, veltrack = 100.0
    public var offset = 0, end: Int?, loopStart: Int?, loopEnd: Int?, loopMode: String?
    public var group = 0, offBy = 0, seqPosition = 1, seqLength = 1
    public var lorand = 0.0, hirand = 1.0, trigger = "attack"
    public var reversed = false
    public init() {}
}

/// Reads the common subset of the SFZ instrument format.
public enum SFZ {
    public static func note(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let l = Array(s.lowercased())
        guard let f = l.first, let base = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11][f] else { return nil }
        var i = 1, n = base
        if i < l.count, l[i] == "#" { n += 1; i += 1 } else if i < l.count, l[i] == "b" { n -= 1; i += 1 }
        guard let o = Int(String(l[i...])) else { return nil }
        return n + (o + 1) * 12
    }

    /// `include` returns the text of a file named relative to the instrument.
    public static func parse(_ text: String, include: (String) -> String? = { _ in nil }) -> [SFZRegion] {
        var defines: [(String, String)] = []
        let flat = expand(text, include, &defines, 0)
        var scopes: [String: [String: String]] = [:], path = "", offset = 0, regions: [SFZRegion] = []
        let all = sections(flat)
        var controllers: [Int: Double] = [:]      // resting value of each MIDI controller
        for (header, ops) in all where header == "control" {
            for (k, v) in ops {
                if k.hasPrefix("set_cc"), let n = Int(k.dropFirst(6)), let x = Double(v) { controllers[n] = x }
                if k.hasPrefix("set_hdcc"), let n = Int(k.dropFirst(8)), let x = Double(v) { controllers[n] = x * 127 }
            }
        }
        for (header, ops) in all {
            switch header {
            case "control":
                path = ops["default_path"] ?? path
                offset = Int(ops["note_offset"] ?? "").map { $0 } ?? offset
            case "global": scopes = ["global": ops]
            case "master": scopes["master"] = ops; scopes["group"] = nil
            case "group": scopes["group"] = ops
            case "region":
                var merged = scopes["global"] ?? [:]
                for s in ["master", "group"] { merged.merge(scopes[s] ?? [:]) { $1 } }
                merged.merge(ops) { $1 }
                if let r = region(merged, path, offset, controllers) { regions.append(r) }
            default: break
            }
        }
        return regions
    }

    /// Keeps at most `layers` velocity layers per key range and stretches them to cover the gaps.
    public static func thin(_ all: [SFZRegion], layers: Int, takes: Int = 3) -> [SFZRegion] {
        let regions = all.filter { $0.seqPosition <= takes }.map { r -> SFZRegion in var r = r; r.seqLength = min(r.seqLength, takes); return r }
        struct Key: Hashable { let lo, hi, seq: Int; let trigger: String }
        var out: [SFZRegion] = []
        for (_, group) in Dictionary(grouping: regions, by: { Key(lo: $0.lokey, hi: $0.hikey, seq: $0.seqPosition, trigger: $0.trigger) }) {
            let sorted = group.sorted { $0.hivel < $1.hivel }
            guard sorted.count > layers else { out += sorted; continue }
            var low = 0
            for i in 1...layers {
                var r = sorted[i * sorted.count / layers - 1]
                r.lovel = low; low = r.hivel + 1; out.append(r)
            }
        }
        return out.sorted { ($0.lokey, $0.lovel, $0.seqPosition, $0.sample) < ($1.lokey, $1.lovel, $1.seqPosition, $1.sample) }
    }

    private static func expand(_ text: String, _ include: (String) -> String?, _ defines: inout [(String, String)], _ depth: Int) -> String {
        guard depth < 8 else { return "" }
        let bare = text.replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "#include", with: "\n#include").replacingOccurrences(of: "#define", with: "\n#define")
        var out = ""
        for raw in bare.split(separator: "\n") {
            var line = String(raw)
            if let c = line.range(of: "//") { line = String(line[..<c.lowerBound]) }
            // The name in a definition is never expanded, or redefining it would rename it instead.
            let defining = line.split(whereSeparator: \.isWhitespace).first == "#define"
            if !defining { for (k, v) in defines { line = line.replacingOccurrences(of: k, with: v) } }
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if words.first == "#define", words.count >= 3 {
                let value = defines.reduce(words[2]) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
                defines.removeAll { $0.0 == words[1] }; defines.append((words[1], value)); defines.sort { $0.0.count > $1.0.count }
            } else if words.first == "#include", let a = line.firstIndex(of: "\""), let b = line.lastIndex(of: "\""), a < b {
                let name = String(line[line.index(after: a)..<b])
                if let t = include(name) { out += expand(t, include, &defines, depth + 1) + "\n" }
            } else { out += line + "\n" }
        }
        return out
    }

    private static let token = try! NSRegularExpression(pattern: #"<(\w+)>|(\w+)=(.*?)(?=\s+\w+=|\s*<\w+>|\s*\n|\s*$)"#)
    private static func sections(_ text: String) -> [(String, [String: String])] {
        var out: [(String, [String: String])] = []
        let ns = text as NSString
        token.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            if m.range(at: 1).location != NSNotFound { out.append((ns.substring(with: m.range(at: 1)).lowercased(), [:])) }
            else if !out.isEmpty { out[out.count - 1].1[ns.substring(with: m.range(at: 2)).lowercased()] = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces) }
        }
        return out
    }

    private static func region(_ o: [String: String], _ path: String, _ shift: Int, _ controllers: [Int: Double]) -> SFZRegion? {
        guard let sample = o["sample"], !sample.hasPrefix("*") else { return nil }
        // Layers that start on a pedal or controller movement are not supported; leaving them in would play them on every note.
        if o.keys.contains(where: { $0.hasPrefix("on_locc") || $0.hasPrefix("on_hicc") || $0.hasPrefix("start_locc") }) { return nil }
        for (k, v) in o where k.hasPrefix("locc") || k.hasPrefix("hicc") {
            guard let c = Int(k.dropFirst(4)), let limit = Double(v) else { continue }
            let rest = controllers[c] ?? 0
            if k.hasPrefix("lo") ? rest < limit : rest > limit { return nil }
        }
        // Key switches: keep the default articulation only.
        if let last = o["sw_last"].flatMap(note), let first = o["sw_default"].flatMap(note), last != first { return nil }
        func n(_ k: String) -> Int? { o[k].flatMap(note).map { $0 + shift } }
        func d(_ k: String, _ v: Double) -> Double { o[k].flatMap(Double.init) ?? v }
        func i(_ k: String) -> Int? { o[k].flatMap { Int($0) ?? Double($0).map(Int.init) } }
        var r = SFZRegion()
        r.sample = (path + sample).replacingOccurrences(of: "\\", with: "/")
        if let k = n("key") { r.lokey = k; r.hikey = k; r.root = Double(k) }
        r.lokey = n("lokey") ?? r.lokey; r.hikey = n("hikey") ?? r.hikey
        if let k = n("pitch_keycenter") { r.root = Double(k) }
        guard r.hikey >= 0, r.lokey <= 127, r.lokey <= r.hikey else { return nil }
        r.lovel = i("lovel") ?? 0; r.hivel = i("hivel") ?? 127
        r.tune = d("tune", d("pitch", 0)) + d("transpose", 0) * 100
        r.volume = d("volume", 0) + d("group_volume", 0) + d("master_volume", 0) + d("global_volume", 0)
        if let a = o["amplitude"].flatMap(Double.init) { r.volume += a > 0 ? 20 * log10(a / 100) : -120 }
        r.pan = d("pan", 0)
        r.attack = d("ampeg_attack", 0); r.hold = d("ampeg_hold", 0); r.decay = d("ampeg_decay", 0)
        r.sustain = d("ampeg_sustain", 100); r.release = d("ampeg_release", 0.03)
        r.keytrack = d("pitch_keytrack", 100); r.veltrack = d("amp_veltrack", 100)
        r.offset = i("offset") ?? 0; r.end = i("end"); r.loopStart = i("loop_start") ?? i("loopstart"); r.loopEnd = i("loop_end") ?? i("loopend")
        r.loopMode = o["loop_mode"] ?? o["loopmode"]
        r.group = i("group") ?? 0; r.offBy = i("off_by") ?? i("offby") ?? 0
        r.seqPosition = i("seq_position") ?? 1; r.seqLength = i("seq_length") ?? 1
        r.lorand = d("lorand", 0); r.hirand = d("hirand", 1); r.trigger = o["trigger"] ?? "attack"
        return r
    }
}
