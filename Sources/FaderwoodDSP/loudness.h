#ifndef OV_LOUDNESS_H
#define OV_LOUDNESS_H
#include "internal.h"
#include <stdatomic.h>
#define OV_PEAK_TAPS 16
#define OV_LOUDNESS_BLOCK 4800
#define OV_LOUDNESS_RING 256

typedef struct { float x[2][OV_PEAK_TAPS * 2]; int w; } OvTruePeak;
/// The highest point, also between samples, from the sample 8 back to the one after it.
float ov_true_peak(OvTruePeak *t, float left, float right);

struct OvLoudness {
    double z[6][4], energy; float peak; int n; OvTruePeak peaks[3];
    OvLoudnessBlock ring[OV_LOUDNESS_RING]; _Atomic uint32_t head, tail;
};
void ov_loudness_clear(OvLoudness *m);
#endif
