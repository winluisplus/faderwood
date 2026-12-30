#include "internal.h"
#define VOICES 24
#define ECHO 2048

enum { P_WAVE1, P_WAVE2, P_SEMI, P_DETUNE, P_MIX, P_SUB, P_NOISE, P_CUTOFF, P_RESO, P_ENVAMT,
       P_A, P_D, P_S, P_R, P_FA, P_FD, P_FS, P_FR, P_LFORATE, P_VIBRATO, P_LFOCUT, P_GLIDE,
       P_MONO, P_WIDTH, P_LEVEL, P_FM, P_VELCUT,
       P_PULSE, P_PWM, P_UNISON, P_LOWCUT, P_SLOPE, P_DRIVE, P_CHORUS, P_PITCHENV, P_TREMOLO, P_GLIDEWHEN };

typedef struct {
    int pitch, held, sustained; uint64_t age;
    float note, target, velocity;
    float ph[4]; OvEnv amp, filter;
    float ic1[2], ic2[2];
    float more[6], pre1[2], pre2[2], tremolo;     // six extra copies of wave 1, the first half of the steep filter
} Voice;

typedef struct {
    OvNode base; Voice v[VOICES];
    uint64_t age; float bend, wheel, lfo; int pedal; uint32_t seed;
    float smoothCut; int stack[16], stackCount;
    float hp1[2], hp2[2], line[2][ECHO], turn[2]; int head;      // low cut and chorus, shared by all voices
} Synth;

static inline float blep(float t, float dt) {
    if (t < dt) { t /= dt; return t + t - t * t - 1; }
    if (t > 1 - dt) { t = (t - 1) / dt; return t * t + t + t + 1; }
    return 0;
}
static inline float osc(int wave, float p, float dt, float pulse) {
    switch (wave) {
        case 0: return 2 * p - 1 - blep(p, dt);
        case 1: { float q = p + (1 - pulse); if (q >= 1) q -= 1; return (p < pulse ? 1 : -1) + blep(p, dt) - blep(q, dt) - (2 * pulse - 1); }
        case 2: return 4 * fabsf(p - 0.5f) - 1;
        default: return sinf(6.2831853f * p);
    }
}
static inline void advance(float *p, float d) { *p += d; if (*p >= 1) *p -= floorf(*p); }

static void start(Synth *s, const float *p, int pitch, int velocity) {
    int mono = p[P_MONO] > 0.5f; Voice *v = NULL; int legato = 0, slide = 1;
    float from = (float)pitch;
    if (mono) {
        v = &s->v[0]; legato = v->amp.stage == 1 || v->amp.stage == 2;
        if (v->amp.stage) from = v->note;
        slide = legato || p[P_GLIDEWHEN] < 0.5f;
        // A sound that dies away while its key is held has nothing left to slide: the next key strikes it again.
        if (p[P_S] < 0.1f && v->amp.stage == 2 && v->amp.level < 0.2f) legato = 0;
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
        memset(v->ic1, 0, sizeof v->ic1); memset(v->ic2, 0, sizeof v->ic2); memset(v->pre1, 0, sizeof v->pre1); memset(v->pre2, 0, sizeof v->pre2); v->tremolo = 1;
        if (p[P_UNISON] > 0) for (int k = 0; k < 6; k++) v->more[k] = 0.5f + 0.5f * ov_noise(&s->seed);
        v->amp.level = v->filter.level = 0;
    }
    v->pitch = pitch; v->held = 1; v->sustained = 0; v->age = ++s->age;
    v->note = p[P_GLIDE] > 0.001f && slide ? from : pitch; v->target = pitch; v->velocity = velocity / 127.0f;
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
    static const float apart[6] = { -1, 0.94f, -0.58f, 0.55f, -0.2f, 0.17f };
    float unison = ov_clamp(p[P_UNISON], 0, 1), level = 1 / sqrtf(1 + 6 * unison * unison * 0.7f), tremolo = ov_clamp(p[P_TREMOLO], 0, 1), drive = ov_clamp(p[P_DRIVE], 0, 1), push = 1 + 7 * drive * drive, pull = 1 / (1 + 1.4f * drive);
    int steep = p[P_SLOPE] > 0.5f; if (steep) k = 0.765f - 0.72f * ov_clamp(p[P_RESO], 0, 1);
    if (s->smoothCut <= 0) s->smoothCut = p[P_CUTOFF];
    float cut0 = s->smoothCut;
    for (int vi = 0; vi < VOICES; vi++) {
        Voice *v = &s->v[vi]; if (!v->amp.stage) continue;
        float lfo = lfo0, cut = cut0, g = 0, a1 = 0, a2 = 0, a3 = 0, d1 = 0, d1b = 0, d2 = 0, dsub = 0, pulse = 0.5f, trem = 1, dm[6] = { 0 }, b1 = 0, b2 = 0, b3 = 0;
        for (int i = from; i < to; i++) {
            float fe = ov_env(&v->filter, faStep, fdRate, p[P_FS], frRate);
            if (((i - from) & 15) == 0) {
                float m = sinf(6.2831853f * lfo);
                v->note += (v->target - v->note) * (glide >= 1 ? 1 : 1 - powf(1 - glide, 16));
                float n = v->note + s->bend + m * (p[P_VIBRATO] + s->wheel * 40) * 0.01f + p[P_PITCHENV] * fe;
                float hz = ov_midi_hz(n), spread = p[P_DETUNE] * 0.01f, core = spread * (1 - unison);      // with unison the middle stays in tune and the copies spread
                d1 = hz * exp2f(-core * width / 12) / sr; d1b = hz * exp2f(core * width / 12) / sr;
                d2 = hz * exp2f((p[P_SEMI] + core) / 12) / sr; dsub = hz * 0.5f / sr;
                pulse = ov_clamp(p[P_PULSE] * (1 - p[P_PWM] * (0.45f + 0.45f * m)), 0.03f, 0.5f); trem = 1 - tremolo * (0.5f + 0.5f * m);
                if (unison > 0) for (int j = 0; j < 6; j++) dm[j] = fminf(hz * exp2f(apart[j] * spread / 12) / sr, 0.49f);
                cut += (p[P_CUTOFF] - cut) * 0.05f;
                float oct = p[P_ENVAMT] * fe + p[P_LFOCUT] * m + (v->velocity - 0.7f) * p[P_VELCUT] * 3 + (n - 60) / 36;
                float f = ov_clamp(cut * exp2f(oct), 20, 20000);
                g = tanf(3.14159265f * f / sr); a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2;
                if (steep) { b1 = 1 / (1 + g * (g + 1.848f)); b2 = g * b1; b3 = g * b2; }
            }
            lfo += p[P_LFORATE] / sr; if (lfo >= 1) lfo -= 1;
            float o2 = osc(w2, v->ph[2], d2, pulse);
            float l, r;
            if (p[P_FM] > 0.001f) {
                float q = v->ph[0] + sinf(6.2831853f * v->ph[2]) * p[P_FM] * (0.25f + 0.75f * fe) * v->velocity;
                l = r = sinf(6.2831853f * (q - floorf(q)));
                l += o2 * p[P_MIX] * 0.3f; r = l;
            } else {
                float a = osc(w1, v->ph[0], d1, pulse), b = osc(w1, v->ph[1], d1b, pulse);
                l = a * (0.5f + 0.5f * width) + b * (0.5f - 0.5f * width);
                r = b * (0.5f + 0.5f * width) + a * (0.5f - 0.5f * width);
                if (unison > 0) {
                    float x = 0, y = 0; for (int j = 0; j < 6; j++) { float o = osc(w1, v->more[j], dm[j], pulse); if (j & 1) y += o; else x += o; advance(&v->more[j], dm[j]); }
                    l = (l + unison * (x * (0.5f + 0.5f * width) + y * (0.5f - 0.5f * width))) * level; r = (r + unison * (y * (0.5f + 0.5f * width) + x * (0.5f - 0.5f * width))) * level;
                }
                l = l * (1 - p[P_MIX]) + o2 * p[P_MIX]; r = r * (1 - p[P_MIX]) + o2 * p[P_MIX];
            }
            float extra = p[P_SUB] * sinf(6.2831853f * v->ph[3]) + p[P_NOISE] * ov_noise(&s->seed) * 0.5f;
            float in[2] = { l + extra, r + extra };
            if (drive > 0) for (int c = 0; c < 2; c++) in[c] = tanhf(in[c] * push) * pull;
            advance(&v->ph[0], d1); advance(&v->ph[1], d1b); advance(&v->ph[2], d2); advance(&v->ph[3], dsub);
            float amp = ov_env(&v->amp, aStep, dRate, p[P_S], rRate) * (0.25f + 0.75f * v->velocity) * p[P_LEVEL] * 0.3f;
            if (tremolo > 0) { v->tremolo += (trem - v->tremolo) * 0.02f; amp *= v->tremolo; }
            for (int c = 0; c < 2; c++) {
                if (steep) { float v3 = in[c] - v->pre2[c], y1 = b1 * v->pre1[c] + b2 * v3, y2 = v->pre2[c] + b2 * v->pre1[c] + b3 * v3; v->pre1[c] = 2 * y1 - v->pre1[c]; v->pre2[c] = 2 * y2 - v->pre2[c]; in[c] = y2; }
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

/// Low cut and chorus work on all voices together.
static void finish(Synth *s, const float *p, float *l, float *r, int n) {
    float *x[2] = { l, r }, sr = OV_SAMPLE_RATE;
    if (p[P_LOWCUT] > 21) {
        float g = tanf(3.14159265f * ov_clamp(p[P_LOWCUT], 20, 4000) / sr), k = 1.414f, a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2;
        for (int c = 0; c < 2; c++) for (int i = 0; i < n; i++) { float v3 = x[c][i] - s->hp2[c], y1 = a1 * s->hp1[c] + a2 * v3, y2 = s->hp2[c] + a2 * s->hp1[c] + a3 * v3; s->hp1[c] = 2 * y1 - s->hp1[c]; s->hp2[c] = 2 * y2 - s->hp2[c]; x[c][i] -= k * y1 + y2; }
    }
    float wet = ov_clamp(p[P_CHORUS], 0, 1); if (wet <= 0) return;
    float dry = 1 / (1 + 0.45f * wet); wet *= 0.75f * dry;
    for (int i = 0; i < n; i++) {
        s->line[0][s->head] = l[i]; s->line[1][s->head] = r[i];
        float a = sinf(6.2831853f * s->turn[0]), b = sinf(6.2831853f * s->turn[1]), out[2];
        for (int c = 0; c < 2; c++) {
            float d = 250 + (c ? -1 : 1) * a * 105 + b * 30, at = s->head - d + ECHO; int j = (int)at; float f = at - j;       // 5 ms, moving opposite ways left and right
            float y0 = 0.5f * (s->line[0][j & (ECHO - 1)] + s->line[1][j & (ECHO - 1)]), y1 = 0.5f * (s->line[0][(j + 1) & (ECHO - 1)] + s->line[1][(j + 1) & (ECHO - 1)]); out[c] = y0 + (y1 - y0) * f;
        }
        l[i] = l[i] * dry + out[0] * wet * 1.3f; r[i] = r[i] * dry + out[1] * wet * 1.3f;
        s->head = (s->head + 1) & (ECHO - 1); advance(&s->turn[0], 0.55f / sr); advance(&s->turn[1], 3.1f / sr);
    }
}
static void part(Synth *s, const float *p, float *L, float *R, int from, int to) {
    if (p[P_LOWCUT] <= 21 && p[P_CHORUS] <= 0) { render(s, p, L, R, from, to); return; }
    float l[256], r[256];
    for (int n; from < to; from += n) {
        n = to - from < 256 ? to - from : 256; memset(l, 0, sizeof l); memset(r, 0, sizeof r); render(s, p, l, r, 0, n); finish(s, p, l, r, n);
        for (int i = 0; i < n; i++) { L[from + i] += l[i]; R[from + i] += r[i]; }
    }
}

static void process(OvNode *b, const OvSlot *slot, const OvContext *c, const OvEvent *ev, int count, float *L, float *R, int n) {
    (void)c; Synth *s = (Synth *)b; int at = 0;
    for (int i = 0; i < count; i++) {
        if (ev[i].offset > at) { part(s, slot->params, L, R, at, ev[i].offset); at = ev[i].offset; }
        event(s, slot->params, &ev[i]);
    }
    if (at < n) part(s, slot->params, L, R, at, n);
}
static void reset(OvNode *b) {
    Synth *s = (Synth *)b; OvNode base = s->base; memset(s, 0, sizeof *s); s->base = base; s->seed = 0x1234567;
}
OvNode *ov_synth_create(void) {
    Synth *s = calloc(1, sizeof *s);
    s->base = (OvNode){ OV_NODE_SYNTH, process, reset, (void (*)(OvNode *))free };
    reset(&s->base); return &s->base;
}
