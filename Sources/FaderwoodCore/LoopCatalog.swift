/// The loops that come with the app, all written for it.
///
/// `Name | Kind | Style | Sound | options`, then either a line for each drum (its pitch, then X loud, x normal, o soft, . nothing)
/// or, for pitched loops, `>` a rhythm for every bar (start:length, in sixteenths, then `:n` for one note of the chord) and `=` the
/// chord of each bar; or `=` with whole bars written out as start:length:pitch. A `!` makes a note louder and a `-` softer.
/// Pitched loops use only the white keys, so all of them fit C major and A minor, and move together to any other key.
enum LoopCatalog {
    /// Decibels, from measuring every loop.
    static let levels: [String: Double] = [
        "Club House": -4, "Warehouse Techno": -5, "Boom Bap": -1, "Trap": -7, "Studio Drums": -1, "Garage Kit": -5, "Tabla": -8, "Orchestral Hits": -3,
        "Warm Pad": -7, "Tine Piano": -8, "Air Strings": -8, "Glass Bells": -6, "Mallet": -3, "Short Pluck": 2, "Electric Piano": 1, "Grand Piano": 4, "Clean Electric": 4, "Nylon Guitar": 4,
        "Vibraphone": 6, "Brass": 5, "Saw Lead": -2, "Soft Square": -2, "Upright Bass": 4, "Finger Bass": 4, "Slap Bass": 6, "Round Sub": 1,
    ]
    static let text = """
    Four on the Floor | Drums | House | Club House
    36 X...X...X...X...
    39 ....X.......X...
    42 ..x...x...x...x.
    50 o.o.o.o.o.o.o.oo

    Open Doors | Drums | House | Club House
    36 X...X...X...X...X...X...X...X.x.
    39 ....X.......X.......X.......X..o
    46 ..X...X...X...X...X...X...X...X.
    44 x..xx..xx..xx..xx..xx..xx..xx.xx
    37 .......o..o............o..o..o..

    Swing Shift | Drums | House | Club House | swing 0.55
    36 X...X...X...X...X...X...X..xX...
    38 ....X.......X..o....X.......X...
    42 x.xox.xox.xox.xox.xox.xox.xox.xo
    46 ..x...x...x...x...x...x...x...x.
    47 .............o..........o..o....

    Early Train | Drums | House | Club House
    36 X...X...X...X...
    37 ...x..x....x..x.
    51 ..X...X...X...X.
    50 xoxoxoxoxoxoxoxo

    Concrete | Drums | Techno | Warehouse Techno
    36 X...X...X...X...
    42 ..X...X...X...X.
    44 oxoooxoooxoooxoo
    50 ......o.......o.

    Pressure | Drums | Techno | Warehouse Techno
    36 X...X...X...X...X...X...X...X..x
    39 ....x.......x.......x.......x...
    46 ..X...X...X...X...X...X...X...X.
    41 ...o..o....o..o....o..o....o.oo.
    48 ..........o...............o..o..

    Tunnel | Drums | Techno | Warehouse Techno
    36 X...X...X...X...X...X...X...X...
    51 x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.
    37 ..o..o..o..o..o...o..o..o..o..oo
    45 .......x.......x.......x....x..x

    Broken Machine | Drums | Techno | Warehouse Techno
    36 X..X..X...X..X..X..X..X...X..x..
    38 ....X.......X.......X.......X.oo
    42 xoxoxoxoxoxoxoxoxoxoxoxoxoxoxoxo
    46 ..............x...............x.

    Corner Store | Drums | Hip-hop | Boom Bap | swing 0.6
    36 X......xX.x.....X......x..X.....
    38 ....X.......X.......X.......X...
    42 x.x.x.x.x.x.x.x.x.x.x.x.x.x.xox.

    Dusty Steps | Drums | Hip-hop | Boom Bap | swing 0.5
    36 X..x...X..X.....X..x...X..X...x.
    38 ....X..o....X.......X..o.o..X...
    44 x.xox.x.x.xox.x.x.xox.x.x.xox.x.
    46 ..............................x.

    Half Awake | Drums | Lo-fi | Boom Bap | swing 0.7
    36 X.........x.....X......x..x.....
    39 ....x.......x.......x.......x...
    44 x.o.x.o.x.o.x.o.x.o.x.o.x.o.xoo.
    51 ..o...o...o...o...o...o...o...o.

    Tape Shuffle | Drums | Lo-fi | Boom Bap | swing 0.8
    36 X.....x...X.....X.....x...X..x..
    37 ....X.......X.......X.......X..o
    42 x.xxx.xxx.xxx.xxx.xxx.xxx.xxx.xx

    Cold Hats | Drums | Trap | Trap | steps 32
    36 X...........x.......X...........X.....x.............X.......x...
    38 ................X...............................X...............
    39 ................x...............................x...............
    42 x...x...x...x...x...x...xoxoxoxox...x...x...x.x.x...x...xxxxxxxx
    46 ....................................................x...........

    Low Ride | Drums | Trap | Trap
    36 X......x..X.....X..x......X.....
    39 ........X...............X.......
    42 x.x.x.xxx.x.x.x.x.x.xxx.x.x.xxxx
    37 ...o......o........o......o.....

    Drill Steps | Drums | Trap | Trap
    36 X.........x..x..X......x..X.....
    38 ......X.......X.......X.....X...
    42 x..x..x.x..x..x.x..x..x.x..x.xx.
    51 ....o.......o.......o.......o...

    Backbeat | Drums | Rock | Studio Drums
    36 X.......X.x.....
    38 ....X.......X...
    42 X.x.X.x.X.x.X.x.

    Open Road | Drums | Rock | Studio Drums
    36 X.....x.X.......X.....x.X.x.....
    38 ....X.......X.......X.......X.oo
    51 X.x.X.x.X.x.X.x.X.x.X.x.X.x.X.x.
    49 X...............................

    Big Room Toms | Drums | Rock | Studio Drums
    36 X...X...X...X...X...X...X...X...
    41 X.xxX.xxX.xx....X.xxX.xx........
    45 ............X.xx........X.xxX.xx
    38 ............X...............X...

    Stadium | Drums | Pop | Studio Drums
    36 X.....x.X.......X.....x.X..x....
    39 ....X.......X.......X.......X...
    42 x.x.x.x.x.x.x.x.x.x.x.x.x.x.x...
    46 ..............................X.

    Glitter | Drums | Disco | Studio Drums
    36 X...X...X...X...X...X...X...X...
    38 ....X.......X.......X.......X..x
    42 xx..xx..xx..xx..xx..xx..xx..xx..
    46 ..X...X...X...X...X...X...X...X.

    Pocket | Drums | Funk | Garage Kit | swing 0.2
    36 X.x.......X..x..X.x....x..X.....
    38 ....X..o.o..X..o....X..o.o..X.oo
    42 x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.
    46 ......................x.........

    Tight Corner | Drums | Funk | Garage Kit
    36 X..x..x...X..x..X..x..x..X......
    38 ....X..o....X..o....X..o.o..X.o.
    42 xoxxxoxxxoxxxoxxxoxxxoxxxoxxxoxx

    Basement Band | Drums | Rock | Garage Kit
    36 X.x.....X.x.....X.x.....X.x...x.
    38 ....X.......X.......X.......X.xx
    46 X...X...X...X...X...X...X...X...

    Slow Six | Drums | Soul | Garage Kit | steps 12
    36 X.....X..x..X.....X....x
    38 ...X.....X.....X.....X.o
    42 xxxxxxxxxxxxxxxxxxxxxxxx

    Two Step | Drums | Garage | Club House | swing 0.6
    36 X.........x.....X......x..x.....
    38 ....X.......X.......X.......X...
    42 x.x..xx.x.xx..x.x.x..xx.x.xx..xo
    37 .......o.o.............o.o...o..
    46 ..............x...............x.

    Night Bus | Drums | Garage | Club House | swing 0.7
    36 X..x......X.....X..x......X..x..
    39 ....X.......X.......X.......X...
    44 xx.xx.xxxx.xx.xxxx.xx.xxxx.xx.xx

    Fast Lane | Drums | Drum and bass | Studio Drums
    36 X.........X.....X.........X.....
    38 ....X..o.o..X..o....X..o.o..X..o
    42 x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.
    51 X.......x.......X.......x.......

    Roller | Drums | Drum and bass | Garage Kit
    36 X.x.......x.....X.x.......X..x..
    38 ....X..o....X..o....X..o.o..X...
    42 x.xox.xox.xox.xox.xox.xox.xox.xo

    Beach Steps | Drums | Reggaeton | Trap
    36 X...X...X...X...X...X...X...X...
    38 ...X..X....X..X....X..X....X..X.
    42 x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.
    51 .................o.....o........

    One Drop | Drums | Reggae | Studio Drums | swing 0.5
    36 ........X...............X.......
    37 ........X...............X......o
    42 x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.x.
    46 ..............................x.

    Loose Wires | Drums | Electronic | Glitch and FX
    36 X.....X...X.....X..X......X...X.
    38 ....X.......X.......X.......X...
    42 x.x..xx.x.x..x.xx.x..xx.x.xx.x.x
    37 oo..o..oo..o..oooo..o..oo..o..oo
    39 .......x.........x.......x......

    Pocket Robot | Drums | Electronic | Glitch and FX
    36 X...X...X...X...X...X...X...X...
    44 ..x...x...x...x...x...x...x...x.
    41 ...x......x........x......x..x..
    50 ............x...................

    Conga Circle | Percussion | Latin | Latin Percussion
    38 ......X.......XX......X.......XX
    40 x.xx..x.x.xx....x.xx..x.x.xx....
    36 ..........................X.x...

    Bongo Walk | Percussion | Latin | Latin Percussion
    43 X.xox.xoX.xox.xoX.xox.xoX.xox.xo
    41 ............X...............X.x.
    42 x...x...x...x...x...x...x...x...
    44 ..x...x...x...x...x...x...x...x.

    Son Clave | Percussion | Latin | Latin Percussion
    37 X..X..X...X.X...
    46 x.xxx.xxx.xxx.xx

    Carnival | Percussion | Latin | Latin Percussion
    48 X.x...x.X..x....X.x...x.X..x....
    50 ....x.....x..xx.....x.....x..xx.
    42 xoxxxoxxxoxxxoxxxoxxxoxxxoxxxoxx
    36 ....X.......X.......X.......X.x.

    Shaker Bed | Percussion | House | Latin Percussion
    42 X.o.x.o.X.o.x.o.
    44 .o.x.o.x.o.x.o.x
    47 ....x.......x...

    Tabla Garden | Percussion | World | Tabla
    36 X.....X...x.....X.....X.........
    38 ..x.x...x...x.x...x.x...x...x.x.
    37 ...o...o.o.....o...o...o.o.o...o
    45 ............X...............X...

    Eight Steps | Percussion | World | Tabla
    51 X.......X.......X...............
    38 ..x.x.x...x.x.x...x.x.x...x.x.x.
    42 .....o.......o.......o..o.o..o.o
    41 ........................X.......

    War Drums | Percussion | Cinematic | Orchestral Hits
    36 X.....X.....X...X.....X...X.X...
    41 ...x..x..x..x.xx...x..x..x..xxxx
    47 ....X.......X.......X.......X...
    49 X...............................

    Ticking Clock | Percussion | Cinematic | Orchestral Hits
    37 X.o.x.o.X.o.x.o.X.o.x.o.X.o.x.o.
    50 ......x...x...........x...x..x..
    48 ............x...............x...
    36 X...............X...............

    Sleigh Ride | Percussion | Pop | Orchestral Hits
    46 X.x.X.x.X.x.X.x.
    44 ....X.......X...
    42 X...............

    Night Drive Pad | Chords | Synthwave | Warm Pad | minor send 0.25
    > 0:16
    = 45,57,60,64 | 41,57,60,65 | 48,55,60,64 | 43,55,59,62
    Night Drive Bass | Bass | Synthwave | Rubber Bass | minor
    > 0:2:0! 2:2:0 4:2:0 6:2:0 8:2:0! 10:2:0 12:2:0 14:2:1
    = 33,45 | 29,41 | 36,48 | 31,43
    Night Drive Pluck | Melody | Synthwave | Short Pluck | minor send 0.3
    > 0:2:0! 2:2:1 4:2:2 6:2:3 8:2:2! 10:2:1 12:2:2 14:2:1
    = 69,72,76,81 | 65,69,72,77 | 67,72,76,79 | 67,71,74,79

    Warm Room Keys | Chords | House | Tine Piano | minor send 0.2
    > 0:3! 6:2 10:3
    = 57,60,64,67 | 50,57,60,65 | 53,57,60,64 | 52,55,59,62
    Warm Room Bass | Bass | House | Round Sub | minor
    > 2:2:0! 6:2:0! 10:2:0! 13:1:1- 14:2:0
    = 33,45 | 38,50 | 29,41 | 28,40
    Warm Room Mallets | Melody | House | Mallet | minor send 0.3
    = 0:2:76! 3:2:72 6:2:69 11:2:72 14:2:74 | 0:2:77! 3:2:74 6:2:69 11:2:74 14:2:72 | 0:2:76! 3:2:72 6:2:69 11:2:72 14:2:71 | 0:2:74! 3:2:71 6:2:67 10:4:71-

    Rainy Window Keys | Chords | Lo-fi | Electric Piano | major send 0.15
    > 0:6 7:2- 10:5-
    = 50,60,65,69 | 43,59,65,69 | 48,59,64,67 | 45,60,64,67
    Rainy Window Bass | Bass | Lo-fi | Upright Bass | major
    = 0:6:38! 7:1:38- 8:4:45 14:2:41 | 0:6:43! 7:1:43- 8:4:38 14:2:35 | 0:6:36! 7:1:36- 8:4:43 14:2:47 | 0:6:45! 8:4:40 12:2:43 14:2:40
    Rainy Window Vibes | Melody | Lo-fi | Vibraphone | major send 0.25
    = 2:2:77 4:2:76 6:6:72 | 2:2:74 4:2:72 6:6:71 | 2:2:76 4:2:74 6:4:71 12:4:67- | 0:8:72 10:2:69- 12:4:67-

    Big Sky Piano | Chords | Pop | Grand Piano | major send 0.15
    > 0:4! 4:4- 8:4 12:4-
    = 48,60,64,67 | 43,59,62,67 | 45,60,64,69 | 41,60,65,69
    Big Sky Bass | Bass | Pop | Finger Bass | major
    > 0:3:0! 3:1:0- 6:2:0 8:3:0! 11:1:0- 14:2:1
    = 36,43 | 43,38 | 45,40 | 41,43
    Big Sky Lead | Melody | Pop | Saw Lead | major send 0.3
    = 0:3:76! 3:3:74 6:4:72 12:4:67 | 0:3:74! 3:3:72 6:6:71 14:2:72 | 0:3:72! 3:3:74 6:4:76 12:4:79 | 0:6:77! 6:4:76 10:6:74

    Cold Street Bells | Melody | Trap | Glass Bells | minor send 0.3
    = 0:3:76! 3:3:72 6:2:69 8:3:76 11:3:72 14:2:71 | 0:3:69! 3:3:72 6:2:76 8:6:74 | 0:3:77! 3:3:72 6:2:69 8:3:77 11:3:76 14:2:72 | 0:3:71! 3:3:74 6:2:76 8:8:71
    Cold Street Sub | Bass | Trap | Round Sub | minor
    = 0:6:33! 7:3:33 12:3:33 | 0:5:33! 10:2:40 12:4:33 | 0:6:29! 7:3:29 12:3:29 | 0:6:28! 8:4:28 12:4:31
    Cold Street Choir | Chords | Trap | Choir | minor send 0.35
    > 0:15-
    = 57,64,69,72 | 57,64,69,72 | 53,60,65,69 | 52,59,64,67

    Dark Hall Stab | Chords | Techno | Short Pluck | minor send 0.35
    > 3:1! 6:1 11:1! 14:1-
    = 57,60,64 | 57,60,65
    Dark Hall Bass | Bass | Techno | Wide Reese | minor
    > 1:1:0- 2:1:0 3:1:0! 5:1:0- 6:1:0 7:1:0! 9:1:0- 10:1:0 11:1:0! 13:1:0- 14:1:1 15:1:0
    = 33,36 | 33,31
    Dark Hall Sequence | Melody | Techno | Soft Square | minor send 0.3
    > 0:1:0! 2:1:0- 3:1:1 5:1:0 6:1:2! 8:1:0- 10:1:1! 11:1:0 13:1:2 14:1:3
    = 57,60,64,67 | 57,62,64,65

    Sunday Walk Guitar | Chords | Funk | Clean Electric | major send 0.1
    > 2:1 4:1! 7:1- 10:1 12:1! 15:1-
    = 57,60,65,69 | 55,59,64,67 | 57,60,64,69 | 59,62,65,67
    Sunday Walk Bass | Bass | Funk | Slap Bass | major
    > 0:2:0! 3:1:0 6:1:1! 8:2:0 11:1:2 13:1:0- 14:2:2
    = 38,50,45 | 40,52,47 | 41,53,48 | 43,55,50
    Sunday Walk Horns | Melody | Funk | Brass | major send 0.15
    = 0:2:69! 3:1:72 4:4:74 | 6:1:71 7:1:72 8:4:76! | 0:2:77! 3:1:76 4:4:72 | 4:1:74 6:1:74 8:2:77! 12:4:79!

    Slow Tide Strings | Chords | Ambient | Air Strings | major send 0.45
    > 0:16
    = 53,60,64,69 | 52,60,64,67 | 50,60,65,69 | 57,60,64,69
    Slow Tide Bass | Bass | Ambient | Round Sub | major
    > 0:15:0
    = 41 | 40 | 38 | 33
    Slow Tide Bells | Melody | Ambient | Glass Bells | major send 0.5
    = 2:6:84- 10:6:79- | 4:8:76- | 2:6:81- 10:6:77- | 4:4:76- 8:8:72-

    Paper Lanterns Guitar | Chords | Latin | Nylon Guitar | minor send 0.2
    > 0:3:0! 2:2:1 3:3:2 6:2:3! 8:3:0 10:2:1 11:3:2 14:2:3
    = 45,57,60,64 | 43,55,59,62 | 41,57,60,65 | 43,59,62,67
    Paper Lanterns Bass | Bass | Latin | Finger Bass | minor
    > 0:3:0! 3:3:1 6:2:0 8:3:0! 11:3:1 14:2:0
    = 33,40 | 31,38 | 29,36 | 31,38
    Paper Lanterns Flute | Melody | Latin | Flute | minor send 0.3
    = 0:3:76! 3:3:77 6:4:76 12:2:74 14:2:72 | 0:3:74! 3:3:76 6:6:74 14:2:71 | 0:3:72! 3:3:74 6:4:72 12:2:71 14:2:69 | 0:6:71! 8:2:74 10:6:71
    """
}
