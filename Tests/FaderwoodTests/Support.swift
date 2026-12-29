import XCTest
import FaderwoodDSP
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// Drives the C engine directly, without a sound device.
@MainActor final class Rig {
    let engine: AudioEngine
    let folder: URL
    init() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("faderwood-test-" + UUID().uuidString)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        engine = AudioEngine(library: SoundLibrary(root: folder.appendingPathComponent("Library")))
        engine.open(audioFolder: folder)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Writes a file made of `f(frame)` into the project's audio folder.
    func file(_ name: String, frames: Int, rate: Double = 48_000, _ f: (Int) -> Float) {
        let w = try! WavWriter(folder.appendingPathComponent(name), rate: rate, channels: 1)
        (0..<frames).map(f).withUnsafeBufferPointer { try! w.write($0) }; try! w.close()
    }
    func render(_ frames: Int, chunk: Int = 512) -> (l: [Float], r: [Float]) {
        var l = [Float](repeating: 0, count: frames), r = l, at = 0
        l.withUnsafeMutableBufferPointer { l in r.withUnsafeMutableBufferPointer { r in
            while at < frames { let n = min(chunk, frames - at); ov_render(engine.raw, l.baseAddress! + at, r.baseAddress! + at, Int32(n), 0); at += n; engine.collect() }
        } }
        return (l, r)
    }
    /// A project with no limiter (it delays by 64 samples) and no click.
    static func dry() -> Project { var p = Project(); p.metronome = false; p.master.effects = []; return p }
}
extension Array where Element == Float {
    var peak: Float { map(abs).max() ?? 0 }
    var rms: Float { (reduce(0) { $0 + $1 * $1 } / Float(Swift.max(count, 1))).squareRoot() }
    func onset(_ threshold: Float = 0.001) -> Int? { firstIndex { abs($0) > threshold } }
    /// Fundamental by counting upward zero crossings.
    var pitch: Double { var n = 0, a = -1, b = 0; for i in 1..<count where self[i - 1] < 0 && self[i] >= 0 { n += 1; if a < 0 { a = i }; b = i }; return n > 1 ? Double(n - 1) * 48_000 / Double(b - a) : 0 }
}
/// Waits for something to happen instead of guessing how long it takes. macOS can need a second to start its MIDI service.
@MainActor func until(_ what: String, within limit: Double = 10, file: StaticString = #filePath, line: UInt = #line, _ done: () -> Bool) async throws {
    let end = Date().addingTimeInterval(limit)
    while !done() { if Date() > end { XCTFail("waited \(limit) s for \(what)", file: file, line: line); return }; try await Task.sleep(nanoseconds: 5_000_000) }
}
