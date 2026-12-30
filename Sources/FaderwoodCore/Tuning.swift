import Foundation

/// One note found in a recording, and what was done to it. Positions are frames of the original recording.
public struct SungNote: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var start: Int, end: Int
    public var pitch: Double            // as it was sung: a MIDI note with a fraction
    public var shift = 0.0              // semitones
    public var steady = 0.0             // 0...1, how much of the movement within the note is taken out
    public var key: Int?                // for a note inside chords: the nearest MIDI note as recorded. Such notes may sound together
    public var id: Int { key.map { -(start * 128 + $0) - 1 } ?? start }
    public var isChanged: Bool { shift != 0 || steady != 0 }
    public static let shiftRange = -12.0...12.0
    public init(start: Int, end: Int, pitch: Double, key: Int? = nil) { self.start = start; self.end = end; self.pitch = pitch; self.key = key }
}

/// The notes that tuning may land on.
public struct Scale: Codable, Equatable, Hashable, Sendable {
    public var root: Int, minor: Bool
    public static let names = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    public static let all = (0..<12).map { Scale(root: $0, minor: false) } + (0..<12).map { Scale(root: $0, minor: true) }
    public var name: String { Self.names[root] + (minor ? " minor" : " major") }
    public init(root: Int, minor: Bool) { self.root = root; self.minor = minor }
    public func contains(_ p: Int) -> Bool { (minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]).contains(((p - root) % 12 + 12) % 12) }
    /// The closest note, in this scale if there is one.
    public static func nearest(_ pitch: Double, in scale: Scale?) -> Double {
        let c = Int(pitch.rounded()); guard let scale else { return Double(c) }
        return (c - 3...c + 3).filter(scale.contains).map(Double.init).min { abs($0 - pitch) < abs($1 - pitch) } ?? Double(c)
    }
}

extension AudioContent {
    /// The clip’s own transposition, which every note gets on top.
    public var transposition: Double { Double(transpose) + Double(cents) / 100 }
    public var isTuned: Bool { tuning.contains(where: \.isChanged) }
    /// The notes are those inside chords, not of one voice.
    public var isChordTuned: Bool { tuning.first?.key != nil }
    /// Keeps notes in order, apart and within their limits, whatever a file or an edit says.
    public static func tidied(_ notes: [SungNote]) -> [SungNote] {
        var out: [SungNote] = [], last: [Int: Int] = [:]; let chords = notes.first?.key != nil
        for var n in notes.sorted(by: { ($0.start, $0.key ?? 0) < ($1.start, $1.key ?? 0) }) where (n.key != nil) == chords && (0...127).contains(n.key ?? 0) && n.pitch.isFinite && n.shift.isFinite && n.steady.isFinite && n.start >= 0 {
            if let l = last[n.key ?? 0] { n.start = max(n.start, l) }
            guard n.end > n.start else { continue }
            last[n.key ?? 0] = n.end
            n.shift = min(max(n.shift, SungNote.shiftRange.lowerBound), SungNote.shiftRange.upperBound); if abs(n.shift) < 0.005 { n.shift = 0 }
            // Few enough digits to come back from a file exactly, so nothing has to be processed again.
            n.shift = (n.shift * 10_000).rounded() / 10_000; n.steady = (min(max(n.steady, 0), 1) * 1_000).rounded() / 1_000; out.append(n)
        }
        return chords ? out.sorted { ($0.start, $0.key ?? 0) < ($1.start, $1.key ?? 0) } : out
    }
}
extension Project {
    /// Changes the notes of a recording. `found` are the notes as they were detected, used the first time.
    public mutating func editTuning(_ id: UUID, found: [SungNote], _ f: (inout [SungNote]) -> Void) {
        withClip(id) { c in
            guard case .audio(var a) = c.content else { return }
            var n = a.tuning.isEmpty ? found : a.tuning; f(&n); n = AudioContent.tidied(n)
            a.tuning = n == found ? [] : n; c.content = .audio(a)
        }
    }
    /// Looks for chords or for one voice. The notes of the other kind are forgotten.
    public mutating func setChords(_ id: UUID, _ on: Bool) { withClip(id) { c in if case .audio(var a) = c.content { a.chords = on; if a.isChordTuned != on { a.tuning = [] }; c.content = .audio(a) } } }
}
