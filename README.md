# Faderwood

A free, open source music studio for the Mac: record audio, make beats, play a MIDI
keyboard, edit notes, mix and export. The layout and shortcuts will feel familiar if
you have used Logic Pro.

![The Faderwood window](docs/screenshot.png)

## Start

You need macOS 13 or later and Xcode 15.

```bash
scripts/build-app.sh
```

```bash
open build/Faderwood.app
```

The app is signed only for the Mac that built it. Sharing a built copy with other people
needs an Apple developer certificate.

## With an AKAI MPK

Plug it in and play. The keys play the selected track and the pads (channel 10) play the
drum track. The first time it sees an MPK, Faderwood asks you to turn each knob once; after
that they control volume, pan, reverb, delay and four controls of the current sound.
Right-click any knob or fader in the app to assign something else. Other MIDI keyboards
work the same way.

## What it does

- Audio, instrument and drum tracks, with looping, trimming, splitting, fades and gain
- Recording from any input, with count-in, metronome and cycle; each audio pass is kept
- Piano roll with quantize strength and swing, and a 16 or 32-step drum sequencer
- Mixer with EQ, compressor, drive, chorus, delay, reverb and limiter, plus two sends
- Automation of volume, pan and sends, drawn or recorded from a knob
- A synth, four drum kits and the Mac's built-in instruments, with more as free downloads
- Audio Unit instruments and effects, SFZ instruments and SoundFonts
- Autosave, recovery after a crash, and export to WAV or M4A, whole or track by track

## Shortcuts

| Key | Does | Key | Does |
|---|---|---|---|
| Space | Play or stop | R | Record |
| Return | Go to start | C | Cycle |
| K | Metronome | M / S | Mute / solo |
| X | Mixer | P | Editor |
| B | Sound | Y | Library |
| Q | Quantize | Cmd-T | Split at playhead |
| Cmd-D | Duplicate clips | Cmd-K | Play notes from the computer keyboard |

Drag a clip's right edge to trim it, or the top of that edge to loop it. Hold Option while
dragging to copy, and Control to ignore the grid. Double-click empty space to make a clip
or a note. Cmd-scroll or pinch to zoom.

## Not included

Pitch and time correction, loop libraries, automatic drummers, notation, surround, video,
take comping and opening Logic projects. Tempo and time signature are fixed for a whole
project. Plug-ins that add delay are not compensated for.

## Free sounds

| Library | Licence |
|---|---|
| [VSCO 2 Community Edition](https://github.com/sgossner/VSCO-2-CE), Versilian Studios | CC0 |
| [Virtuosity Drums](https://github.com/sfzinstruments/virtuosity_drums), Versilian Studios | CC0 |
| [Salamander Grand Piano](https://github.com/sfzinstruments/SalamanderGrandPiano), Alexander Holm, retuned by Markus Fiedler | CC BY 3.0 |

They are downloaded one instrument at a time from the Library and are not part of this
repository. [GeneralUser GS](https://www.schristiancollins.com) is another good free set:
download it from its author, then add it with the + button in the Library.

## Working on the code

```bash
scripts/test.sh
```

`FaderwoodDSP` is the C sound engine, which never allocates or locks on the audio thread.
`FaderwoodCore` is the project model and editing. `FaderwoodAudio` connects devices, plug-ins
and sound files. `Faderwood` is the app. Use the script rather than `swift test`, which
crashes on some macOS 13 systems with Xcode 15.2 even for an empty package.

## Licence

GNU General Public License, version 3 or later. See [LICENSE](LICENSE).
