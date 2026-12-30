import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import Faderwood
@testable import FaderwoodAudio
@testable import FaderwoodCore

/// The loop library: what comes with the app, the user's own recordings, and getting both into a song.
@MainActor final class LoopTests: XCTestCase {
    private func loop(_ n: String) -> Loop { Loop.all.first { $0.name == n }! }
    private func audio(_ c: Clip?) -> AudioContent { if case .audio(let a)? = c?.content { return a }; XCTFail("no audio"); return AudioContent(file: "") }
    /// A click on every beat, saved the way a loop maker would.
    private func clicks(_ url: URL, bpm: Double, beats: Int, extra: Int = 0, rate: Double = 44_100, chunk: Data? = nil) throws {
        let n = Int((Double(beats) * 60 / bpm * rate).rounded()) + extra, per = 60 / bpm * rate, w = try WavWriter(url, rate: rate, channels: 1)
        try (0..<n).map { i -> Float in let k = Double(i).truncatingRemainder(dividingBy: per); return k < 1_200 ? 0.6 * Float(1 - k / 1_200) * sinf(Float(k) * 0.2) : 0 }.withUnsafeBufferPointer { try w.write($0) }; try w.close()
        if let chunk { let h = try FileHandle(forWritingTo: url); try h.seekToEnd(); try h.write(contentsOf: chunk); try h.close() }
    }

    func testEveryLoopIsWellMade() {
        let heads = LoopCatalog.text.split(separator: "\n").filter { l in Loop.Kind.allCases.contains { l.contains("| \($0.rawValue) |") } }.count
        XCTAssertEqual(Loop.all.count, heads, "none was left out because of a slip in writing it"); XCTAssertEqual(Set(Loop.all.map(\.name)).count, heads)
        for k in Loop.Kind.allCases { XCTAssertGreaterThanOrEqual(Loop.all.filter { $0.kind == k }.count, 9, k.rawValue) }
        let packs = Dictionary(uniqueKeysWithValues: Studio.packs.map { ($0.name, Set($0.sounds.map(\.pitch))) }), white = Scale(root: 0, minor: false)
        for l in Loop.all {
            XCTAssertTrue([1, 2, 4].contains(l.bars), l.name); XCTAssertFalse(l.notes.isEmpty, l.name)
            for n in l.notes { XCTAssertTrue(n.start >= 0 && n.length > 0 && n.start + n.length <= l.length, "\(l.name) \(n.start)") }
            if l.isDrums { XCTAssertNotNil(packs[l.sound], l.name); for n in l.notes { XCTAssertTrue(packs[l.sound]!.contains(n.pitch), "\(l.name) \(n.pitch)") } }
            else { XCTAssertNotNil(l.instrument, l.name); XCTAssertTrue(l.notes.allSatisfy { white.contains($0.pitch) }, l.name) }
        }
        // The bass, chords and melody of a family are as long as each other.
        for (n, f) in Dictionary(grouping: Loop.all.filter { !$0.isDrums }, by: { $0.name.split(separator: " ").prefix(2).joined(separator: " ") }) { XCTAssertEqual(Set(f.map(\.kind)), [.bass, .chords, .melody], n); XCTAssertEqual(Set(f.map(\.bars)).count, 1, n); XCTAssertEqual(Set(f.map(\.style)).count, 1, n) }
    }
    func testKeysMoveLoopsTheShortWay() {
        let c = Scale(root: 0, minor: false), am = Scale(root: 9, minor: true)
        XCTAssertEqual(c.shift(to: am), 0); XCTAssertEqual(c.shift(to: nil), 0); XCTAssertEqual(c.shift(to: Scale(root: 2, minor: false)), 2); XCTAssertEqual(c.shift(to: Scale(root: 4, minor: true)), -5); XCTAssertEqual(am.shift(to: Scale(root: 10, minor: true)), 1)
        for k in Scale.all { for l in Loop.all where !l.isDrums { if case .midi(let n) = l.clip(at: 0, on: nil, key: k).content { XCTAssertTrue(n.allSatisfy { k.contains($0.pitch) }, "\(l.name) in \(k.name)") } else { XCTFail(l.name) } } }
        XCTAssertEqual(loop("Cold Hats").clip(at: 0, on: nil, key: Scale(root: 2, minor: false)).soundingNotes.map(\.pitch), loop("Cold Hats").clip(at: 0, on: nil, key: nil).soundingNotes.map(\.pitch), "drums have no key")
        var p = Project(); p.key = Scale(root: 3, minor: true); let d = try! JSONEncoder().encode(p); XCTAssertEqual(try! JSONDecoder().decode(Project.self, from: d).key, p.key); XCTAssertEqual(p.neededFormat, 1, "older versions can still open it")
    }
    func testDrumLoopsBecomeSteps() {
        let l = loop("Four on the Floor"), kit = Instrument.kit()
        for i in [kit, nil] { let c = l.clip(at: 3_840, on: i, key: nil); XCTAssertTrue(c.isPattern); XCTAssertEqual(c.loopLength, l.length); XCTAssertEqual(c.soundingNotes.map { [$0.start, $0.pitch, $0.velocity] }.sorted { $0.lexicographicallyPrecedes($1) }, l.notes.map { [$0.start, $0.pitch, $0.velocity] }.sorted { $0.lexicographicallyPrecedes($1) }) }
        XCTAssertFalse(loop("Slow Six").clip(at: 0, on: kit, key: nil).isPattern, "triplets don’t fit a step grid")
        if case .pattern(let p) = loop("Swing Shift").clip(at: 0, on: kit, key: nil).content { XCTAssertEqual(p.swing, 0.55); XCTAssertEqual(p.lanes.count, 16) } else { XCTFail() }
    }
    func testNamesAndNotesInFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loops-" + UUID().uuidString); try FileManager.default.createDirectory(at: dir.appendingPathComponent("In/Side"), withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        func info(_ name: String, bpm: Double, beats: Int, extra: Int = 0, chunk: Data? = nil) throws -> LoopInfo { let u = dir.appendingPathComponent(name); try clicks(u, bpm: bpm, beats: beats, extra: extra, chunk: chunk); return try XCTUnwrap(LoopInfo(file: u)) }
        var i = try info("Break 92bpm Am.wav", bpm: 92, beats: 8); XCTAssertEqual(i.bpm, 92); XCTAssertEqual(i.beats, 8); XCTAssertEqual(i.key, Scale(root: 9, minor: true)); XCTAssertFalse(i.guessed)
        i = try info("BPM_174 dnb_F#min.wav", bpm: 174, beats: 16, extra: 9); XCTAssertEqual(i.bpm, 174); XCTAssertEqual(i.beats, 16); XCTAssertEqual(i.key, Scale(root: 6, minor: true))
        i = try info("GTR_140_Bbmaj_02.wav", bpm: 140, beats: 8); XCTAssertEqual(i.bpm, 140); XCTAssertEqual(i.key, Scale(root: 10, minor: false))
        i = try info("Kick 808 A loop.wav", bpm: 100, beats: 8); XCTAssertEqual(i.bpm!, 100, accuracy: 0.01); XCTAssertTrue(i.guessed, "808 is no tempo"); XCTAssertNil(i.key)
        i = try info("hit.wav", bpm: 120, beats: 1); XCTAssertNil(i.bpm); i = try info("Vox One Shot 120.wav", bpm: 120, beats: 8); XCTAssertNil(i.bpm)
        func le(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(v >> ($0 * 8) & 255) } }
        func acid(_ flags: UInt32, _ beats: UInt32) -> Data { var d = Data("acid".utf8); let parts: [[UInt8]] = [le(24), le(flags), [60, 0, 0, 0], le(0), le(beats), [4, 0, 4, 0], le(Float(70).bitPattern)]; for x in parts { d.append(contentsOf: x) }; return d }
        i = try info("inside.wav", bpm: 70, beats: 16, chunk: acid(0, 16)); XCTAssertEqual(i.bpm!, 70, accuracy: 0.01); XCTAssertFalse(i.guessed); i = try info("once.wav", bpm: 70, beats: 16, chunk: acid(1, 16)); XCTAssertNil(i.bpm)
        // An Apple loop: 8 beats in D minor.
        let src = dir.appendingPathComponent("Break 92bpm Am.wav"), caf = dir.appendingPathComponent("In/Side/apple.caf"), from = try AVAudioFile(forReading: src)
        try autoreleasepool { let to = try AVAudioFile(forWriting: caf, settings: from.fileFormat.settings), b = try LoopPreview.read(from, from: 0, count: Int(from.length)); try to.write(from: b) }
        func be(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 255)] }
        var basc = Data("basc".utf8); let fields: [[UInt8]] = [[0, 0, 0, 0, 0, 0, 0, 84], [0, 0, 0, 1, 0, 0, 0, 8], be(50), be(1), be(4), be(4), be(1), [UInt8](repeating: 0, count: 66)]; for x in fields { basc.append(contentsOf: x) }
        var d = try Data(contentsOf: caf); d.insert(contentsOf: basc, at: 8 + 12 + 32); try d.write(to: caf)
        i = try XCTUnwrap(LoopInfo(file: caf)); XCTAssertEqual(i.bpm!, 92, accuracy: 0.01); XCTAssertEqual(i.key, Scale(root: 2, minor: true))
        try Data("not sound".utf8).write(to: dir.appendingPathComponent("In/bad.wav")); XCTAssertNil(LoopInfo(file: dir.appendingPathComponent("In/bad.wav"))); try Data().write(to: dir.appendingPathComponent("notes.txt"))
        let f = LoopFolder.read(dir); XCTAssertEqual(f.files.count, 10); XCTAssertFalse(f.missing); XCTAssertTrue(LoopFolder.read(dir.appendingPathComponent("gone")).missing); XCTAssertEqual(LoopFolder.read(src).files, [src])
    }
    /// A recorded loop fills whole beats at any tempo, a few samples too many or not, and stays on them when the tempo changes.
    func testRecordedLoopsFitTheSong() async throws {
        let rig = Rig(); try clicks(rig.folder.appendingPathComponent("raw.wav"), bpm: 93, beats: 8, extra: 11); let frames = try AudioFiles.convert(rig.folder.appendingPathComponent("raw.wav"), to: rig.folder.appendingPathComponent("l.wav"))
        let info = try XCTUnwrap(LoopInfo(file: rig.folder.appendingPathComponent("raw.wav"))); XCTAssertTrue(info.guessed)
        var p = Rig.dry(); p.tempo = 125; let t = p.addTrack(.audio); let c = p.loopClip(name: "l", file: "l.wav", frames: frames, info: info, at: 3_840); XCTAssertEqual(c.length, 7_680)
        p.withChannel(t) { $0.clips = [c] }; p.loopClip(c.id, to: 3_840 + 7_680 * 2)
        rig.engine.update(p); try await rig.engine.finishPreparing(p); rig.engine.update(p); rig.engine.play(from: 3_840)
        let x = rig.render(23_040 * 16).l; for b in 0..<16 { let part = Array(x[max(b * 23_040 - 400, 0)..<(b * 23_040 + 4_000)]), at = (part.firstIndex { abs($0) > 0.12 } ?? -9_999) - min(b * 23_040, 400); XCTAssertLessThan(abs(at), 300, "beat \(b) \(at)") }
        p.key = Scale(root: 2, minor: false); var k = info; k.key = Scale(root: 9, minor: true); XCTAssertEqual(audio(p.loopClip(name: "", file: "", frames: frames, info: k, at: 0)).transpose, 2)
        let once = p.loopClip(name: "", file: "", frames: 23_040, info: LoopInfo(seconds: 0.48), at: 0); XCTAssertEqual(once.length, 960); XCTAssertFalse(audio(once).isProcessed); XCTAssertFalse(audio(once).followsTempo)
        let slow = p.loopClip(name: "", file: "", frames: 48_000 * 8, info: LoopInfo(seconds: 8, bpm: 40), at: 0); XCTAssertEqual(audio(slow).stretch, 40 / 125, accuracy: 0.01)
        p.withChannel(t) { $0.clips = [Clip(name: "", start: 0, length: 5_000, content: .midi([]))] }; XCTAssertEqual(p.room(on: t, for: 3_840, from: 100), 7_680); XCTAssertEqual(p.room(on: t, for: 3_840, from: 9_000), 7_680)
    }
    func testAddingFromTheLibrary() async throws {
        let d = Desk(demo: false); defer { d.close() }; let s = d.studio, item = { (n: String) in LoopItem.built(self.loop(n)) }
        func add(_ i: LoopItem, _ track: UUID? = nil, _ at: Int? = nil) async throws { let n = s.project.tracks.flatMap(\.clips).count; s.add(i, track: track, at: at); try await until("the loop") { s.project.tracks.flatMap(\.clips).count > n } }
        let bar = 3_840; s.seek(bar * 2 + 500)
        try await add(item("Concrete")); var t = s.track!; XCTAssertEqual(t.name, "Warehouse Techno"); XCTAssertTrue(t.isKit); XCTAssertEqual(t.clips[0].start, bar * 2); XCTAssertEqual(s.project.tracks.count, 4); XCTAssertTrue(s.engine.missingFiles.isEmpty)
        try await add(item("Pressure")); XCTAssertEqual(s.project.tracks.count, 4, "the same sound, so the same track"); XCTAssertEqual(s.track!.clips[1].start, bar * 3, "after the first")
        s.setKey(Scale(root: 2, minor: true)); try await add(item("Slow Tide Strings")); t = s.track!; XCTAssertEqual(t.instrument?.name, "Air Strings"); XCTAssertEqual(t.sendA, 0.45); XCTAssertEqual(t.clips[0].soundingNotes[0].pitch, 53 + 5)
        s.undo(); XCTAssertEqual(s.project.tracks.count, 4); s.undo(); XCTAssertNil(s.project.key)
        // Dropped on a track, a beat plays with that track’s drums; percussion brings its own.
        let drums = s.project.tracks[0]; try await add(item("Backbeat"), drums.id, bar * 6); XCTAssertEqual(s.project.channel(drums.id)!.clips.map(\.start), [bar * 6]); XCTAssertEqual(s.project.channel(drums.id)!.instrument, drums.instrument)
        try await add(item("Bongo Walk"), drums.id, bar * 6); XCTAssertEqual(s.project.channel(drums.id)!.clips.count, 1); XCTAssertEqual(s.track!.instrument?.name, "Latin Percussion")
        // The user's own.
        let u = d.root.appendingPathComponent("Shuffle 100bpm Em.wav"); try clicks(u, bpm: 100, beats: 8); s.addLoops([u, d.root]); s.addLoops([u]); XCTAssertEqual(s.preferences.loopFolders?.count, 2); try await until("the folder") { s.loopFolders.count == 2 }
        s.selectedTrack = s.project.tracks.first { $0.kind == .audio }!.id; s.seek(0); try await add(.file(u)); let a = s.track!; XCTAssertEqual(a.name, "Audio", "an empty audio track is used"); XCTAssertEqual(a.clips[0].length, bar * 2); XCTAssertEqual(audio(a.clips[0]).stretch, 100.0 / 120, accuracy: 1e-3)
        try await add(.file(u)); XCTAssertEqual(audio(s.track!.clips[0]).file, audio(a.clips[0]).file, "one copy is enough"); XCTAssertNotEqual(s.track!.id, a.id)
        s.setLoopTempo(u, 50); let now = await s.loopInfo(u); XCTAssertEqual(now?.bpm, 50); s.setLoopTempo(u, 0); try await add(.file(u), a.id, bar * 8); XCTAssertFalse(audio(s.project.channel(a.id)!.clips[1]).followsTempo); s.setLoopTempo(u, nil)
        s.forgetLoops(s.loopFolders[0]); XCTAssertEqual(s.loopFolders.count, 1); XCTAssertTrue(FileManager.default.fileExists(atPath: u.path))
        s.add(.file(d.root.appendingPathComponent("gone.wav"))); try await until("the message") { s.notice?.isError == true }
        XCTAssertNoThrow(try s.file.save(s.project)); XCTAssertEqual(try s.file.load().project.tracks.count, s.project.tracks.count)
    }
    func testDraggingAndTheList() async throws {
        let d = Desk(demo: false); defer { d.close() }; let s = d.studio, v = d.find(TracksView.self)
        d.key("o"); XCTAssertTrue(s.showLoops); d.settle(); d.shot("loops"); d.key("o"); XCTAssertFalse(s.showLoops); d.key("o")
        d.settle(); let h = d.find(LoopHandle.Handle.self); XCTAssertNotNil(h.item)
        let board = NSPasteboard(name: .init("faderwood-test-\(UUID().uuidString)")); defer { board.releaseGlobally() }
        board.clearContents(); board.writeObjects([LoopHandle.writer(.built(loop("Tunnel")))]); XCTAssertEqual(s.loop(on: board), .built(loop("Tunnel")))
        let info = Drop(board, v.convert(NSPoint(x: s.timeline.x(3_840 * 3 + 900), y: 10), to: nil)); XCTAssertEqual(v.draggingUpdated(info), .copy); XCTAssertTrue(v.performDragOperation(info))
        try await until("the drop") { !s.project.tracks[0].clips.isEmpty }; XCTAssertEqual(s.project.tracks[0].clips[0].start, 3_840 * 3)
        let u = URL(fileURLWithPath: "/tmp/a b.wav"); board.clearContents(); board.writeObjects([LoopHandle.writer(.file(u))]); XCTAssertEqual(s.loop(on: board), .file(u)); XCTAssertEqual((board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.path, u.path)
        // Clicking a row plays it and clicking again stops it; so does leaving the list, and recording.
        d.click(h, 5, 5); XCTAssertNotNil(s.previewing); d.settle(); d.shot("loops-playing"); d.click(h, 5, 5); XCTAssertNil(s.previewing); d.click(h, 5, 5); s.showLoops = false; d.settle(); XCTAssertNil(s.previewing)
    }
    /// On the real sound output, but silent.
    func testPlayingBesideTheSong() async throws {
        let d = Desk(demo: false); defer { d.close() }; let s = d.studio, one = try await s.sound(of: .built(loop("Four on the Floor"))).0, p = s.previewer!; p.volume = 0
        p.play(one, repeats: true, into: 60_000, outputUID: nil) {}; guard p.heard != nil || AudioDevices.defaultOutput != 0 else { throw XCTSkip("no sound output") }
        try await until("it to go round") { (p.heard ?? 0) > 1.2 }
        let begin = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.5); p.play(one, repeats: true, at: begin, outputUID: nil) {}; try await Task.sleep(nanoseconds: 1_000_000_000)
        let heard = try XCTUnwrap(p.heard); XCTAssertEqual(heard, AVAudioTime.seconds(forHostTime: mach_absolute_time() - begin), accuracy: 0.2)      // a busy Mac sleeps longer than asked
        var ended = false; let hit = LoopPreview.tail(one, from: Int(one.frameLength) - 9_600)!; p.play(hit, repeats: false, outputUID: nil) { ended = true }; try await until("the end") { ended }
        p.stop(); XCTAssertNil(p.heard)
        s.engine.update(s.project); s.engine.play(from: 0); let now = mach_absolute_time(), t = AVAudioTime.seconds(forHostTime: s.engine.hostTime(of: 3_840)) - AVAudioTime.seconds(forHostTime: now); XCTAssertEqual(t, 2, accuracy: 0.3)
    }
    func testJoiningInPartway() {
        let b = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, frameCapacity: 1_000)!; b.frameLength = 1_000; for i in 0..<1_000 { b.floatChannelData![0][i] = Float(i) }
        let t = LoopPreview.tail(b, from: 300)!; XCTAssertEqual(t.frameLength, 700); XCTAssertEqual(t.floatChannelData![0][0], 300); XCTAssertEqual(t.floatChannelData![0][699], 999); XCTAssertNil(LoopPreview.tail(b, from: 0)); XCTAssertNil(LoopPreview.tail(b, from: 1_000))
    }
}
/// Every loop is made as it would be heard before it is added: about as loud as its kind should be, and as long as it says. In parts, because it takes a while.
@MainActor final class LoopSoundTests: XCTestCase { func testLoops() async throws { try await listen(0) } }
@MainActor final class LoopSoundMoreTests: XCTestCase { func testLoops() async throws { try await listen(1) } }
@MainActor final class LoopSoundLastTests: XCTestCase { func testLoops() async throws { try await listen(2) } }
@MainActor private func listen(_ part: Int) async throws {
    let d = Desk(demo: false); defer { d.close() }; let s = d.studio; s.edit("") { $0.tempo = 124; $0.key = Scale(root: 7, minor: true) }
    for (_, l) in Loop.all.enumerated().filter({ $0.offset % 3 == part }) {
        let (b, repeats) = try await s.sound(of: .built(l)); XCTAssertTrue(repeats)
        XCTAssertEqual(Int(b.frameLength), Int((Double(l.length) / 960 * 60 / 124 * 48_000).rounded()), accuracy: 2, l.name)
        let x = Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))), y = Array(UnsafeBufferPointer(start: b.floatChannelData![1], count: Int(b.frameLength)))
        let rms = Double(20 * log10(max((x.rms + y.rms) / 2, 1e-9))), want: ClosedRange<Double> = l.kind == .drums ? -23 ... -13 : l.kind == .percussion ? -29 ... -15 : -29 ... -17
        XCTAssertTrue(want.contains(rms), "\(l.name) \(rms) dB"); XCTAssertLessThan(max(x.peak, y.peak), 0.98, l.name)
    }
}
private final class Drop: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard, draggingLocation: NSPoint
    init(_ p: NSPasteboard, _ at: NSPoint) { draggingPasteboard = p; draggingLocation = at }
    var draggingDestinationWindow: NSWindow? { nil }; var draggingSourceOperationMask: NSDragOperation { .copy }; var draggedImageLocation: NSPoint { .zero }; var draggedImage: NSImage? { nil }; var draggingSource: Any? { nil }; var draggingSequenceNumber: Int { 1 }
    var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 1; var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to p: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
