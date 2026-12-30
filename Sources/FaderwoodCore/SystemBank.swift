/// The sound bank that comes with every Mac, made by Roland in 1997 for Apple. Its sounds are read where they are, never copied or redistributed.
/// Section: name, program, and after a slash the variation (128 is a drum kit).
enum SystemBank {
    static let all: [(category: String, name: String, program: Int, bank: Int)] = {
        var out: [(category: String, name: String, program: Int, bank: Int)] = []
        for line in text.split(separator: "\n") {
            let halves = line.split(separator: ":", maxSplits: 1), category = halves[0].trimmingCharacters(in: .whitespaces)
            for item in halves[1].split(separator: ";") {
                let words = item.split(separator: " "), at = words.last!.split(separator: "/").map { Int($0)! }
                out.append((category, words.dropLast().joined(separator: " "), at[0], at.count > 1 ? at[1] : 0))
            }
        }
        return out
    }()
    private static let text = """
    Keys: Grand Piano 0; Bright Piano 1; Electric Piano 4; Clavinet 7; Rock Piano 2; Honky-tonk Piano 3; Detuned Electric Piano 4/8; Sixties Electric Piano 4/24; Soft Electric Piano 4/16; Digital Piano 5; Detuned Digital Piano 5/8; Harpsichord 6; Double Harpsichord 6/8
    Organs: Church Organ 19; Drawbar Organ 1 16; Detuned Drawbars 16/8; Sixties Organ 16/16; Jazz Organ 16/32; Percussion Organ 17; Detuned Percussion Organ 17/8; Click Organ 17/32; Rotary Rock Organ 18; Cathedral Organ 19/8; Chapel Organ 19/16; Reed Organ 20; French Accordion 21; Italian Accordion 21/8; Harmonica 22; Bandoneon 23
    Bells and mallets: Vibraphone 11; Celesta 8; Glockenspiel 9; Music Box 10; Marimba 12; Xylophone 13; Tubular Bells 14; Church Bell 14/8; Carillon 14/9; Tinkle Bell 112; Steel Drums 114; Kalimba 108; Synth Mallet 98/1
    Guitar: Nylon Guitar 24; Steel Guitar 25; Clean Electric 27; Overdriven Guitar 29; Ukulele 24/8; Soft Nylon Guitar 24/32; Twelve-string Guitar 25/8; Mandolin 25/16; Jazz Guitar 26; Hawaiian Guitar 26/8; Chorus Guitar 27/8; Muted Guitar 28; Funk Guitar 28/8; Tight Funk Guitar 28/16; Distortion Guitar 30; Feedback Guitar 30/8; Guitar Harmonics 31; Banjo 105
    Bass: Upright Bass 32; Finger Bass 33; Slap Bass 36; Picked Bass 34; Fretless Bass 35; Bright Slap Bass 37; Synth Bass 1 38; Classic Acid Bass 38/1; Resonant Synth Bass 38/8; Synth Bass 2 39; Soft Synth Bass 39/8; Bouncy Synth Bass 39/16
    Orchestra: Violin 40; Cello 42; Pizzicato 45; Harp 46; Strings 48; Choir 52; Trumpet 56; French Horn 60; Brass 61; Alto Sax 65; Clarinet 71; Flute 73; Slow Violin 40/8; Viola 41; Contrabass 43; Tremolo Strings 44; Timpani 47; Full Orchestra 48/8; Slow Strings 49; Choir Aahs 52/32; Voice Oohs 53; Orchestra Hit 55; Trombone 57; Bright Trombone 57/1; Tuba 58; Muted Trumpet 59; French Horn 2 60/1; Brass Section 2 61/8; Soprano Sax 64; Tenor Sax 66; Baritone Sax 67; Oboe 68; English Horn 69; Bassoon 70; Piccolo 72; Recorder 74
    World: Santur 15; Pan Flute 75; Blown Bottle 76; Shakuhachi 77; Whistle 78; Ocarina 79; Sitar 104; Bright Sitar 104/1; Shamisen 106; Koto 107; Taisho Koto 107/8; Bagpipe 109; Fiddle 110; Shanai 111
    Lead: Square Wave 80; Hollow Square 80/1; Sine Wave 80/8; Saw Wave 81; Bright Saw 81/1; Doctor Solo 81/8; Synth Calliope 82; Chiffer Lead 83; Charang 84; Solo Vox 85; Fifth Saw Wave 86; Bass and Lead 87
    Pads: Fantasia 88; Warm Analog Pad 89; Polysynth 90; Space Voice 91; Bowed Glass 92; Metal Pad 93; Halo Pad 94; Sweep Pad 95; Ice Rain 96; Soundtrack 97; Crystal 98; Atmosphere 99; Brightness 100; Goblin 101; Echo Drops 102; Echo Bell 102/1; Echo Pan 102/2; Star Theme 103; Synth Voice 54
    Synth strings: Synth Strings 1 50; Synth Strings 2 51; Synth Strings 3 50/8
    Synth brass: Synth Brass 1 62; Synth Brass 2 63; Synth Brass 3 62/8; Synth Brass 4 63/8; Analog Brass 1 62/16; Analog Brass 2 63/16
    Percussion: Agogo 113; Woodblock 115; Castanets 115/8; Taiko 116; Concert Bass Drum 116/8; Melodic Tom 1 117; Melodic Tom 2 117/8; Synth Drum 118; Classic 808 Tom 118/8; Electronic Percussion 118/9; Reverse Cymbal 119
    Effects: Guitar Fret Noise 120; Guitar Cut Noise 120/1; String Slap 120/2; Breath Noise 121; Flute Key Click 121/1; Seashore 122; Rain 122/1; Thunder 122/2; Wind 122/3; Stream 122/4; Bubbles 122/5; Birdsong 123; Dog 123/1; Horse Gallop 123/2; Tweeting Bird 123/3; Telephone 124; Old Telephone 124/1; Creaking Door 124/2; Closing Door 124/3; Record Scratch 124/4; Wind Chimes 124/5; Helicopter 125; Car Engine 125/1; Car Stop 125/2; Car Pass 125/3; Car Crash 125/4; Siren 125/5; Train 125/6; Jet Plane 125/7; Starship 125/8; Burst Noise 125/9; Applause 126; Laughing 126/1; Screaming 126/2; Punch 126/3; Heartbeat 126/4; Footsteps 126/5; Laser 127/2; Explosion 127/3
    Drum kits: Studio Kit 0/128; Power Kit 16/128; Electronic Kit 24/128; Classic 808 Kit 25/128; Jazz Kit 32/128; Brush Kit 40/128; Orchestra Kit 48/128; Sound Effects Kit 56/128
    """
}
