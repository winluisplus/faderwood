#ifndef OV_INTERNAL_H
#define OV_INTERNAL_H
#include "faderwood_dsp.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct { int32_t offset; uint8_t status, data1, data2; } OvEvent;
/// Where a plug-in is in the song. Beats are quarter notes from the start.
typedef struct {
    double bpm, beat, downbeat, cycleStart, cycleEnd;
    int64_t position;
    int32_t numerator, denominator, toNextBeat, playing, cycling;
} OvPlace;
typedef struct { double samplesPerQuarter; int64_t time; int playing; int64_t position; const OvPlace *place; } OvContext;

struct OvNode {
    OvNodeType type;
    void (*process)(OvNode *, const OvSlot *, const OvContext *, const OvEvent *, int, float *, float *, int);
    void (*reset)(OvNode *);
    void (*destroy)(OvNode *);
};

static inline float ov_clamp(float x, float lo, float hi) { return x < lo ? lo : (x > hi ? hi : x); }
static inline float ov_midi_hz(float note) { return 440.0f * exp2f((note - 69.0f) / 12.0f); }
static inline float ov_db(float db) { return powf(10.0f, db * 0.05f); }
static inline uint32_t ov_rand(uint32_t *s) { *s ^= *s << 13; *s ^= *s >> 17; *s ^= *s << 5; return *s; }
static inline float ov_noise(uint32_t *s) { return (float)(int32_t)ov_rand(s) * (1.0f / 2147483648.0f); }

/// Attack is linear, decay and release are exponential.
typedef struct { float level; int stage; } OvEnv;   // 0 off, 1 attack, 2 decay/sustain, 3 release
static inline float ov_rate(float seconds) { return 1.0f - expf(-1.0f / (fmaxf(seconds, 0.0005f) * 0.25f * OV_SAMPLE_RATE)); }
static inline float ov_env(OvEnv *e, float attackStep, float decay, float sustain, float release) {
    switch (e->stage) {
        case 1: e->level += attackStep; if (e->level >= 1.0f) { e->level = 1.0f; e->stage = 2; } break;
        case 2: e->level += (sustain - e->level) * decay; break;
        case 3: e->level -= e->level * release; if (e->level < 0.0001f) { e->level = 0; e->stage = 0; } break;
        default: return 0;
    }
    return e->level;
}

OvNode *ov_synth_create(void);
OvNode *ov_drums_create(void);
OvNode *ov_sampler_create(void);
OvNode *ov_effect_create(OvNodeType type);
#endif
