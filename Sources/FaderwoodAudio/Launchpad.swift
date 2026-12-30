import CoreMIDI
import Foundation

/// A Novation Launchpad X or Mini MK3 as a surface for the clip grid, following Novation’s Programmer’s Reference Manuals.
/// It is put in Programmer mode while it is used and set back afterwards. Not tried with a real one yet.
public final class Launchpad {
    public enum Light: Equatable, Sendable { case off, color(Int, Int, Int), waiting, playing }       // red, green and blue up to 127
    public enum Press: Equatable, Sendable { case pad(column: Int, row: Int), scene(Int), move(Int, Int), stopAll }
    /// The ports it plays through, by the ending of their names, and the number of the model in its messages.
    static let models: [(port: String, id: UInt8)] = [("LPX MIDI", 0x0C), ("LPMiniMK3 MIDI", 0x0D)]
    static func model(_ port: String) -> UInt8? { models.first { port.contains($0.port) }?.id }

    private let model: UInt8, send: ([UInt8]) -> Void
    private var shown: [Int: Light] = [:]
    init(model: UInt8, send: @escaping ([UInt8]) -> Void) { self.model = model; self.send = send; send(message([0x0E, 1])) }
    /// Gives it back to itself.
    public func close() { send(message([0x0E, 0])) }
    private func message(_ b: [UInt8]) -> [UInt8] { [0xF0, 0x00, 0x20, 0x29, 0x02, model] + b + [0xF7] }

    /// The first one that is plugged in.
    public static func find() -> Launchpad? {
        for i in 0..<MIDIGetNumberOfDestinations() {
            let e = MIDIGetDestination(i); var n: Unmanaged<CFString>?, offline: Int32 = 0
            MIDIObjectGetIntegerProperty(e, kMIDIPropertyOffline, &offline); MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &n)
            guard offline == 0, let id = model(n?.takeRetainedValue() as String? ?? "") else { continue }
            var client = MIDIClientRef(), port = MIDIPortRef()
            guard MIDIClientCreateWithBlock("Faderwood Launchpad" as CFString, &client, nil) == noErr, MIDIOutputPortCreate(client, "Lights" as CFString, &port) == noErr else { return nil }
            let l = Launchpad(model: id) { bytes in
                let room = 1024; let raw = UnsafeMutableRawPointer.allocate(byteCount: room, alignment: 8); defer { raw.deallocate() }
                let list = raw.assumingMemoryBound(to: MIDIPacketList.self), p = MIDIPacketListInit(list)
                _ = MIDIPacketListAdd(list, room, p, 0, bytes.count, bytes); MIDISend(port, e, list)
            }
            l.client = client; return l
        }
        return nil
    }
    private var client = MIDIClientRef()
    deinit { if client != 0 { MIDIClientDispose(client) } }

    /// Pads are numbered by row from the bottom and column from the left: 11 to 88. The scene buttons are 19 to 89, and the arrows 91 to 94.
    static func number(column: Int, row: Int) -> Int { (8 - row) * 10 + column + 1 }
    public static func press(_ n: Int) -> Press? {
        switch n {
        case 91: .move(0, -1); case 92: .move(0, 1); case 93: .move(-1, 0); case 94: .move(1, 0); case 95: .stopAll
        default: n >= 11 && n <= 89 && n % 10 > 0 ? n % 10 == 9 ? .scene(8 - n / 10) : .pad(column: n % 10 - 1, row: 8 - n / 10) : nil
        }
    }
    /// Shows eight rows of eight clips and the scenes beside them. Sends only what changed.
    public func show(_ light: (_ column: Int, _ row: Int) -> Light, scenes: (Int) -> Light) {
        var out: [UInt8] = []
        func set(_ n: Int, _ l: Light) {
            guard shown[n] != l else { return }; shown[n] = l; let k = UInt8(n)
            switch l {
            case .off: out += [0, k, 0]
            case .color(let r, let g, let b): out += [3, k] + [r, g, b].map { UInt8(min(max($0, 0), 127)) }
            case .waiting: out += [1, k, 0, 21]
            case .playing: out += [2, k, 21]
            }
        }
        for r in 0..<8 { for c in 0..<8 { set(Self.number(column: c, row: r), light(c, r)) }; set(Self.number(column: 8, row: r), scenes(r)) }
        for n in 91...95 { set(n, .color(20, 20, 24)) }
        if !out.isEmpty { send(message([3] + out)) }
    }
}
