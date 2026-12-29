import Foundation

/// Sixteen sounds that come with the app, laid out like a General MIDI drum kit so that a beat fits every pack.
public struct SamplePack: Codable, Identifiable, Hashable, Sendable {
    public struct Sound: Codable, Hashable, Sendable {
        public let pitch: Int, name, file: String
        public let choke: Int?          // hats cut each other off
    }
    public let name, credit: String, sounds: [Sound]
    public var id: String { name }
    /// What a sound is called inside a project, which keeps its own copy.
    public func audioName(_ s: Sound) -> String { "\(name) - \(s.name).wav" }

    public static func all(in folder: URL?) -> [SamplePack] {
        guard let folder, let d = try? Data(contentsOf: folder.appendingPathComponent("packs.json")) else { return [] }
        return (try? JSONDecoder().decode([SamplePack].self, from: d)) ?? []
    }
    /// Copies one sound into a project unless it is there already. Returns its length.
    public func copy(_ s: Sound, from folder: URL, to audio: URL) throws -> Int {
        let to = audio.appendingPathComponent(audioName(s))
        if let there = try? AudioSource(to), there.frames > 0 { return there.frames }
        let part = audio.appendingPathComponent("." + UUID().uuidString + ".wav"); defer { try? FileManager.default.removeItem(at: part) }
        let n = try AudioFiles.convert(folder.appendingPathComponent(s.file), to: part)
        try? FileManager.default.removeItem(at: to); try FileManager.default.moveItem(at: part, to: to); return n
    }
}
