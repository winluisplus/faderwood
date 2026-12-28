#include "internal.h"
#define VOICES 24

enum { P_WAVE1, P_WAVE2, P_SEMI, P_DETUNE, P_MIX, P_SUB, P_NOISE, P_CUTOFF, P_RESO, P_ENVAMT,
       P_A, P_D, P_S, P_R, P_FA, P_FD, P_FS, P_FR, P_LFORATE, P_VIBRATO, P_LFOCUT, P_GLIDE,
       P_MONO, P_WIDTH, P_LEVEL, P_FM, P_VELCUT };

typedef struct {
    int pitch, held, sustained; uint64_t age;
    float note, target, velocity;
    float ph[4]; OvEnv amp, filter;
    float ic1[2], ic2[2];
} Voice;

typedef struct {
    OvNode base; Voice v[VOICES];
    uint64_t age; float bend, wheel, lfo; int pedal; uint32_t seed;
    float smoothCut; int stack[16], stackCount;
} Synth;

static inline float blep(float t, float dt) {
    if (t < dt) { t /= dt; return t + t - t * t - 1; }
    if (t > 1 - dt) { t = (t - 1) / dt; return t * t + t + t + 1; }
    return 0;
}
static inline float osc(int wave, float p, float dt) {
    switch (wave) {
        case 0: return 2 * p - 1 - blep(p, dt);
        case 1: { float q = p + 0.5f; if (q >= 1) q -= 1; return (p < 0.5f ? 1 : -1) + blep(p, dt) - blep(q, dt); }
        case 2: return 4 * fabsf(p - 0.5f) - 1;
        default: return sinf(6.2831853f * p);
    }
}
static inline void advance(float *p, float d) { *p += d; if (*p >= 1) *p -= floorf(*p); }

static void start(Synth *s, const float *p, int pitch, int velocity) {
    int mono = p[P_MONO] > 0.5f; Voice *v = NULL; int legato = 0;
    float from = (float)pitch;
    if (mono) {
        v = &s->v[0]; legato = v->amp.stage == 1 || v->amp.stage == 2;
        if (v->amp.stage) from = v->note;
    } else {
        for (int i = 0; i < VOICES && !v; i++) if (s->v[i].pitch == pitch && s->v[i].amp.stage) v = &s->v[i];
        for (int i = 0; i < VOICES && !v; i++) if (!s->v[i].amp.stage) v = &s->v[i];
        if (!v) { // steal: oldest released voice, else the oldest
            for (int i = 0; i < VOICES; i++) if (s->v[i].amp.stage == 3 && (!v || s->v[i].age < v->age)) v = &s->v[i];
            if (!v) { v = &s->v[0]; for (int i = 1; i < VOICES; i++) if (s->v[i].age < v->age) v = &s->v[i]; }
        }
    }
    if (!v->amp.stage) {
        for (int k = 0; k < 4; k++) v->ph[k] = k == 1 ? 0.37f : 0;
        memset(v->ic1, 0, sizeof v->ic1); memset(v->ic2, 0, sizeof v->ic2);
        v->amp.level = v->filter.level = 0;
    }
    v->pitch = pitch; v->held = 1; v->sustained = 0; v->age = ++s->age;
    v->note = p[P_GLIDE] > 0.001f ? from : pitch; v->target = pitch; v->velocity = velocity / 127.0f;
    if (!legato) { v->amp.stage = 1; v->filter.stage = 1; }
}
static void letgo(Voice *v) { v->held = 0; v->sustained = 0; v->amp.stage = 3; v->filter.stage = 3; }

static void event(Synth *s, const float *p, const OvEvent *e) {
    int type = e->status & 0xF0;
    if (type == 0x90 && e->data2) {
        if (s->stackCount < 16) s->stack[s->stackCount++] = e->data1;
        start(s, p, e->data1, e->data2);
    } else if (type == 0x80 || type == 0x90) {
        int k = 0; for (int i = 0; i < s->stackCount; i++) if (s->stack[i] != e->data1) s->stack[k++] = s->stack[i];
        s->stackCount = k;
        if (p[P_MONO] > 0.5f && k > 0 && s->v[0].pitch == e->data1) { // return to the note still held
            s->v[0].pitch = s->stack[k - 1]; s->v[0].target = s->v[0].pitch; return;
        }
        for (int i = 0; i < VOICES; i++) if (s->v[i].held && s->v[i].pitch == e->data1) {
            if (s->pedal) { s->v[i].held = 0; s->v[i].sustained = 1; } else letgo(&s->v[i]);
        }
    } else if (type == 0xE0) s->bend = ((e->data2 << 7 | e->data1) - 8192) / 8192.0f * 2;
    else if (type == 0xB0) {
        if (e->data1 == 1) s->wheel = e->data2 / 127.0f;
        else if (e->data1 == 64) {
            s->pedal = e->data2 >= 64;
            if (!s->pedal) for (int i = 0; i < VOICES; i++) if (s->v[i].sustained) letgo(&s->v[i]);
        } else if (e->data1 == 123 || e->data1 == 120) {
            s->pedal = 0; s->stackCount = 0; s->bend = 0; s->wheel = 0;
            for (int i = 0; i < VOICES; i++) if (s->v[i].amp.stage) letgo(&s->v[i]);
        }
    }
}

static void render(Synth *s, const float *p, float *L, float *R, int from, int to) {
    const float sr = OV_SAMPLE_RATE;
    float aStep = 1 / (fmaxf(p[P_A], 0.001f) * sr), dRate = ov_rate(p[P_D]), rRate = ov_rate(p[P_R]);
    float faStep = 1 / (fmaxf(p[P_FA], 0.001f) * sr), fdRate = ov_rate(p[P_FD]), frRate = ov_rate(p[P_FR]);
    float glide = p[P_GLIDE] > 0.001f ? ov_rate(p[P_GLIDE] * 2) : 1;
    float k = 2 - 1.92f * ov_clamp(p[P_RESO], 0, 1);
    int w1 = (int)p[P_WAVE1], w2 = (int)p[P_WAVE2];
    float width = ov_clamp(p[P_WIDTH], 0, 1), lfo0 = s->lfo;
    if (s->smoothCut <= 0) s->smoothCut = p[P_CUTOFF];
    float cut0 = s->smoothCut;
    for (int vi = 0; vi < VOICES; vi++) {
        Voice *v = &s->v[vi]; if (!v->amp.stage) continue;
        float lfo = lfo0, cut = cut0, g = 0, a1 = 0, a2 = 0, a3 = 0, d1 = 0, d1b = 0, d2 = 0, dsub = 0;
        for (int i = from; i < to; i++) {
            float fe = ov_env(&v->filter, faStep, fdRate, p[P_FS], frRate);
            if (((i - from) & 15) == 0) {
                float m = sinf(6.2831853f * lfo);
                v->note += (v->target - v->note) * (glide >= 1 ? 1 : 1 - powf(1 - glide, 16));
                float n = v->note + s->bend + m * (p[P_VIBRATO] + s->wheel * 40) * 0.01f;
                float hz = ov_midi_hz(n), spread = p[P_DETUNE] * 0.01f;
                d1 = hz * exp2f(-spread * width / 12) / sr; d1b = hz * exp2f(spread * width / 12) / sr;
                d2 = hz * exp2f((p[P_SEMI] + spread) / 12) / sr; dsub = hz * 0.5f / sr;
                cut += (p[P_CUTOFF] - cut) * 0.05f;
                float oct = p[P_ENVAMT] * fe + p[P_LFOCUT] * m + (v->velocity - 0.7f) * p[P_VELCUT] * 3 + (n - 60) / 36;
                float f = ov_clamp(cut * exp2f(oct), 20, 20000);
                g = tanf(3.14159265f * f / sr); a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2;
            }
            lfo += p[P_LFORATE] / sr; if (lfo >= 1) lfo -= 1;
            float o2 = osc(w2, v->ph[2], d2);
            float l, r;
            if (p[P_FM] > 0.001f) {
                float q = v->ph[0] + sinf(6.2831853f * v->ph[2]) * p[P_FM] * (0.25f + 0.75f * fe) * v->velocity;
                l = r = sinf(6.2831853f * (q - floorf(q)));
                l += o2 * p[P_MIX] * 0.3f; r = l;
            } else {
                float a = osc(w1, v->ph[0], d1), b = osc(w1, v->ph[1], d1b);
                l = a * (0.5f + 0.5f * width) + b * (0.5f - 0.5f * width);
                r = b * (0.5f + 0.5f * width) + a * (0.5f - 0.5f * width);
                l = l * (1 - p[P_MIX]) + o2 * p[P_MIX]; r = r * (1 - p[P_MIX]) + o2 * p[P_MIX];
            }
            float extra = p[P_SUB] * sinf(6.2831853f * v->ph[3]) + p[P_NOISE] * ov_noise(&s->seed) * 0.5f;
            float in[2] = { l + extra, r + extra };
            advance(&v->ph[0], d1); advance(&v->ph[1], d1b); advance(&v->ph[2], d2); advance(&v->ph[3], dsub);
            float amp = ov_env(&v->amp, aStep, dRate, p[P_S], rRate) * (0.25f + 0.75f * v->velocity) * p[P_LEVEL] * 0.3f;
            for (int c = 0; c < 2; c++) {
                float v3 = in[c] - v->ic2[c];
                float y1 = a1 * v->ic1[c] + a2 * v3, y2 = v->ic2[c] + a2 * v->ic1[c] + a3 * v3;
                v->ic1[c] = 2 * y1 - v->ic1[c]; v->ic2[c] = 2 * y2 - v->ic2[c];
                (c ? R : L)[i] += y2 * amp;
            }
        }
    }
    int n = to - from;
    s->lfo = lfo0 + p[P_LFORATE] * n / sr; s->lfo -= floorf(s->lfo);
    s->smoothCut += (p[P_CUTOFF] - s->smoothCut) * (1 - powf(0.95f, n / 16.0f + 0.01f));
}

static void process(OvNode *b, const OvSlot *slot, const OvContext *c, const OvEvent *ev, int count, float *L, float *R, int n) {
    (void)c; Synth *s = (Synth *)b; int at = 0;
    for (int i = 0; i < count; i++) {
        if (ev[i].offset > at) { render(s, slot->params, L, R, at, ev[i].offset); at = ev[i].offset; }
        event(s, slot->params, &ev[i]);
    }
    if (at < n) render(s, slot->params, L, R, at, n);
}
static void reset(OvNode *b) {
    Synth *s = (Synth *)b; OvNode base = s->base; memset(s, 0, sizeof *s); s->base = base; s->seed = 0x1234567;
}
OvNode *ov_synth_create(void) {
    Synth *s = calloc(1, sizeof *s);
    s->base = (OvNode){ OV_NODE_SYNTH, process, reset, (void (*)(OvNode *))free };
    reset(&s->base); return &s->base;
}
