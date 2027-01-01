import Foundation

/// What Faderwood Help says. In the text, `{record}` becomes the key that does it now, lines that begin with “- ” are points and “1. ” are steps.
struct HelpTopic: Identifiable, Hashable {
    let section: String, title: String, text: String, words: String
    var show: BottomPanel?
    var id: String { title }
    static func == (a: HelpTopic, b: HelpTopic) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static let all: [HelpTopic] = [
        // MARK: Start
        t("Start", "Make your first song", """
            1. Pick a sound in the **Library** ({library}), or press {loops} for loops.
            2. Play it with a MIDI keyboard. Without one, press ⌘K and play with the computer keyboard.
            3. Press {record} to record, and Space to stop.
            4. Choose **Add Track** for the next part, and record again. You hear what you have so far.
            5. Open the **Mixer** ({mixer}) to balance the parts, then choose **File > Export**.
            """, "begin begginer new getting started tutorial how"),
        t("Start", "Begin from a template", """
            The welcome window has a template for each style, with a beat, bass and chords to build on. Space plays them round and round, and {cycle} lets the song run on.
            Everything in it can be changed. Open the beat to change how the drummer plays, and put your own parts on the Lead and Voice tracks.
            To get back to the window, choose **File > New from Template…**. To start without it, turn off **Show the welcome window** in Settings.
            """, "welcome window template style house techno pop trap start recent projects"),
        t("Start", "Find your way around", """
            The buttons at the top left open the Library and the panels at the bottom: Editor ({editor}), Sound ({sound}), Pads ({pads}), Mixer ({mixer}), Master ({master}) and Spatial ({spatial}). Press the same key again to close one.
            Playing and recording are in the middle, beside the position, tempo and time signature. Your controller’s name is at the top right.
            Drag the bar above the bottom panel to make it taller. Rest the pointer on any button to read what it does.
            """, "window interface layout buttons panels where"),
        t("Start", "Shortcuts", """
            - **Space** plays or stops, and **Return** goes to the start.
            - **{record}** records, **{cycle}** repeats a section, and **{click}** is the metronome.
            - **{mute}** mutes and **{solo}** solos the selected track.
            - **{quantize}** moves notes onto the beat, and **{padRepeat}** repeats held pads.
            - **⌘D** duplicates, **⌘T** splits at the playhead, and **⌘Z** undoes.
            - In Pro, **Tab** switches between the timeline and the clip grid, and **{padLaunch}** launches clips from the pads.
            See them all, and change them, in **Settings > Shortcuts**.
            """, "keys keyboard hotkeys commands"),
        t("Start", "Standard and Pro", """
            **Standard** shows your song on a timeline. **Pro** is made for bigger sessions: it adds a grid of clips you start live, scenes, and a row of devices for each track.
            Choose in **Settings > General > Workspace**. Nothing in your song changes when you switch, and clips in the grid are still there when you come back to Pro.
            """, "workspace mode ableton live session view professional switch"),
        // MARK: Pro
        t("Pro", "Play with the clip grid", """
            The grid has a column for each track and a row for each scene. Press **Tab** to switch between it and the timeline.
            - Click the triangle on a clip to start it. It waits for the next bar, so it’s always in time. Choose another step in **Start clips on**.
            - Click it again to stop. The square under a column stops that track, and **Stop All Clips** or Escape stops them all.
            - Each track plays one clip at a time. A new clip takes over from the one before.
            - Clips repeat until you stop them. Right-click one and choose **Play Once** to change that.
            While a track plays from the grid, its part on the timeline is silent. **Back to Arrangement** brings the timeline back.
            """, "launch trigger session view loop live ableton quantize start stop"),
        t("Pro", "Fill the grid", """
            - Double-click an empty cell of an instrument, drum or pad track to make a clip and open it in the editor.
            - Drag loops from the Library, or sound files from the Finder, onto a cell. Beside the last column they make a new track.
            - Drag a clip to move it. Hold Option to copy it.
            - On the timeline, right-click a clip and choose **Copy to Clip Grid**.
            Recordings in the grid are fitted to the tempo at the start of the song. Notes follow tempo changes.
            """, "add clips cell drag drop loops copy paste"),
        t("Pro", "Scenes", """
            A scene is a row of clips that belong together, like a verse or a drop. Click the triangle beside its name to start them all. Tracks without a clip in that row stop.
            Right-click a scene to rename, insert, duplicate or delete it. **New Scene from What’s Playing** makes a row from everything you hear now.
            """, "row launch together rename insert verse chorus drop"),
        t("Pro", "Launch clips from your pads", """
            Click **Launch from Pads**, or press {padLaunch}. The outlined clips are on your pads: the top row of pads is the top row of the outline, and a dashed outline is bank B.
            Press a pad to start its clip, and press it again to stop. Select another cell to move the outline. Press {padLaunch} again to play drums with the pads.
            A **Novation Launchpad X** or **Mini MK3** lights up with the colours of your clips. The column on its right starts scenes and its arrows move around the grid. This follows Novation’s manual but hasn’t been tried with a real one.
            """, "launchpad novation controller mpk bank trigger"),
        t("Pro", "Turn a live performance into a song", """
            Press {record} while the clip grid is showing and start clips as you like. When you stop, everything you launched is written on the timeline, where you can edit it.
            It takes the place of what was on those tracks during that time. Undo brings it back.
            To copy one clip instead, right-click it and choose **Copy to Arrangement at Playhead**.
            """, "record arrangement capture jam grid"),
        t("Pro", "The device row", """
            In Pro, the Sound panel ({sound}) shows the instrument and effects of the selected track side by side. Sound passes through them from left to right.
            Tick an effect’s box to turn it on or off. Use its **…** menu to move it or remove it.
            """, "effects chain plug-ins instrument rack order", .sound),
        // MARK: Controllers
        t("Controllers", "Connect a MIDI controller", """
            Plug it in. Faderwood recognises 79 keyboards and pad controllers from Akai, Novation, Arturia, Roland, Korg, Native Instruments, M-Audio and Nektar, and shows you what each part does. Others get a general setup.
            - **Keys** play the selected track.
            - **Pads** play the drum or pad track.
            - **Knobs** move volume, pan, reverb, delay and four controls of the sound on the selected track.
            - **Faders** set the volume of your tracks.
            Choose **Help > Controller Tour** to go through it again. Only the AKAI MPK mini 3 has been tried for real; the others are set up from what their makers publish.
            """, "midi keyboard usb akai mpk novation arturia roland korg plug setup"),
        t("Controllers", "Move any control with a knob", """
            Right-click a knob or fader on the screen, choose **Assign MIDI Control…**, then move the one you want to use on your controller.
            To undo it, right-click again and choose **Remove MIDI Control**. **Settings > Controllers** lists them all.
            """, "learn map mapping assign cc midi learn"),
        t("Controllers", "Choose tracks from an MPK mini 3", """
            Press **PROG CHANGE** so it lights up. Pad 1 selects track 1, pad 2 track 2, and so on, with bank B for tracks 9 to 16. Press it again to play drums.
            **PROG SELECT** is different: it changes the MPK’s own presets.
            """, "program change switch track akai pads"),
        t("Controllers", "My controller makes no sound", """
            - Look at the top right. If it says **No controller**, unplug the cable and plug it in again, or try another cable or port.
            - Select an instrument or drum track. Audio tracks don’t play notes.
            - Check that the track isn’t muted, and that no other track is on solo.
            - Look at **Settings > Audio** to see where the sound goes.
            - If pads start clips instead of drums, press {padLaunch}. If they choose tracks, press **PROG CHANGE** on an MPK.
            - If a note hangs, choose **Play > Silence All Notes** (⌘.).
            """, "problem silent not working help no audio stuck troubleshooting"),
        t("Controllers", "Play with the computer keyboard", """
            Press **⌘K**. The row from A to ; plays white keys, and the row above it plays the black ones. Z and X move an octave down and up. Hold Shift to play harder.
            While it’s on, those letters no longer work as shortcuts. Press ⌘K again to turn it off.
            """, "typing musical keyboard no midi"),
        // MARK: Recording
        t("Record", "Record a voice or an instrument", """
            1. Choose **Add Track > Audio**.
            2. Choose your microphone in **Settings > Audio**. macOS asks for permission the first time.
            3. Press **R** on the track to arm it, then {record} to record.
            Press **I** on the track to hear yourself. Use headphones, or the microphone picks up the speakers.
            A count-in gives you a bar to get ready. Change it beside the metronome.
            """, "microphone audio input arm monitor count-in vocals guitar"),
        t("Record", "Record notes", """
            Select an instrument, drum or pad track and press {record}. If several tracks are armed with their **R**, all of them record.
            Recordings keep the notes and how hard you played them. Bends and vibrato from a joystick or wheel are heard while you play, but not recorded.
            To have your notes moved onto the beat as you play, choose a step in **Settings > Recording**.
            """, "midi keys performance pitch bend joystick modulation vibrato wheel"),
        t("Record", "Record several takes", """
            Turn on the cycle ({cycle}) and record: every time round is kept as a take. Or record over a clip and the new recording joins it.
            Double-click the clip to see its takes. Drag across a take to use that part, and drag a cut to move it. **Flatten** turns the chosen parts into ordinary clips.
            Takes are for audio tracks. Notes add up on each pass instead.
            """, "comping comp cycle loop best parts vocals", .editor),
        t("Record", "My recording is late or early", """
            Go to **Settings > Recording** and change **Shift recordings**. Use a negative number if recordings land late, and a positive one if they land early.
            Bluetooth headphones add a delay that no app can remove. Use a cable while you record.
            """, "latency delay timing offset sync problem"),
        t("Record", "Repeat a section", """
            Drag along the top strip of the ruler to choose a section, then press {cycle}. Drag its ends to change it, or click it to turn it on or off.
            """, "cycle loop range region"),
        // MARK: Editing
        t("Edit", "Work with clips", """
            - Drag a clip to move it. Hold Option to copy it, and Control to ignore the grid.
            - Drag its right edge to trim it, or the top of that edge to repeat it.
            - **⌘T** splits at the playhead and **⌘D** duplicates.
            - Double-click to open it in the editor.
            Scroll to move around, and pinch or ⌘-scroll to zoom.
            """, "region move copy trim loop split duplicate cut paste zoom"),
        t("Edit", "Change notes in the piano roll", """
            Double-click a clip of notes. Double-click an empty place to add a note, drag notes to move them, and drag an end to change the length.
            Press {quantize} to move notes onto the **Grid**. **Strength** sets how far they move, and **Swing** delays every other one.
            """, "midi editor quantize velocity swing timing grid", .editor),
        t("Edit", "See your notes as sheet music", """
            Open a clip of notes and choose **Score** at the top of the editor. The page is tidied, but what you hear doesn’t change.
            Pick a length in **Note** and double-click the staff to add one. **Share** prints it, or saves a PDF or a MusicXML file for notation apps.
            """, "score notation print staff pdf musicxml", .editor),
        t("Edit", "Change the pitch or length of a recording", """
            Double-click an audio clip. You can transpose it, fine-tune it and change its length, each on its own.
            - Type the tempo it was recorded at into **Clip tempo** to fit it to your song.
            - Turn on **Follow tempo** to keep it on the beat when the tempo changes.
            - Hold Option and drag the clip’s right edge to stretch it by hand.
            The original recording is never changed.
            """, "transpose stretch flex time warp bpm speed", .editor),
        t("Edit", "Fix one late hit or word", """
            Open an audio clip and choose **Timing**. Click a hit to pin it, then drag the point where it should be. Pin the hits on either side to keep them where they are. Double-click a point to remove it.
            """, "timing flex warp stretch quantize audio", .editor),
        t("Edit", "Tune a voice", """
            Open a recording of one voice and choose **Notes**. Drag a note up or down, or pick the **Scale** of your song and click **Tune All**. Turn up **Steady** to calm a wavering note.
            Double-click a note to put it back the way it was sung.
            """, "autotune pitch correction vocal melodyne flex pitch", .editor),
        t("Edit", "Change a note inside a chord", """
            Open a recording of a piano or guitar and choose **Notes**. When it hears chords, Faderwood shows each note inside them, and you can move one while the others stay.
            It works best on a clean recording of one instrument. Drums, church organs and full mixes don’t work well.
            """, "polyphonic guitar piano tune melodyne", .editor),
        t("Edit", "Change the tempo or time signature", """
            Type a tempo at the top to change it. To change it partway through the song, click **+** beside the signature and type the bar where it starts.
            Turn on **Gradual** to speed up or slow down bit by bit. Changes appear under the ruler, where you can drag, edit or remove them.
            """, "bpm speed ritardando accelerando meter"),
        t("Edit", "Automation", """
            Click the curve button on a track and choose what to change over time, such as volume or pan. Click the line to add points and drag them.
            You can also record it: while recording, turn a knob or move a fader.
            """, "curve fade volume pan envelope draw"),
        // MARK: Beats
        t("Beats and sounds", "Make a beat", """
            Double-click an empty place on a drum track to make a pattern, then click steps to turn them on. Hold Option and drag a step up or down to change how hard it hits.
            Choose 16 or 32 **Steps**, and turn up **Swing** to loosen it.
            """, "drum sequencer steps pattern", .editor),
        t("Beats and sounds", "Let the drummer play", """
            Choose **Add Track > Drummer**. Drag the dot in its editor: right is busier, up is louder. Choose a **Style**, and set **Kick follows** to play along with your bass.
            **Turn into Notes** lets you edit every hit yourself.
            """, "automatic drums drummer style fills"),
        t("Beats and sounds", "Sample with the pads", """
            1. Press {pads} and add a pad track.
            2. Click **Record Sample**.
            3. Hold a pad while you make a sound, and let go to stop. Or tap to start and tap again to stop.
            The silence around the sound is trimmed for you. **Chop** spreads one recording over the pads, and **Play on Keys** lets you play it as a melody. You can also drop files on the pads.
            """, "mpc sampler record chop slice reverse", .pads),
        t("Beats and sounds", "Repeat a held pad", """
            Press {padRepeat} and hold a pad or drum. Choose the speed beside **Repeat**, from 1/4 notes to 1/32 triplets, even while you hold it. Repeats are always in time with the song.
            """, "note repeat roll hi-hat mpc trap", .pads),
        t("Beats and sounds", "Play an 808", """
            Open **808** in the Library and click **808 Set**. The pads get sixteen 808 drums, and the keys a tuned 808 bass. Hold one key and press another to glide between them. **Glide** sets how slowly.
            """, "bass sub trap kick slide portamento"),
        t("Beats and sounds", "Use loops", """
            Press {loops}. Click a loop to hear it at your song’s tempo, and drag it to a track or click **+**.
            **Song key** moves pitched loops to the key of your song. Add a folder of your own loops with **+** at the top.
            """, "library apple loops samples folder key"),
        t("Beats and sounds", "Get more sounds", """
            - Choose **Free Downloads** in the Library for over 100 recorded instruments.
            - Choose **File > Add Instrument or SoundFont…** for an SFZ, SF2 or DLS file you already have.
            - Audio Unit instruments on your Mac are in the Library too.
            Most downloads are free of any conditions. Some ask you to name their maker when you publish your music; **Settings > Credits** says which.
            """, "download instruments plugins vst audio unit sfz soundfont library licence"),
        t("Beats and sounds", "Shape a sound", """
            Press {sound} for every control of the selected track’s sound. Drag a knob up or down, hold Shift for small moves, and double-click to put it back.
            """, "synth knobs filter envelope oscillator", .sound),
        // MARK: Mixing
        t("Mix and export", "Mix your song", """
            Press {mixer}. Each track has a fader, pan, and sends to the reverb and delay. Click **Add Effect** to add EQ, compression, drive and more, or an Audio Unit plug-in.
            **M** silences a track and **S** plays it alone.
            """, "mixer fader volume pan eq compressor reverb effects send", .mixer),
        t("Mix and export", "Master your song", """
            Press {master}. Pick a **Chain** to start from, choose how loud the song should be, and click **Match Loudness**. Around −14 LUFS suits most streaming services.
            """, "loudness lufs limiter maximizer mastering loud spotify", .master),
        t("Mix and export", "Mix in spatial audio", """
            Press {spatial} and turn on **Spatial mix**. Tick **3D** beside a sound and drag it around the room. Turn on **Record movement** to record it moving while the song plays.
            Listen on ordinary headphones or on 5.1, 7.1 or 7.1.4 speakers. Your stereo mix is kept apart.
            Atmos masters follow the open ADM standard. Faderwood isn’t made or checked by Dolby, so try your master in Logic Pro or the Dolby Atmos Renderer before you send it out.
            """, "dolby atmos surround 3d binaural headphones adm", .spatial),
        t("Mix and export", "Export your song", """
            Choose **File > Export** (⌘E) and a format:
            - **WAV** in 16, 24 or 32-bit. 24-bit suits most uses, and 32-bit keeps every detail for more mixing.
            - **FLAC** in 16 or 24-bit has the same sound as WAV in a smaller file.
            - **M4A** is small and good for sending to people.
            You can also save each track as its own file, a spatial mix, or a movie with your song. The export holds what is on the timeline. Clips that are only in the clip grid aren’t part of it.
            """, "bounce save wav flac m4a mp3 bits stems share file"),
        t("Mix and export", "Make music for a movie", """
            Choose **File > Import Movie…**. Its pictures appear above the tracks, and its sound on a track of its own. Press {movie} to show the movie window.
            To finish, export with the format **Movie with your song**.
            """, "video film picture sync"),
        // MARK: Files
        t("Files and settings", "Save and go back", """
            Choose **File > Save** (⌘S) to give the song a name. Faderwood also keeps a safety copy while you work, and offers it if something goes wrong.
            Every save keeps the version before it. Choose **File > Go Back to Earlier Version** to open one. You can undo that too.
            **Settings > Saving** sets how many versions to keep and where new songs go.
            """, "autosave recover crash backup version history undo"),
        t("Files and settings", "Change how Faderwood looks", """
            **Settings > Appearance** has four themes, eight highlight colours, four sets of track colours and three track heights.
            """, "dark light theme color colour appearance customize"),
        t("Files and settings", "Change the shortcuts", """
            In **Settings > Shortcuts**, click a key and press the new one. If something else used it, that one loses its key. **Restore All** brings back the originals.
            """, "keyboard customize keys"),
        t("Files and settings", "The sound crackles or stops", """
            Look at **CPU** at the top right. If it’s high, turn off effects you don’t need, close other apps, or record heavy instruments to audio by exporting each track.
            If the sound went to the wrong place after you plugged something in, choose the output in **Settings > Audio**.
            """, "glitch pop cpu slow performance problem dropouts troubleshooting"),
        t("Files and settings", "Open a Logic project", """
            Faderwood can’t open Logic projects. In Logic, export the tracks as audio files, then import those here with **File > Import Audio…**. Notes can come as a MIDI file.
            """, "import logic pro x ableton stems"),
        t("Files and settings", "Open an FL Studio project or a MIDI file", """
            Choose **File > Open…** and pick an **.flp** or **.mid** file. It becomes a new song. To add it to the song you have open, use **File > Import MIDI or FL Studio File…** or drop it on the tracks.
            The notes, patterns, audio clips, tempo and volumes come along. FL Studio’s own instruments, effects and automation don’t, so similar sounds play the notes. If a sound file wasn’t found, put it next to the project and open it again.
            To go the other way, choose **File > Export MIDI File…** and open that in FL Studio.
            """, "flp fruity loops image-line midi mid import export convert"),
        t("Files and settings", "Report a problem", """
            Faderwood is free and open source. If something is odd or missing, open an issue at **github.com/winluisplus/faderwood/issues** and say what you were doing, and which Mac and controller you use.
            """, "bug support contact github feedback issue"),
    ]
    static let sections: [(String, [HelpTopic])] = { var names: [String] = []; for t in all where !names.contains(t.section) { names.append(t.section) }; return names.map { n in (n, all.filter { $0.section == n }) } }()
    private static func t(_ s: String, _ title: String, _ text: String, _ words: String, _ show: BottomPanel? = nil) -> HelpTopic { HelpTopic(section: s, title: title, text: text, words: words, show: show) }

    /// The text with the keys as they are set now. Where an action has no key, it says where to set one.
    @MainActor func text(_ o: Options) -> String {
        var s = text
        for k in Shortcut.allCases { let key = o.key(k); s = s.replacingOccurrences(of: "{\(k.rawValue)}", with: key.isEmpty ? "its key" : key.uppercased()) }
        return s
    }

    private static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased() }
    private static let index: [(title: [Substring], words: [Substring], text: [Substring])] = all.map { t in
        func cut(_ s: String) -> [Substring] { plain(s).split { !$0.isLetter && !$0.isNumber } }
        return (cut(t.title), cut(t.words + " " + t.section), cut(t.text))
    }
    private static let small: Set<String> = ["a", "an", "the", "to", "of", "in", "on", "do", "i", "how", "my", "is", "it", "can", "with", "for", "and", "or", "from"]
    /// Topics that have every word that was typed, the closest first. A word may be unfinished, or in the plural.
    static func search(_ typed: String) -> [HelpTopic] {
        let every = plain(typed).split { !$0.isLetter && !$0.isNumber }.map(String.init), want = every.filter { !small.contains($0) }
        let need = want.isEmpty ? every : want; guard !need.isEmpty else { return [] }
        var found: [(Int, Int)] = []
        for (i, t) in index.enumerated() {
            var score = 0, all = true
            for w in need {
                func hit(_ l: [Substring]) -> Int { l.contains { $0 == w } ? 3 : l.contains { $0.hasPrefix(w) || (w.count > 3 && w.hasSuffix("s") && $0.hasPrefix(w.dropLast())) } ? 2 : 0 }
                let s = max(hit(t.title) * 10, hit(t.words) * 5, hit(t.text)); if s == 0 { all = false; break }; score += s
            }
            if all { found.append((score, i)) }
        }
        return found.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.map { Self.all[$0.1] }
    }
}
