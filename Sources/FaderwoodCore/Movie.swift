import Foundation

/// The movie a song is made for. It keeps its own speed: tempo changes never stretch it.
public struct Movie: Codable, Equatable, Sendable {
    public var file: String, name: String            // in the project’s Movies folder
    public var seconds: Double, fps: Double          // of the whole file
    public var start = 0                             // where in the song its first shown picture is
    public var from = 0.0                            // seconds left out at the beginning
    public var until: Double?                        // seconds into the file where it stops; nil plays to the end
    public var sound: UUID?                          // the clip with its own sound, which moves along
    public static let shortest = 0.1
    public init(file: String, name: String, seconds: Double, fps: Double, start: Int = 0, sound: UUID? = nil) { self.file = file; self.name = name; self.seconds = seconds; self.fps = fps; self.start = start; self.sound = sound }
    public var shown: Double { max((until ?? seconds) - from, 0) }

    /// Hours, minutes, seconds and frames.
    public static func timecode(_ s: Double, fps: Double) -> String {
        let rate = min(max(fps.isFinite ? fps.rounded() : 25, 1), 240), f = min(max(s.isFinite ? s : 0, 0), 359_999), whole = Int((f + 1e-6).rounded(.down))
        return String(format: "%02d:%02d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60, min(Int((f + 1e-6 - Double(whole)) * rate), Int(rate) - 1))
    }
    /// False when a damaged project says something impossible.
    var isSound: Bool { seconds.isFinite && seconds > 0 && fps.isFinite && start >= 0 && from.isFinite && from >= 0 && from < seconds && (until.map { $0.isFinite && $0 > from && $0 <= seconds } ?? true) && !file.isEmpty && !file.contains("/") && file != ".." }
}

extension Project {
    public var movieEnd: Int { movie.map { m in ticks(samples(m.start) + Int64((m.shown * sampleRate).rounded(.up))) } ?? 0 }
    /// Where the song ends: the last clip or the last picture.
    public var songEnd: Int { max(contentEnd, movieEnd) }
    /// How far into the movie file a place in the song is, also before it begins and after it ends.
    public func movieSeconds(atSample s: Int64) -> Double? { movie.map { Double(s - samples($0.start)) / sampleRate + $0.from } }
    public func movieTick(_ seconds: Double) -> Int? { movie.map { ticks(samples($0.start) + Int64(((seconds - $0.from) * sampleRate).rounded())) } }
    /// Its own sound goes along.
    public mutating func moveMovie(to tick: Int) {
        guard let m = movie else { return }
        let clip = m.sound.flatMap(clip), by = max(tick - m.start, -min(m.start, clip?.start ?? m.start)); guard by != 0 else { return }
        movie!.start += by; if let c = clip { moveClips([c.id], by: by) }
    }
    public mutating func trimMovie(start tick: Int) {
        guard let m = movie, let to = movieSeconds(atSample: samples(max(tick, 0))) else { return }
        let from = min(max(to, 0), (m.until ?? m.seconds) - Movie.shortest); guard from >= 0, let at = movieTick(from), at >= 0 else { return }
        movie!.start = at; movie!.from = from
    }
    public mutating func trimMovie(end tick: Int) {
        guard let m = movie, let to = movieSeconds(atSample: samples(max(tick, 0))) else { return }
        let end = max(to, m.from + Movie.shortest); movie!.until = end >= m.seconds - 0.001 ? nil : end
    }
}

extension ProjectFile {
    public var movies: URL { url.appendingPathComponent("Movies", isDirectory: true) }
    public func freshMovieName(_ from: URL) -> String {
        let base = from.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ":", with: "-"), ext = from.pathExtension
        var name = "\(base).\(ext)", n = 2
        while FileManager.default.fileExists(atPath: movies.appendingPathComponent(name).path) { name = "\(base) \(n).\(ext)"; n += 1 }
        return name
    }
}
