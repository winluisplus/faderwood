import AudioToolbox
import CoreAudio
import Foundation

public struct AudioDevice: Identifiable, Hashable, Sendable {
    public let id: AudioDeviceID, uid, name: String, inputs, outputs: Int
}

public enum AudioDevices {
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    static func number<T: Numeric>(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ start: T) -> T {
        var a = address(s, scope), v = start, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : start
    }
    static func string(_ id: AudioObjectID, _ s: AudioObjectPropertySelector) -> String {
        var a = address(s), v: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? (v?.takeRetainedValue() as String? ?? "") : ""
    }
    static func ids(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(s, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var v = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : []
    }
    private static func channels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let p = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { p.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, p) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(p.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }
    public static func all() -> [AudioDevice] {
        ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).map {
            AudioDevice(id: $0, uid: string($0, kAudioDevicePropertyDeviceUID), name: string($0, kAudioObjectPropertyName),
                        inputs: channels($0, kAudioObjectPropertyScopeInput), outputs: channels($0, kAudioObjectPropertyScopeOutput))
        }.filter { !$0.uid.hasPrefix("CADefaultDeviceAggregate") }   // AVAudioEngine's private helper
    }
    public static var defaultInput: AudioDeviceID { number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, 0) }
    public static var defaultOutput: AudioDeviceID { number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0) }

    /// Seconds between the converter and the timestamp the system reports.
    static func latency(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Double {
        let rate: Float64 = number(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 48_000)
        let device: UInt32 = number(id, kAudioDevicePropertyLatency, scope, 0)
        let stream: UInt32 = ids(id, kAudioDevicePropertyStreams, scope).first.map { number($0, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal, 0) } ?? 0
        return Double(device + stream) / max(rate, 1)
    }
    static func setBuffer(_ id: AudioDeviceID, frames: UInt32) {
        var a = address(kAudioDevicePropertyBufferFrameSize), v = frames
        AudioObjectSetPropertyData(id, &a, 0, nil, 4, &v)
    }
    /// Calls back on the main queue when devices appear, disappear or the defaults change.
    public static func observe(_ change: @escaping () -> Void) {
        for s in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var a = address(s); AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { _, _ in change() }
        }
    }
}

let hostSeconds: Double = {
    var t = mach_timebase_info_data_t(); mach_timebase_info(&t)
    return Double(t.numer) / Double(t.denom) * 1e-9
}()
func seconds(from a: UInt64, to b: UInt64) -> Double { (Double(b) - Double(a)) * hostSeconds }
