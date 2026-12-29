![Faderwood: a free music studio for your Mac. Record, play, mix and export.](docs/banner.png)

**Welcome!** Faderwood is a place to make music on your Mac. Plug in a keyboard or a
microphone, lay down a beat, record over it, and mix it into a finished song. It's free,
it's open source, and if you have used Logic Pro you will find your way around quickly.

[Get started](#get-started) · [Sample like on an MPC](#sample-like-on-an-mpc) · [Play it with an AKAI MPK](#play-it-with-an-akai-mpk) · [Shortcuts](#shortcuts) · [Free sounds](#free-sounds) · [Help out](#help-out)

![A song in Faderwood: drums, piano, guitar, bass and lead on the timeline, with the piano roll open below](docs/studio.png)

## Sample like on an MPC

Turn your voice, a record or anything around you into an instrument. Faderwood has a 16-pad
sampler that works the way an MPC does: hit a pad to record into it, chop the recording up, and
play the pieces back as a beat.

![Sixteen pads with a chopped recording, its waveform and its controls](docs/pads.png)

- **Record straight into a pad.** Hold it while you sing and let go to stop. The silence around
  your sound is trimmed for you.
- **Start with ten sample packs.** House, techno, boom bap, trap, studio drums, Latin percussion,
  tabla and more: 160 sounds that come with the app, ready on the pads.
- **Chop it.** Spread one recording over the pads, at each hit or in equal parts.
- **Play it your way.** Use your controller's pads or keys, the mouse, or the computer keyboard.
  One sample can also be spread over a whole keyboard and played as a melody.
- **Roll it.** Turn on note repeat and hold a pad or drum for hi-hat rolls and stutters, always in time
  with the song.
- **Make it yours.** Trim, reverse, loop and tune each pad, and let pads cut each other off.
- **Build the beat.** Record your playing, or fill in a step grid with a row for each pad.

[How to sample, step by step](#sample-with-pads-or-keys)

## Build a beat

Click steps into the drum grid, or play them on your pads. There are four drum kits built
in, 16 or 32 steps to fill, and swing when it needs to loosen up.

![The drum sequencer with a kick, snare and hi-hat pattern](docs/beats.png)

## Shape the sound

Every synth control is on one screen, and any knob can follow a knob on your controller:
right-click it, then move the one you want.

![Synth controls for oscillators, filter, envelopes and movement](docs/sound.png)

## Mix it

Faders, sends and effects sit on every track, with a limiter on the master. Draw volume
and pan changes on the timeline, or record them by turning a knob.

![The mixer, with effects, sends and faders for each track](docs/mixer.png)

## Try a finished song

**[Download Kitchen Lights](https://github.com/winluisplus/faderwood/releases/download/v0.1.0/Kitchen-Lights.zip)**,
unzip it and open it with **File > Open**. It's a short house track with drums, piano and sub
bass, so you can see how a whole song is put together. [More about it](Examples/README.md)

## Everything in the box

- Audio, instrument and drum tracks, with looping, trimming, splitting, fades and gain
- Recording from any input, with count-in, metronome and cycle; each audio pass is kept
- Piano roll with quantize strength and swing
- Note-by-note tuning for recorded voices, with vibrato control
- Tempo and time signature changes anywhere in a song
- A 16-pad sampler that records from your microphone, chops, reverses, loops and tunes
- EQ, compressor, drive, chorus, delay, reverb and limiter
- Mastering with a multiband compressor, stereo width, a maximizer and loudness meters
- A synth, four drum kits and the Mac's built-in instruments, with more as free downloads
- Audio Unit instruments and effects that follow the song's tempo, SFZ instruments and SoundFonts
- Plug-in delay compensation that keeps tracks in time without holding back what you play live
- Autosave, recovery after a crash, and export to WAV or M4A, whole or track by track

## Get started

**[Download Faderwood for Mac](https://github.com/winluisplus/faderwood/releases/latest)**
(macOS 13 or later, Apple silicon or Intel)

1. Open the `.dmg` and drag Faderwood into Applications.
2. Open Faderwood. macOS will stop it the first time, because the app isn't registered with
   Apple yet.
3. Allow it once:
   - **macOS 15 or later:** open System Settings > Privacy & Security, scroll down and click
     **Open Anyway**.
   - **macOS 13 or 14:** right-click Faderwood in Applications, choose **Open**, then **Open**
     again.

macOS asks for the microphone the first time you use an audio input.

### Build it yourself

With Xcode 15 or later:

```bash
git clone https://github.com/winluisplus/faderwood.git
cd faderwood
scripts/build-app.sh
open build/Faderwood.app
```

`scripts/build-dmg.sh` makes the disk image.

## Play it with an AKAI MPK

Plug it in and play. The keys play the selected track and the pads (channel 10) play the
drum track. The first time it sees an MPK, Faderwood asks you to turn each knob once; after
that they control volume, pan, reverb, delay and four controls of the current sound.

To change track from the pads, press **PROG CHANGE** on the MPK so it lights up: pad 1 selects
track 1, pad 2 track 2, and so on, with bank B for tracks 9 to 16. Press it again to play drums.
(**PROG SELECT** is different: it changes the MPK's own presets.)

It was made with an MPK mini 3. Other MIDI keyboards connect the same way.

## Shortcuts

| Key | Does | Key | Does |
|---|---|---|---|
| Space | Play or stop | R | Record |
| Return | Go to start | C | Cycle |
| K | Metronome | M / S | Mute / solo |
| X | Mixer | P | Editor |
| B | Sound | Y | Library |
| G | Pads | L | Master |
| Q | Quantize | N | Note repeat for pads |
| Cmd-D | Duplicate clips | Cmd-T | Split at playhead |
| Cmd-K | Play notes from the computer keyboard | | |

Drag a clip's right edge to trim it, or the top of that edge to loop it. Hold Option while
dragging to copy, and Control to ignore the grid. Double-click empty space to make a clip
or a note. Cmd-scroll or pinch to zoom.

## Sample with pads or keys

Press **G** and add a pad track. Pads 1 to 8 are bank A on an MPK mini, and 9 to 16 are bank B.
Keys work too: every sixteen keys from C2 play pads 1 to 16.

1. Click **Record Sample**.
2. Hold a pad while you sing or make a sound, and let go to stop. Or tap it to start and tap
   again to stop, which leaves both hands free.
3. Play it. Silence before and after the sound is trimmed for you, and you can drag either end
   of the waveform to change that.

- **Chop** spreads one recording over the pads, at each hit or in equal parts. Right-click an
  audio clip in the song to chop that instead.
- **Play on Keys** puts a sample on a new track, where every key plays it at its own pitch.
- **Hold** stops when you let go, **Loop** repeats until you do, and pads in the same **Choke**
  group cut each other off.
- **Repeat** (or the **N** key) plays a held pad or drum again and again, from 1/4 notes to 1/32 triplets.
  You can change the speed while you hold it, and recorded repeats land exactly on the grid.
- **New Pattern** makes a step grid with a row for each pad.

You can also drop audio files on the pads.

## Master your song

Press **L** for the master. Pick a **Chain** as a starting point, choose how loud the song should
be, and click **Match Loudness**. Faderwood measures the whole song and sets the Maximizer to reach
that level, without going over its ceiling. Exporting tells you how loud the file came out.

Loudness is measured in LUFS, the unit streaming services use. Around -14 suits most of them.

Projects with pads or the new mastering effects need version 0.5.0 or later.

## Change pitch and time

Double-click an audio clip to transpose it, fine-tune it or change its length. Pitch and length
are independent, and the original recording is never changed.

- **Fit a loop to your song:** type the tempo it was recorded at into **Clip tempo**.
- **Keep it on the beat:** turn on **Follow tempo**, and the clip stretches wherever the tempo
  changes.
- **Stretch by hand:** hold Option and drag the clip's right edge.

## Tune a voice

Double-click a recording of one voice and choose **Notes**. Faderwood finds the notes that were
sung and shows them on a keyboard, with a line for the exact pitch. The singer's tone stays
natural, and the original recording is never changed.

- **Move a note:** drag it up or down. It lands on the nearest note; hold Control to move it
  freely. The arrow keys move the selected notes too, and Shift moves them an octave.
- **Tune everything at once:** pick the **Scale** of your song and click **Tune All**.
- **Calm a wavering note:** turn up **Steady**. At 100% the pitch is completely flat.
- **Put a note back:** double-click it, or press Delete.
- **Split or join notes:** right-click one.

It works on anything that plays one note at a time, like a voice, bass or flute, but not on chords
or a full mix. Projects with tuned notes need version 0.4.0 or later.

## Change tempo and time signature

Click **+** next to the signature, or right-click the ruler, and type the bar where the change
starts. `5` is bar 5, and `5.3` is its third beat. Time signatures start on bar lines.

Changes appear under the ruler. Click one to edit it, drag it to move it, or right-click it to
remove it. The tempo and signature at the top belong to the part of the song under the playhead.

Notes and automation follow the tempo. Recordings keep their speed unless **Follow tempo** is on.
Projects with changes need this version or later.

## Not included

Tuning notes inside chords, stretching parts of a clip separately, loop
libraries, automatic drummers, notation, surround, video, take comping and opening Logic
projects. Tempo changes happen at once; gradual speeding up or slowing down needs several small
changes.

## Free sounds

Ten sample packs come with the app, under **Sample packs** in the Library. Every sound in them is in
the public domain, so you can use them in any song: see [where they come from](Support/Packs/README.md).
More instruments are a click away under **Free downloads**:

| Library | Licence |
|---|---|
| [VSCO 2 Community Edition](https://github.com/sgossner/VSCO-2-CE), Versilian Studios | CC0 |
| [Virtuosity Drums](https://github.com/sfzinstruments/virtuosity_drums), Versilian Studios | CC0 |
| [Salamander Grand Piano](https://github.com/sfzinstruments/SalamanderGrandPiano), Alexander Holm, retuned by Markus Fiedler | CC BY 3.0 |

These are downloaded one instrument at a time from the Library and are not part of this
repository. [GeneralUser GS](https://www.schristiancollins.com) is another good free set:
download it from its author, then add it with the + button in the Library.

## Help out

Found something odd, or missing something you need?
[Open an issue](https://github.com/winluisplus/faderwood/issues) and say what you were
doing and which Mac and controller you use. Code is welcome too. Run the tests first:

```bash
scripts/test.sh
```

`FaderwoodDSP` is the C sound engine, which never allocates or locks on the audio thread.
`FaderwoodCore` is the project model and editing. `FaderwoodAudio` connects devices, plug-ins
and sound files. `Faderwood` is the app. Use the script rather than `swift test`, which
crashes on some macOS 13 systems with Xcode 15.2 even for an empty package.

## Licence

© 2026 WinLuisPlus. Faderwood is free software under the GNU General Public License, version 3
or later, and comes with no warranty. See [LICENSE](LICENSE).

The sample song "Kitchen Lights" is under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
