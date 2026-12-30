import Foundation

/// Where a sound is in the room, seen from the listener in the middle.
public struct Place: Codable, Equatable, Sendable {
    public var x = 0.0              // -1 left ... 1 right
    public var y = 1.0              // -1 back ... 1 front
    public var z = 0.0              // 0 ear height ... 1 ceiling
    public var spread = 0.5         // how far left and right are from the middle of the sound; 0 makes it one point
    public init(x: Double = 0, y: Double = 1, z: Double = 0, spread: Double = 0.5) { self.x = x; self.y = y; self.z = z; self.spread = spread }
    public var text: String {
        let side = abs(x) < 0.05 ? nil : "\(Int((abs(x) * 100).rounded()))% \(x < 0 ? "left" : "right")", depth = y > 0.05 ? "in front" : y < -0.05 ? "behind" : "beside you", up = z > 0.05 ? "\(Int((z * 100).rounded()))% up" : nil
        return [side, side == nil && abs(y) <= 0.05 ? "in the middle" : depth, up].compactMap { $0 }.joined(separator: ", ")
    }
}

/// One sound of its own in a spatial master: a placed channel, or its left or right half.
public struct SpatialObject: Equatable, Sendable {
    public var channel: UUID, name: String, offset: Double
}

extension Track {
    /// Turning this on keeps the sound about where it was.
    public mutating func setPlaced(_ on: Bool) { place = on ? place ?? Place(x: pan) : nil }
    public func place(at tick: Double) -> Place? {
        guard var p = place else { return nil }
        func now(_ t: AutomationTarget, _ v: Double) -> Double { Self.value(of: automation[t.rawValue] ?? [], at: tick) ?? v }
        p.x = now(.placeX, (p.x + 1) / 2) * 2 - 1; p.y = now(.placeY, (p.y + 1) / 2) * 2 - 1; p.z = now(.placeZ, p.z); return p
    }
    static func value(of a: [AutomationPoint], at tick: Double) -> Double? {
        guard let first = a.first, let last = a.last else { return nil }
        if tick <= Double(first.tick) { return first.value }; if tick >= Double(last.tick) { return last.value }
        let i = a.firstIndex { Double($0.tick) > tick }!, p = a[i - 1], q = a[i]
        return q.tick == p.tick ? q.value : p.value + (q.value - p.value) * (tick - Double(p.tick)) / Double(q.tick - p.tick)
    }
}

extension Project {
    /// An Atmos master holds 128 channels, ten of which belong to the bed.
    public static let mostObjects = 118
    /// Placed channels that can be heard, in the order the engine gives them their own channels.
    public var spatialObjects: [SpatialObject] {
        (tracks + buses).filter { $0.place != nil && isAudible($0) }.flatMap { t in
            t.place!.spread <= 0.001 ? [SpatialObject(channel: t.id, name: t.name, offset: 0)]
                : [SpatialObject(channel: t.id, name: t.name + " L", offset: -t.place!.spread), SpatialObject(channel: t.id, name: t.name + " R", offset: t.place!.spread)]
        }
    }
    /// Sends a sound around the listener, one turn every `turn` ticks, and leaves its height alone.
    public mutating func circle(_ id: UUID, from: Int, to: Int, turn: Int) {
        guard to > from, turn > 0, let p = channel(id)?.place else { return }
        let start = atan2(p.x, p.y), step = max(turn / 16, 1), points = Array(stride(from: from, to: to, by: step)) + [to]
        for (t, f) in [(AutomationTarget.placeX, { sin($0) }), (.placeY, { cos($0) })] as [(AutomationTarget, (Double) -> Double)] {
            setAutomation(id, t) { a in
                a.removeAll { $0.tick >= from && $0.tick <= to }
                a += points.map { AutomationPoint(tick: $0, value: ((f(start + 2 * .pi * Double($0 - from) / Double(turn)) + 1) / 2 * 1e6).rounded() / 1e6) }
            }
        }
    }
}

/// The movement of one object, as the master file tells it.
public struct SpatialBlock: Equatable, Sendable { public var start, length: Int; public var x, y, z: Double }

extension Project {
    /// Positions are looked at fifty times a second, and written when they have changed enough to matter.
    public func movement(_ o: SpatialObject, from: Int64, frames: Int) -> [SpatialBlock] {
        guard let t = channel(o.channel), let still = t.place else { return [] }
        let targets: [AutomationTarget] = [.placeX, .placeY, .placeZ], fixed = [(still.x + 1) / 2, (still.y + 1) / 2, still.z]
        let curves = targets.map { a in (t.automation[a.rawValue] ?? []).map { (Double(samples($0.tick)), $0.value) } }
        var near = [0, 0, 0]
        func value(_ k: Int, _ at: Double) -> Double {
            let c = curves[k]; guard let first = c.first, let last = c.last else { return fixed[k] }
            if at <= first.0 { return first.1 }; if at >= last.0 { return last.1 }
            while c[near[k] + 1].0 <= at { near[k] += 1 }
            let p = c[near[k]], q = c[near[k] + 1]; return p.1 + (q.1 - p.1) * (at - p.0) / (q.0 - p.0)
        }
        func position(_ frame: Int) -> SIMD3<Double> {
            let at = Double(from) + Double(frame), v = SIMD3((value(0, at) * 2 - 1) + o.offset, value(1, at) * 2 - 1, value(2, at))
            return v.clamped(lowerBound: SIMD3(-1, -1, 0), upperBound: SIMD3(1, 1, 1))
        }
        var out: [SpatialBlock] = [], last = position(0), begun = 0, earlier = last
        func end(_ at: Int) { out.append(SpatialBlock(start: begun, length: at - begun, x: last.x, y: last.y, z: last.z)); begun = at }
        if curves.contains(where: { !$0.isEmpty }) {
            for f in stride(from: SpatialMaster.step, to: frames, by: SpatialMaster.step) {
                let now = position(f), moved = now - last, resting = now == earlier && now != last; earlier = now
                if resting || abs(moved.x) >= 0.01 || abs(moved.y) >= 0.01 || abs(moved.z) >= 0.01 { end(f); last = now }
            }
        }
        end(frames); return out
    }
}

/// Writes a master for Dolby Atmos and other systems that read the Audio Definition Model: a wave file with a 7.1.2 bed, one channel for every object,
/// and a description of what is where (ITU-R BS.2076, BS.2088). Made from published descriptions; no Dolby software is involved.
public final class SpatialMaster {
    public static let step = 960         // 20 ms: a whole number of the file's clock ticks
    static let bed: [(name: String, label: String, at: (Double, Double, Double))] = [
        ("RoomCentricLeft", "RC_L", (-1, 1, 0)), ("RoomCentricRight", "RC_R", (1, 1, 0)), ("RoomCentricCenter", "RC_C", (0, 1, 0)), ("RoomCentricLFE", "RC_LFE", (-1, 1, -1)),
        ("RoomCentricLeftSideSurround", "RC_Lss", (-1, 0, 0)), ("RoomCentricRightSideSurround", "RC_Rss", (1, 0, 0)), ("RoomCentricLeftRearSurround", "RC_Lrs", (-1, -1, 0)), ("RoomCentricRightRearSurround", "RC_Rrs", (1, -1, 0)),
        ("RoomCentricLeftTopSurround", "RC_Lts", (-1, 0, 1)), ("RoomCentricRightTopSurround", "RC_Rts", (1, 0, 1)),
    ]
    private let handle: FileHandle, channels: Int
    public private(set) var frames = 0
    private var dataStart = 0
    public init(_ url: URL, objects: Int) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url); channels = Self.bed.count + objects
        var d = Data("RIFF".utf8); d.u32(0); d.append(contentsOf: "WAVE".utf8)
        d.chunk("JUNK", Data(count: 28))        // becomes the 64-bit sizes of a file over 4 GB
        var f = Data(); f.u16(1); f.u16(channels); f.u32(48_000); f.u32(48_000 * channels * 3); f.u16(channels * 3); f.u16(24)
        d.chunk("fmt ", f); d.append(contentsOf: "data".utf8); d.u32(0); dataStart = d.count
        try handle.write(contentsOf: d)
    }
    /// Interleaved samples: the bed, then the objects.
    public func write(_ s: UnsafeBufferPointer<Float>) throws { try handle.write(contentsOf: int24(s)); frames += s.count / channels }

    /// Ends the file. `movement` tells where an object goes, given the length of the file in frames.
    public func close(name: String, objects: [String], version: String, movement: (Int, Int) -> [SpatialBlock]) throws {
        precondition(objects.count == channels - Self.bed.count)
        // A whole number of steps, so that every time in the description is exact.
        let missing = (Self.step - frames % Self.step) % Self.step; if missing > 0 { try handle.write(contentsOf: Data(count: missing * channels * 3)); frames += missing }
        let bytes = frames * channels * 3
        var d = Data(); if bytes % 2 == 1 { d.append(0) }
        d.chunk("axml", Self.description(name: name, objects: objects, frames: frames, blocks: objects.indices.map { movement($0, frames) }))
        d.chunk("chna", Self.assignments(objects.count)); d.chunk("dbmd", Self.settings(channels, version))
        try handle.write(contentsOf: d)
        let end = Int(try handle.offset())
        try handle.seek(toOffset: 0)
        if end - 8 > Int(UInt32.max) {
            var h = Data("RF64".utf8); h.u32(Int(UInt32.max)); h.append(contentsOf: "WAVEds64".utf8); h.u32(28); h.u64(end - 8); h.u64(bytes); h.u64(frames); h.u32(0); try handle.write(contentsOf: h)
        } else { var h = Data("RIFF".utf8); h.u32(end - 8); try handle.write(contentsOf: h) }
        var n = Data(); n.u32(min(bytes, Int(UInt32.max))); try handle.seek(toOffset: UInt64(dataStart - 4)); try handle.write(contentsOf: n); try handle.close()
    }

    // MARK: The description

    static func time(_ frames: Int) -> String {
        let t = Int((Double(frames) * 100_000 / 48_000).rounded()); return String(format: "%02d:%02d:%02d.%05d", t / 360_000_000, t / 6_000_000 % 60, t / 100_000 % 60, t % 100_000)
    }
    private static func id(_ i: Int) -> String { i < bed.count ? String(format: "0001%04x", 0x1001 + i) : String(format: "0003%04x", 0x1001 + i - bed.count) }
    private static func pack(_ i: Int) -> String { i < bed.count ? "AP_00011001" : "AP_" + id(i) }
    private static func track(_ i: Int) -> String { String(format: "ATU_%08x", i + 1) }

    static func description(name: String, objects: [String], frames: Int, blocks: [[SpatialBlock]]) -> Data {
        var out = Data()
        func line(_ s: String) { out.append(contentsOf: s.utf8); out.append(10) }
        func safe(_ s: String) -> String { var t = ""; for u in s.unicodeScalars where u.value >= 32 { switch u { case "&": t += "&amp;"; case "<": t += "&lt;"; case ">": t += "&gt;"; case "\"": t += "&quot;"; default: t.unicodeScalars.append(u) } }; return t }
        func number(_ v: Double) -> String { String(format: "%.10f", v) }
        let title = safe(name), names = objects.map(safe), count = bed.count + objects.count, length = time(frames), zero = time(0)
        line(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        line(#"<ebuCoreMain xmlns="urn:ebu:metadata-schema:ebuCore_2016"><coreMetadata><format><audioFormatExtended version="ITU-R_BS.2076-2">"#)
        line(#"<audioProgramme audioProgrammeID="APR_1001" audioProgrammeName="\#(title)" start="\#(zero)" end="\#(length)"><audioContentIDRef>ACO_1001</audioContentIDRef></audioProgramme>"#)
        line(#"<audioContent audioContentID="ACO_1001" audioContentName="\#(title)">"#)
        for k in 0...objects.count { line("<audioObjectIDRef>" + String(format: "AO_%04x", 0x1001 + k) + "</audioObjectIDRef>") }
        line(#"<dialogue mixedContentKind="0">2</dialogue></audioContent>"#)
        line(#"<audioObject audioObjectID="AO_1001" audioObjectName="Bed" start="\#(zero)" duration="\#(length)"><audioPackFormatIDRef>AP_00011001</audioPackFormatIDRef>"# + bed.indices.map { "<audioTrackUIDRef>\(track($0))</audioTrackUIDRef>" }.joined() + "</audioObject>")
        for (k, n) in names.enumerated() { line(#"<audioObject audioObjectID="\#(String(format: "AO_%04x", 0x1002 + k))" audioObjectName="\#(n)" start="\#(zero)" duration="\#(length)"><audioPackFormatIDRef>\#(pack(k + bed.count))</audioPackFormatIDRef><audioTrackUIDRef>\#(track(k + bed.count))</audioTrackUIDRef></audioObject>"#) }
        line(#"<audioPackFormat audioPackFormatID="AP_00011001" audioPackFormatName="Bed" typeLabel="0001" typeDefinition="DirectSpeakers">"# + bed.indices.map { "<audioChannelFormatIDRef>AC_\(id($0))</audioChannelFormatIDRef>" }.joined() + "</audioPackFormat>")
        for (k, n) in names.enumerated() { line(#"<audioPackFormat audioPackFormatID="\#(pack(k + bed.count))" audioPackFormatName="\#(n)" typeLabel="0003" typeDefinition="Objects"><audioChannelFormatIDRef>AC_\#(id(k + bed.count))</audioChannelFormatIDRef></audioPackFormat>"#) }
        func position(_ x: Double, _ y: Double, _ z: Double) -> String { #"<position coordinate="X">\#(number(x))</position><position coordinate="Y">\#(number(y))</position><position coordinate="Z">\#(number(z))</position>"# }
        for (k, b) in bed.enumerated() {
            line(#"<audioChannelFormat audioChannelFormatID="AC_\#(id(k))" audioChannelFormatName="\#(b.name)" typeLabel="0001" typeDefinition="DirectSpeakers"><audioBlockFormat audioBlockFormatID="AB_\#(id(k))_00000001"><cartesian>1</cartesian><speakerLabel>\#(b.label)</speakerLabel>\#(position(b.at.0, b.at.1, b.at.2))</audioBlockFormat></audioChannelFormat>"#)
        }
        for (k, n) in names.enumerated() {
            let i = id(k + bed.count)
            line(#"<audioChannelFormat audioChannelFormatID="AC_\#(i)" audioChannelFormatName="\#(n)" typeLabel="0003" typeDefinition="Objects">"#)
            for (j, b) in blocks[k].enumerated() {
                line(#"<audioBlockFormat audioBlockFormatID="AB_\#(i)_\#(String(format: "%08x", j + 1))" rtime="\#(time(b.start))" duration="\#(time(b.length))"><cartesian>1</cartesian>\#(position(b.x, b.y, b.z))<jumpPosition interpolationLength="\#(j == 0 ? "0.000000" : "0.005208")">1</jumpPosition></audioBlockFormat>"#)
            }
            line("</audioChannelFormat>")
        }
        for k in 0..<count {
            let n = "PCM_" + (k < bed.count ? bed[k].name : names[k - bed.count]), i = id(k)
            line(#"<audioStreamFormat audioStreamFormatID="AS_\#(i)" audioStreamFormatName="\#(n)" formatLabel="0001" formatDefinition="PCM"><audioChannelFormatIDRef>AC_\#(i)</audioChannelFormatIDRef><audioTrackFormatIDRef>AT_\#(i)_01</audioTrackFormatIDRef></audioStreamFormat>"#)
            line(#"<audioTrackFormat audioTrackFormatID="AT_\#(i)_01" audioTrackFormatName="\#(n)" formatLabel="0001" formatDefinition="PCM"><audioStreamFormatIDRef>AS_\#(i)</audioStreamFormatIDRef></audioTrackFormat>"#)
        }
        for k in 0..<count { line(#"<audioTrackUID UID="\#(track(k))" bitDepth="24" sampleRate="48000"><audioTrackFormatIDRef>AT_\#(id(k))_01</audioTrackFormatIDRef><audioPackFormatIDRef>\#(pack(k))</audioPackFormatIDRef></audioTrackUID>"#) }
        line("</audioFormatExtended></format></coreMetadata></ebuCoreMain>"); return out
    }
    static func assignments(_ objects: Int) -> Data {
        let n = bed.count + objects; var d = Data(); d.u16(n); d.u16(n)
        for k in 0..<n { d.u16(k + 1); d.append(contentsOf: (track(k) + "AT_\(id(k))_01" + pack(k)).utf8); d.append(0) }
        return d
    }
    /// Settings a Dolby renderer looks for beside the description: who made the file, and how to treat it on headphones and fewer speakers.
    static func settings(_ channels: Int, _ version: String) -> Data {
        var out = Data([6, 0, 0, 1])
        func part(_ id: UInt8, _ p: [UInt8]) {
            out.append(id); out.u16(p.count); out.append(contentsOf: p)
            out.append(0 &- p.reduce(UInt8(truncatingIfNeeded: p.count)) { $0 &+ $1 })
        }
        var main = [UInt8](repeating: 0, count: 248)
        for (k, c) in "Faderwood".utf8.enumerated() { main[k] = c; main[32 + k] = c }
        for (k, v) in version.split(separator: ".").prefix(3).enumerated() { main[96 + k] = UInt8(v) ?? 0 }
        let set: [(Int, UInt8)] = [(111, 0x22), (112, 0xff), (118, 3), (134, 0xf0), (135, 8), (152, 0x84), (168, 0xf0), (170, 8), (184, 0xf0), (186, 8), (200, 0xf0), (202, 8)]
        for (at, v) in set { main[at] = v }
        part(9, main)
        var more: [UInt8] = [0xbd, 0x6f, 0x72, 0xf8, UInt8(channels), 0, 0]
        for _ in 0..<9 { more += [1] + [UInt8](repeating: 0, count: 14) }              // levels on fewer speakers: automatic
        more += [UInt8](repeating: 0, count: channels) + (0..<channels).map { $0 == 3 ? 0 : 3 }      // headphones: a room of middling size, and none for the bass
        part(10, more); out.append(0); if out.count % 2 == 1 { out.append(0) }
        return out
    }
}
func int24(_ s: UnsafeBufferPointer<Float>) -> Data {
    var d = Data(count: s.count * 3)
    d.withUnsafeMutableBytes { (b: UnsafeMutableRawBufferPointer) in for (i, x) in s.enumerated() { let v = Int32(max(-8388608, min(8388607, (Double(x) * 8388607).rounded()))); b[i * 3] = UInt8(truncatingIfNeeded: v); b[i * 3 + 1] = UInt8(truncatingIfNeeded: v >> 8); b[i * 3 + 2] = UInt8(truncatingIfNeeded: v >> 16) } }
    return d
}
extension Data {
    mutating func u16(_ v: Int) { Swift.withUnsafeBytes(of: UInt16(v).littleEndian) { append(contentsOf: $0) } }
    mutating func u32(_ v: Int) { Swift.withUnsafeBytes(of: UInt32(clamping: v).littleEndian) { append(contentsOf: $0) } }
    mutating func u64(_ v: Int) { Swift.withUnsafeBytes(of: UInt64(v).littleEndian) { append(contentsOf: $0) } }
    mutating func chunk(_ id: String, _ d: Data) { append(contentsOf: id.utf8); u32(d.count); append(d); if d.count % 2 == 1 { append(0) } }
}
