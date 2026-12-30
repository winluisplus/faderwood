import Foundation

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
        vsco("Timpani", "Timpani", 36), vsco("Marimba", "Marimba", 11, "Bells and mallets"), vsco("Glockenspiel", "Glockenspiel", 6, "Bells and mallets"), vsco("Tubular Bells", "TubularBells", 16, "Bells and mallets"),
    ] + more
    /// A line for each collection (place on GitHub, exact version, maker, licence), then its instruments: section, name, megabytes, file.
    private static let more: [RemoteInstrument] = {
        var out: [RemoteInstrument] = [], library = RemoteInstrument.vsco
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            if let mb = Int(f[2]) { out.append(RemoteInstrument(name: f[1], category: f[0], library: library, path: f[3], layers: 0, megabytes: mb)) }
            else { let name = String(f[0].split(separator: "/")[1]); library = .init(id: name, title: name, licence: f[3], credit: f[2], repository: f[0], revision: f[1]) }
        }
        return out
    }()
    private static let text = """
    freepats/upright-piano-KW | 570f6c60ed2eff67accad3b85d5b452e57a3ad28 | FreePats | CC0 (public domain)
    Keys | Old Upright Piano | 31 | UprightPianoKW-20220221.sfz
    freepats/old-piano-FB | 9707673c65d8a52d7b374af807384005564a89f2 | FreePats | CC0 (public domain)
    Keys | Parlour Piano | 32 | PianoFB 20200401.sfz
    freepats/fm-piano1 | 89a92d10b47aea841597408f5cf2e9c8164ecb00 | FreePats | CC0 (public domain)
    Keys | Digital Tines | 24 | FM-Piano1 20190916.sfz
    freepats/fm-piano2 | 2e1241f5db3ff6b938b1645a2f2f82f7e510c708 | FreePats | CC0 (public domain)
    Keys | Bright Digital Piano | 8 | FM-Piano2 20161112.sfz
    sfzinstruments/jlearman.jRhodes3c | a61459a0cbf9c8f20d269b68693c656ff352de78 | Jeff Learman | CC BY 4.0
    Keys | Seventies Electric Piano | 11 | jRhodes3c-looped-flac-sfz/_jRhodes-stereo-looped.sfz
    sfzinstruments/GregSullivan.E-Pianos | 8c3e581acda3594b553948ff0222d4f84a698376 | Greg Sullivan | CC BY 3.0
    Keys | Reed Electric Piano | 2 | Wurlitzer EP200/Wurlitzer EP200.sfz
    Keys | Plucked Reed Piano | 7 | Pianet T/Pianet T.sfz
    Keys | Electric Grand | 10 | CP80/CP80.sfz
    sfzinstruments/Osiris_Piano | 18c6afccb60cff458edbf7c394571783e074e1e9 | Karoryfer Samples and Versilian Studios | CC0 (public domain)
    Keys | Osiris Piano | 79 | Programs/01-natural.sfz
    Keys | Osiris Piano (warm) | 75 | Programs/02-warm.sfz
    freepats/button-accordion-HN | d70d16456fd99305d1c24c612b205ab38846eb0f | FreePats | CC0 (public domain)
    Organs | Button Accordion | 4 | PRESET Button Accordion HN tuned.sfz
    sfzinstruments/karoryfer.squidpipes | b258528c8f49d6389ec2b4ec04a8b10013169dd9 | Karoryfer Samples | CC0 (public domain)
    Organs | Squidpipes Organ | 37 | Programs/03-squynth.sfz
    sfzinstruments/karoryfer.cowsynth | 5a5b5afc2dabbe54cf9d75ab64711ce01862b42c | Karoryfer Samples | CC0 (public domain)
    Organs | Cow Organ | 6 | cowsynth_lonely_organ.sfz
    Pads | Cow Pad | 6 | cowsynth_lonely_pad.sfz
    freepats/spanish-classical-guitar | 6f4eb1b092acc88f5448cea1a0001bd07b971af8 | FreePats | CC0 (public domain)
    Guitar | Spanish Guitar | 5 | SpanishClassicalGuitar-20190618.sfz
    freepats/ukulele1 | 86d345f6f7b79a106ace98eca0da19b087786dba | FreePats | CC0 (public domain)
    Guitar | Concert Ukulele | 2 | Ukulele 20260811.sfz
    freepats/electric-guitar-FSBS-clean | 192cf0d9bf2c4ba6ead8e3524ba3f78818e4fe91 | FreePats | CC0 (public domain)
    Guitar | Clean Electric Guitar | 122 | EGuitarFSBS-clean bridge 20260807.sfz
    freepats/electric-guitar-FSBS-jazz | 9a5430a220725ee26f272f62de1381de8da982ed | FreePats | CC0 (public domain)
    Guitar | Jazz Electric Guitar | 63 | EGuitarFSBS-jazz bridge 20260807.sfz
    freepats/electric-guitar-FSBS-dist2 | 21261b8bcb02d1cbf52dc02f1b1636df52d4a947 | FreePats | CC0 (public domain)
    Guitar | Distorted Electric Guitar | 129 | EGuitarFSBS-dist2 bridge 20220911.sfz
    sfzinstruments/karoryfer.emilyguitar | b4920dc662fd9cad6dcaccdeecffdd91c8725d8c | Karoryfer Samples | CC0 (public domain)
    Guitar | Emily Guitar | 117 | emily_clean.sfz
    sfzinstruments/karoryfer.black-and-green-guitars | b3b3249d37dc977a1a297bd2dc053e6d9b6b805c | Karoryfer Samples | CC0 (public domain)
    Guitar | Black Guitar (muted) | 19 | Programs/08-black_staccato.sfz
    Guitar | Green Guitar (muted) | 14 | Programs/05-green_staccato.sfz
    sfzinstruments/ganjo | ccff5cd5cd3b513873a48994c07724d9d3c39e1c | Karoryfer Samples and Versilian Studios | CC0 (public domain)
    Guitar | Guitar Banjo | 21 | ganjo.sfz
    freepats/electric-bass-YR | 8dcb7ea9116f417273ef8c030d15e7b3aa654301 | FreePats | CC0 (public domain)
    Bass | Studio Finger Bass | 3 | FingerBassYR 20190930.sfz
    Bass | Studio Picked Bass | 2 | PickedBassYR 20190930.sfz
    sfzinstruments/karoryfer.growlybass | 4f483268fc66b5a6d5781d421c0d11b8d08d3fc6 | Karoryfer Samples | CC0 (public domain)
    Bass | Growly Bass | 175 | growlybass_clean.sfz
    sfzinstruments/karoryfer.swagbass | 9d10fcae71af1975988ddecd5af1c95d372c7355 | Karoryfer Samples | CC0 (public domain)
    Bass | Swag Bass | 138 | swagbass_clean.sfz
    Bass | Shiny Bass | 104 | swagbass_shiny.sfz
    sfzinstruments/karoryfer.pastabass | 90135cd026db5d4fa0fe538240b4203f085f5244 | Karoryfer Samples | CC0 (public domain)
    Bass | Pasta Bass | 53 | tagliatelle.sfz
    sfzinstruments/karoryfer.ergo | c3232f03608e07e4e274c8ad9a1a4c32885f75c4 | Karoryfer Samples | CC0 (public domain)
    Bass | Ergo Upright Bass | 121 | ergo_pizz.sfz
    sfzinstruments/dsmolken.double-bass | c2985eb647109d2a8f30a70071e3e163339d7396 | D. Smolken | CC0 (public domain)
    Bass | Jazz Double Bass | 130 | d_smolken_rubner_bass_pizz.sfz
    Orchestra | Bowed Double Bass | 136 | d_smolken_rubner_bass_arco.sfz
    sfzinstruments/karoryfer.sneakybass | cc1a67e5c913678b85eaad1a3b5cb180d3be3e2d | Karoryfer Samples | CC0 (public domain)
    Bass | Sneaky Double Bass | 142 | Programs/02-sneakybass_pluck.sfz
    freepats/lately-bass | e27530dec05161ec3b661e86f4feb2065e0675aa | FreePats | CC0 (public domain)
    Bass | Digital Bass | 3 | LatelyBass 20240409.sfz
    sfzinstruments/karoryfer-bigcat.cello | 6fd75fbfc1dbb3109bf26220ba1adea46188a18b | Karoryfer Samples and Bigcat Instruments | CC0 (public domain)
    Orchestra | Solo Cello | 90 | Programs/01- Bowed (velocity layer).sfz
    Orchestra | Solo Cello Pizzicato | 17 | Programs/03- Plucked.sfz
    sfzinstruments/karoryfer.meatbass | ac9e859564bda286ab5ec672d00ff1aa2fef2895 | Karoryfer Samples | CC0 (public domain)
    Orchestra | Plucked Contrabass | 121 | Programs/04_pizz.sfz
    sfzinstruments/Ixox.Flute | 0cc54468bb0d2d9b32921958585caad65ba8df21 | Xavier Hosxe | CC BY 4.0
    Orchestra | Solo Flute | 7 | Ixox Flute.sfz
    sfzinstruments/MTG.SoloSax | b494d256549b3d088fdec176ce82867f8a1f58b2 | Music Technology Group, Universitat Pompeu Fabra | CC BY 4.0
    Orchestra | Solo Soprano Sax | 26 | MTG Solo Saxophones/MTG Soprano Sax.sfz
    Orchestra | Solo Alto Sax | 27 | MTG Solo Saxophones/MTG Alto Sax.sfz
    Orchestra | Solo Tenor Sax | 27 | MTG Solo Saxophones/MTG Tenor Sax.sfz
    Orchestra | Solo Baritone Sax | 24 | MTG Solo Saxophones/MTG Baritone Sax.sfz
    sfzinstruments/karoryfer.war-tuba | 5b62dd6ef6b00281bb734769e44a63f5e013018a | Karoryfer Samples | CC0 (public domain)
    Orchestra | War Tuba | 76 | Programs/2-solo-poly.sfz
    freepats/timpani | 21e505407fc6c43bdaa801ce57ff6a3a16dbe8b0 | FreePats | CC0 (public domain)
    Orchestra | Concert Timpani | 9 | Timpani 20240809.sfz
    freepats/bagpipe | 496f2f6e82f226d650e270c0f0ad5febbebec249 | FreePats | CC0 (public domain)
    World | Highland Bagpipe | 15 | Bagpipe 20260806.sfz
    freepats/ocarina1 | 241bdfde388624d9ea598ac183c3e50071c89924 | FreePats | CC0 (public domain)
    World | Clay Ocarina | 3 | Ocarina 20241002.sfz
    sfzinstruments/aliexpress-erhu | 6615047b2fd06126877483e97b8bb4af9d00b080 | Karoryfer Samples and Versilian Studios | CC0 (public domain)
    World | Erhu | 26 | Programs/02-erhu_long.sfz
    sfzinstruments/Karoryfer.HorsePulse | 6f4749d54512d762098ca726a3cbd13444562904 | Karoryfer Samples | CC0 (public domain)
    World | Bass Lyre | 80 | Programs/03-pluck.sfz
    sfzinstruments/cithara-barbarica | a47c10dc4a26538a8a56d31d3436488138292ca2 | Karoryfer Samples and Versilian Studios | CC0 (public domain)
    World | Barbarian Lyre | 73 | Programs/02-cithara_barbarica_finger.sfz
    freepats/tubular-bells1 | 7809b71545dab785a424280c67642a4b8c7b1cdd | FreePats | CC0 (public domain)
    Bells and mallets | Church Tubular Bells | 13 | TubularBells 20241130.sfz
    freepats/hang-D-minor | fdeca2ec981ab374607f250bccb1452b531ac13a | FreePats | CC0 (public domain)
    Bells and mallets | Hang Drum | 13 | Hang-D-minor 20220330.sfz
    freepats/glass | 8b2fd2c0dfc334b6c16eaac418c8e73020be1105 | FreePats | CC0 (public domain)
    Bells and mallets | Singing Glasses | 11 | Glass-20191227.sfz
    sfzinstruments/jlearman.SteelDrum | dc15a36ad69a43b0d240fcbd0cc78fbc61b2b47e | Jeff Learman | Unlicense (public domain)
    Bells and mallets | Tenor Steel Drum | 36 | jSteelDrum-noxfade.sfz
    freepats/synth-crystal | 5db4d88550f124cfd26ffe6bd283befe3a35313f | FreePats | CC0 (public domain)
    Bells and mallets | Crystal Synth | 2 | SynthCrystal 20190812.sfz
    freepats/synth-fifths | 7ee6901252a818c257c387bdf89a0a52cc5cb3fc | FreePats | CC0 (public domain)
    Lead | Fifths Synth | 7 | SynthFifths 20200519.sfz
    freepats/synth-calliope | b2a14048eeb82c8e6745a94221f1d559e22e2700 | FreePats | CC0 (public domain)
    Lead | Calliope Synth | 3 | SynthCalliope 20200512.sfz
    freepats/synth-square | 6d204b085af42f023770a3add2eeea9f9dbc5f14 | FreePats | CC0 (public domain)
    Lead | Square Synth | 7 | SynthSquare 20200512.sfz
    freepats/synth-bass-lead | 426f32da700c42a4071b5061ee3bb2fc92de0680 | FreePats | CC0 (public domain)
    Lead | Bass and Lead Synth | 3 | SynthBassLead 20200522.sfz
    sfzinstruments/karoryfer.weresax | a4d756b21d2a573aca0d840cce7e71ba5effd4c6 | Karoryfer Samples | CC0 (public domain)
    Lead | Saxophone Synth | 70 | Programs/sxnth.sfz
    freepats/synth-bass-1 | 17095d4d23e960b0566489dc506cc858e3b50e0b | FreePats | CC0 (public domain)
    Bass | Sampled Synth Bass 1 | 1 | SynthBass1 20190723.sfz
    freepats/synth-bass-2 | 66e5cee74977d2b7804ce9820c1667e7aaf3737f | FreePats | CC0 (public domain)
    Bass | Sampled Synth Bass 2 | 2 | SynthBass2 20210405.sfz
    freepats/new-age | f277fa2463180f2aee6f481c3d08644533f3ce98 | FreePats | CC0 (public domain)
    Pads | New Age Pad | 4 | NewAge 20190730.sfz
    freepats/sweep-pad | ed3e294fcec8c3ea3ec84471f8c7a75bc09eba04 | FreePats | CC0 (public domain)
    Pads | Sampled Sweep Pad | 2 | SweepPad 20190813.sfz
    freepats/synth-pad-bowed | 1646e448ff4cfa966496af3e07a68d7778c85d58 | FreePats | CC0 (public domain)
    Pads | Bowed Pad | 11 | SynthPadBowed 20190719.sfz
    freepats/synth-pad-choir | b801f7fc3eee44f575cd480750aea4f6a16a07a9 | FreePats | CC0 (public domain)
    Pads | Synth Choir | 6 | SynthPadChoir 20200516.sfz
    freepats/synth-soundtrack | ecfc6372bf5ece4183b81ced3380758d60bcb4d9 | FreePats | CC0 (public domain)
    Pads | Soundtrack Pad | 9 | SynthSoundtrack 20200521.sfz
    freepats/synth-goblins | f6034596936ddb8f94832106a6d13c19d7ac07ea | FreePats | CC0 (public domain)
    Pads | Goblin Pad | 10 | SynthGoblins 20200612.sfz
    freepats/synth-scifi | b630598bd2832bcf69a8d8ff7cc61f90f2b51421 | FreePats | CC0 (public domain)
    Pads | Sci-Fi Pad | 13 | SynthSciFi 20200517.sfz
    sfzinstruments/karoryfer.caveman-cosmonaut | 9de9bcfcbc6d2b20bea5c1116cd07a310febc339 | Karoryfer Samples | CC0 (public domain)
    Pads | Caveman Cosmonaut | 41 | Programs/main.sfz
    sfzinstruments/karoryfer.string-cyborgs | f2238b3e36ae64c6383356221dc89c9c476c7b11 | Karoryfer Samples | CC0 (public domain)
    Pads | String Cyborg | 5 | Programs/ironface_clean.sfz
    freepats/synth-strings-1 | c0ecbfd69cc242703c6342fcb3a7ffe8cd493ec7 | FreePats | CC0 (public domain)
    Synth strings | Sampled Synth Strings 1 | 3 | SynthStrings1 20200528.sfz
    freepats/synth-strings-2 | 1f4f3ba29bcbbb182fa9843f3e3acb463155e9aa | FreePats | CC0 (public domain)
    Synth strings | Sampled Synth Strings 2 | 5 | SynthStrings2 20200528.sfz
    freepats/synth-brass-1 | a2d2111daae3e45761c5cabd480f4c60258bd645 | FreePats | CC0 (public domain)
    Synth brass | Sampled Synth Brass 1 | 3 | SynthBrass1 20210426.sfz
    freepats/synth-brass-2 | d62f2c8af4553fb3282cb7509ac5dbc2c429937b | FreePats | CC0 (public domain)
    Synth brass | Sampled Synth Brass 2 | 1 | SynthBrass2 20240610.sfz
    freepats/world-percussion | e54eb2912a0d6d4444ab205d52f778e27da0fc96 | FreePats | CC0 (public domain)
    Percussion | World Percussion | 7 | WorldPercussion 20200905.sfz
    freepats/synthesizer-percussion | 39bbabce8e0e10aa259d5d94fca329f668733185 | FreePats | CC0 (public domain)
    Percussion | Vintage Synth Percussion | 1 | SynthesizerPercussion-20220718.sfz
    sfzinstruments/body_percussion | 4ac9d8966679c648b62fa10a188179e186b97f24 | Karoryfer Samples and Versilian Studios | CC0 (public domain)
    Percussion | Body Percussion | 58 | Programs/body.sfz
    sfzinstruments/kinwie.dim-cabasa | 016457e51a3e6558ab49676789260b54ff52ff1b | Kinwie | CC BY 4.0
    Percussion | Cabasa | 11 | Dim Cabasa.sfz
    freepats/muldjordkit | 719fe72bc6693b94f1229674e202881145ab44ed | Lars Muldjord, FreePats | CC BY 4.0
    Drum kits | Muldjord Kit | 132 | MuldjordKit 20201018.sfz
    """
}
