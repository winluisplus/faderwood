import AppKit
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

@MainActor final class SpeedTests: XCTestCase {
    /// Turning a knob without stopping: how long the window takes to show each step.
    func testKnobsKeepUp() {
        let d = Desk(), s = d.studio; defer { d.close() }
        s.edit("t") { p in for k in 0..<12 { let id = p.addTrack(.instrument, instrument: Presets.synths[k].instrument); p.withChannel(id) { $0.effects = [Effect(.eq), Effect(.compressor)]; $0.clips = (0..<8).map { i in Clip(name: "c", start: i * 7680, length: 7680, content: .midi((0..<32).map { Note(start: $0 * 240, length: 200, pitch: 48 + $0 % 24) })) } } } }
        let id = s.project.tracks.last!.id; s.selectedTrack = id
        for p in [BottomPanel.sound, .mixer, .editor] {
            s.panel = p; if p == .editor { s.open(s.project.channel(id)!.clips[0].id) }; d.settle(0.5)
            let from = Date(); var worst = 0.0
            for k in 0..<90 { let a = Date(); s.apply(.track(id, .volume), Double(k) / 100, key: "v"); d.window.contentView!.layoutSubtreeIfNeeded(); d.window.displayIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.001)); worst = max(worst, Date().timeIntervalSince(a)) }
            let each = Date().timeIntervalSince(from) / 90; print("LOAD \(p.rawValue) \(Int(each * 1000)) ms each, worst \(Int(worst * 1000))"); s.endEdit(); XCTAssertEqual(s.project.channel(id)!.volume, 0.89, accuracy: 1e-9)
        }
    }
    /// A real knob sends far more steps than a window can show. They mustn’t pile up behind it.
    func testNothingPilesUp() {
        let d = Desk(), s = d.studio; defer { d.close() }; let id = s.project.tracks[1].id, c = ControlID(channel: 0, number: 21); s.preferences.controls[c] = .track(id, .volume)
        s.panel = .mixer; d.settle(0.5); s.midi.receive(.control(channel: 0, number: 21, value: 0)); d.settle(0.1)
        s.edit("t") { $0.withChannel(id) { $0.volume = 0 } }
        let midi = s.midi, sent = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async { for k in 0..<1270 { let v = k % 254; midi.receive(.control(channel: 0, number: 21, value: v < 127 ? v + 1 : 253 - v)); usleep(1_000) }; sent.signal() }
        var worst = 0.0; while sent.wait(timeout: .now()) != .success { let a = Date(); RunLoop.main.run(until: Date().addingTimeInterval(0.005)); worst = max(worst, Date().timeIntervalSince(a)) }
        let end = Date(); while abs(s.project.channel(id)!.volume - 0) > 0.02, Date().timeIntervalSince(end) < 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        let behind = Date().timeIntervalSince(end); print("LOAD behind by \(Int(behind * 1000)) ms, longest wait \(Int(worst * 1000))"); XCTAssertLessThan(behind, 0.4)
    }
}
