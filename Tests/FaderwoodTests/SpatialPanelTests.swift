import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class SpatialPanelTests: XCTestCase {
    func testSoundsAreMovedInTheRoom() throws {
        let d = Desk(), s = d.studio; defer { d.close() }
        func moves(_ id: UUID) -> Bool { AutomationTarget.room.contains { s.project.channel(id)!.automation[$0.rawValue] != nil } }
        s.panel = .spatial; d.shot("spatial-off"); s.edit("on") { $0.spatial = true }; d.settle()
        let v = d.find(RoomView.self), id = s.project.tracks[1].id
        s.setPlaced(id, true); s.setPlaced(s.project.tracks[2].id, true); s.setPlaced(s.project.buses[0].id, true); s.selectedTrack = id; d.settle()
        s.place(s.project.tracks[2].id, [.placeX: 0.1, .placeY: 0.3, .placeZ: 0.8]); s.place(s.project.buses[0].id, [.placeY: 0.05, .placeZ: 1]); s.endMove()
        let from = v.spot(0, 1), to = v.spot(0.5, -0.5)
        d.drag(v, (from.x, from.y), (to.x, to.y))
        XCTAssertEqual(s.project.channel(id)!.place!.x, 0.5, accuracy: 0.01); XCTAssertEqual(s.project.channel(id)!.place!.y, -0.5, accuracy: 0.01); XCTAssertFalse(moves(id))
        s.undo(); XCTAssertEqual(s.project.channel(id)!.place!.y, 1)        // the whole drag is one step
        s.redo(); d.shot("spatial")

        // With recording on, positions are kept at the playhead, and the sound is found where it is by then.
        s.recordingMoves = true; let a = v.spot(0.5, -0.5), b = v.spot(-1, 0); d.drag(v, (a.x, a.y), (a.x + 1, a.y))
        s.seek(3840); d.drag(v, (a.x, a.y), (b.x, b.y)); s.recordingMoves = false
        let t = s.project.channel(id)!; XCTAssertEqual(t.automation["placeX"]!.map(\.tick), [0, 3840])
        XCTAssertEqual(t.place(at: 1920)!.x, -0.25, accuracy: 0.02); XCTAssertEqual(t.place(at: 1920)!.y, -0.25, accuracy: 0.02)
        s.circle(id, bars: 2); s.seek(960); d.shot("spatial-circle"); s.clearMoves(id); XCTAssertFalse(moves(id)); XCTAssertNotNil(s.project.channel(id)!.automation["volume"])     // the demo’s own volume automation stays

        // A controller's pan knob moves a placed sound; a plain one keeps its pan.
        s.apply(.track(id, .pan), 1, key: "k"); XCTAssertEqual(s.project.channel(id)!.place!.x, 1); XCTAssertEqual(s.project.channel(id)!.pan, 0); XCTAssertEqual(s.value(.track(id, .pan)), 1)
        let plain = s.project.tracks[0].id; s.apply(.track(plain, .pan), 1, key: "p"); XCTAssertEqual(s.project.channel(plain)!.pan, 1)
        s.edit("off") { $0.spatial = false }; s.apply(.track(id, .pan), 0, key: "q"); XCTAssertEqual(s.project.channel(id)!.pan, -1); XCTAssertEqual(s.project.channel(id)!.place!.x, 1)
        XCTAssertTrue(d.key("d")); XCTAssertNil(s.panel); d.key("d"); XCTAssertEqual(s.panel, .spatial)
    }

    func testLoudnessAndExport() async throws {
        let d = Desk(size: NSSize(width: 1080, height: 640)), s = d.studio; defer { d.close() }
        try await until("the demo’s vocal") { !s.project.tracks[2].clips.isEmpty }
        s.panel = .spatial; s.edit("on") { $0.spatial = true }; s.setPlaced(s.project.tracks[1].id, true); d.shot("spatial-small")
        s.matchSpatial(); try await until("the loudness", within: 60) { s.mastering == nil }
        XCTAssertFalse(s.notice?.isError ?? true, s.notice?.text ?? "nothing"); print("match:", s.notice?.text ?? "")
        let m = try await s.engine.measureSpatial(s.project, from: 0, to: s.project.contentEnd) { _ in }
        XCTAssertLessThan(m.integrated!, -17.9); XCTAssertLessThan(m.truePeak!, -0.9); XCTAssertTrue(m.integrated! > -18.1 || m.truePeak! > -1.1)
        s.listen(onSpeakers: true); XCTAssertTrue(s.engine.spatialSpeakers); XCTAssertEqual(Preferences.load().spatialSpeakers, true); s.listen(onSpeakers: false)
        let u = d.root.appendingPathComponent("Song Atmos.wav"); s.export(.master, cycleOnly: false, stems: false, to: u); try await until("the export", within: 60) { s.exportProgress == nil }
        XCTAssertFalse(s.notice!.isError, s.notice!.text); XCTAssertFalse(s.notice!.text.contains("Apple Music")); XCTAssertTrue(FileManager.default.fileExists(atPath: u.path)); XCTAssertTrue(s.project.spatial)
        let e = Desk(demo: false); e.studio.edit("on") { $0.spatial = true }; e.studio.panel = .spatial
        e.window.contentView = NSHostingView(rootView: ExportSheet().environmentObject(e.studio).preferredColorScheme(.dark).background(Theme.window.ui)); e.window.setContentSize(e.window.contentView!.fittingSize); e.shot("spatial-export"); e.close()
    }

    /// Through the real output, 80 dB down so that nobody hears it.
    func testPlaysLiveInBothWays() async throws {
        let rig = Rig(); rig.file("hum.wav", frames: 96_000) { Float(sin(Double($0) * 0.05)) * 0.3 }
        var p = Rig.dry(); p.spatial = true; p.master.volume = Track.unity * pow(10, -80 / 60.0)
        let t = p.addTrack(.audio, name: "a"); p.withChannel(t) { $0.place = Place(x: -1, y: -1, z: 0.5); $0.clips = [Clip(name: "a", start: 0, length: 3840, content: .audio(AudioContent(file: "hum.wav")))] }
        rig.engine.update(p); rig.engine.start(); defer { rig.engine.shutDown() }
        try XCTSkipIf(!rig.engine.isRunning, "no sound output here")
        for speakers in [false, true] {
            rig.engine.listen(onSpeakers: speakers); XCTAssertTrue(rig.engine.isRunning); _ = rig.engine.load; rig.engine.play(from: 0)
            try await until("sound") { rig.engine.peak(t).0 > 0.1 }; let from = rig.engine.clock.position; try await until("time to pass") { rig.engine.clock.position > from + 24_000 }
            let load = rig.engine.load; XCTAssertGreaterThan(load, 0); XCTAssertLessThan(load, 0.8)
            print("LOAD spatial live, speakers \(speakers): \(load)"); rig.engine.stop(); try await until("the end") { rig.engine.clock.playing == 0 }
        }
    }

    /// The settings part of a master is a list of pieces, each with its size and a check byte (EBU Tech 3285, supplement 6).
    func testMasterSettingsAreWellFormed() {
        let d = [UInt8](SpatialMaster.settings(22, "0.7.0")); XCTAssertEqual(Array(d[0..<4]), [6, 0, 0, 1])
        var at = 4, found: [UInt8: [UInt8]] = [:]
        while d[at] != 0 { let n = Int(d[at + 1]) | Int(d[at + 2]) << 8, p = Array(d[at + 3..<at + 3 + n]); XCTAssertEqual(p.reduce(UInt8(truncatingIfNeeded: n) &+ d[at + 3 + n], &+), 0); found[d[at]] = p; at += n + 4 }
        XCTAssertEqual(found[9]?.count, 248); XCTAssertEqual(found[10]?.count, 142 + 44); XCTAssertEqual(Array(found[10]![0..<6]), [0xbd, 0x6f, 0x72, 0xf8, 22, 0]); XCTAssertEqual(d.count % 2, 0)
    }
}
