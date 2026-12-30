#include "loudness.h"

// Points a quarter, half and three quarters of the way between two samples, from sixteen neighbours.
#define TAPS OV_PEAK_TAPS
static float between[3][TAPS];
__attribute__((constructor)) static void prepare(void) {
    for (int p = 0; p < 3; p++) {
        double sum = 0, h[TAPS];
        for (int k = 0; k < TAPS; k++) {
            double x = k - (TAPS / 2 - 1) - (p + 1) * 0.25, w = 0.5 + 0.5 * cos(M_PI * x / (TAPS / 2));
            h[k] = sin(M_PI * x) / (M_PI * x) * w; sum += h[k];
        }
        for (int k = 0; k < TAPS; k++) between[p][k] = (float)(h[k] / sum);
    }
}
float ov_true_peak(OvTruePeak *t, float l, float r) {
    t->x[0][t->w] = t->x[0][t->w + TAPS] = l; t->x[1][t->w] = t->x[1][t->w + TAPS] = r;
    t->w = (t->w + 1) % TAPS;
    float top = 0;
    for (int c = 0; c < 2; c++) {
        const float *x = &t->x[c][t->w];     // oldest first
        top = fmaxf(top, fmaxf(fabsf(x[TAPS / 2 - 1]), fabsf(x[TAPS / 2])));
        for (int p = 0; p < 3; p++) { float y = 0; for (int k = 0; k < TAPS; k++) y += x[k] * between[p][k]; top = fmaxf(top, fabsf(y)); }
    }
    return top;
}

// ITU-R BS.1770 K-weighting at 48 kHz, in blocks of 100 ms.
void ov_loudness_clear(OvLoudness *m) { memset(m->z, 0, sizeof m->z); memset(m->peaks, 0, sizeof m->peaks); m->energy = 0; m->peak = 0; m->n = 0; }
static void measure(OvLoudness *m, const float *const *in, int channels, int n) {
    static const double weight[6] = { 1, 1, 1, 0, 1.41253754462275, 1.41253754462275 };
    for (int i = 0; i < n; i++) {
        for (int c = 0; c < channels; c++) {
            if (weight[c] == 0) continue;
            double x = in[c][i], *z = m->z[c];
            double y = 1.53512485958697 * x + z[0]; z[0] = -2.69169618940638 * x + 1.69065929318241 * y + z[1]; z[1] = 1.19839281085285 * x - 0.73248077421585 * y;
            double k = y + z[2]; z[2] = -2 * y + 1.99004745483398 * k + z[3]; z[3] = y - 0.99007225036621 * k;
            m->energy += k * k * weight[c];
        }
        for (int c = 0; c < channels; c += 2) m->peak = fmaxf(m->peak, ov_true_peak(&m->peaks[c / 2], in[c][i], in[c + 1][i]));
        if (++m->n == OV_LOUDNESS_BLOCK) {
            uint32_t h = atomic_load_explicit(&m->head, memory_order_relaxed);
            if (h - atomic_load_explicit(&m->tail, memory_order_acquire) < OV_LOUDNESS_RING) {
                m->ring[h % OV_LOUDNESS_RING] = (OvLoudnessBlock){ (float)(m->energy / OV_LOUDNESS_BLOCK), m->peak };
                atomic_store_explicit(&m->head, h + 1, memory_order_release);
            }
            m->energy = 0; m->peak = 0; m->n = 0;
        }
    }
}
void ov_loudness_process(OvLoudness *m, const float *L, const float *R, int n) { measure(m, (const float *[]){ L, R }, 2, n); }
void ov_loudness_surround(OvLoudness *m, const float *const *in, int n) { measure(m, in, 6, n); }
int32_t ov_loudness_take(OvLoudness *m, OvLoudnessBlock *out, int32_t most) {
    uint32_t t = atomic_load_explicit(&m->tail, memory_order_relaxed), h = atomic_load_explicit(&m->head, memory_order_acquire); int32_t n = 0;
    while (t != h && n < most) out[n++] = m->ring[t++ % OV_LOUDNESS_RING];
    atomic_store_explicit(&m->tail, t, memory_order_release); return n;
}
OvLoudness *ov_loudness_create(void) { return calloc(1, sizeof(OvLoudness)); }
void ov_loudness_destroy(OvLoudness *m) { free(m); }
