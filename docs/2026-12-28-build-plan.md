# Faderwood build plan

**Goal:** version one of the DAW described in [the design](2026-12-28-daw-design.md).
**Stack:** Swift 5.9, C/Objective-C audio core, SwiftUI + AppKit, macOS 13+, XCTest. No third-party code.

## Architecture

One change from the design: the whole mix (instruments, clips, effects, sends, automation,
hosted Audio Units) runs in one C engine. AVAudioEngine only carries the result to the
output device. Reason: sample-accurate automation, and export runs exactly the live code.

| Target | Responsibility |
|---|---|
| `FaderwoodDSP` | Real-time engine, synth, drum kit, sampler, effects, Audio Unit bridge |
| `FaderwoodCore` | Project model, edits, undo, file format, SFZ parsing, knob scaling. No audio, no UI |
| `FaderwoodAudio` | Output, input capture, MIDI devices, snapshots, export, sound downloads |
| `Faderwood` | The app |

## Global constraints

- Audio thread: no allocation, locks, waiting, Objective-C messaging or Swift.
- Engine runs at 48 kHz; imported audio is converted once. 960 ticks per quarter note.
- The project is a value type. The engine receives immutable snapshots; replaced
  snapshots are released on the main thread.
- All UI colours, sizes and type come from `Theme.swift`.

## Tasks (each: failing test, implement, pass)

1. **Engine** - note starts on its exact sample; cycle wraps without hanging notes; live
   MIDI sounds with transport stopped; removing a playing track is safe.
2. **Model** - edits, undo coalescing, tempo change keeps audio length, save/load round
   trip, autosave recovery.
3. **MIDI** - byte parsing, quantize with strength and swing, recording clock folds cycles,
   knob scaling never jumps.
4. **Audio in** - latency placement, cycle passes split, crash-safe WAV writer.
5. **Mix** - equal-power pan, automation ramps, sends, each effect stable at extremes, AU hosting.
6. **Sampler and export** - SFZ inheritance, ranges, round robin, export repeatable.
7. **App** - all screens; checked from rendered screenshots and by driving it with virtual MIDI.

## Review focus

- Controller unplugged while a key is held: the note must stop.
- Editing or deleting a note while it sounds: it must still end.
- Recording started at bar 1 with a count-in: position is negative, nothing may be lost.
- Input and output devices at different sample rates: takes stay in tune and in time.
- Damaged or missing audio file: the project still opens.
