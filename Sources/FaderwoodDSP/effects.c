#include "loudness.h"
#define SR ((float)OV_SAMPLE_RATE)

typedef struct { float b0, b1, b2, a1, a2, z[2][2]; } Biquad;
static inline float bq(Biquad *f, int c, float x) {
    float y = f->b0 * x + f->z[c][0];
    f->z[c][0] = f->b1 * x - f->a1 * y + f->z[c][1]; f->z[c][1] = f->b2 * x - f->a2 * y; return y;
}
typedef enum { HP, LP, PEAK, LOW, HIGH, AP } Shape;
static void design(Biquad *f, Shape s, float hz, float q, float db) {
    float w = 6.2831853f * ov_clamp(hz, 10, 21000) / SR, cs = cosf(w), al = sinf(w) / (2 * ov_clamp(q, 0.1f, 20));
    float A = powf(10, db / 40), sa = 2 * sqrtf(A) * al, b0 = 1, b1 = 0, b2 = 0, a0 = 1, a1 = 0, a2 = 0;
    switch (s) {
        case HP: b0 = b2 = (1 + cs) / 2; b1 = -(1 + cs); a0 = 1 + al; a1 = -2 * cs; a2 = 1 - al; break;
        case LP: b0 = b2 = (1 - cs) / 2; b1 = 1 - cs; a0 = 1 + al; a1 = -2 * cs; a2 = 1 - al; break;
        case AP: b0 = 1 - al; b1 = -2 * cs; b2 = a0 = 1 + al; a1 = b1; a2 = 1 - al; break;
        case PEAK: b0 = 1 + al * A; b1 = -2 * cs; b2 = 1 - al * A; a0 = 1 + al / A; a1 = -2 * cs; a2 = 1 - al / A; break;
        case LOW: b0 = A * (A + 1 - (A - 1) * cs + sa); b1 = 2 * A * (A - 1 - (A + 1) * cs); b2 = A * (A + 1 - (A - 1) * cs - sa);
            a0 = A + 1 + (A - 1) * cs + sa; a1 = -2 * (A - 1 + (A + 1) * cs); a2 = A + 1 + (A - 1) * cs - sa; break;
        case HIGH: b0 = A * (A + 1 + (A - 1) * cs + sa); b1 = -2 * A * (A - 1 + (A + 1) * cs); b2 = A * (A + 1 + (A - 1) * cs - sa);
            a0 = A + 1 - (A - 1) * cs + sa; a1 = 2 * (A - 1 - (A + 1) * cs); a2 = A + 1 - (A - 1) * cs - sa; break;
    }
    f->b0 = b0 / a0; f->b1 = b1 / a0; f->b2 = b2 / a0; f->a1 = a1 / a0; f->a2 = a2 / a0;
}
#define ARGS OvNode *b, const OvSlot *slot, const OvContext *c, const OvEvent *ev, int count, float *L, float *R, int n
#define UNUSED (void)c; (void)ev; (void)count
#define RESET(T) static void T##_reset(OvNode *b) { OvNode base = *b; memset(b, 0, sizeof(T)); *b = base; }

// EQ: low cut, low shelf Hz/dB, mid Hz/dB/Q, high shelf Hz/dB, high cut
typedef struct { OvNode base; Biquad f[5]; float last[9]; } EQ;
RESET(EQ)
static void EQ_process(ARGS) {
    UNUSED; EQ *e = (EQ *)b; const float *p = slot->params;
    if (memcmp(e->last, p, sizeof e->last)) {
        memcpy(e->last, p, sizeof e->last);
        design(&e->f[0], HP, p[0], 0.707f, 0); design(&e->f[1], LOW, p[1], 0.707f, p[2]);
        design(&e->f[2], PEAK, p[3], p[5], p[4]); design(&e->f[3], HIGH, p[6], 0.707f, p[7]); design(&e->f[4], LP, p[8], 0.707f, 0);
    }
    for (int k = 0; k < 5; k++) {
        if ((k == 0 && p[0] <= 20.5f) || (k == 4 && p[8] >= 19900)) continue;
        for (int i = 0; i < n; i++) { L[i] = bq(&e->f[k], 0, L[i]); R[i] = bq(&e->f[k], 1, R[i]); }
    }
}

// Compressor: threshold dB, ratio, attack ms, release ms, makeup dB, mix
typedef struct { OvNode base; float gr; } Comp;
RESET(Comp)
static void Comp_process(ARGS) {
    UNUSED; Comp *e = (Comp *)b; const float *p = slot->params;
    float at = 1 - expf(-1 / (p[2] * 0.001f * SR)), re = 1 - expf(-1 / (p[3] * 0.001f * SR)), slope = 1 - 1 / fmaxf(p[1], 1), knee = 6;
    for (int i = 0; i < n; i++) {
        float x = fmaxf(fabsf(L[i]), fabsf(R[i])), over = 20 * log10f(x + 1e-7f) - p[0], want;
        if (over <= -knee / 2) want = 0; else if (over >= knee / 2) want = over * slope;
        else { float k = over + knee / 2; want = slope * k * k / (2 * knee); }
        e->gr += (want - e->gr) * (want > e->gr ? at : re);
        float g = ov_db(p[4] - e->gr) * p[5] + 1 - p[5]; L[i] *= g; R[i] *= g;
    }
}

// Drive: amount 0..1, tone Hz, mix. 2x oversampled by linear interpolation.
typedef struct { OvNode base; float prev[2], lp[2], dc[2], dcx[2]; } Drive;
RESET(Drive)
static void Drive_process(ARGS) {
    UNUSED; Drive *e = (Drive *)b; const float *p = slot->params;
    float g = 1 + p[0] * p[0] * 40, comp = 1 / powf(g, 0.55f), k = 1 - expf(-6.2831853f * p[1] / SR);
    for (int ch = 0; ch < 2; ch++) { float *x = ch ? R : L;
        for (int i = 0; i < n; i++) {
            float in = x[i], mid = 0.5f * (in + e->prev[ch]); e->prev[ch] = in;
            float y = 0.5f * (tanhf(mid * g + 0.12f * p[0]) + tanhf(in * g + 0.12f * p[0])) * comp;
            float d = y - e->dcx[ch] + 0.9995f * e->dc[ch]; e->dcx[ch] = y; e->dc[ch] = d;
            e->lp[ch] += (d - e->lp[ch]) * k; x[i] = in * (1 - p[2]) + e->lp[ch] * p[2];
        } }
}

// Chorus: rate Hz, depth 0..1, mix
typedef struct { OvNode base; float buf[2][4096]; int w; float ph; } Chorus;
RESET(Chorus)
static void Chorus_process(ARGS) {
    UNUSED; Chorus *e = (Chorus *)b; const float *p = slot->params;
    for (int i = 0; i < n; i++) {
        e->buf[0][e->w] = L[i]; e->buf[1][e->w] = R[i];
        for (int ch = 0; ch < 2; ch++) {
            float wet = 0;
            for (int v = 0; v < 2; v++) {
                float d = 480 + 90 * v + 260 * p[1] * (1 + sinf(6.2831853f * (e->ph + ch * 0.25f + v * 0.5f)));
                int di = (int)d; float f = d - di;
                wet += e->buf[ch][(e->w - di) & 4095] * (1 - f) + e->buf[ch][(e->w - di - 1) & 4095] * f;
            }
            float *x = ch ? R : L; x[i] = x[i] * (1 - p[2] * 0.5f) + wet * 0.5f * p[2];
        }
        e->w = (e->w + 1) & 4095; e->ph += p[0] / SR; if (e->ph >= 1) e->ph -= 1;
    }
}

// Delay: time in quarter notes, feedback 0..0.95, tone Hz, mix, ping-pong
#define DELAY 262144
typedef struct { OvNode base; int w; float time, lp[2], hp[2]; float buf[2][DELAY]; } Delay;
RESET(Delay)
static void Delay_process(ARGS) {
    UNUSED; Delay *e = (Delay *)b; const float *p = slot->params;
    float want = ov_clamp((float)(p[0] * c->samplesPerQuarter), 32, DELAY - 4); if (e->time <= 0) e->time = want;
    float k = 1 - expf(-6.2831853f * p[2] / SR), fb = ov_clamp(p[1], 0, 0.95f);
    for (int i = 0; i < n; i++) {
        e->time += (want - e->time) * 0.0004f;
        int d = (int)e->time; float f = e->time - d, y[2];
        for (int ch = 0; ch < 2; ch++) {
            float x = e->buf[ch][(e->w - d) & (DELAY - 1)] * (1 - f) + e->buf[ch][(e->w - d - 1) & (DELAY - 1)] * f;
            e->lp[ch] += (x - e->lp[ch]) * k; e->hp[ch] += (e->lp[ch] - e->hp[ch]) * 0.012f; y[ch] = e->lp[ch] - e->hp[ch];
        }
        if (p[4] > 0.5f) { e->buf[0][e->w] = (L[i] + R[i]) * 0.5f + y[1] * fb; e->buf[1][e->w] = y[0] * (fb > 0 ? 1 : 0) * fmaxf(fb, 0.5f); }
        else { e->buf[0][e->w] = L[i] + y[0] * fb; e->buf[1][e->w] = R[i] + y[1] * fb; }
        L[i] = L[i] * (1 - p[3]) + y[0] * p[3]; R[i] = R[i] * (1 - p[3]) + y[1] * p[3];
        e->w = (e->w + 1) & (DELAY - 1);
    }
}

// Reverb: decay seconds, pre-delay ms, damping Hz, low cut Hz, mix. Eight-line feedback delay network.
#define LINE 8192
typedef struct { OvNode base; int w; float pre[2][LINE * 2], ap[2][4][1024], line[8][LINE], lp[8], hp[2], mod; } Reverb;
RESET(Reverb)
static void Reverb_process(ARGS) {
    UNUSED; Reverb *e = (Reverb *)b; const float *p = slot->params;
    static const int len[8] = { 1559, 1889, 2243, 2579, 2939, 3301, 3643, 4001 };
    static const int apl[2][4] = { { 211, 158, 561, 410 }, { 223, 167, 547, 431 } };
    float g[8], damp = 1 - expf(-6.2831853f * p[2] / SR), low = 1 - expf(-6.2831853f * p[3] / SR);
    for (int k = 0; k < 8; k++) g[k] = powf(10, -3.0f * len[k] / (SR * fmaxf(p[0], 0.1f)));
    int pre = (int)ov_clamp(p[1] * 0.001f * SR, 1, LINE * 2 - 1);
    for (int i = 0; i < n; i++) {
        float in[2];
        for (int ch = 0; ch < 2; ch++) {
            e->pre[ch][e->w & (LINE * 2 - 1)] = ch ? R[i] : L[i];
            float x = e->pre[ch][(e->w - pre) & (LINE * 2 - 1)];
            e->hp[ch] += (x - e->hp[ch]) * low; x -= e->hp[ch];
            for (int a = 0; a < 4; a++) {
                float *z = e->ap[ch][a], d = z[(e->w - apl[ch][a]) & 1023], v = x - 0.62f * d;
                z[e->w & 1023] = v; x = d + 0.62f * v;
            }
            in[ch] = x;
        }
        float out[8], sum = 0; e->mod += 0.7f / SR; if (e->mod >= 1) e->mod -= 1;
        for (int k = 0; k < 8; k++) {
            float m = len[k] + (k < 4 ? 7 * (1 + sinf(6.2831853f * (e->mod + k * 0.25f))) : 0); int d = (int)m; float f = m - d;
            float y = e->line[k][(e->w - d) & (LINE - 1)] * (1 - f) + e->line[k][(e->w - d - 1) & (LINE - 1)] * f;
            e->lp[k] += (y - e->lp[k]) * damp; out[k] = e->lp[k] * g[k]; sum += out[k];
        }
        sum *= 0.25f; // Householder matrix: lossless mixing between the lines
        for (int k = 0; k < 8; k++) e->line[k][e->w & (LINE - 1)] = out[k] - sum + in[k & 1] * 0.35f;
        float l = out[0] - out[2] + out[4] - out[6], r = out[1] - out[3] + out[5] - out[7];
        L[i] = L[i] * (1 - p[4]) + l * p[4]; R[i] = R[i] * (1 - p[4]) + r * p[4];
        e->w++;
    }
    e->w &= (1 << 24) - 1;
}

// Limiter: ceiling dB, release ms, input gain dB. 64-sample look-ahead.
#define AHEAD OV_LIMITER_DELAY
typedef struct { OvNode base; float buf[2][AHEAD], need[AHEAD], gain; int w; } Limiter;
RESET(Limiter)
static void Limiter_process(ARGS) {
    UNUSED; Limiter *e = (Limiter *)b; const float *p = slot->params;
    float ceil = ov_db(p[0]), in = ov_db(p[2]), re = 1 - expf(-1 / (fmaxf(p[1], 1) * 0.001f * SR));
    if (e->gain <= 0) { e->gain = 1; for (int k = 0; k < AHEAD; k++) e->need[k] = 1; }
    for (int i = 0; i < n; i++) {
        float l = L[i] * in, r = R[i] * in, pk = fmaxf(fabsf(l), fabsf(r));
        float ol = e->buf[0][e->w], or = e->buf[1][e->w];
        e->buf[0][e->w] = l; e->buf[1][e->w] = r; e->need[e->w] = pk > ceil ? ceil / pk : 1; e->w = (e->w + 1) & (AHEAD - 1);
        float low = 1; for (int k = 0; k < AHEAD; k++) if (e->need[k] < low) low = e->need[k];
        if (low < e->gain) e->gain += (low - e->gain) * 0.12f; else e->gain += (low - e->gain) * re;
        L[i] = ov_clamp(ol * e->gain, -ceil, ceil); R[i] = ov_clamp(or * e->gain, -ceil, ceil);
    }
}

// Multiband compressor: low split Hz, high split Hz, threshold dB x3, ratio, attack ms, release ms, gain dB x3
typedef struct { OvNode base; Biquad f[9]; float split[2], gr[3]; } Multi;
RESET(Multi)
static void Multi_process(ARGS) {
    UNUSED; Multi *e = (Multi *)b; const float *p = slot->params;
    if (memcmp(e->split, p, sizeof e->split)) {
        memcpy(e->split, p, sizeof e->split);
        for (int k = 0; k < 2; k++) { design(&e->f[k], LP, p[0], 0.70710678f, 0); design(&e->f[2 + k], HP, p[0], 0.70710678f, 0); design(&e->f[4 + k], LP, p[1], 0.70710678f, 0); design(&e->f[6 + k], HP, p[1], 0.70710678f, 0); }
        design(&e->f[8], AP, p[1], 0.70710678f, 0);     // keeps the low band in step with the other two, so that together they are flat
    }
    float at = 1 - expf(-1 / (p[6] * 0.001f * SR)), re = 1 - expf(-1 / (p[7] * 0.001f * SR)), slope = 1 - 1 / fmaxf(p[5], 1), knee = 8;
    for (int i = 0; i < n; i++) {
        float x[2] = { L[i], R[i] }, y[3][2], out[2] = { 0, 0 };
        for (int c = 0; c < 2; c++) {
            float up = bq(&e->f[3], c, bq(&e->f[2], c, x[c]));
            y[0][c] = bq(&e->f[8], c, bq(&e->f[1], c, bq(&e->f[0], c, x[c])));
            y[1][c] = bq(&e->f[5], c, bq(&e->f[4], c, up)); y[2][c] = bq(&e->f[7], c, bq(&e->f[6], c, up));
        }
        for (int k = 0; k < 3; k++) {
            float over = 20 * log10f(fmaxf(fabsf(y[k][0]), fabsf(y[k][1])) + 1e-7f) - p[2 + k], want;
            if (over <= -knee / 2) want = 0; else if (over >= knee / 2) want = over * slope; else { float q = over + knee / 2; want = slope * q * q / (2 * knee); }
            e->gr[k] += (want - e->gr[k]) * (want > e->gr[k] ? at : re);
            float g = ov_db(p[8 + k] - e->gr[k]); out[0] += y[k][0] * g; out[1] += y[k][1] * g;
        }
        L[i] = out[0]; R[i] = out[1];
    }
}

// Stereo width: width 0...2, everything below this many Hz in the middle
typedef struct { OvNode base; Biquad hp; float last; } Width;
RESET(Width)
static void Width_process(ARGS) {
    UNUSED; Width *e = (Width *)b; const float *p = slot->params;
    if (e->last != p[1]) { e->last = p[1]; design(&e->hp, HP, p[1], 0.70710678f, 0); }
    for (int i = 0; i < n; i++) {
        float m = (L[i] + R[i]) * 0.5f, s = (L[i] - R[i]) * 0.5f, h = bq(&e->hp, 0, s);
        s = (p[1] > 20.5f ? h : s) * p[0]; L[i] = m + s; R[i] = m - s;
    }
}

// Maximizer: gain dB, ceiling dB, release ms. Looks 5 ms ahead and counts the peaks between samples.
#define GLIDE 240
#define HOLD (GLIDE + 2)
#define MRING 256
typedef struct { OvNode base; OvTruePeak peaks; float buf[2][MRING], low[MRING], smooth[GLIDE]; int64_t when[MRING], t; uint32_t head, tail; float gain; double sum; int s, on; } Max;
RESET(Max)
static void Max_process(ARGS) {
    UNUSED; Max *e = (Max *)b; const float *p = slot->params;
    float in = ov_db(p[0]), top = ov_db(p[1]), re = 1 - expf(-1 / (fmaxf(p[2], 1) * 0.001f * SR));
    if (!e->on) { e->on = 1; e->gain = 1; e->sum = GLIDE; for (int k = 0; k < GLIDE; k++) e->smooth[k] = 1; }
    for (int i = 0; i < n; i++) {
        float l = L[i] * in, r = R[i] * in, pk = ov_true_peak(&e->peaks, l, r), need = pk > top ? top / pk : 1;
        // The lowest gain needed within reach, kept as a queue that only rises.
        while (e->tail != e->head && e->low[(e->head - 1) % MRING] >= need) e->head--;
        e->low[e->head % MRING] = need; e->when[e->head % MRING] = e->t; e->head++;
        while (e->when[e->tail % MRING] <= e->t - HOLD) e->tail++;
        float low = e->low[e->tail % MRING];
        e->gain = low < e->gain ? low : e->gain + (low - e->gain) * re;
        // Averaging over the look-ahead turns every drop into a ramp that arrives just before the peak.
        e->sum += e->gain - e->smooth[e->s]; e->smooth[e->s] = e->gain;
        if (++e->s == GLIDE) { e->s = 0; e->sum = 0; for (int k = 0; k < GLIDE; k++) e->sum += e->smooth[k]; }
        float g = (float)(e->sum / GLIDE); int w = (int)(e->t & (MRING - 1)), d = (int)((e->t - OV_MAXIMIZER_DELAY) & (MRING - 1));
        e->buf[0][w] = l; e->buf[1][w] = r;
        L[i] = ov_clamp(e->buf[0][d] * g, -top, top); R[i] = ov_clamp(e->buf[1][d] * g, -top, top); e->t++;
    }
}

#define MAKE(T, TYPE) case TYPE: { T *x = calloc(1, sizeof(T)); x->base = (OvNode){ TYPE, T##_process, T##_reset, (void (*)(OvNode *))free }; return &x->base; }
OvNode *ov_effect_create(OvNodeType type) {
    switch (type) {
        MAKE(EQ, OV_NODE_EQ) MAKE(Comp, OV_NODE_COMPRESSOR) MAKE(Drive, OV_NODE_DRIVE) MAKE(Chorus, OV_NODE_CHORUS)
        MAKE(Delay, OV_NODE_DELAY) MAKE(Reverb, OV_NODE_REVERB) MAKE(Limiter, OV_NODE_LIMITER)
        MAKE(Multi, OV_NODE_MULTIBAND) MAKE(Width, OV_NODE_WIDTH) MAKE(Max, OV_NODE_MAXIMIZER)
        default: return NULL;
    }
}
