import AVFoundation
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class MovieTests: XCTestCase {
    private let bar = 3_840
    private func folder() throws -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent("faderwood-movie-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); addTeardownBlock { try? FileManager.default.removeItem(at: u) }; return u }

    /// Grey pictures that get lighter, white for one frame at each flash, with a click at the same moment.
    private func film(_ u: URL, seconds: Double = 4, fps: Int32 = 30, flashes: [Double] = [1, 2.5], sound: Bool = true, soundFrom: Double = 0, aac: Bool = false, scene: Bool = false) async throws {
        let w = try AVAssetWriter(outputURL: u, fileType: u.pathExtension == "mp4" ? .mp4 : .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180]), ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180]); w.add(v)
        var a: AVAssetWriterInput?, x: [Float] = []
        if sound {
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: aac ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000] : [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            w.add(i); a = i; x = [Float](repeating: 0, count: Int((seconds - soundFrom) * 48_000) * 2)
            for f in flashes { for k in 0..<240 { let n = Int((f - soundFrom) * 48_000) + k; if n >= 0, n * 2 + 1 < x.count { let s = Float(sin(Double(k) * 0.4)) * 0.7; x[n * 2] = s; x[n * 2 + 1] = s } } }
        }
        XCTAssertTrue(w.startWriting()); w.startSession(atSourceTime: .zero)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!, n = Int(seconds * Double(fps)); var frame = 0, sent = 0
        while frame < n || sent < x.count / 2 {
            var idle = true
            if frame < n, v.isReadyForMoreMediaData {
                var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &b); CVPixelBufferLockBaseAddress(b!, [])
                let t = Double(frame) / Double(fps), grey = flashes.contains { abs($0 - t) < 0.5 / Double(fps) } ? 255 : 20 + Int32(100 * t / seconds)
                memset(CVPixelBufferGetBaseAddress(b!)!, grey, CVPixelBufferGetDataSize(b!)); if scene { harbour(b!, t / seconds) }; CVPixelBufferUnlockBaseAddress(b!, []); XCTAssertTrue(ad.append(b!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))); frame += 1; idle = false; if frame == n { v.markAsFinished() }
            }
            if let a, sent < x.count / 2, a.isReadyForMoreMediaData {
                let k = min(4_800, x.count / 2 - sent), size = k * 8; var block: CMBlockBuffer?, s: CMSampleBuffer?
                CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block)
                x.withUnsafeBufferPointer { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress! + sent * 2, blockBuffer: block!, offsetIntoDestination: 0, dataLength: size) }
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format.formatDescription, sampleCount: k, presentationTimeStamp: CMTime(value: CMTimeValue(soundFrom * 48_000) + CMTimeValue(sent), timescale: 48_000), packetDescriptions: nil, sampleBufferOut: &s)
                XCTAssertTrue(a.append(s!)); sent += k; idle = false; if sent == x.count / 2 { a.markAsFinished() }
            }
            if idle { try await Task.sleep(nanoseconds: 1_000_000) }
        }
        await w.finishWriting(); XCTAssertEqual(w.status, .completed, "\(String(describing: w.error))")
    }
    /// A boat crossing a harbour as the sun goes down, for the pictures in the guide.
    private func harbour(_ b: CVPixelBuffer, _ k: Double) {
        let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        func fill(_ r: Double, _ g: Double, _ b: Double) { c.setFillColor(red: r, green: g, blue: b, alpha: 1) }
        for y in 0..<110 { let h = Double(y) / 110; fill(0.98 - 0.6 * h - 0.35 * k, 0.62 - 0.25 * h - 0.3 * k, 0.4 + 0.25 * h - 0.1 * k); c.fill(CGRect(x: 0, y: 70 + y, width: 320, height: 1)) }
        fill(1, 0.86, 0.55); c.fillEllipse(in: CGRect(x: 205, y: 95 - 60 * k, width: 44, height: 44)); fill(0.12, 0.24 - 0.08 * k, 0.36 - 0.1 * k); c.fill(CGRect(x: 0, y: 0, width: 320, height: 70))
        let x = 20 + 220 * k; fill(0.95, 0.93, 0.88); c.move(to: CGPoint(x: x + 24, y: 125)); c.addLine(to: CGPoint(x: x + 24, y: 66)); c.addLine(to: CGPoint(x: x + 58, y: 66)); c.fillPath()
        fill(0.35, 0.14, 0.12); c.move(to: CGPoint(x: x, y: 62)); c.addLine(to: CGPoint(x: x + 66, y: 62)); c.addLine(to: CGPoint(x: x + 54, y: 46)); c.addLine(to: CGPoint(x: x + 10, y: 46)); c.fillPath()
    }
    func testWindow() async throws {
        let u = try folder().appendingPathComponent("a.mov"); try await film(u, seconds: 2); let d = Desk(demo: false); defer { d.close() }; let s = d.studio; s.importMovie(u); try await until("the movie") { s.project.movie != nil && !s.importingMovie }
        let w = MovieWindow(s); w.setFrameAutosaveName(""); s.movieWindow = w; w.setFrameOrigin(NSPoint(x: -4_000, y: 0)); w.orderFront(nil); defer { w.orderOut(nil) }
        try await until("a picture") { s.moviePlayer.layer.isReadyForDisplay && !s.moviePlayer.layer.isHidden }; XCTAssertFalse(w.canBecomeKey, "the keyboard stays with the project"); XCTAssertEqual(s.moviePlayer.layer.frame, w.contentView!.bounds); XCTAssertFalse(s.moviePlayer.layer.isHidden)
        w.setContentSize(NSSize(width: 300, height: 300)); w.contentView!.layoutSubtreeIfNeeded(); XCTAssertEqual(s.moviePlayer.layer.frame.width, 300); w.close(); XCTAssertFalse(s.showMovie)
    }
    /// When the picture turns white, and how light every frame is.
    private func flashes(_ u: URL) async throws -> (at: [Double], last: Double) {
        let a = AVURLAsset(url: u), t = try await a.loadTracks(withMediaType: .video)[0], r = try AVAssetReader(asset: a), o = AVAssetReaderVideoCompositionOutput(videoTracks: [t], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: a); r.add(o); r.startReading(); var out: [Double] = [], last = 0.0
        while let s = o.copyNextSampleBuffer() { guard let b = CMSampleBufferGetImageBuffer(s) else { continue }; CVPixelBufferLockBaseAddress(b, .readOnly); let g = CVPixelBufferGetBaseAddress(b)!.load(fromByteOffset: CVPixelBufferGetBytesPerRow(b) * 90 + 640, as: UInt8.self); CVPixelBufferUnlockBaseAddress(b, .readOnly); last = CMSampleBufferGetPresentationTimeStamp(s).seconds; if g > 200 { out.append(last) } }
        return (out, last)
    }
    /// Where each click begins, in samples.
    private func clicks(_ x: [Float]) -> [Int] { var out: [Int] = [], i = 0; while i < x.count { if abs(x[i]) > 0.15 { out.append(i); i += 4_800 } else { i += 1 } }; return out }
    private func sound(_ u: URL) async throws -> [Float] {
        let t = u.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".wav"), n = try await MovieFile.takeSound(u, to: t), b = try LoopPreview.read(AVAudioFile(forReading: t), from: 0, count: n)
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: n))
    }
    /// Lets the app’s own frames run, which `settle` doesn’t while a test waits.
    private func pause(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    private func ready(_ p: MoviePlayer) async throws { try await until("the movie") { p.isReady } }

    func testPlacing() throws {
        XCTAssertEqual(Movie.timecode(0, fps: 25), "00:00:00:00"); XCTAssertEqual(Movie.timecode(3_725.5, fps: 24), "01:02:05:12"); XCTAssertEqual(Movie.timecode(59.999, fps: 29.97), "00:00:59:29"); XCTAssertEqual(Movie.timecode(.nan, fps: 0), "00:00:00:00"); for k in 0..<250 { XCTAssertEqual(String(Movie.timecode(Double(k) / 25, fps: 25).suffix(2)), String(format: "%02d", k % 25)) }
        var p = Project(); let t = p.addTrack(.audio), c = Clip(name: "", start: 0, length: 19_200, content: .audio(AudioContent(file: "a.wav"))); p.withChannel(t) { $0.clips = [c] }; p.movie = Movie(file: "a.mov", name: "a", seconds: 10, fps: 25, sound: c.id)
        XCTAssertEqual(p.movieEnd, 19_200); p.moveMovie(to: 1_920); XCTAssertEqual(p.movie?.start, 1_920); XCTAssertEqual(p.clip(c.id)?.start, 1_920); p.moveMovie(to: -50); XCTAssertEqual(p.movie?.start, 0); XCTAssertEqual(p.clip(c.id)?.start, 0)
        p.trimMovie(start: 3_840); XCTAssertEqual(p.movie!.from, 2, accuracy: 1e-4); XCTAssertEqual(p.movie!.start, 3_840); XCTAssertEqual(p.movieEnd, 19_200, "the rest stays where it is"); p.trimMovie(end: 9_600); XCTAssertEqual(p.movie!.until!, 5, accuracy: 1e-4); XCTAssertEqual(p.movieEnd, 9_600)
        p.trimMovie(start: 99_999); XCTAssertEqual(p.movie!.shown, Movie.shortest, accuracy: 1e-3); p.trimMovie(start: 0); XCTAssertEqual(p.movie?.from, 0); XCTAssertEqual(p.movie?.start, 0); p.trimMovie(end: 99_999); XCTAssertNil(p.movie?.until)
        p.moveMovie(to: 960); p.trimMovie(start: 0); XCTAssertEqual(p.movie?.start, 960, "there’s nothing before its first picture"); p.moveMovie(to: 0)
        p.tempo = 60; XCTAssertEqual(p.movieEnd, 9_600); XCTAssertEqual(p.movieSeconds(atSample: 48_000 * 3), 3, "tempo never stretches it"); XCTAssertEqual(p.songEnd, max(p.contentEnd, 9_600))
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)); XCTAssertEqual(back, p); XCTAssertEqual(p.neededFormat, 7); var none = p; none.movie = nil; XCTAssertEqual(none.neededFormat, 1)
        let wrong: [(inout Movie) -> Void] = [{ (m: inout Movie) in m.seconds = 0 }, { (m: inout Movie) in m.start = -5 }, { (m: inout Movie) in m.from = 11 }, { (m: inout Movie) in m.until = 0 }, { (m: inout Movie) in m.file = "../../x.mov" }]
        for change in wrong { var q = p; change(&q.movie!); let r = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(q)); XCTAssertNil(r.movie); XCTAssertEqual(r.tracks, q.tracks) }
    }
    func testTakingTheSound() async throws {
        let d = try folder()
        let films: [(String, Double, Bool)] = [("a.mov", 0, false), ("late.mov", 0.5, false), ("b.mp4", 0, true)]; for (name, from, aac) in films { let u = d.appendingPathComponent(name); try await film(u, soundFrom: from, aac: aac); let c = clicks(try await sound(u)), want: [Int] = [48_000, 120_000]; XCTAssertEqual(c.count, 2, name); for (g, w) in zip(c, want) { XCTAssertLessThanOrEqual(abs(g - w), aac ? 60 : 3, name) } }
        let silent = d.appendingPathComponent("silent.mov"); try await film(silent, seconds: 1, sound: false); let i = try await MovieFile.info(silent); XCTAssertEqual(i?.hasSound, false); XCTAssertEqual(i!.fps, 30, accuracy: 0.1); XCTAssertEqual(i!.seconds, 1, accuracy: 0.05)
        let junk = d.appendingPathComponent("junk.mov"); try Data(repeating: 7, count: 5_000).write(to: junk); do { _ = try await MovieFile.info(junk); XCTFail("read nonsense") } catch {}
    }
    /// The picture has to stay within a frame of the song, also after a jump.
    func testPictureFollowsTheSong() async throws {
        let u = try folder().appendingPathComponent("a.mov"); try await film(u, seconds: 8); let m = MoviePlayer(); m.open(u); try await ready(m)
        var begun = CACurrentMediaTime(), worst = 0.0
        func run(_ s: Double, from: Double) async throws { begun = CACurrentMediaTime(); worst = 0; while CACurrentMediaTime() - begun < s { let t = CACurrentMediaTime() - begun + from; m.follow(t, playing: true); if CACurrentMediaTime() - begun > 0.4 { worst = max(worst, abs(m.player.currentTime().seconds - (CACurrentMediaTime() - begun + from))) }; try await Task.sleep(nanoseconds: 33_000_000) } }
        try await run(2.5, from: 0.5); XCTAssertLessThan(worst, 0.034); try await run(1.5, from: 5); XCTAssertLessThan(worst, 0.034, "after a jump"); XCTAssertLessThanOrEqual(m.corrections, 1); print("MOVIE", worst, m.corrections)
        m.follow(2.5, playing: false); try await until("the still") { abs(m.player.currentTime().seconds - 2.5) < 0.001 }; XCTAssertEqual(m.player.rate, 0)
        for k in 0..<40 { m.follow(Double(k) * 0.1, playing: false) }; try await until("the last place") { abs(m.player.currentTime().seconds - 3.9) < 0.001 }
        m.follow(nil, playing: true); XCTAssertTrue(m.layer.isHidden); m.follow(1, playing: false); XCTAssertFalse(m.layer.isHidden)
    }
    func testInTheApp() async throws {
        let dir = try folder(), u = dir.appendingPathComponent("Harbour.mov"); try await film(u, seconds: 8, scene: true)
        let d = Desk(); defer { d.close() }; let s = d.studio, before = s.project; s.importAudio([u]); try await until("the movie") { s.project.movie != nil && !s.importingMovie }; try await pause(0.25)
        let m = s.project.movie!; XCTAssertEqual(m.name, "Harbour"); XCTAssertEqual(m.start, 0); XCTAssertEqual(m.seconds, 8, accuracy: 0.05); XCTAssertTrue(s.showMovie); XCTAssertNil(s.notice); XCTAssertTrue(FileManager.default.fileExists(atPath: s.movieURL!.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: u.path))
        let c = s.project.clip(m.sound!)!; XCTAssertEqual(s.project.track(ofClip: c.id)?.name, "Movie Sound"); XCTAssertEqual(Double(c.length), m.seconds * 1_920, accuracy: 60)
        try await pause(1.5); d.shot("movie"); let v = d.find(MovieStrip.self), x = { (t: Int) in s.timeline.x(t) }; XCTAssertNotNil(s.movieFrames.picture(0))
        d.drag(v, (x(4_000), 20), (x(4_000 + bar), 20)); XCTAssertEqual(s.project.movie?.start, bar); XCTAssertEqual(s.project.clip(c.id)?.start, bar, "its sound comes along"); s.undo(); XCTAssertEqual(s.project.movie?.start, 0); XCTAssertEqual(s.project.clip(c.id)?.start, 0)
        d.drag(v, (x(0) + 2, 20), (x(bar), 20)); XCTAssertEqual(s.project.movie!.from, 2, accuracy: 0.01); d.drag(v, (x(s.project.movieEnd) - 3, 20), (x(bar * 3), 20)); XCTAssertEqual(s.project.movieEnd, bar * 3); s.undo(); s.undo(); XCTAssertEqual(s.project.movie, m)
        s.showMovie = false; XCTAssertTrue(d.key("v")); XCTAssertTrue(s.showMovie); try await pause(0.25); XCTAssertEqual(s.moviePlayer.url, s.movieURL)
        s.seek(bar); try await pause(0.5); XCTAssertEqual(s.moviePlayer.player.currentTime().seconds, 2, accuracy: 0.01); s.seek(bar * 9); try await pause(0.25); XCTAssertTrue(s.moviePlayer.layer.isHidden)
        let to = dir.appendingPathComponent("Song.faderwood"); XCTAssertTrue(s.save(to: to)); XCTAssertTrue(FileManager.default.fileExists(atPath: s.movieURL!.path)); XCTAssertTrue(s.openProject(to)); XCTAssertEqual(s.project.movie, m)
        d.window.setContentSize(NSSize(width: 1100, height: 700)); try await pause(0.25); d.shot("movie-small")
        try FileManager.default.moveItem(at: s.movieURL!, to: dir.appendingPathComponent("away.mov")); XCTAssertTrue(s.movieIsMissing); v.needsDisplay = true; try await pause(0.25); s.exportMovie(to: dir.appendingPathComponent("x.mov")); XCTAssertTrue(s.notice?.isError ?? false); XCTAssertNil(s.exportProgress)
        s.removeMovie(); try await pause(0.25); XCTAssertNil(s.project.movie); XCTAssertFalse(s.showMovie); XCTAssertFalse(d.key("v") && s.showMovie); XCTAssertNotNil(s.project.clip(c.id)); XCTAssertEqual(before.movie, nil)
        XCTAssertTrue(s.save()); s.newProject(); let junk = dir.appendingPathComponent("junk.mp4"); try Data(repeating: 7, count: 5_000).write(to: junk); s.importMovie(junk); try await until("the refusal") { !s.importingMovie }; XCTAssertTrue(s.notice?.isError ?? false); XCTAssertNil(s.project.movie)
        d.window.contentView = NSHostingView(rootView: ExportSheet().environmentObject(s).preferredColorScheme(.dark))
    }
    /// The song goes under the picture: every click with its flash, whole and trimmed.
    func testExport() async throws {
        let dir = try folder()
        for ext in ["mov", "mp4"] {
            let u = dir.appendingPathComponent("film." + ext); try await film(u, aac: ext == "mp4"); let d = Desk(demo: false); defer { d.close() }; let s = d.studio
            s.importMovie(u); try await until("the movie") { s.project.movie != nil && !s.importingMovie }; s.edit("") { $0.moveMovie(to: 1_000) }
            for trimmed in [false, true] {
                if trimmed { s.edit("") { $0.trimMovie(start: 1_000 + 960); $0.trimMovie(end: 1_000 + 5_760) } }
                let out = dir.appendingPathComponent("out-\(trimmed)." + ext); s.exportMovie(to: out); try await until("the export") { s.exportProgress == nil }; XCTAssertFalse(s.notice?.isError ?? true, s.notice?.text ?? "")
                let i = try await MovieFile.info(out)!, f = try await flashes(out), c = clicks(try await sound(out)), want = trimmed ? [0.5, 2] : [1, 2.5]; XCTAssertEqual(i.seconds, trimmed ? 2.5 : 4, accuracy: 0.04); XCTAssertEqual(f.at.count, 2, "\(ext) \(trimmed) \(f)"); XCTAssertEqual(c.count, 2)
                for (g, w) in zip(f.at, want) { XCTAssertEqual(g, w, accuracy: 0.018, "\(ext) \(trimmed)") }; for (g, w) in zip(c, want) { XCTAssertEqual(Double(g) / 48_000, w, accuracy: 0.004, "\(ext) \(trimmed)") }; print("EXPORT", ext, trimmed, f.at, c.map { Double($0) / 48_000 })
            }
        }
    }
}
