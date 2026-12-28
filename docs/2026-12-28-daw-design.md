# Faderwood: design for version one

Status: approved and built on 2026-12-28, under the working title "Overdub".

**Changed while building:** the whole mix runs in one C engine and AVAudioEngine only
outputs it, so export uses the same code as playback. Sounds download one instrument at a
time. The Mac's built-in General MIDI bank supplies everyday instruments. GeneralUser GS is
linked, not downloaded, because its author asks for that.

## Intent

An open source, native macOS DAW that feels familiar to a Logic Pro user, plays from
an AKAI MPK controller, records from an input device, and ships with free sounds.
Version one is centred on recording and beats. The original request was for all of
Logic's features; we agreed on a smaller core that can grow.

## Goals: what "done" means

1. Plug in the MPK mini 3, open the app, press a key and hear an instrument. No setup.
2. Build a drum pattern with the pads or step sequencer, and loop it.
3. Arm an audio track, get a count-in, and record over the loop. The take lands in
   time and plays back in time.
4. Edit clips and notes, mix with effects and automation, and export a WAV or M4A
   that matches what was heard.
5. Quit, reopen, and find the project exactly as it was, including after a crash.

**Not in version one:** Flex Pitch, Flex Time, Live Loops, automatic drummers, notation,
Dolby Atmos, video, take comping, opening Logic projects, Windows or Linux.

**Failure even if it technically works:** audible dropouts, recordings out of time,
lost takes, or copying Apple's artwork, icons, loops or product names.

## What the user sees

    +--------------------------------------------------------------------+
    | Library Editor Mixer | << [] > O  Cycle  Click | 5.1.1  120  4/4 C | MIDI o  CPU |
    +---------+------------------+---------------------------------------+
    | LIBRARY | TRACKS           | 1       5       9       13      17    |
    | Piano   | 1 Drums   M S    | [pattern][pattern][pattern]           |
    | Keys    | 2 Bass    M S    |         [midi ~~~~~~~~~]              |
    | Drums   | 3 Vocal   M S R  |                 [audio /\/\/\/\]      |
    | Synth   |   > Volume       | -----automation line--\____           |
    +---------+------------------+---------------------------------------+
    | EDITOR: piano roll / step sequencer / audio clip     or     MIXER  |
    +--------------------------------------------------------------------+

- **Tracks:** audio, instrument and drum tracks. Mute, solo, arm, input monitoring,
  volume, pan, colour, rename, reorder, duplicate, delete.
- **Clips:** move, trim, split, duplicate, loop, fade in/out, gain. Snap to grid.
- **Recording:** input picker, channel picker, input meter, count-in, metronome, cycle
  range. MIDI can merge into the existing clip; each audio pass is a new clip.
- **Piano roll:** draw, select, move, resize, velocity, quantize with strength and swing.
- **Step sequencer:** 16 or 32 steps per drum, with velocity per step.
- **Mixer:** strips with fader, pan, meter, effect slots, two sends to reverb and delay
  buses, and a master strip with limiter.
- **Automation:** volume, pan and sends, drawn as points or recorded from an MPK knob.
- **Project:** new, open, save, autosave, unlimited undo within a session, export.
- **Familiar keys:** Space play, R record, C cycle, K click, M mute, S solo, X mixer,
  P piano roll, Y library, Cmd-Z undo, Cmd-T split at playhead.

## MPK support

Verified on this Mac: macOS lists the controller as "MPK mini 3", manufacturer "AKAI",
with one input and one output port.

- Connecting or disconnecting while the app is open just works; held notes are released.
- Keys and joystick play the selected track. Akai documents pads as defaulting to
  channel 10, so channel 10 goes to the drum track.
- The eight knobs start on selected-track volume, pan, two sends and four instrument
  controls. The factory knob numbers were not confirmed, and the user can change them.
  The first launch therefore uses a short "turn each knob" setup, which can be skipped.
- Any control can be reassigned: right-click, choose Learn, move the control.
- Other MPK models work as standard MIDI controllers with the same Learn step. Only
  the MPK mini 3 can be tested here.

## Sounds

| Source | Use | Licence | Handling |
|---|---|---|---|
| Built-in synth | Bass, leads, pads, keys | Ours | In the app |
| Built-in electronic kit | 808-style drums, synthesised | Ours | In the app |
| VSCO 2 Community Edition | Orchestral | CC0 | Optional download |
| Virtuosity Drums | Acoustic kit | CC0 | Optional download |
| Salamander Grand Piano | Piano, about 400 MB | CC BY 3.0, credit required | Optional download, credited |
| GeneralUser GS | 128 general instruments, about 30 MB | Custom permissive | Optional download, not in the repository |

- No CC0 808 sample set was found, hence the synthesised kit.
- GeneralUser GS's author says some sample origins are uncertain. Keep it separate from
  our code and show its licence.
- Each library's licence file is read again before a download link is added.
- Users can drag in their own WAV, AIFF, MP3 or M4A files, as clips or sampler sounds.

## Approaches considered

1. **Swift on Apple's audio system (picked).** Most native feel, loads Audio Units
   directly, needs only the installed Xcode. Mac only, and we write the DAW logic.
2. **C++ with JUCE and Tracktion Engine.** A proven DAW engine and a route to Windows,
   but a less native feel, a larger toolchain and stricter licence terms.
3. **Fork Ardour.** Most features immediately, but a huge codebase whose look and
   workflow would fight the Logic-like goal.

The user approved the first, as described in the proposal.

## Technical design

Swift 5.9, macOS 13 or later, SwiftUI shell with AppKit/Core Graphics drawing for the
timeline and piano roll. No third-party code dependencies.

- **Model:** value types for project, tracks, clips, notes, automation. Musical positions
  are in ticks (960 per quarter note). One tempo and time signature per project.
  Every edit goes through one place, which provides undo and autosave.
- **Engine:** AVAudioEngine hosts the track graph and Audio Units. Our synth, drum kit,
  sampler and sequencer run in a small C module, because the audio thread must never
  allocate memory, lock or wait. Edits reach it as immutable snapshots.
- **Input:** a separate Core Audio capture unit, since input and output are often
  different devices (here: built-in mic and headphones). Audio is written to disk
  as it arrives and placed using device timestamps minus reported latency. A
  user-adjustable offset covers what devices misreport.
- **Monitoring** is off by default to prevent feedback through speakers.
- **Sampler:** Apple's sampler does not read SFZ, so ours supports the common SFZ subset:
  key and velocity ranges, root key, tuning, volume, pan, envelope, loops, round robin.
  GeneralUser GS plays through Apple's own SoundFont player.
- **Plug-ins:** Audio Unit instruments and effects, with their own windows and saved
  settings. A missing plug-in leaves a labelled placeholder and keeps its settings.
  Automatic compensation for plug-in delay is a known version-one limit.
- **Project file:** an `.faderwood` folder package holding JSON with a version number and
  an audio folder. Saves are atomic. Recordings are never deleted automatically.
- **Export:** offline render through the same engine, WAV 16/24-bit or M4A.

## When things go wrong

- Microphone permission refused: explain, and link to the right System Settings page.
- Input unplugged while recording: stop, keep everything captured so far, say so.
- Output device changes: pause, reconnect, stay at the same position.
- Missing audio file: show the clip as missing with a Locate button.
- Disk nearly full: warn before recording.

## Checking it works

- Automated tests: timing, quantize, clip editing, undo, save/load, SFZ reading, MIDI
  messages, automation.
- Offline render tests: known notes must appear at the exact expected sample; export
  must be repeatable and free of clipping or silence.
- Stress test: 24 tracks with effects at a 256-sample buffer on this M1 Pro, no dropouts.
- By the user: MPK feel, a real recording, and monitoring delay.

## Order of work

1. Engine, synth, drum kit, transport, live MPK playing
2. Tracks, clips, timeline, save and undo
3. MIDI recording, piano roll, step sequencer
4. Audio recording and clip editing
5. Mixer, effects, automation, Audio Units
6. Sampler, sound library downloads, export
7. Stress tests, README, licence and credits

Each stage leaves an app that opens and can be tried.

## Calls made without asking

- **Licence: GPLv3**, so modified versions that are distributed stay open. MIT is the
  alternative if closed-source reuse should be allowed.
- **Name:** "Faderwood" is unchecked for trademarks or existing products.
- **Distribution:** this Mac has no Apple signing certificate. The app runs here, but
  other people would see a macOS security warning on a downloaded copy. Removing it
  needs a paid Apple Developer account. macOS may also ask for microphone access
  again after a rebuild.
- **Nothing is published.** Putting it on GitHub is a separate step.

## Sources

- [VSCO 2 Community Edition](https://versilian-studios.com/vsco-community/)
- [Virtuosity Drums](https://www.kvraudio.com/product/virtuosity-drums-by-versilian-studios/details)
- [Salamander Grand Piano](https://github.com/sfzinstruments/SalamanderGrandPiano)
- [GeneralUser GS licence](https://scancode-licensedb.aboutcode.org/generaluser-gs-2.0.html)
- [Akai: playing pads and keys together](https://support.akaipro.com/en/support/solutions/articles/69000876799-akai-pro-mpk-mini-series-how-to-play-pads-and-keys-at-the-same-time-in-any-daw)
