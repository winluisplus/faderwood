import AVFoundation
import FaderwoodCore
import FaderwoodDSP

/// Captures one input device to disk. Recording starts and stops without restarting the device.
@MainActor public final class AudioInput {
    public struct Take: Sendable {
        public let file: URL            // raw file at the device's rate
        public let frames: Int, rate: Double
        public let hostTime: UInt64     // when the first frame was captured, device latency removed
        public let dropped: Int
    }
    private let engine: AudioEngine
    private var raw: OpaquePointer?
    private var pump: Pump?
    public private(set) var device: AudioDevice?
    private var latency = 0.0
    public init(engine: AudioEngine) { self.engine = engine }
    public var isOpen: Bool { raw != nil }

    /// Moves captured audio from the device's buffer to disk on its own queue.
    private final class Pump: @unchecked Sendable {     // all state is confined to `queue`
        let raw: OpaquePointer, queue = DispatchQueue(label: "faderwood.recording", qos: .userInitiated), stereo: Bool
        var timer: DispatchSourceTimer?, writer: WavWriter?, url: URL?, first: Int64 = 0, consumed: Int64 = 0
        var firstAnchor = OvAnchor(), buffer = [Float](repeating: 0, count: 16384 * 2), failed: Error?, droppedBefore: Int64 = 0
        init(_ raw: OpaquePointer, stereo: Bool) {
            self.raw = raw; self.stereo = stereo
            let t = DispatchSource.makeTimerSource(queue: queue); t.schedule(deadline: .now(), repeating: .milliseconds(20)); t.setEventHandler { [weak self] in self?.drain() }
            timer = t; t.resume()
        }
        func drain() {
            while true {
                let n = Int(ov_input_read(raw, &buffer, 16384)); guard n > 0 else { return }
                if let w = writer {
                    do {
                        if stereo { try buffer.withUnsafeBufferPointer { try w.write(UnsafeBufferPointer(rebasing: $0[0..<n * 2])) } }
                        else { let m = (0..<n).map { buffer[$0 * 2] }; try m.withUnsafeBufferPointer { try w.write($0) } }
                    } catch { failed = error; writer = nil }
                }
                // A device that has only just opened had nothing to tell the time by when the take began.
                if writer != nil, firstAnchor.hostTime == 0 { firstAnchor = ov_input_anchor(raw) }
                consumed += Int64(n)
            }
        }
        func begin(_ url: URL, rate: Double) throws {
            try queue.sync { drain(); failed = nil; self.url = url; first = consumed; firstAnchor = ov_input_anchor(raw); droppedBefore = ov_input_dropped(raw); writer = try WavWriter(url, rate: rate, channels: stereo ? 2 : 1) }
        }
        func end() throws -> (URL, Int, OvAnchor, OvAnchor, Int64, Int)? {
            try queue.sync {
                drain(); let last = ov_input_anchor(raw), dropped = Int(ov_input_dropped(raw) - droppedBefore)
                if let failed { throw failed }
                guard let w = writer, let url else { return nil }
                writer = nil; try w.close(); return (url, w.frames, firstAnchor, last, first, dropped)
            }
        }
        func cancel() { queue.sync { timer?.cancel(); timer = nil } }
    }

    public static func permission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
    /// `right` nil records mono.
    public func open(uid: String?, left: Int, right: Int?) throws {
        close()
        let all = AudioDevices.all().filter { $0.inputs > 0 }
        guard let d = all.first(where: { $0.uid == uid }) ?? all.first(where: { $0.id == AudioDevices.defaultInput }) ?? all.first else {
            throw AudioError.device("No sound input is connected. Plug in a microphone or audio interface.")
        }
        var status: Int32 = 0
        guard let r = ov_input_create(engine.raw, d.id, Int32(left), Int32(right ?? -1), &status), ov_input_start(r) == 0 else {
            throw AudioError.device("“\(d.name)” couldn’t be opened. Another app may be using it (error \(status)).")
        }
        raw = r; device = d; latency = AudioDevices.latency(d.id, kAudioObjectPropertyScopeInput)
        pump = Pump(r, stereo: right != nil)
    }
    /// Tests feed the returned input themselves, in place of a microphone.
    public func openFed(rate: Double = 48_000) -> OpaquePointer { close(); let r = ov_input_create_fed(engine.raw, rate)!; raw = r; pump = Pump(r, stereo: false); return r }
    public func close() {
        pump?.cancel(); pump = nil
        if let raw { ov_input_destroy(raw) }
        raw = nil; device = nil
    }
    public var peak: Float { raw.map { ov_input_take_peak($0) } ?? 0 }
    public func beginTake(_ url: URL) throws {
        guard let raw, let pump else { throw AudioError.device("No sound input is open.") }
        try pump.begin(url, rate: ov_input_rate(raw))
    }
    public func endTake() throws -> Take? {
        guard let raw, let (url, frames, a, b, first, dropped) = try pump?.end(), frames > 0 else { return nil }
        let nominal = ov_input_rate(raw)
        let rate = Self.measuredRate(nominal: nominal, from: (a.frame, a.hostTime), to: (b.frame, b.hostTime))
        let t0 = Double(a.hostTime) * hostSeconds + Double(first - a.frame) / nominal - latency
        return Take(file: url, frames: frames, rate: rate, hostTime: UInt64(max(t0, 0) / hostSeconds), dropped: dropped)
    }
    /// Input and output devices have separate clocks. Over a long take the difference is audible, so measure it.
    public nonisolated static func measuredRate(nominal: Double, from a: (Int64, UInt64), to b: (Int64, UInt64)) -> Double {
        let time = seconds(from: a.1, to: b.1)
        guard time > 20 else { return nominal }
        let actual = Double(b.0 - a.0) / time, off = abs(actual / nominal - 1)
        return off > 5e-6 && off < 1e-3 ? actual : nominal
    }
}
