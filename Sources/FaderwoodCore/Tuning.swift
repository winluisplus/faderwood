import Foundation

/// One note found in a recording of a voice, and what was done to it. Positions are frames of the original recording.
public struct SungNote: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var start: Int, end: Int
    public var pitch: Double            // as it was sung: a MIDI note with a fraction
    public var shift = 0.0              // semitones
    public var steady = 0.0             // 0...1, how much of the movement within the note is taken out
    public var id: Int { start }
    public var isChanged: Bool { shift != 0 || steady != 0 }
    public static let shiftRange = -12.0...12.0
    public init(start: Int, end: Int, pitch: Double) { self.start = start; self.end = end; self.pitch = pitch }
}

/// The notes that tuning may land on.
public struct Scale: Equatable, Hashable, Sendable {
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
    /// Keeps notes in order, apart and within their limits, whatever a file or an edit says.
    static func tidied(_ notes: [SungNote]) -> [SungNote] {
        var out: [SungNote] = []
        for var n in notes.sorted(by: { $0.start < $1.start }) where n.pitch.isFinite && n.shift.isFinite && n.steady.isFinite && n.start >= 0 {
            if let l = out.last { n.start = max(n.start, l.end) }
            guard n.end > n.start else { continue }
            n.shift = min(max(n.shift, SungNote.shiftRange.lowerBound), SungNote.shiftRange.upperBound); if abs(n.shift) < 0.005 { n.shift = 0 }
            // Few enough digits to come back from a file exactly, so nothing has to be processed again.
            n.shift = (n.shift * 10_000).rounded() / 10_000; n.steady = (min(max(n.steady, 0), 1) * 1_000).rounded() / 1_000; out.append(n)
        }
        return out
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
}
