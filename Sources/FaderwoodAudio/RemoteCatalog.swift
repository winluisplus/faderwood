enum RemoteCatalog {
    private static func vsco(_ name: String, _ path: String, _ mb: Int, _ c: String = "Orchestra") -> RemoteInstrument {
        RemoteInstrument(name: name, category: c, library: RemoteInstrument.vsco, path: path + ".sfz", layers: 0, megabytes: mb)
    }
    static let all: [RemoteInstrument] = [
        RemoteInstrument(name: "Salamander Grand (compact)", category: "Keys", library: RemoteInstrument.salamander, path: "Salamander Grand Piano V3.sfz", layers: 4, megabytes: 205),
        RemoteInstrument(name: "Salamander Grand (full)", category: "Keys", library: RemoteInstrument.salamander, path: "Salamander Grand Piano V3.sfz", layers: 16, megabytes: 746),
        RemoteInstrument(name: "Virtuosity Kit", category: "Drum kits", library: RemoteInstrument.virtuosity, path: "Programs/05-oh-mic.sfz", layers: 4, megabytes: 174),
        vsco("Upright Piano", "UprightPiano", 253, "Keys"), vsco("Violins", "ViolinEnsSusVib", 45), vsco("Violins Pizzicato", "ViolinEnsPizz", 9), vsco("Solo Violin", "SViolinVib", 74),
        vsco("Violas", "ViolaEnsSusVib", 71), vsco("Cellos", "CelloEnsSusVib", 72), vsco("Contrabass", "ContrabassSusVB", 47), vsco("Harp", "Harp", 35),
        vsco("Flute", "FluteSusVib", 25), vsco("Oboe", "OboeSusVib", 24), vsco("Clarinet", "ClarinetSus", 59), vsco("Bassoon", "BassoonSus", 35),
        vsco("French Horn", "FHornSus", 50), vsco("Trumpet", "TrumpetSus", 40), vsco("Trombone", "TromboneSus", 60), vsco("Tuba", "TubaSus", 31),
        vsco("Timpani", "Timpani", 36), vsco("Marimba", "Marimba", 11), vsco("Glockenspiel", "Glockenspiel", 6), vsco("Tubular Bells", "TubularBells", 16),
    ]
}
