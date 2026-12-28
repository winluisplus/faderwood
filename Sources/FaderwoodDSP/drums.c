#include "internal.h"
// Every sound is synthesised here; no samples are involved.
enum { P_TUNE, P_KICKDECAY, P_KICKPUNCH, P_SNARETONE, P_SNARESNAP, P_HATDECAY, P_DRIVE, P_LEVEL };
enum { KICK, SNARE, RIM, CLAP, CLOSED, OPEN, TOM1, TOM2, TOM3, COWBELL, CRASH, RIDE, SHAKER, CLAVE, KINDS };

typedef struct { int on; float t, vel, ph[6], env, env2, hp[2], bp[2]; float choke; } Hit;
typedef struct { OvNode base; Hit h[KINDS]; uint32_t seed; } Drums;

static int kind(int note) {
    switch (note) {
        case 35: case 36: return KICK;
        case 38: case 40: return SNARE;
        case 37: return RIM;
        case 39: return CLAP;
        case 42: case 44: return CLOSED;
        case 46: return OPEN;
        case 41: case 43: return TOM1;
        case 45: case 47: return TOM2;
        case 48: case 50: return TOM3;
        case 56: return COWBELL;
        case 49: case 52: case 55: case 57: return CRASH;
        case 51: case 53: case 59: return RIDE;
        case 54: case 69: case 70: case 82: return SHAKER;
        case 75: case 76: case 77: return CLAVE;
        default: return note < 35 ? KICK : (note > 59 ? CLAVE : TOM2);
    }
}
static inline float tone(float *ph, float hz) {
    float y = sinf(6.2831853f * *ph); *ph += hz / OV_SAMPLE_RATE; if (*ph >= 1) *ph -= 1; return y;
}
static inline float square(float *ph, float hz) {
    float y = *ph < 0.5f ? 1 : -1; *ph += hz / OV_SAMPLE_RATE; if (*ph >= 1) *ph -= 1; return y;
}
static inline float decay(float t, float seconds) { return expf(-t / (seconds * 0.22f)); }
/// Two-pole state variable filter: returns band, high is written.
static inline float svf(float *z, float in, float hz, float q, float *high) {
    float f = 2 * sinf(3.14159265f * fminf(hz, 11000) / OV_SAMPLE_RATE);
    z[0] += f * z[1]; float h = in - z[0] - q * z[1]; z[1] += f * h; *high = h; return z[1];
}
static float metal(Hit *h, float tune) {
    static const float f[6] = { 205.3f, 304.4f, 369.6f, 522.7f, 540.0f, 800.0f };
    float y = 0; for (int i = 0; i < 6; i++) y += square(&h->ph[i], f[i] * 1.6f * tune); return y / 6;
}

static float hit(Drums *d, int k, const float *p) {
    Hit *h = &d->h[k]; float t = h->t, y = 0, hi, tune = exp2f(p[P_TUNE] / 12), life = 1;
    switch (k) {
        case KICK: {
            float len = 0.15f + p[P_KICKDECAY] * 1.6f; life = len * 2.2f;
            float hz = (48 + (110 + 190 * p[P_KICKPUNCH]) * expf(-t * 45)) * tune;
            y = tone(&h->ph[0], hz) * decay(t, len) * 1.15f;
            y += ov_noise(&d->seed) * expf(-t * 900) * 0.35f * p[P_KICKPUNCH]; break; }
        case SNARE: {
            life = 0.7f; float body = 1 - p[P_SNARETONE] * 0.7f;
            y = (tone(&h->ph[0], 185 * tune * (1 + 0.5f * expf(-t * 80))) + 0.6f * tone(&h->ph[1], 331 * tune)) * decay(t, 0.35f) * 0.6f * body;
            float n = svf(h->bp, ov_noise(&d->seed), 2600 + 3500 * p[P_SNARETONE], 0.9f, &hi);
            y += (n * 0.5f + hi * 0.4f) * decay(t, 0.25f + 0.5f * p[P_SNARESNAP]) * (0.35f + 0.55f * p[P_SNARESNAP]); break; }
        case RIM: life = 0.12f; y = (tone(&h->ph[0], 1720 * tune) + tone(&h->ph[1], 480 * tune)) * decay(t, 0.05f) * 0.6f; break;
        case CLAP: {
            life = 0.6f; float e = 0;
            for (int i = 0; i < 3; i++) { float u = t - i * 0.011f; if (u >= 0 && u < 0.011f) e = expf(-u * 260); }
            if (t >= 0.033f) e = decay(t - 0.033f, 0.42f);
            y = svf(h->bp, ov_noise(&d->seed), 1150 * tune, 0.55f, &hi) * e * 1.3f; break; }
        case CLOSED: case OPEN: {
            float len = k == CLOSED ? 0.06f + 0.14f * p[P_HATDECAY] : 0.4f + 1.1f * p[P_HATDECAY]; life = len * 1.6f;
            svf(h->hp, metal(h, tune) * 0.7f + ov_noise(&d->seed) * 0.35f, 7600, 0.8f, &hi);
            y = hi * decay(t, len) * 0.75f; break; }
        case TOM1: case TOM2: case TOM3: {
            life = 1; float hz = (k == TOM1 ? 82 : k == TOM2 ? 122 : 170) * tune;
            y = tone(&h->ph[0], hz * (1 + 0.55f * expf(-t * 28))) * decay(t, 0.75f) * 0.95f + ov_noise(&d->seed) * expf(-t * 220) * 0.12f; break; }
        case COWBELL: life = 0.8f; y = svf(h->bp, square(&h->ph[0], 541 * tune) + square(&h->ph[1], 803 * tune), 950 * tune, 0.5f, &hi)
            * (0.55f * expf(-t * 60) + 0.45f * decay(t, 0.6f)) * 0.5f; break;
        case CRASH: life = 3; svf(h->hp, metal(h, tune * 1.13f) * 0.5f + ov_noise(&d->seed) * 0.6f, 5200, 0.9f, &hi); y = hi * decay(t, 2.6f) * 0.6f; break;
        case RIDE: life = 2; svf(h->hp, metal(h, tune * 1.31f), 6800, 0.6f, &hi);
            y = hi * decay(t, 1.7f) * 0.45f + tone(&h->ph[5], 3270 * tune) * decay(t, 0.7f) * 0.09f; break;
        case SHAKER: life = 0.2f; svf(h->hp, ov_noise(&d->seed), 6200, 0.7f, &hi); y = hi * fminf(t * 90, 1) * decay(t, 0.14f) * 0.6f; break;
        case CLAVE: life = 0.15f; y = tone(&h->ph[0], 2500 * tune) * decay(t, 0.09f) * 0.7f; break;
    }
    if (h->choke > 0) { h->choke -= 1.0f / 240; y *= fmaxf(h->choke, 0); if (h->choke <= 0) h->on = 0; }
    h->t += 1.0f / OV_SAMPLE_RATE; if (h->t > life) h->on = 0;
    return y * h->vel;
}

static void render(Drums *d, const float *p, float *L, float *R, int from, int to) {
    static const float pans[KINDS] = { 0, 0, -.15f, .1f, .25f, .25f, -.35f, 0, .35f, .3f, -.4f, .45f, -.3f, .2f };
    float drive = 1 + p[P_DRIVE] * 5, makeup = p[P_LEVEL] * 0.75f / tanhf(0.75f * drive) ;
    for (int k = 0; k < KINDS; k++) {
        if (!d->h[k].on) continue;
        float gl = 1 - fmaxf(pans[k], 0), gr = 1 + fminf(pans[k], 0);
        for (int i = from; i < to && d->h[k].on; i++) {
            float y = hit(d, k, p); y = tanhf(y * 0.75f * drive) * makeup;
            L[i] += y * gl; R[i] += y * gr;
        }
    }
}
static void process(OvNode *b, const OvSlot *s, const OvContext *c, const OvEvent *ev, int count, float *L, float *R, int n) {
    (void)c; Drums *d = (Drums *)b; int at = 0;
    for (int i = 0; i < count; i++) {
        if (ev[i].offset > at) { render(d, s->params, L, R, at, ev[i].offset); at = ev[i].offset; }
        int type = ev[i].status & 0xF0;
        if (type == 0x90 && ev[i].data2) {
            int k = kind(ev[i].data1); float v = ev[i].data2 / 127.0f;
            memset(&d->h[k], 0, sizeof(Hit)); d->h[k].on = 1; d->h[k].vel = v * v * 0.8f + v * 0.2f;
            if (k == CLOSED && d->h[OPEN].on && d->h[OPEN].choke <= 0) d->h[OPEN].choke = 1;
        } else if (type == 0xB0 && ev[i].data1 >= 120) for (int k = 0; k < KINDS; k++) if (d->h[k].on) d->h[k].choke = 1;
    }
    if (at < n) render(d, s->params, L, R, at, n);
}
static void reset(OvNode *b) { Drums *d = (Drums *)b; memset(d->h, 0, sizeof d->h); d->seed = 0xBEEF123; }
OvNode *ov_drums_create(void) {
    Drums *d = calloc(1, sizeof *d);
    d->base = (OvNode){ OV_NODE_DRUMS, process, reset, (void (*)(OvNode *))free };
    reset(&d->base); return &d->base;
}
