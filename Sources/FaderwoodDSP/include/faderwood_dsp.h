// Faderwood real-time audio engine. Copyright the Faderwood contributors. GPL-3.0-or-later.
#ifndef FADERWOOD_DSP_H
#define FADERWOOD_DSP_H
#include <stdint.h>
#include <stdbool.h>
#ifdef __OBJC__
#import <AudioToolbox/AudioToolbox.h>
#endif

#define OV_SAMPLE_RATE 48000
#define OV_BLOCK 128
#define OV_MAX_SLOTS 128
#define OV_MAX_FX 8
#define OV_PARAMS 32
#define OV_LIMITER_DELAY 64        // samples
#define OV_MAXIMIZER_DELAY 248
#define OV_MAX_DELAY 130000        // the most plug-in delay that can be made up for, about 2.7 seconds

typedef struct OvEngine OvEngine;
typedef struct OvNode OvNode;
typedef struct OvDelay OvDelay;     // a stereo delay line

typedef enum { OV_TRACK_INSTRUMENT = 0, OV_TRACK_AUDIO, OV_TRACK_BUS, OV_TRACK_MASTER } OvTrackKind;
typedef enum {
    OV_NODE_SYNTH = 0, OV_NODE_DRUMS, OV_NODE_SAMPLER,
    OV_NODE_EQ, OV_NODE_COMPRESSOR, OV_NODE_DRIVE, OV_NODE_CHORUS,
    OV_NODE_DELAY, OV_NODE_REVERB, OV_NODE_LIMITER, OV_NODE_AUDIO_UNIT,
    OV_NODE_MULTIBAND, OV_NODE_WIDTH, OV_NODE_MAXIMIZER
} OvNodeType;

/// Sample memory. Exactly one of f32 / i16 is set. Interleaved. 48 kHz.
typedef struct { const float *f32; const int16_t *i16; int32_t channels; int64_t frames; } OvSource;

typedef struct { int64_t start, length; uint8_t pitch, velocity; } OvNote;
/// `into` is where the region begins inside its clip, which is `whole` long; fadeIn and fadeOut belong to the clip, the seams to the region.
typedef struct { int64_t start, length, offset, fadeIn, fadeOut, into, whole, seamIn, seamOut; float gain; OvSource source; } OvRegion;
/// One tempo and time signature, from sample `from` on. A bar line falls on `anchor`, which is `quarters` quarter notes into the song.
typedef struct { int64_t from; double anchor, beat, quarter, quarters; int32_t beatsPerBar, beatUnit; } OvTempo;
typedef struct { int64_t position; float value; } OvPoint;
typedef struct { const OvPoint *points; int32_t count; } OvCurve;

typedef struct {
    OvSource source;
    uint8_t lowKey, highKey, lowVelocity, highVelocity;
    float rootKey, tuneCents, gain, pan;
    float attack, hold, decay, sustain, release;
    float keyTrack;                 // 1 = follows the keyboard, 0 = fixed pitch
    float velocityTrack;            // 0...1
    int64_t offset, end, loopStart, loopEnd;  // loopEnd 0 = no loop
    int32_t oneShot, group, offBy, sequencePosition, sequenceLength;
    float randomLow, randomHigh;
    int32_t onRelease, reverse;
} OvZone;

typedef struct {
    OvNode *node;
    float params[OV_PARAMS];
    int32_t bypass;
    int32_t lag;                    // how far behind the transport the sound that reaches it is
    const OvZone *zones; int32_t zoneCount;
} OvSlot;

typedef struct {
    int32_t slot;                   // stable index: meters and live MIDI
    int32_t kind;
    OvSlot instrument;
    OvSlot fx[OV_MAX_FX]; int32_t fxCount;
    float volume, pan, sends[2];    // volume and sends are fader positions 0...1, pan -1...1
    int32_t audible, monitor;
    const OvNote *notes; int32_t noteCount;       // sorted by start
    const OvRegion *regions; int32_t regionCount;
    OvCurve volumeCurve, panCurve, sendCurves[2];
    /// Samples by which clips (on a bus: its output) wait for slower plug-ins elsewhere. Live input never waits.
    int32_t wait; OvDelay *line;
    int32_t lag;                    // how far behind the transport the sound at this fader is; automation follows it
} OvTrack;

/// Tracks must be ordered: instruments and audio, then the two buses, then the master.
typedef struct {
    const OvTrack *tracks; int32_t trackCount;
    int64_t cycleStart, cycleEnd; int32_t cycleOn;
    double cycleStartQuarter, cycleEndQuarter;
    const OvTempo *tempos; int32_t tempoCount;       // sorted, at least one
    int32_t metronome; float metronomeLevel;
    int32_t directWait, clickWait; OvDelay *directLine, *clickLine;   // sound that passes the buses by, and the click
    void *owner;
} OvSnapshot;

typedef struct {
    int64_t position;               // timeline sample at hostTime; may be negative in a count-in
    int64_t elapsed;                // samples since play, ignoring cycle jumps
    uint64_t hostTime;
    int32_t playing;
} OvClock;

OvEngine *ov_engine_create(void);
void ov_engine_destroy(OvEngine *e);

/// Main thread. Returns the owner of a snapshot that never reached the audio thread, or NULL.
void *ov_publish(OvEngine *e, const OvSnapshot *snapshot);
/// Main thread. Returns the owner of one replaced snapshot, or NULL when none are left.
void *ov_collect(OvEngine *e);

void ov_play(OvEngine *e, int64_t position, int64_t countIn);
void ov_stop(OvEngine *e);
void ov_seek(OvEngine *e, int64_t position);
OvClock ov_clock(OvEngine *e);

/// Any non-audio thread. slot < 0 addresses every track.
void ov_midi(OvEngine *e, int32_t slot, uint8_t status, uint8_t data1, uint8_t data2);
void ov_panic(OvEngine *e);

/// Note repeat. A held note plays again on every line of a grid this many quarter notes apart; 0 lets go of them all.
/// The grid is the song's while it plays, and otherwise starts with the first note held.
void ov_repeat_every(OvEngine *e, double quarters);
void ov_repeat(OvEngine *e, int32_t slot, uint8_t pitch, uint8_t velocity, int32_t down);
/// What was repeated while the song played, in samples since play, as heard. One consumer thread; at most 1024 are kept.
typedef struct { int64_t elapsed, length; int32_t slot; uint8_t pitch, velocity; } OvRepeated;
int32_t ov_take_repeated(OvEngine *e, OvRepeated *out, int32_t most);

void ov_monitor_configure(OvEngine *e, double sampleRate);
void ov_monitor_write(OvEngine *e, const float *left, const float *right, int32_t frames);

/// Peak since the last call. channel 0 left, 1 right.
float ov_take_peak(OvEngine *e, int32_t slot, int32_t channel);
float ov_take_load(OvEngine *e);

/// Loudness of the finished mix, without the click, for every 100 ms that was played. `energy` is K-weighted; `peak` counts what lies between samples.
typedef struct { float energy, peak; } OvLoudnessBlock;
typedef struct OvLoudness OvLoudness;
OvLoudness *ov_loudness_create(void);
void ov_loudness_destroy(OvLoudness *m);
void ov_loudness_process(OvLoudness *m, const float *left, const float *right, int32_t frames);
/// One consumer thread. At most 25 seconds are kept.
int32_t ov_loudness_take(OvLoudness *m, OvLoudnessBlock *out, int32_t most);
OvLoudness *ov_engine_loudness(OvEngine *e);

void ov_render(OvEngine *e, float *left, float *right, int32_t frames, uint64_t hostTime);
/// Only while the engine is not being rendered elsewhere.
void ov_reset(OvEngine *e);

OvDelay *ov_delay_create(void);
void ov_delay_destroy(OvDelay *d);

OvNode *ov_node_create(OvNodeType type);
void ov_node_destroy(OvNode *n);
/// Runs a built-in effect by itself, in place. Not while the engine is using it.
void ov_node_run(OvNode *n, const float *params, float *left, float *right, int32_t frames);

/// Records one input device. Frames are counted from ov_input_start.
typedef struct OvInput OvInput;
typedef struct { int64_t frame; uint64_t hostTime; } OvAnchor;
/// `right` < 0 records one channel. Returns NULL and sets status on failure.
OvInput *ov_input_create(OvEngine *monitor, uint32_t device, int32_t left, int32_t right, int32_t *status);
/// An input with no device behind it: `ov_input_feed` stands in for the microphone in tests.
OvInput *ov_input_create_fed(OvEngine *monitor, double rate);
void ov_input_feed(OvInput *i, const float *left, const float *right, int32_t frames, uint64_t hostTime);
int32_t ov_input_start(OvInput *i);
void ov_input_destroy(OvInput *i);
double ov_input_rate(OvInput *i);
/// Interleaved stereo. One consumer thread.
int32_t ov_input_read(OvInput *i, float *frames, int32_t maximum);
OvAnchor ov_input_anchor(OvInput *i);
float ov_input_take_peak(OvInput *i);
int64_t ov_input_dropped(OvInput *i);

float ov_fader_gain(float position);

// One voice: finding its notes and moving them. Not for the audio thread.
#define OV_VOICE_HOP 240            // samples between two readings of the pitch, 5 ms
/// Positions are samples of the recording. `pitch` is a MIDI note with a fraction; `shift` is in semitones; `steady` 0...1 takes out the movement within the note.
typedef struct { int64_t start, end; float pitch, shift, steady; } OvSungNote;
/// Pitch (0 where there is none) and level in dB at every hop. 0 if there isn't enough memory.
int ov_voice_track(const OvSource *source, float *pitch, float *level, int32_t count);
int32_t ov_voice_notes(const float *pitch, const float *level, int32_t count, OvSungNote *out, int32_t most);
float ov_voice_middle(const float *pitch, int32_t from, int32_t to);
void ov_voice_shifts(const float *pitch, int32_t count, const OvSungNote *notes, int32_t noteCount, float *shift);
/// Writes the whole recording, interleaved, with its notes moved. The voice keeps its character: only the spacing of its vibrations changes.
int ov_voice_retune(const OvSource *source, const float *pitch, int32_t count, const OvSungNote *notes, int32_t noteCount, float *out);
void ov_prefetch(const OvSource *source, int64_t from, int64_t frames);

#ifdef __OBJC__
/// Tells the unit about the song, then gets it ready to play. NULL if it can't start.
OvNode *ov_node_create_audio_unit(AUAudioUnit *unit, NSError **error);
#endif
#endif
