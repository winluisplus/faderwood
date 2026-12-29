#include "internal.h"
#define VOICES 64
enum { P_LEVEL, P_ATTACK, P_RELEASE, P_CUTOFF, P_TUNE };

typedef struct {
    int on, pitch, held, sustained; uint64_t age;
    OvZone z; double pos; float step, gl, gr, cents; OvEnv env; float hold, lp[2];
} Voice;
typedef struct { OvNode base; Voice v[VOICES]; uint64_t age; float bend; int pedal; uint32_t seed, counter; uint8_t lastVel[128]; } Sampler;

static inline float at(const OvSource *s, int64_t f, int ch) {
    if (f < 0 || f >= s->frames) return 0;
    int64_t i = f * s->channels + (ch < s->channels ? ch : 0);
    return s->f32 ? s->f32[i] : s->i16[i] * (1.0f / 32768.0f);
}
static void letgo(Voice *v) { v->held = v->sustained = 0; if (!v->z.oneShot) v->env.stage = 3; }

static void trigger(Sampler *s, const OvSlot *slot, int pitch, int vel, int release) {
    float r = (ov_noise(&s->seed) + 1) * 0.5f;
    if (!release) s->counter++;
    for (int i = 0; i < slot->zoneCount; i++) {
        const OvZone *z = &slot->zones[i];
        if (pitch < z->lowKey || pitch > z->highKey || vel < z->lowVelocity || vel > z->highVelocity) continue;
        if ((z->onRelease != 0) != release) continue;
        if (r < z->randomLow || r >= z->randomHigh) continue;
        if (z->sequenceLength > 1 && (int)((s->counter - 1) % z->sequenceLength) != z->sequencePosition - 1) continue;
        if (z->group) for (int k = 0; k < VOICES; k++)
            if (s->v[k].on && s->v[k].z.offBy == z->group) { s->v[k].env.stage = 3; s->v[k].z.release = 0.02f; s->v[k].z.oneShot = 0; }
        Voice *v = NULL;
        for (int k = 0; k < VOICES && !v; k++) if (!s->v[k].on) v = &s->v[k];
        if (!v) { v = &s->v[0]; for (int k = 1; k < VOICES; k++) if (s->v[k].age < v->age) v = &s->v[k]; }
        memset(v, 0, sizeof *v);
        v->on = v->held = 1; v->pitch = pitch; v->age = ++s->age; v->z = *z; v->pos = (double)z->offset;
        v->cents = (pitch - z->rootKey) * 100 * z->keyTrack + z->tuneCents;
        float a = vel / 127.0f, g = z->gain * (1 - z->velocityTrack + z->velocityTrack * a * a);
        float angle = (ov_clamp(z->pan, -1, 1) + 1) * 0.78539816f;
        v->gl = g * cosf(angle) * 1.41421356f; v->gr = g * sinf(angle) * 1.41421356f;
        v->env.stage = 1; v->hold = z->hold * OV_SAMPLE_RATE;
    }
}
static void event(Sampler *s, const OvSlot *slot, const OvEvent *e) {
    int type = e->status & 0xF0;
    if (type == 0x90 && e->data2) { s->lastVel[e->data1 & 127] = e->data2; trigger(s, slot, e->data1, e->data2, 0); }
    else if (type == 0x80 || type == 0x90) {
        int any = 0;
        for (int i = 0; i < VOICES; i++) if (s->v[i].on && s->v[i].held && s->v[i].pitch == e->data1) {
            any = 1; if (s->pedal) { s->v[i].held = 0; s->v[i].sustained = 1; } else letgo(&s->v[i]);
        }
        if (any && !s->pedal) trigger(s, slot, e->data1, s->lastVel[e->data1 & 127], 1);
    } else if (type == 0xE0) s->bend = ((e->data2 << 7 | e->data1) - 8192) / 8192.0f * 200;
    else if (type == 0xB0 && e->data1 == 64) {
        s->pedal = e->data2 >= 64;
        if (!s->pedal) for (int i = 0; i < VOICES; i++) if (s->v[i].on && s->v[i].sustained) letgo(&s->v[i]);
    } else if (type == 0xB0 && e->data1 >= 120) {
        s->pedal = 0; s->bend = 0;
        for (int i = 0; i < VOICES; i++) if (s->v[i].on) { s->v[i].z.oneShot = 0; s->v[i].z.release = 0.05f; letgo(&s->v[i]); }
    }
}
static void render(Sampler *s, const float *p, float *L, float *R, int from, int to) {
    float lp = p[P_CUTOFF] >= 19000 ? 1 : 1 - expf(-6.2831853f * p[P_CUTOFF] / OV_SAMPLE_RATE);
    for (int i = 0; i < VOICES; i++) {
        Voice *v = &s->v[i]; if (!v->on) continue;
        const OvZone *z = &v->z;
        double step = exp2((v->cents + s->bend + p[P_TUNE] * 100) / 1200);
        float a = 1 / (fmaxf(z->attack + p[P_ATTACK], 0.0002f) * OV_SAMPLE_RATE);
        float d = ov_rate(z->decay), r = ov_rate(z->release + p[P_RELEASE]);
        int64_t end = z->end > 0 && z->end < z->source.frames ? z->end : z->source.frames;
        int loop = z->loopEnd > z->loopStart + 8 && z->loopEnd <= z->source.frames;
        int64_t first = z->offset, last = end - 1; // a reversed zone reads from the last back to the first
        for (int k = from; k < to; k++) {
            float e;
            if (v->env.stage == 2 && v->hold > 0) { v->hold--; e = v->env.level; }
            else e = ov_env(&v->env, a, d, z->sustain, r);
            if (!v->env.stage) { v->on = 0; break; }
            int64_t f = (int64_t)v->pos, dir = 1; float t = (float)(v->pos - f);
            if (z->reverse) { f = first + last - f; dir = -1; }
            // A sound cut off partway through fades for its last 2 ms instead of clicking.
            if (z->end > 0 && !(loop && v->env.stage != 3)) { double left = (end - v->pos) / step; if (left < 96) e *= (float)(left / 96); }
            for (int c = 0; c < 2; c++) { // cubic Hermite
                float y0 = at(&z->source, f - dir, c), y1 = at(&z->source, f, c), y2 = at(&z->source, f + dir, c), y3 = at(&z->source, f + 2 * dir, c);
                float c1 = 0.5f * (y2 - y0), c2 = y0 - 2.5f * y1 + 2 * y2 - 0.5f * y3, c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
                float y = ((c3 * t + c2) * t + c1) * t + y1;
                v->lp[c] += (y - v->lp[c]) * lp;
                (c ? R : L)[k] += v->lp[c] * e * (c ? v->gr : v->gl) * p[P_LEVEL];
            }
            v->pos += step;
            if (loop && v->env.stage != 3) { while (v->pos >= z->loopEnd) v->pos -= z->loopEnd - z->loopStart; }
            else if (v->pos >= end) { v->on = 0; break; }
        }
    }
}
static void process(OvNode *b, const OvSlot *slot, const OvContext *c, const OvEvent *ev, int count, float *L, float *R, int n) {
    (void)c; Sampler *s = (Sampler *)b; int done = 0;
    for (int i = 0; i < count; i++) {
        if (ev[i].offset > done) { render(s, slot->params, L, R, done, ev[i].offset); done = ev[i].offset; }
        event(s, slot, &ev[i]);
    }
    if (done < n) render(s, slot->params, L, R, done, n);
}
static void reset(OvNode *b) { Sampler *s = (Sampler *)b; OvNode base = s->base; memset(s, 0, sizeof *s); s->base = base; s->seed = 0x51F15EED; }
OvNode *ov_sampler_create(void) {
    Sampler *s = calloc(1, sizeof *s);
    s->base = (OvNode){ OV_NODE_SAMPLER, process, reset, (void (*)(OvNode *))free };
    reset(&s->base); return &s->base;
}
