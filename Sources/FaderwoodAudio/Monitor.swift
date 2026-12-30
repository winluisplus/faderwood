import Foundation
import FaderwoodCore
import FaderwoodDSP

/// Room for some channels of sound, one after the other.
final class Planes: @unchecked Sendable {     // used by one thread at a time
    let channels: Int, pointers: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
    private let memory: UnsafeMutablePointer<Float>
    init(channels: Int, frames: Int) {
        self.channels = channels
        memory = .allocate(capacity: max(channels * frames, 1)); memory.initialize(repeating: 0, count: max(channels * frames, 1))
        pointers = .allocate(capacity: channels); for c in 0..<channels { pointers.advanced(by: c).initialize(to: memory + c * frames) }
    }
    deinit { memory.deallocate(); pointers.deallocate() }
    func channel(_ c: Int) -> UnsafeMutablePointer<Float> { pointers[c]! }
    func reading<T>(_ body: (UnsafePointer<UnsafePointer<Float>?>) -> T) -> T { UnsafeRawPointer(pointers).withMemoryRebound(to: UnsafePointer<Float>?.self, capacity: channels) { body($0) } }
}

/// Twelve speakers in a pair of headphones, made by macOS.
final class Binaural: @unchecked Sendable {
    private let raw: OpaquePointer
    init?() { guard let r = ov_binaural_create() else { return nil }; raw = r }
    deinit { ov_binaural_destroy(raw) }
    var delay: Int { Int(ov_binaural_delay(raw)) }
    func render(_ p: Planes, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) { p.reading { ov_binaural_render(raw, $0, l, r, Int32(n)) } }
}

/// Turns what the engine plays into two channels, whichever way the song is mixed.
final class SpatialMonitor: @unchecked Sendable {
    private let ears = Binaural(), room = Planes(channels: 12, frames: 4096), choice = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    init() { choice.initialize(to: 1) }
    deinit { choice.deallocate() }
    var headphones: Bool { get { choice.pointee != 0 } set { choice.pointee = newValue ? 1 : 0 } }     // one word, so the audio thread sees either the old or the new one
    var delay: Int { ears?.delay ?? 0 }
    func render(_ raw: OpaquePointer, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ frames: Int, _ host: UInt64) {
        var at = 0
        while at < frames {
            let n = min(frames - at, 4096)
            if ov_render_many(raw, room.pointers, 12, Int32(n), host) == Int32(OV_SPATIAL_OFF.rawValue) { (l + at).update(from: room.channel(0), count: n); (r + at).update(from: room.channel(1), count: n) }
            else if headphones, let ears { ears.render(room, l + at, r + at, n) }
            else { room.reading { ov_spatial_fold($0, l + at, r + at, Int32(n)) } }
            at += n
        }
    }
}
