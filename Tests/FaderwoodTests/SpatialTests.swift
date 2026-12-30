import AVFoundation
import XCTest
import FaderwoodDSP
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class SpatialTests: XCTestCase {
    /// One track holding a second and a half of a 440 Hz tone, placed as told.
    private func song(_ rig: Rig, _ place: Place?, f: Double = 440, seconds: Double = 1.5) -> Project {
        rig.engine.forget(file: "tone.wav"); rig.file("tone.wav", frames: Int(seconds * 48_000)) { Float(sin(2 * .pi * f * Double($0) / 48_000)) * 0.25 }
        var p = Rig.dry(); p.spatial = true; p.tempo = 120
        let t = p.addTrack(.audio, name: "Tone & <co>"); p.withChannel(t) { $0.place = place; $0.clips = [Clip(name: "a", start: 0, length: Int(seconds * 1920), content: .audio(AudioContent(file: "tone.wav")))] }
        return p
    }
    private func read(_ u: URL) throws -> [[Float]] {
        let f = try AVAudioFile(forReading: u), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b); return (0..<Int(b.format.channelCount)).map { Array(UnsafeBufferPointer(start: b.floatChannelData![$0], count: Int(b.frameLength))) }
    }
    private func export(_ rig: Rig, _ p: Project, _ f: AudioEngine.ExportFormat, _ name: String = "out") async throws -> (URL, LoudnessMeter) {
        let u = rig.folder.appendingPathComponent(name + ".wav"); return (u, try await rig.engine.export(p, from: 0, to: p.contentEnd, format: f, url: u) { _ in })
    }

    func testEverySpotIsEquallyLoud() {
        for layout in [OV_SPATIAL_5_1, OV_SPATIAL_7_1, OV_SPATIAL_7_1_4] {
            let l = Int32(layout.rawValue), n = Int(ov_spatial_channels(l))
            func gains(_ x: Float, _ y: Float, _ z: Float) -> [Float] { var g = [Float](repeating: 9, count: n); ov_spatial_gains(l, x, y, z, &g); return g }
            for x in stride(from: Float(-1), through: 1, by: 0.25) { for y in stride(from: Float(-1), through: 1, by: 0.25) { for z in stride(from: Float(0), through: 1, by: 0.25) {
                XCTAssertEqual(gains(x, y, z).reduce(0) { $0 + $1 * $1 }, 1, accuracy: 1e-5); XCTAssertEqual(gains(x, y, z)[3], 0)
            } } }
            // A corner of the room is one speaker.
            XCTAssertEqual(gains(-1, 1, 0)[0], 1, accuracy: 1e-6); XCTAssertEqual(gains(1, 1, 0)[1], 1, accuracy: 1e-6); XCTAssertEqual(gains(0, 1, 0)[2], 1, accuracy: 1e-6)
            XCTAssertEqual(gains(1, -1, 0)[layout == OV_SPATIAL_5_1 ? 5 : 7], 1, accuracy: 1e-6)
            if n == 12 { XCTAssertEqual(gains(-1, 1, 1)[8], 1, accuracy: 1e-6); XCTAssertEqual(gains(1, -1, 1)[11], 1, accuracy: 1e-6) }
        }
    }

    func testSoundComesOutOfTheRightSpeaker() async throws {
        let rig = Rig()
        for (place, channel) in [(Place(x: -1, y: 1, spread: 0), 0), (Place(x: 0, y: 1, spread: 0), 2), (Place(x: 1, y: -1, spread: 0), 5), (Place(x: -1, y: 0, spread: 0), 6), (Place(x: 1, y: 1, z: 1, spread: 0), 9)] {
            let c = try read(try await export(rig, song(rig, place), .surround714).0)      // in the order wave files use: rears before sides
            XCTAssertEqual(c.count, 12)
            for k in 0..<12 { let r = Array(c[k][9600..<48_000]).rms; if k == channel { XCTAssertEqual(r, 0.25, accuracy: 0.002, "channel \(k)") } else { XCTAssertLessThan(r, 1e-5, "channel \(k)") } }
        }
    }

    func testPlainTracksKeepTheirStereoAndStereoExportIsUntouched() async throws {
        let rig = Rig(); var p = song(rig, Place(x: 0.5, y: -1, z: 1)); p.tracks[0].pan = -0.4
        var q = p; q.spatial = false
        let a = try read(try await export(rig, p, .wav24, "a").0), b = try read(try await export(rig, q, .wav24, "b").0)
        XCTAssertEqual(a, b); XCTAssertGreaterThan(a[0].rms, 0.05)
        p.tracks[0].place = nil
        let c = try read(try await export(rig, p, .surround51, "c").0)
        XCTAssertEqual(c.count, 6); for k in 0..<2 { for i in stride(from: 0, to: 60_000, by: 997) { XCTAssertEqual(c[k][i], a[k][i], accuracy: 1e-5) } }
        XCTAssertEqual(c[2].peak + c[4].peak + c[5].peak, 0)
    }

    func testHeadphonesPutSoundsWhereTheyBelong() async throws {
        let rig = Rig()
        func ears(_ p: Place) async throws -> (Float, Float) { let c = try read(try await export(rig, song(rig, p, f: 2500), .headphones).0); XCTAssertEqual(c.count, 2); return (Array(c[0][9600..<60_000]).rms, Array(c[1][9600..<60_000]).rms) }
        let left = try await ears(Place(x: -1, y: 0, spread: 0)), right = try await ears(Place(x: 1, y: 0, spread: 0)), front = try await ears(Place(x: 0, y: 1, spread: 0)), back = try await ears(Place(x: 0, y: -1, spread: 0)), top = try await ears(Place(x: 0, y: 0, z: 1, spread: 0))
        print("ears: left \(left) right \(right) front \(front) back \(back) top \(top)")
        XCTAssertGreaterThan(left.0, left.1 * 2); XCTAssertGreaterThan(right.1, right.0 * 2); XCTAssertEqual(front.0 / front.1, 1, accuracy: 0.25)
        for e in [front, back, top] { XCTAssertGreaterThan(e.0 + e.1, 0.05) }
    }

    func testBassSpeakerGetsOnlyBass() async throws {
        let rig = Rig()
        for (f, whole) in [(50.0, true), (1000.0, false)] {
            var p = song(rig, nil, f: f); p.tracks[0].low = 1
            let c = try read(try await export(rig, p, .surround51).0), r = Array(c[3][24_000..<60_000]).rms
            if whole { XCTAssertEqual(r, 0.25, accuracy: 0.01) } else { XCTAssertLessThan(r, 0.0005) }
        }
    }

    func testPlacedAndPlainTracksStayInStep() async throws {
        // A slow plug-in on a bus holds everything else back: placed sounds have to wait just as long.
        let rig = Rig(); rig.file("click.wav", frames: 4800) { $0 == 0 ? 0.9 : 0 }
        var p = Rig.dry(); p.spatial = true
        for place in [nil, Place(x: 0, y: -1, spread: 0)] { let t = p.addTrack(.audio, name: "t"); p.withChannel(t) { $0.place = place; $0.clips = [Clip(name: "a", start: 960, length: 240, content: .audio(AudioContent(file: "click.wav")))] } }
        p.buses[0].effects = [Effect(.limiter)]
        let c = try read(try await export(rig, p, .surround51).0)
        XCTAssertEqual(c[0].onset(0.1), c[4].onset(0.1)); XCTAssertEqual(c[0].onset(0.1), 24_000)
    }

    func testLoudnessCountsTheSurrounds() async throws {
        let rig = Rig()
        let front = try await export(rig, song(rig, Place(x: -1, y: 1, spread: 0), f: 997, seconds: 4), .surround51).1.integrated!, back = try await export(rig, song(rig, Place(x: -1, y: -1, spread: 0), f: 997, seconds: 4), .master).1.integrated!
        // A 997 Hz tone at 0 dB peak in one speaker is -3.01 LUFS by definition. This one is at 0.25 on both sides, which makes 0.354 in one speaker: 9.03 dB lower.
        XCTAssertEqual(front, -12.04, accuracy: 0.1); XCTAssertEqual(back - front, 1.5, accuracy: 0.05)
    }

    func testMasterFileHoldsEveryObjectAndItsMovement() async throws {
        let rig = Rig(); var p = song(rig, Place(x: -1, y: 1, spread: 0.25), seconds: 2)
        p.tracks[0].automation["placeX"] = [AutomationPoint(tick: 0, value: 0), AutomationPoint(tick: 1920, value: 1)]     // left to right in one second
        let clips = p.tracks[0].clips.map { $0.copy(at: 0) }, plain = p.addTrack(.audio, name: "Plain"); p.withChannel(plain) { $0.clips = clips }
        let (u, _) = try await export(rig, p, .master); let d = try Data(contentsOf: u)
        func u32(_ i: Int) -> Int { (0..<4).reduce(0) { $0 | Int(d[i + $1]) << (8 * $1) } }
        XCTAssertEqual(String(decoding: d[0..<4], as: UTF8.self), "RIFF"); XCTAssertEqual(u32(4), d.count - 8)
        var chunks: [String: Range<Int>] = [:], at = 12
        while at < d.count { let n = u32(at + 4); chunks[String(decoding: d[at..<at + 4], as: UTF8.self)] = at + 8..<at + 8 + n; at += 8 + n + n % 2 }
        XCTAssertEqual(at, d.count); XCTAssertEqual(Set(chunks.keys), ["JUNK", "fmt ", "data", "axml", "chna", "dbmd"])
        XCTAssertEqual(chunks["chna"]!.count, 4 + 12 * 40); XCTAssertEqual(chunks["data"]!.count % (12 * 3 * 960), 0)
        let c = try read(u); XCTAssertEqual(c.count, 12)
        XCTAssertEqual(Array(c[10][0..<80_000]).rms, 0.25 / Float(2).squareRoot(), accuracy: 0.002); XCTAssertEqual(c[10], c[11]); XCTAssertEqual(c[0].rms, c[10].rms, accuracy: 0.001); XCTAssertEqual(c[2].peak, 0)

        let doc = try XMLDocument(data: d[chunks["axml"]!]), all = try doc.nodes(forXPath: "//*[local-name()='audioBlockFormat']").compactMap { $0 as? XMLElement }.filter { $0.attribute(forName: "audioBlockFormatID")!.stringValue!.hasPrefix("AB_00031001") }
        XCTAssertEqual(all.count, 45, accuracy: 1)      // fifty a second, once it has left the wall
        func seconds(_ s: String) -> Double { let q = s.split(separator: ":").map { Double($0)! }; return q[0] * 3600 + q[1] * 60 + q[2] }
        var end = 0.0
        for b in all {      // no gaps, and each block says where the sound is by then
            let t = seconds(b.attribute(forName: "rtime")!.stringValue!); XCTAssertEqual(t, end, accuracy: 1e-9); end = t + seconds(b.attribute(forName: "duration")!.stringValue!)
            let x = Double(b.elements(forName: "position").first!.stringValue!)!; XCTAssertEqual(x, max(-1, min(t, 1) * 2 - 1.25), accuracy: 0.02)
        }
        XCTAssertEqual(end, Double(c[0].count) / 48_000, accuracy: 1e-6)
        XCTAssertEqual(try doc.nodes(forXPath: "//*[local-name()='audioObject']/@audioObjectName").map(\.stringValue), ["Bed", "Tone & <co> L", "Tone & <co> R"])
        // Everything that is referred to exists.
        let ids = Set(try doc.nodes(forXPath: "//@*[contains(name(), 'ID')]").compactMap(\.stringValue))
        for r in try doc.nodes(forXPath: "//*[contains(local-name(), 'IDRef')]") { XCTAssertTrue(ids.contains(r.stringValue!), r.stringValue!) }
        if let keep = ProcessInfo.processInfo.environment["FADERWOOD_SHOTS"] { try? FileManager.default.removeItem(atPath: keep + "/master.wav"); try FileManager.default.copyItem(atPath: u.path, toPath: keep + "/master.wav") }
    }

    func testTooManyObjectsAreRefused() async throws {
        let rig = Rig(); var p = song(rig, Place()); for _ in 0..<59 { let t = p.addTrack(.audio, name: "x"); p.withChannel(t) { $0.place = Place() } }
        do { _ = try await export(rig, p, .master); XCTFail("120 objects fitted") } catch { XCTAssertTrue(error.localizedDescription.contains("118")) }
        p.tracks[0].place?.spread = 0; p.tracks[1].place?.spread = 0; XCTAssertEqual(p.spatialObjects.count, 118); _ = try await export(rig, p, .master)
    }

    func testCircleGoesRoundAndOlderProjectsStillOpen() throws {
        var p = Rig.dry(); let t = p.addTrack(.audio, name: "a"); p.withChannel(t) { $0.setPlaced(true) }
        XCTAssertEqual(p.neededFormat, 6); p.withChannel(t) { $0.setPlaced(false) }; XCTAssertEqual(p.neededFormat, 1); p.withChannel(t) { $0.setPlaced(true) }
        p.circle(t, from: 0, to: 7680, turn: 3840); let c = p.channel(t)!
        for (tick, x, y) in [(0.0, 0.0, 1.0), (960, 1, 0), (1920, 0, -1), (2880, -1, 0), (3840, 0, 1), (7680, 0, 1)] { let q = c.place(at: tick)!; XCTAssertEqual(q.x, x, accuracy: 1e-9); XCTAssertEqual(q.y, y, accuracy: 1e-9) }
        let again = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)); XCTAssertEqual(again, p)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Rig.dry())) as! [String: Any]; old["spatial"] = nil
        XCTAssertFalse(try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: old)).spatial)
    }
}
