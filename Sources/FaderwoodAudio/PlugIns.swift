import AVFoundation
import FaderwoodCore
import FaderwoodDSP

/// A live instrument or effect. Released only once the engine has stopped using it, because snapshots retain it.
public final class RuntimeNode {
    let node: OpaquePointer
    public let unit: AUAudioUnit?
    private let keep: AnyObject?
    var zones: ZoneSet? { didSet { for s in oldValue?.sources ?? [] where !retired.contains(where: { $0 === s }) { retired.append(s) } } }
    private var retired: [AudioSource] = []     // voices may still be sounding from these
    /// Samples between sound going in and coming out, last time we asked.
    private(set) var delay = 0
    init(_ node: OpaquePointer, unit: AUAudioUnit? = nil, keep: AnyObject? = nil) { self.node = node; self.unit = unit; self.keep = keep; delay = unit == nil ? delay : measured }
    init(_ node: OpaquePointer, delay: Int) { self.node = node; unit = nil; keep = nil; self.delay = delay }
    private var measured: Int { guard let s = unit?.latency, s.isFinite, s > 0 else { return 0 }; return Int((min(s, 10) * sampleRate).rounded()) }
    /// Plug-ins may change their delay with their settings. True when it is different now.
    func refreshDelay() -> Bool { guard unit != nil else { return false }; let m = measured; defer { delay = m }; return m != delay }
    deinit { ov_node_destroy(node) }

    var state: Data? {
        guard let s = unit?.fullState else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: s, format: .binary, options: 0)
    }
}

public enum PlugIns {
    public static func available(instruments: Bool) -> [AudioUnitRef] {
        let types = instruments ? [kAudioUnitType_MusicDevice] : [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
        return types.flatMap { t in
            AVAudioUnitComponentManager.shared().components(matching: AudioComponentDescription(componentType: t, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0))
        }.map { c in
            let d = c.audioComponentDescription
            return AudioUnitRef(type: d.componentType, subtype: d.componentSubType, manufacturer: d.componentManufacturer, name: "\(c.manufacturerName): \(c.name)")
        }.sorted { $0.name < $1.name }
    }

    static func prepare(_ unit: AUAudioUnit, state: Data?) throws {
        let f = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        unit.maximumFramesToRender = 512
        if unit.inputBusses.count > 0 { try unit.inputBusses[0].setFormat(f); unit.inputBusses[0].isEnabled = true }
        guard unit.outputBusses.count > 0 else { throw AudioError.plugIn("It has no audio output.") }
        try unit.outputBusses[0].setFormat(f)
        if let state, let p = try? PropertyListSerialization.propertyList(from: state, format: nil) as? [String: Any] { unit.fullState = p }
    }
    /// Gets a prepared unit ready to play and wraps it for the engine.
    private static func start(_ unit: AUAudioUnit) throws -> OpaquePointer {
        var e: NSError?
        guard let n = ov_node_create_audio_unit(unit, &e) else { throw e ?? AudioError.plugIn("It couldn’t start.") as Error }
        return n
    }
    @MainActor static func load(_ ref: AudioUnitRef, state: Data?) async throws -> RuntimeNode {
        let d = AudioComponentDescription(componentType: ref.type, componentSubType: ref.subtype, componentManufacturer: ref.manufacturer, componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, withUnsafePointer(to: d) { $0 }) != nil else { throw AudioError.plugIn("“\(ref.name)” isn’t installed on this Mac. Its settings are kept.") }
        do {
            let unit = try await AUAudioUnit.instantiate(with: d, options: [])
            try prepare(unit, state: state)
            return RuntimeNode(try start(unit), unit: unit)
        } catch { throw AudioError.plugIn("“\(ref.name)” couldn’t be opened. \(error.localizedDescription)") }
    }
    /// Plays one program from a SoundFont or DLS bank through Apple's sampler.
    @MainActor static func soundBank(_ url: URL, program: Int, bank: Int) throws -> RuntimeNode {
        let s = AVAudioUnitSampler(), node: OpaquePointer
        do {
            try s.loadSoundBankInstrument(at: url, program: UInt8(program), bankMSB: UInt8(bank == 128 ? kAUSampler_DefaultPercussionBankMSB : kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(bank == 128 ? 0 : bank))
            try prepare(s.auAudioUnit, state: nil); node = try start(s.auAudioUnit)
            // Preparing changes the format, which can clear the loaded sound.
            try s.loadSoundBankInstrument(at: url, program: UInt8(program), bankMSB: UInt8(bank == 128 ? kAUSampler_DefaultPercussionBankMSB : kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(bank == 128 ? 0 : bank))
        } catch { throw AudioError.plugIn("The sound “\(url.lastPathComponent)” couldn’t be opened.") }
        return RuntimeNode(node, unit: s.auAudioUnit, keep: s)
    }
}
