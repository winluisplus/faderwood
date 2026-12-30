import Foundation

extension Score {
    /// The score as MusicXML, which notation apps open.
    public func musicXML(title: String) -> String {
        func esc(_ s: String) -> String { String(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" }.map(Character.init)).replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
        let unit = 40, types = ["whole", "half", "quarter", "eighth", "16th", "32nd"]
        var x = """
        <?xml version="1.0" encoding="UTF-8" standalone="no"?>
        <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 3.1 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
        <score-partwise version="3.1"><work><work-title>\(esc(title))</work-title></work><identification><encoding><software>Faderwood</software></encoding></identification><part-list>

        """
        for (i, p) in parts.enumerated() { x += "<score-part id=\"P\(i + 1)\"><part-name>\(esc(p.name))</part-name></score-part>\n" }
        x += "</part-list>\n"
        for (i, p) in parts.enumerated() {
            x += "<part id=\"P\(i + 1)\">\n"
            for (m, b) in bars.enumerated() {
                x += "<measure number=\"\(b.index + 1)\">"
                let new = m == 0 || bars[m - 1].beatsPerBar != b.beatsPerBar || bars[m - 1].beatUnit != b.beatUnit
                if new {
                    x += "<attributes>" + (m == 0 ? "<divisions>\(960 / unit)</divisions><key><fifths>\(p.signs == [.drums] ? 0 : fifths)</fifths></key>" : "") + "<time><beats>\(b.beatsPerBar)</beats><beat-type>\(b.beatUnit)</beat-type></time>"
                    if m == 0 {
                        if p.signs.count > 1 { x += "<staves>\(p.signs.count)</staves>" }
                        for (k, s) in p.signs.enumerated() { x += "<clef" + (p.signs.count > 1 ? " number=\"\(k + 1)\"" : "") + ">" + (s == .drums ? "<sign>percussion</sign>" : s == .bass ? "<sign>F</sign><line>4</line>" : "<sign>G</sign><line>2</line>") + "</clef>" }
                    }
                    x += "</attributes>"
                }
                if i == 0 { for (t, bpm) in tempos.filter({ $0.key >= b.start && $0.key < b.end }).sorted(by: { $0.key < $1.key }) {
                    let v = String(format: "%g", (bpm * 100).rounded() / 100)
                    x += "<direction placement=\"above\"><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>\(v)</per-minute></metronome></direction-type>" + (t > b.start ? "<offset sound=\"yes\">\((t - b.start) / unit)</offset>" : "") + "<sound tempo=\"\(v)\"/></direction>"
                } }
                var voice = 0, moved = false
                for (k, staff) in p.measures[m].staves.enumerated() { for (a, line) in staff.enumerated() {
                    if moved { x += "<backup><duration>\(b.length / unit)</duration></backup>" }; moved = true; voice = k * 4 + a + 1
                    for (n, e) in line.enumerated() {
                        let first = e.triplet != nil && (n == 0 || line[n - 1].triplet != e.triplet), last = e.triplet != nil && (n == line.count - 1 || line[n + 1].triplet != e.triplet)
                        for h in e.isRest ? [nil] : e.heads.map(Optional.some) {
                            let lead = h == e.heads.first
                            x += "<note>"
                            if let h {
                                if !lead { x += "<chord/>" }
                                let octave = Int((Double(h.place) / 7).rounded(.down)), step = Array("CDEFGAB")[h.place - octave * 7]
                                x += p.signs[k] == .drums ? "<unpitched><display-step>\(step)</display-step><display-octave>\(octave)</display-octave></unpitched>" : "<pitch><step>\(step)</step>" + (h.alter != 0 ? "<alter>\(h.alter)</alter>" : "") + "<octave>\(octave)</octave></pitch>"
                            } else { x += e.wholeBar ? "<rest measure=\"yes\"/>" : "<rest/>" }
                            x += "<duration>\(e.length / unit)</duration>"
                            if let h { x += (h.tieIn ? "<tie type=\"stop\"/>" : "") + (h.tieOut ? "<tie type=\"start\"/>" : "") }
                            x += "<voice>\(voice)</voice>"
                            if !e.wholeBar { x += "<type>\(types[e.value.level])</type>" + (e.value.dotted ? "<dot/>" : "") }
                            if let c = h?.accidental { x += "<accidental>\(["flat-flat", "flat", "natural", "sharp", "double-sharp"][min(max(c, -2), 2) + 2])</accidental>" }
                            if e.triplet != nil { x += "<time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification>" }
                            if h?.cross == true { x += "<notehead>x</notehead>" }
                            if p.signs.count > 1 { x += "<staff>\(k + 1)</staff>" }
                            if let g = e.beam, lead, h != nil {
                                let before = n > 0 && line[n - 1].beam == g ? line[n - 1].value.level : 0, after = n + 1 < line.count && line[n + 1].beam == g ? line[n + 1].value.level : 0
                                for l in 3...max(e.value.level, 3) { let a = before >= l, z = after >= l; x += "<beam number=\"\(l - 2)\">\(a && z ? "continue" : z ? "begin" : a ? "end" : before > 0 ? "backward hook" : "forward hook")</beam>" }
                            }
                            let tied = (h?.tieIn == true ? "<tied type=\"stop\"/>" : "") + (h?.tieOut == true ? "<tied type=\"start\"/>" : ""), three = lead || h == nil ? (first ? "<tuplet type=\"start\"/>" : "") + (last ? "<tuplet type=\"stop\"/>" : "") : ""
                            if !(tied + three).isEmpty { x += "<notations>\(tied)\(three)</notations>" }
                            x += "</note>"
                        }
                    }
                } }
                x += "</measure>\n"
            }
            x += "</part>\n"
        }
        return x + "</score-partwise>\n"
    }
}
