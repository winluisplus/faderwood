#include "loudness.h"
#include <stdatomic.h>
#include <os/lock.h>
#include <fenv.h>
#include <mach/mach_time.h>

#define RING 1024
#define RETIRED 256
#define ACTIVE 128
#define EVENTS 512
#define MONITOR 16384
#define WAITING 4096
#define JUMPS 1024
#define LINE 131072
#define REPEATS 64
#define FADE 240
#define NEAR 0.487        // rounds to the nearest sample; not a half, which beats land on and rounding would miss or double

typedef enum { CMD_PLAY, CMD_STOP, CMD_SEEK, CMD_MIDI, CMD_PANIC, CMD_REPEAT, CMD_LAUNCH } CommandType;
typedef struct { CommandType type; int64_t a, b; int32_t slot; uint8_t m[3]; double every; } Command;
typedef struct { int64_t end; uint8_t pitch; uint8_t on; } ActiveNote;

typedef struct { int64_t due; uint8_t m[3]; } WaitingEvent;
/// Where the transport was: it moves on from `position` at engine time `time` until the next jump.
typedef struct { int64_t time, position, gate; int playing; } Jump;
struct OvDelay { float b[2][LINE]; uint32_t w; int32_t wait; };      // wait -1: just emptied, nothing to fade from

/// What a track plays from the grid: `start` is the beat its present pass began, `frames` the samples since then.
typedef struct { int64_t id; double start; int64_t frames; } Live;

typedef struct {
    WaitingEvent waiting[WAITING]; uint32_t in, out; int64_t lastDue;
    ActiveNote active[ACTIVE];
    float left, right, sends[2];
    int primed;
    Live live, was; int fade;                            // `was` fades out over the first samples of what replaced it
    int queued, atOnce, let_go; int64_t next; double every;   // let_go: end the notes of what was replaced
    _Atomic int64_t shownNow, shownNext; _Atomic double shownBeat;
    float spot[2][12], ring[2][6], low; int spotted;     // gains in every speaker, for the left and right half of a placed sound
} SlotState;

/// A pad under note repeat. `due` until its first hit, so that a tap between two lines still sounds on the next one.
typedef struct { int32_t slot; uint8_t pitch, velocity; int used, down, due, fresh, sounding; int64_t last, off; } Repeat;

struct OvEngine {
    _Atomic(const OvSnapshot *) pending;
    const OvSnapshot *current;
    void *retired[RETIRED]; _Atomic uint32_t retiredHead, retiredTail;

    Command ring[RING]; _Atomic uint32_t head, tail;
    os_unfair_lock producers;

    int playing, stopping;
    int64_t position, elapsed, gate, time;
    int startFade;
    int releaseAll, cycled;                              // cycled: only the arrangement went back
    double beats; int announce;                          // quarter notes the song has played, whatever its position does; announce: say what plays from here on
    OvLaunched launched[RING]; _Atomic uint32_t launchedHead, launchedTail;

    _Atomic uint32_t clockSequence; OvClock clock;

    SlotState slots[OV_MAX_SLOTS];
    _Atomic uint32_t peaks[OV_MAX_SLOTS][2];
    _Atomic uint32_t load;

    float clickPhase, clickStep, clickLevel;

    float monitor[2][MONITOR]; _Atomic uint64_t monitorWrite; double monitorRead; _Atomic double monitorRatio;
    float monitorBlock[2][OV_BLOCK];

    float buses[2][2][OV_BLOCK], direct[2][OV_BLOCK], master[2][OV_BLOCK];
    float wide[OV_MAX_OUT][OV_BLOCK], around[6][OV_BLOCK], low[2][OV_BLOCK]; double lowState[2][2];   // spatial: the output, a 5.1 version to measure, and the bass channel
    Jump jumps[JUMPS]; uint32_t jumpCount;
    Command live[RING]; int liveCount;
    OvLoudness loudness;
    Repeat repeats[REPEATS]; int64_t repeatOrigin; _Atomic double repeatEvery;
    OvRepeated repeated[RING]; _Atomic uint32_t repeatedHead, repeatedTail;
};

float ov_fader_gain(float p) { p = ov_clamp(p, 0, 1); return 2.0f * p * p * p; }
static float send_gain(float p) { p = ov_clamp(p, 0, 1); return p * p * p; }

OvEngine *ov_engine_create(void) {
    OvEngine *e = calloc(1, sizeof(OvEngine));
    e->producers = OS_UNFAIR_LOCK_INIT;
    atomic_store(&e->monitorRatio, 1.0);
    for (int i = 0; i < OV_MAX_SLOTS; i++) { e->slots[i].next = OV_NOTHING; atomic_store(&e->slots[i].shownNext, OV_NOTHING); }
    return e;
}
void ov_engine_destroy(OvEngine *e) { free(e); }

// MARK: main thread side

void *ov_publish(OvEngine *e, const OvSnapshot *s) {
    const OvSnapshot *old = atomic_exchange(&e->pending, s);
    return old ? old->owner : NULL;
}
void *ov_collect(OvEngine *e) {
    uint32_t t = atomic_load_explicit(&e->retiredTail, memory_order_relaxed);
    if (t == atomic_load_explicit(&e->retiredHead, memory_order_acquire)) return NULL;
    void *o = e->retired[t % RETIRED];
    atomic_store_explicit(&e->retiredTail, t + 1, memory_order_release);
    return o;
}
static void push(OvEngine *e, Command c) {
    os_unfair_lock_lock(&e->producers);
    uint32_t h = atomic_load_explicit(&e->head, memory_order_relaxed);
    if (h - atomic_load_explicit(&e->tail, memory_order_acquire) < RING) {
        e->ring[h % RING] = c;
        atomic_store_explicit(&e->head, h + 1, memory_order_release);
    }
    os_unfair_lock_unlock(&e->producers);
}
void ov_play(OvEngine *e, int64_t p, int64_t countIn) { push(e, (Command){ .type = CMD_PLAY, .a = p, .b = countIn }); }
void ov_stop(OvEngine *e) { push(e, (Command){ .type = CMD_STOP }); }
void ov_seek(OvEngine *e, int64_t p) { push(e, (Command){ .type = CMD_SEEK, .a = p }); }
void ov_panic(OvEngine *e) { push(e, (Command){ .type = CMD_PANIC }); }
void ov_midi(OvEngine *e, int32_t slot, uint8_t s, uint8_t a, uint8_t b) {
    push(e, (Command){ .type = CMD_MIDI, .slot = slot, .m = { s, a, b } });
}
void ov_launch(OvEngine *e, int32_t slot, int64_t id, double every) {
    if (slot >= 0 && slot < OV_MAX_SLOTS) push(e, (Command){ .type = CMD_LAUNCH, .slot = slot, .a = id, .every = every });
}
OvLive ov_live(OvEngine *e, int32_t slot) {
    if (slot < 0 || slot >= OV_MAX_SLOTS) return (OvLive){ OV_ARRANGEMENT, OV_NOTHING, 0 };
    SlotState *s = &e->slots[slot];
    return (OvLive){ atomic_load(&s->shownNow), atomic_load(&s->shownNext), atomic_load(&s->shownBeat) };
}
int32_t ov_take_launched(OvEngine *e, OvLaunched *out, int32_t most) {
    uint32_t t = atomic_load_explicit(&e->launchedTail, memory_order_relaxed), h = atomic_load_explicit(&e->launchedHead, memory_order_acquire); int32_t n = 0;
    while (t != h && n < most) out[n++] = e->launched[t++ % RING];
    atomic_store_explicit(&e->launchedTail, t, memory_order_release); return n;
}
void ov_repeat_every(OvEngine *e, double quarters) { atomic_store(&e->repeatEvery, quarters); }
void ov_repeat(OvEngine *e, int32_t slot, uint8_t pitch, uint8_t velocity, int32_t down) {
    push(e, (Command){ .type = CMD_REPEAT, .slot = slot, .a = down, .m = { 0, pitch, velocity } });
}
int32_t ov_take_repeated(OvEngine *e, OvRepeated *out, int32_t most) {
    uint32_t t = atomic_load_explicit(&e->repeatedTail, memory_order_relaxed), h = atomic_load_explicit(&e->repeatedHead, memory_order_acquire); int32_t n = 0;
    while (t != h && n < most) out[n++] = e->repeated[t++ % RING];
    atomic_store_explicit(&e->repeatedTail, t, memory_order_release); return n;
}
OvClock ov_clock(OvEngine *e) {
    OvClock c; uint32_t a, b;
    do {
        a = atomic_load_explicit(&e->clockSequence, memory_order_acquire);
        c = e->clock;
        atomic_thread_fence(memory_order_acquire);
        b = atomic_load_explicit(&e->clockSequence, memory_order_relaxed);
    } while (a != b || (a & 1));
    return c;
}
static float take(_Atomic uint32_t *v) { union { uint32_t i; float f; } u; u.i = atomic_exchange(v, 0); return u.f; }
static void raise_peak(_Atomic uint32_t *v, float x) {
    union { uint32_t i; float f; } u; u.i = atomic_load_explicit(v, memory_order_relaxed);
    if (x > u.f) { u.f = x; atomic_store_explicit(v, u.i, memory_order_relaxed); }
}
float ov_take_peak(OvEngine *e, int32_t slot, int32_t ch) {
    return slot >= 0 && slot < OV_MAX_SLOTS ? take(&e->peaks[slot][ch & 1]) : 0;
}
float ov_take_load(OvEngine *e) { return take(&e->load); }

void ov_monitor_configure(OvEngine *e, double rate) { atomic_store(&e->monitorRatio, rate / OV_SAMPLE_RATE); }
void ov_monitor_write(OvEngine *e, const float *l, const float *r, int32_t n) {
    uint64_t w = atomic_load_explicit(&e->monitorWrite, memory_order_relaxed);
    for (int i = 0; i < n; i++) {
        e->monitor[0][(w + i) % MONITOR] = l[i];
        e->monitor[1][(w + i) % MONITOR] = r[i];
    }
    atomic_store_explicit(&e->monitorWrite, w + n, memory_order_release);
}
void ov_prefetch(const OvSource *s, int64_t from, int64_t frames) {
    if (from < 0) { frames += from; from = 0; }
    if (from + frames > s->frames) frames = s->frames - from;
    if (frames <= 0) return;
    size_t size = s->channels * (s->f32 ? 4 : 2);
    const volatile char *p = s->f32 ? (const char *)s->f32 : (const char *)s->i16;
    volatile char sink;
    for (int64_t b = from * size; b < (from + frames) * (int64_t)size; b += 4096) sink = p[b];
    (void)sink;
}

// MARK: audio thread side

static void adopt(OvEngine *e) {
    if (!atomic_load_explicit(&e->pending, memory_order_relaxed)) return;
    uint32_t h = atomic_load_explicit(&e->retiredHead, memory_order_relaxed);
    if (h - atomic_load_explicit(&e->retiredTail, memory_order_acquire) >= RETIRED) return; // collected late: keep playing the old one
    const OvSnapshot *s = atomic_exchange(&e->pending, NULL);
    if (!s) return;
    if (e->current) {
        e->retired[h % RETIRED] = e->current->owner;
        atomic_store_explicit(&e->retiredHead, h + 1, memory_order_release);
    }
    e->current = s;
}

// MARK: plug-in delay

OvDelay *ov_delay_create(void) { return calloc(1, sizeof(OvDelay)); }
void ov_delay_destroy(OvDelay *d) { free(d); }
static void hold(OvDelay *d, int32_t wait, float *l, float *r, int n) {
    if (!d) return;
    if (wait < 0) wait = 0;
    if (wait > OV_MAX_DELAY) wait = OV_MAX_DELAY;
    int32_t was = d->wait < 0 ? wait : d->wait; float *io[2] = { l, r };
    for (int c = 0; c < 2; c++) for (int k = 0; k < n; k++) d->b[c][(d->w + k) & (LINE - 1)] = io[c][k];
    for (int c = 0; c < 2; c++) for (int k = 0; k < n; k++) {
        float x = d->b[c][(d->w + k - wait) & (LINE - 1)];
        if (was != wait) { float y = d->b[c][(d->w + k - was) & (LINE - 1)], f = (float)(k + 1) / n; x = y + (x - y) * f; }
        io[c][k] = x;
    }
    d->w += n; d->wait = wait;
}
static void empty(OvDelay *d) { if (d) { memset(d, 0, sizeof *d); d->wait = -1; } }
static void jumped(OvEngine *e) { e->jumps[e->jumpCount++ % JUMPS] = (Jump){ e->time, e->position, e->gate, e->playing }; }
/// The timeline position whose sound arrives at engine time `t`.
static int64_t position_at(const OvEngine *e, int64_t t) {
    if (!e->jumpCount) return e->position + (e->playing ? t - e->time : 0);
    uint32_t oldest = e->jumpCount > JUMPS ? e->jumpCount - JUMPS : 0, i = e->jumpCount - 1;
    while (i > oldest && e->jumps[i % JUMPS].time >= t) i--;
    const Jump *j = &e->jumps[i % JUMPS];
    return j->position + (j->playing && t > j->time ? t - j->time : 0);
}

static void repeat(OvEngine *e, const Command *c) {
    Repeat *r = NULL, *old = NULL; int held = 0;
    for (int i = 0; i < REPEATS; i++) {
        Repeat *k = &e->repeats[i];
        if (k->used && k->slot == c->slot && k->pitch == c->m[1]) r = k;
        else if (!k->down && !k->due && !k->sounding && (!old || (old->used && !k->used))) old = k;
        held |= k->down;
    }
    if (!c->a) { if (r) { r->down = 0; if (r->sounding) r->off = e->time; } return; }
    if (!r) { if (!old) return; r = old; *r = (Repeat){ .slot = c->slot, .pitch = c->m[1], .used = 1, .last = INT64_MIN / 2 }; }
    if (!held) e->repeatOrigin = e->time;
    r->velocity = c->m[2]; r->down = r->due = r->fresh = 1;
}
static void begin(OvEngine *e, int64_t position, int64_t countIn) {
    e->position = position - countIn; e->gate = position; e->elapsed = -countIn;
    e->startFade = 1; e->releaseAll = 1; e->clickLevel = 0;
}
static void commands(OvEngine *e) {
    uint32_t t = atomic_load_explicit(&e->tail, memory_order_relaxed);
    uint32_t h = atomic_load_explicit(&e->head, memory_order_acquire);
    e->liveCount = 0;
    for (; t != h; t++) {
        Command c = e->ring[t % RING];
        switch (c.type) {
            case CMD_PLAY:
                // Clips of the grid start over with the song, and carry on when it was playing already.
                for (int i = 0; i < OV_MAX_SLOTS; i++) { SlotState *s = &e->slots[i]; if (!e->playing) { s->live.start = e->beats; s->live.frames = 0; s->fade = 0; if (s->queued) s->atOnce = 1; } }
                if (e->playing) e->cycled = 1;
                begin(e, c.a, c.b); e->playing = 1; e->stopping = 0; e->announce = 1; jumped(e); break;
            case CMD_STOP: if (e->playing) e->stopping = 1; break;
            case CMD_SEEK: if (e->playing) e->cycled = 1; begin(e, c.a, 0); jumped(e); break;
            case CMD_PANIC: e->releaseAll = 2; for (int i = 0; i < REPEATS; i++) e->repeats[i].down = e->repeats[i].due = 0; break;
            case CMD_REPEAT: repeat(e, &c); break;
            case CMD_LAUNCH: { SlotState *s = &e->slots[c.slot]; s->next = c.a; s->every = c.every; s->queued = 1; s->atOnce = 0; break; }
            case CMD_MIDI: e->live[e->liveCount++] = c; break;
        }
    }
    atomic_store_explicit(&e->tail, t, memory_order_release);
}

static float curve(const OvCurve *c, float fallback, int64_t p) {
    if (c->count == 0) return fallback;
    if (p <= c->points[0].position) return c->points[0].value;
    int lo = 0, hi = c->count - 1;
    if (p >= c->points[hi].position) return c->points[hi].value;
    while (hi - lo > 1) { int m = (lo + hi) / 2; if (c->points[m].position <= p) lo = m; else hi = m; }
    const OvPoint *a = &c->points[lo], *b = &c->points[hi];
    float t = (float)((double)(p - a->position) / (double)(b->position - a->position));
    return a->value + (b->value - a->value) * t;
}

typedef struct { OvEvent e[EVENTS]; int count; } EventList;
static void emit(EventList *l, int offset, uint8_t s, uint8_t a, uint8_t b) {
    if (l->count >= EVENTS) return;
    int i = l->count++;
    while (i > 0 && l->e[i - 1].offset > offset) { l->e[i] = l->e[i - 1]; i--; }
    l->e[i] = (OvEvent){ offset, s, a, b };
}

static const OvLaunch *launch_of(const OvTrack *t, int64_t id) {
    if (id > 0) for (int i = 0; i < t->launchCount; i++) if (t->launches[i].id == id) return &t->launches[i];
    return NULL;
}
/// One pass, or part of one, inside a block: samples `from` up to `to`.
typedef struct { int from, to; double start; int64_t frames; } Pass;
/// The next pass of a clip in this block. Begin with `to` at 0. Returns 0 when there are no more.
static int pass(const OvEngine *e, const OvLaunch *c, const Live *v, double quarter, int n, Pass *p) {
    if (p->to >= n || c->length <= 0) return 0;
    if (p->to == 0) { p->from = 0; p->start = v->start; p->frames = v->frames; }
    else { if (c->once) return 0; p->from = p->to; p->start += c->length; p->frames = 0; }
    // A clip made shorter while it plays goes on from the place it would be at.
    double behind = e->beats - (p->start + c->length); if (behind > 1e-6 && !c->once) p->start += ceil(behind / c->length - 1e-6) * c->length;
    double end = floor((p->start + c->length - e->beats) * quarter + NEAR);
    p->to = end >= n ? n : end > p->from ? (int)end : p->from + 1;
    return 1;
}
/// Moves on to where the next block begins.
static void advance(const OvEngine *e, const OvLaunch *c, Live *v, double quarter, int n) {
    if (!c) return;
    Pass p = { 0 }; int64_t frames = v->frames; double start = v->start;
    while (pass(e, c, v, quarter, n, &p)) { start = p.start; frames = p.frames + p.to - p.from; }
    if (!c->once && floor((start + c->length - e->beats) * quarter + NEAR) <= n) { start += c->length; frames = 0; }
    v->start = start; v->frames = frames;
}
static int free_note(SlotState *st, EventList *out, int offset, uint8_t pitch) {
    int empty = -1;
    for (int i = 0; i < ACTIVE; i++) {
        ActiveNote *a = &st->active[i];
        if (a->on && a->pitch == pitch) { emit(out, offset, 0x80, pitch, 0); a->on = 0; }
        if (!a->on && empty < 0) empty = i;
    }
    return out->count > EVENTS - ACTIVE ? -1 : empty;
}
/// The same for a clip of the grid. Its notes end by the engine's time, not by the place in the song.
static void gather_live(OvEngine *e, const OvTrack *t, EventList *out, int n, int content, double quarter) {
    SlotState *st = &e->slots[t->slot]; out->count = 0;
    int all = (e->releaseAll && !e->cycled) || e->releaseAll == 2 || st->let_go;
    for (int i = 0; i < ACTIVE; i++) {
        ActiveNote *a = &st->active[i]; if (!a->on || !(all || a->end < e->time + n)) continue;
        emit(out, !all && a->end > e->time ? (int)(a->end - e->time) : 0, 0x80, a->pitch, 0); a->on = 0;
    }
    const OvLaunch *c = content ? launch_of(t, st->live.id) : NULL; if (!c) return;
    Pass p = { 0 };
    while (pass(e, c, &st->live, quarter, n, &p)) {
        double from = e->beats + (p.from - 1) / quarter - p.start; int lo = 0, hi = c->noteCount;
        while (lo < hi) { int m = (lo + hi) / 2; if (c->notes[m].start < from) lo = m + 1; else hi = m; }
        for (; lo < c->noteCount; lo++) {
            const OvBeatNote *k = &c->notes[lo]; double x = floor((p.start + k->start - e->beats) * quarter + NEAR);
            if (x >= p.to) break;
            if (x < p.from) continue;
            int at = (int)x, slot = free_note(st, out, at, k->pitch); if (slot < 0) continue;
            double beats = fmin(k->length, c->length - k->start); int64_t end = e->time + at + (int64_t)fmax(beats * quarter, 1);
            emit(out, at, 0x90, k->pitch, k->velocity);
            if (end < e->time + n) emit(out, (int)(end - e->time), 0x80, k->pitch, 0); else st->active[slot] = (ActiveNote){ end, k->pitch, 1 };
        }
    }
}

/// Events the project's clips make in this block.
static void gather(OvEngine *e, const OvTrack *t, EventList *out, int n, int content) {
    SlotState *st = &e->slots[t->slot];
    out->count = 0;
    if (e->releaseAll || st->let_go) {
        for (int i = 0; i < ACTIVE; i++) if (st->active[i].on) { emit(out, 0, 0x80, st->active[i].pitch, 0); st->active[i].on = 0; }
    }
    if (!e->playing) return;
    int64_t p = e->position;
    for (int i = 0; i < ACTIVE; i++) {
        ActiveNote *a = &st->active[i];
        if (a->on && a->end < p + n) {
            emit(out, (int)(a->end > p ? a->end - p : 0), 0x80, a->pitch, 0); a->on = 0;
        }
    }
    if (!content) return;
    int lo = 0, hi = t->noteCount;
    while (lo < hi) { int m = (lo + hi) / 2; if (t->notes[m].start < p) lo = m + 1; else hi = m; }
    for (; lo < t->noteCount && t->notes[lo].start < p + n; lo++) {
        const OvNote *k = &t->notes[lo];
        int offset = (int)(k->start - p), freeSlot = free_note(st, out, offset, k->pitch);
        if (freeSlot < 0) continue;
        int64_t end = k->start + (k->length > 0 ? k->length : 1);
        emit(out, offset, 0x90, k->pitch, k->velocity);
        if (end < p + n) emit(out, (int)(end - p), 0x80, k->pitch, 0);
        else st->active[freeSlot] = (ActiveNote){ end, k->pitch, 1 };
    }
}

static const OvTempo *tempo_at(const OvSnapshot *s, int64_t p) {
    int lo = 0, hi = s->tempoCount - 1;       // a gradual change can make hundreds
    while (lo < hi) { int m = (lo + hi + 1) / 2; if (s->tempos[m].from > p) hi = m - 1; else lo = m; }
    return &s->tempos[lo];
}

/// How many samples ago the last line of the repeat grid was heard at engine time `t`; under 1 means now. Sets the distance between lines.
static double since_line(const OvEngine *e, int64_t t, double every, double *step, int *playing) {
    uint32_t oldest = e->jumpCount > JUMPS ? e->jumpCount - JUMPS : 0, i = e->jumpCount;
    while (i > oldest && e->jumps[(i - 1) % JUMPS].time > t) i--;
    const Jump *j = i > oldest ? &e->jumps[(i - 1) % JUMPS] : NULL;
    *playing = j && j->playing;
    int64_t p = *playing ? j->position + t - j->time : e->position;
    const OvTempo *m = tempo_at(e->current, *playing && p < j->gate ? j->gate : p);
    *step = every * m->quarter;
    // Clip notes start on the nearest whole sample, so a line belongs to the sample within half of it.
    double x = (*playing ? (double)p - m->anchor : (double)(t - e->repeatOrigin)) + 0.5;
    return x - floor(x / *step) * *step;
}
static void repeats(OvEngine *e, const OvTrack *t, EventList *out, int n) {
    double every = atomic_load_explicit(&e->repeatEvery, memory_order_relaxed);
    for (int k = 0; k < REPEATS; k++) {
        Repeat *r = &e->repeats[k];
        if (r->slot != t->slot || !(r->down || r->due || r->sounding)) continue;
        if (every <= 0) r->down = r->due = 0;
        for (int i = 0; i < n; i++) {
            int64_t now = e->time + i;
            if (r->sounding && now >= r->off) { emit(out, i, 0x80, r->pitch, 0); r->sounding = 0; }
            if (!r->down && !r->due) continue;
            double step; int playing; double ago = since_line(e, now - t->wait, every, &step, &playing);
            // A pad hit just after a line was meant for it: play at once. The time since its last hit keeps that from doubling.
            int hit = ago < 1 || (r->fresh && ago < fmin(step * 0.25, 2880)); r->fresh = 0;
            if (!hit || now - r->last < step * 0.3) continue;
            if (r->sounding) emit(out, i, 0x80, r->pitch, 0);
            emit(out, i, 0x90, r->pitch, r->velocity);
            r->last = now; r->due = 0; r->sounding = 1; r->off = now + (int64_t)(step * 0.75);
            int64_t at = e->elapsed + (now - e->time) - t->wait - (int64_t)ago;
            uint32_t h = atomic_load_explicit(&e->repeatedHead, memory_order_relaxed);
            if (playing && at >= 0 && h - atomic_load_explicit(&e->repeatedTail, memory_order_acquire) < RING) {
                e->repeated[h % RING] = (OvRepeated){ at, (int64_t)(step * 0.75), t->slot, r->pitch, r->velocity };
                atomic_store_explicit(&e->repeatedHead, h + 1, memory_order_release);
            }
        }
    }
}

/// What the instrument hears now: live playing at once, clips after their wait.
static void listen(OvEngine *e, const OvTrack *t, EventList *out, int n, int content, double quarter) {
    SlotState *st = &e->slots[t->slot];
    EventList made; if (st->live.id != OV_ARRANGEMENT) gather_live(e, t, &made, n, content, quarter); else gather(e, t, &made, n, content);
    st->let_go = 0;
    out->count = 0;
    if (e->releaseAll == 2) {       // panic: nothing on its way may still arrive
        while (st->out != st->in) { WaitingEvent *w = &st->waiting[st->out++ % WAITING]; if ((w->m[0] & 0xF0) == 0x80) emit(out, 0, w->m[0], w->m[1], w->m[2]); }
        emit(out, 0, 0xB0, 123, 0);
    }
    for (int i = 0; i < made.count; i++) {
        int on = (made.e[i].status & 0xF0) == 0x90; uint32_t used = st->in - st->out;
        if (used >= WAITING || (on && used > WAITING / 2)) continue;       // full: leave out notes, never their ends
        // A shorter wait never lets a note's end overtake its start.
        int64_t due = e->time + made.e[i].offset + t->wait; if (due < st->lastDue) due = st->lastDue;
        st->lastDue = due; st->waiting[st->in++ % WAITING] = (WaitingEvent){ due, { made.e[i].status, made.e[i].data1, made.e[i].data2 } };
    }
    for (int i = 0; i < e->liveCount; i++) {
        Command *c = &e->live[i];
        if (c->slot < 0 || c->slot == t->slot) emit(out, 0, c->m[0], c->m[1], c->m[2]);
    }
    repeats(e, t, out, n);
    while (st->out != st->in && out->count < EVENTS) {
        WaitingEvent *w = &st->waiting[st->out % WAITING]; if (w->due >= e->time + n) break;
        emit(out, w->due > e->time ? (int)(w->due - e->time) : 0, w->m[0], w->m[1], w->m[2]); st->out++;
    }
}

static inline float source_at(const OvSource *s, int64_t frame, int ch) {
    int64_t i = frame * s->channels + (ch < s->channels ? ch : 0);
    return s->f32 ? s->f32[i] : s->i16[i] * (1.0f / 32768.0f);
}

/// Adds samples `first` up to `n` of recordings, of which `p` is the place at sample 0. `last` counts down to silence, or is under 0.
static void regions(const OvEngine *e, const OvRegion *all, int count, int64_t p, int first, float *l, float *r, int n, int startFade, int last) {
    for (int i = 0; i < count; i++) {
        const OvRegion *g = &all[i];
        if (g->start >= p + n || g->start + g->length <= p) continue;
        int from = g->start > p + first ? (int)(g->start - p) : first;
        int to = g->start + g->length < p + n ? (int)(g->start + g->length - p) : n;
        int fade = startFade && g->start < p;
        for (int k = from; k < to; k++) {
            int64_t at = p + k - g->start, frame = g->offset + at;
            if (frame < 0) continue;
            if (frame >= g->source.frames) break;
            float gain = g->gain;
            int64_t in = g->into + at, left = g->whole - in;
            if (in < g->fadeIn) gain *= (float)in / g->fadeIn;
            if (left < g->fadeOut) gain *= left > 0 ? (float)left / g->fadeOut : 0;
            if (at < g->seamIn) gain *= (float)at / g->seamIn;
            if (g->length - at < g->seamOut) gain *= (float)(g->length - at) / g->seamOut;
            if (fade) gain *= (float)k / n;
            if (e->stopping) gain *= 1.0f - (float)k / n;
            if (last >= 0) { if (k >= last) break; gain *= (float)(last - k) / FADE; }
            l[k] += source_at(&g->source, frame, 0) * gain;
            r[k] += source_at(&g->source, frame, 1) * gain;
        }
    }
}

static void live_regions(const OvEngine *e, const OvTrack *t, const Live *v, float *l, float *r, int n, double quarter, int last) {
    const OvLaunch *c = launch_of(t, v->id); if (!c || !c->regionCount) return;
    Pass p = { 0 };
    while (pass(e, c, v, quarter, n, &p)) regions(e, c->regions, c->regionCount, p.frames - p.from, p.from, l, r, p.to, 0, last);
}
/// What a track's recordings play in this block, from the grid or the arrangement, with what they replaced fading out.
static void recordings(const OvEngine *e, const OvTrack *t, const SlotState *st, float *l, float *r, int n, double quarter) {
    if (st->live.id == OV_ARRANGEMENT) regions(e, t->regions, t->regionCount, e->position, 0, l, r, n, e->startFade || st->fade == FADE, -1);
    else live_regions(e, t, &st->live, l, r, n, quarter, -1);
    if (st->fade <= 0) return;
    if (st->was.id == OV_ARRANGEMENT) regions(e, t->regions, t->regionCount, e->position, 0, l, r, n, 0, st->fade);
    else live_regions(e, t, &st->was, l, r, n, quarter, st->fade);
}

// MARK: the clip grid

/// Samples until the next line where a waiting clip may start; 0 is now. It may name an earlier place when the tempo changes first: ask again there.
static int64_t until_line(const OvEngine *e, double every) {
    if (every == 0) return 0;
    const OvSnapshot *s = e->current; const OvTempo *t = tempo_at(s, e->position);
    double step = every > 0 ? every : -every * t->beatsPerBar * 4.0 / t->beatUnit, base = every > 0 ? t->quarters : 0;
    double at = base + (e->position - t->anchor) / t->quarter, next = ceil(at / step - 1.5 / t->quarter / step) * step;
    int64_t wait = (int64_t)floor((next - at) * t->quarter + NEAR); if (wait < 0) wait = 0;
    if (t < s->tempos + s->tempoCount - 1 && t[1].from > e->position && e->position + wait > t[1].from) wait = t[1].from - e->position;
    return wait;
}
static void announce(OvEngine *e, int slot) {
    SlotState *s = &e->slots[slot]; uint32_t h = atomic_load_explicit(&e->launchedHead, memory_order_relaxed);
    if (h - atomic_load_explicit(&e->launchedTail, memory_order_acquire) >= RING) return;
    e->launched[h % RING] = (OvLaunched){ e->elapsed, s->live.id, s->live.id > 0 ? e->beats - s->live.start : 0, slot };
    atomic_store_explicit(&e->launchedHead, h + 1, memory_order_release);
}
/// Starts what is due, and shortens the block to the next line anything waits for.
static int launch(OvEngine *e, int n) {
    const OvSnapshot *s = e->current;
    if (!s || !e->playing || e->position < e->gate) return n;
    double quarter = tempo_at(s, e->position)->quarter;
    for (int i = 0; i < s->trackCount; i++) {
        SlotState *st = &e->slots[s->tracks[i].slot]; const OvLaunch *now = launch_of(&s->tracks[i], st->live.id);
        // Over, or no longer there: silence, not the arrangement.
        int over = st->live.id > 0 && (!now || (now->once && (st->live.start + now->length - e->beats) * quarter < 0.5));
        int64_t wait = st->queued ? st->atOnce ? 0 : until_line(e, st->every) : INT64_MAX;
        if (wait > 0 && wait < n) n = (int)wait;
        if (wait > 0 && over) { st->live.id = OV_SILENCE; announce(e, s->tracks[i].slot); continue; }
        if (wait > 0) { if (e->announce && st->live.id != OV_ARRANGEMENT) announce(e, s->tracks[i].slot); continue; }
        st->was = st->live; st->fade = FADE; st->queued = st->atOnce = 0; st->let_go = 1;
        st->live = (Live){ st->next, e->beats, 0 }; st->next = OV_NOTHING; announce(e, s->tracks[i].slot);
    }
    e->announce = 0;
    return n;
}
/// After a block that played: every clip of the grid moves on.
static void move_on(OvEngine *e, int n) {
    const OvSnapshot *s = e->current; double quarter = tempo_at(s, e->position)->quarter;
    for (int i = 0; i < s->trackCount; i++) {
        SlotState *st = &e->slots[s->tracks[i].slot];
        advance(e, launch_of(&s->tracks[i], st->live.id), &st->live, quarter, n);
        if (st->fade > 0) { advance(e, launch_of(&s->tracks[i], st->was.id), &st->was, quarter, n); st->fade -= n; }
    }
    e->beats += n / quarter;
}
static void show_live(OvEngine *e) {
    for (int i = 0; i < OV_MAX_SLOTS; i++) {
        SlotState *s = &e->slots[i];
        atomic_store_explicit(&s->shownNow, s->live.id, memory_order_relaxed); atomic_store_explicit(&s->shownNext, s->queued ? s->next : OV_NOTHING, memory_order_relaxed);
        atomic_store_explicit(&s->shownBeat, s->live.id > 0 && e->playing ? fmax(e->beats - s->live.start, 0) : 0, memory_order_relaxed);
    }
}

static void read_monitor(OvEngine *e, int n) {
    uint64_t w = atomic_load_explicit(&e->monitorWrite, memory_order_acquire);
    double ratio = atomic_load_explicit(&e->monitorRatio, memory_order_relaxed);
    double fill = (double)w - e->monitorRead;
    // Hold a small cushion: devices deliver input in bursts of up to 512 frames.
    if (fill > 4096 || fill < 0) { e->monitorRead = w > 768 ? (double)(w - 768) : 0; fill = (double)w - e->monitorRead; }
    if (fill < n * ratio + 2) { memset(e->monitorBlock, 0, sizeof e->monitorBlock); return; }
    for (int i = 0; i < n; i++) {
        uint64_t a = (uint64_t)e->monitorRead; float f = (float)(e->monitorRead - a);
        for (int c = 0; c < 2; c++)
            e->monitorBlock[c][i] = e->monitor[c][a % MONITOR] * (1 - f) + e->monitor[c][(a + 1) % MONITOR] * f;
        e->monitorRead += ratio;
    }
}

/// What a plug-in is told: the place in the song of the sound it is about to get.
static OvPlace place_at(const OvEngine *e, const OvSnapshot *s, int64_t time, int n) {
    uint32_t oldest = e->jumpCount > JUMPS ? e->jumpCount - JUMPS : 0, i = e->jumpCount;
    while (i > oldest && e->jumps[(i - 1) % JUMPS].time > time) i--;
    // When the song starts partway through this block, count back from there so that its beats still line up.
    if (i < e->jumpCount && e->jumps[i % JUMPS].playing && e->jumps[i % JUMPS].time < time + n && !(i > oldest && e->jumps[(i - 1) % JUMPS].playing)) i++;
    int known = i > oldest; Jump j = e->jumpCount ? e->jumps[(known ? i - 1 : oldest) % JUMPS] : (Jump){ time, e->position, e->gate, 0 };
    OvPlace p = { .playing = known && j.playing, .cycling = s->cycleOn && s->cycleEnd > s->cycleStart, .cycleStart = s->cycleStartQuarter, .cycleEnd = s->cycleEndQuarter };
    p.position = j.position + (p.playing ? time - j.time : 0);
    const OvTempo *t = tempo_at(s, p.position < j.gate ? j.gate : p.position);
    // Samples are whole and beats are not: within half a sample of a beat means on it.
    double beats = (p.position - t->anchor) / t->beat, near = rint(beats);
    if (fabs(beats - near) * t->beat <= 0.5001) beats = near;
    double quarter = 4.0 / t->beatUnit;
    p.bpm = 60.0 * OV_SAMPLE_RATE / t->quarter; p.numerator = t->beatsPerBar; p.denominator = t->beatUnit;
    p.beat = t->quarters + beats * quarter; p.downbeat = t->quarters + floor(beats / t->beatsPerBar) * t->beatsPerBar * quarter;
    p.toNextBeat = (int32_t)lrint((ceil(p.beat) - p.beat) * t->quarter);
    return p;
}
static void run(OvEngine *e, const OvSnapshot *s, const OvSlot *slot, OvContext ctx, const EventList *events, float *L, float *R, int n) {
    OvPlace p;
    if (slot->node->type == OV_NODE_AUDIO_UNIT) { p = place_at(e, s, e->time - slot->lag, n); ctx.place = &p; }
    slot->node->process(slot->node, slot, &ctx, events ? events->e : NULL, events ? events->count : 0, L, R, n);
}

static void metronome(OvEngine *e, const OvSnapshot *s, float *l, float *r, int n) {
    int counting = e->position < e->gate;
    // A count-in runs at the tempo of the place it leads to.
    const OvTempo *last = s->tempos + s->tempoCount - 1, *t = tempo_at(s, counting ? e->gate : e->position);
    for (int i = 0; i < n; i++) {
        if (e->playing && (s->metronome || counting)) {
            int64_t p = e->position + i;
            while (!counting && t < last && t[1].from <= p) t++;
            int64_t b = (int64_t)floor(((double)p - t->anchor) / t->beat + 0.5), at = llround(t->anchor + b * t->beat);
            if (at == p || (p == t->from && at == p - 1)) {
                int64_t inBar = ((b % t->beatsPerBar) + t->beatsPerBar) % t->beatsPerBar;
                e->clickStep = (inBar == 0 ? 1760.0f : 1174.7f) / OV_SAMPLE_RATE;
                e->clickPhase = 0; e->clickLevel = inBar == 0 ? 1.0f : 0.7f;
            }
        }
        if (e->clickLevel > 0.0005f) {
            float x = sinf(6.2831853f * e->clickPhase) * e->clickLevel * s->metronomeLevel;
            e->clickPhase += e->clickStep; if (e->clickPhase >= 1) e->clickPhase -= 1;
            e->clickLevel *= 0.9975f;
            l[i] += x; r[i] += x;
        }
    }
}

// MARK: spatial

static void place(OvEngine *e, const OvSnapshot *s, const OvTrack *t, SlotState *st, float *L, float *R, int n) {
    hold(t->placeLine, t->placeWait, L, R, n);
    int64_t at = position_at(e, e->time + n - t->lag - t->placeWait);
    float p[3]; for (int k = 0; k < 3; k++) p[k] = curve(&t->placeCurves[k], t->place[k], at);
    int single = t->spread <= 0.001f, count = ov_spatial_channels(s->spatial);
    if (single) for (int k = 0; k < n; k++) L[k] = (L[k] + R[k]) * 0.70710678f;
    for (int h = 0; h < (single ? 1 : 2); h++) {
        const float *x = h ? R : L; float spot[12], ring[6];
        float where = p[0] + (single ? 0 : h ? t->spread : -t->spread);
        if (s->spatial == OV_SPATIAL_OBJECTS) { int c = OV_BED + t->object + h; if (c < OV_MAX_OUT) for (int k = 0; k < n; k++) e->wide[c][k] += x[k]; }
        else {
            ov_spatial_gains(s->spatial, where, p[1], p[2], spot);
            if (!st->spotted) memcpy(st->spot[h], spot, count * 4);
            for (int c = 0; c < count; c++) {
                float g = st->spot[h][c], d = (spot[c] - g) / n; if (g == 0 && spot[c] == 0) continue;
                for (int k = 0; k < n; k++) e->wide[c][k] += x[k] * (g + d * (k + 1));
                st->spot[h][c] = spot[c];
            }
        }
        ov_spatial_gains(OV_SPATIAL_5_1, where, p[1], p[2], ring);
        if (!st->spotted) memcpy(st->ring[h], ring, sizeof ring);
        for (int c = 0; c < 6; c++) {
            float g = st->ring[h][c], d = (ring[c] - g) / n; if (g == 0 && ring[c] == 0) continue;
            for (int k = 0; k < n; k++) e->around[c][k] += x[k] * (g + d * (k + 1));
            st->ring[h][c] = ring[c];
        }
    }
    st->spotted = 1;
}
/// The bass channel holds nothing above 120 Hz: a fourth-order Butterworth filter.
static void rumble(OvEngine *e, const OvSnapshot *s, int n) {
    static const double Q[2] = { 0.54119610, 1.30656296 };
    hold(s->lowLine, s->directWait, e->low[0], e->low[1], n);
    double w = 2 * M_PI * 120 / OV_SAMPLE_RATE, c = cos(w);
    for (int k = 0; k < n; k++) e->low[0][k] = (e->low[0][k] + e->low[1][k]) * 0.70710678f;
    for (int q = 0; q < 2; q++) {
        double a = sin(w) / (2 * Q[q]), i = 1 / (1 + a), b1 = (1 - c) * i, b0 = b1 / 2, a1 = -2 * c * i, a2 = (1 - a) * i, *z = e->lowState[q];
        for (int k = 0; k < n; k++) { double x = e->low[0][k], y = b0 * x + z[0]; z[0] = b1 * x - a1 * y + z[1]; z[1] = b0 * x - a2 * y; e->low[0][k] = (float)y; }
    }
    for (int k = 0; k < n; k++) { e->wide[3][k] += e->low[0][k]; e->around[3][k] += e->low[0][k]; }
}

static void block(OvEngine *e, float *const *out, int channels, int from, int n) {
    const OvSnapshot *s = e->current;
    for (int c = 0; c < channels; c++) memset(out[c] + from, 0, n * 4);
    if (!s) return;
    int spatial = s->spatial, used = spatial == OV_SPATIAL_OBJECTS ? OV_MAX_OUT : ov_spatial_channels(spatial); float *outL = spatial ? e->wide[0] : out[0] + from, *outR = spatial ? e->wide[1] : out[1] + from;
    if (spatial) { memset(e->wide, 0, used * sizeof e->wide[0]); memset(e->around, 0, sizeof e->around); memset(e->low, 0, sizeof e->low); }
    memset(e->buses, 0, sizeof e->buses); memset(e->master, 0, sizeof e->master); memset(e->direct, 0, sizeof e->direct);
    int content = e->playing && e->position >= e->gate;
    OvContext ctx = { tempo_at(s, e->position < e->gate ? e->gate : e->position)->quarter, e->time, e->playing, e->position, NULL };
    read_monitor(e, n);
    int bus = 0, joined = 0;
    EventList events;

    for (int i = 0; i < s->trackCount; i++) {
        const OvTrack *t = &s->tracks[i];
        SlotState *st = &e->slots[t->slot];
        float L[OV_BLOCK] = { 0 }, R[OV_BLOCK] = { 0 };

        if (t->kind == OV_TRACK_INSTRUMENT) {
            listen(e, t, &events, n, content, ctx.samplesPerQuarter);
            if (t->instrument.node) run(e, s, &t->instrument, ctx, &events, L, R, n);
        } else if (t->kind == OV_TRACK_AUDIO) {
            if (content) recordings(e, t, st, L, R, n, ctx.samplesPerQuarter);
            hold(t->line, t->wait, L, R, n);
            if (t->monitor) for (int k = 0; k < n; k++) { L[k] += e->monitorBlock[0][k]; R[k] += e->monitorBlock[1][k]; }
        } else if (t->kind == OV_TRACK_BUS) {
            memcpy(L, e->buses[bus & 1][0], n * 4); memcpy(R, e->buses[bus & 1][1], n * 4); bus++;
        } else {
            if (!joined) hold(s->directLine, s->directWait, e->direct[0], e->direct[1], n);
            joined = 1;
            for (int k = 0; k < n; k++) { e->master[0][k] += e->direct[0][k]; e->master[1][k] += e->direct[1][k]; }
            memcpy(L, e->master[0], n * 4); memcpy(R, e->master[1], n * 4);
            if (spatial) rumble(e, s, n);
        }

        // The master's effects are made for two channels, so a spatial mix goes without them.
        if (!spatial || t->kind != OV_TRACK_MASTER) for (int f = 0; f < t->fxCount; f++)
            if (t->fx[f].node && !t->fx[f].bypass)
                run(e, s, &t->fx[f], ctx, NULL, L, R, n);

        if (t->kind == OV_TRACK_BUS) hold(t->line, t->wait, L, R, n);
        // Gains are evaluated at the end of the block and ramped across it.
        int64_t at = position_at(e, e->time + n - t->lag);
        float g = t->audible ? ov_fader_gain(curve(&t->volumeCurve, t->volume, at)) : 0;
        float pan = ov_clamp(curve(&t->panCurve, t->pan, at), -1, 1);
        float angle = (pan + 1) * 0.78539816f;
        // Equal power, unity in the centre.
        int room = spatial && t->placed && t->kind != OV_TRACK_MASTER, even = room || t->kind == OV_TRACK_MASTER;
        float gl = even ? g : g * cosf(angle) * 1.41421356f;
        float gr = even ? g : g * sinf(angle) * 1.41421356f;
        float gs[2] = { 0, 0 };
        if (t->kind <= OV_TRACK_AUDIO) for (int k = 0; k < 2; k++) gs[k] = send_gain(curve(&t->sendCurves[k], t->sends[k], at));
        if (!st->primed) { st->left = gl; st->right = gr; st->sends[0] = gs[0]; st->sends[1] = gs[1]; st->primed = 1; }
        float dl = (gl - st->left) / n, dr = (gr - st->right) / n;
        float peakL = 0, peakR = 0;
        float *toL = t->kind == OV_TRACK_MASTER ? outL : t->kind == OV_TRACK_BUS ? e->master[0] : e->direct[0];
        float *toR = t->kind == OV_TRACK_MASTER ? outR : t->kind == OV_TRACK_BUS ? e->master[1] : e->direct[1];
        // Placed sounds are in the output already and go through the same fader as the rest.
        if (spatial && t->kind == OV_TRACK_MASTER) for (int k = 0; k < n; k++) {
            float x = st->left + dl * (k + 1);
            for (int c = 0; c < used; c++) e->wide[c][k] *= x;
            for (int c = 0; c < 6; c++) e->around[c][k] *= x;
        }
        for (int k = 0; k < n; k++) {
            float a = L[k] * (st->left + dl * (k + 1)), b = R[k] * (st->right + dr * (k + 1));
            if (!isfinite(a) || !isfinite(b)) a = b = 0;
            L[k] = a; R[k] = b; if (!room) { toL[k] += a; toR[k] += b; }
            float x = fabsf(a), y = fabsf(b);
            if (x > peakL) peakL = x;
            if (y > peakR) peakR = y;
        }
        if (spatial && t->kind == OV_TRACK_MASTER) for (int c = 0; c < 6; c++) if (c != 3) for (int k = 0; k < n; k++) {
            float x = fabsf(e->around[c][k] += c == 0 ? L[k] : c == 1 ? R[k] : 0);
            if (c != 1 && c != 5 && x > peakL) peakL = x;
            if (c != 0 && c != 4 && x > peakR) peakR = x;
        }
        st->left = gl; st->right = gr;
        for (int q = 0; q < 2; q++) {
            float d = (gs[q] - st->sends[q]) / n;
            if (gs[q] > 0 || st->sends[q] > 0)
                for (int k = 0; k < n; k++) {
                    float x = st->sends[q] + d * (k + 1);
                    e->buses[q][0][k] += L[k] * x; e->buses[q][1][k] += R[k] * x;
                }
            st->sends[q] = gs[q];
        }
        if (spatial && t->kind <= OV_TRACK_AUDIO) {
            float g2 = send_gain(t->low), d = (g2 - st->low) / n;
            if (g2 > 0 || st->low > 0) for (int k = 0; k < n; k++) { float x = st->low + d * (k + 1); e->low[0][k] += L[k] * x; e->low[1][k] += R[k] * x; }
            st->low = g2;
        }
        if (room) place(e, s, t, st, L, R, n); else st->spotted = 0;
        raise_peak(&e->peaks[t->slot][0], peakL); raise_peak(&e->peaks[t->slot][1], peakR);
    }
    if (e->playing) { if (spatial) ov_loudness_surround(&e->loudness, (const float *[]){ e->around[0], e->around[1], e->around[2], e->around[3], e->around[4], e->around[5] }, n); else ov_loudness_process(&e->loudness, outL, outR, n); } else if (e->loudness.n) ov_loudness_clear(&e->loudness);
    float clickL[OV_BLOCK] = { 0 }, clickR[OV_BLOCK] = { 0 };
    metronome(e, s, clickL, clickR, n); hold(s->clickLine, s->clickWait, clickL, clickR, n);
    for (int k = 0; k < n; k++) { outL[k] += clickL[k]; outR[k] += clickR[k]; }
    if (spatial) for (int c = 0; c < channels && c < used; c++) memcpy(out[c] + from, e->wide[c], n * 4);
    e->releaseAll = 0; e->cycled = 0; e->startFade = 0; e->liveCount = 0;
}

void ov_render(OvEngine *e, float *left, float *right, int32_t frames, uint64_t hostTime) { ov_render_many(e, (float *const[]){ left, right }, 2, frames, hostTime); }
int32_t ov_render_many(OvEngine *e, float *const *out, int32_t channels, int32_t frames, uint64_t hostTime) {
    fenv_t saved; fegetenv(&saved);
#ifdef __x86_64__
    fesetenv(FE_DFL_DISABLE_SSE_DENORMS_ENV);
#else
    fesetenv(FE_DFL_DISABLE_DENORMS_ENV);
#endif
    uint64_t began = mach_absolute_time();
    adopt(e);
    commands(e);

    uint32_t q = atomic_load_explicit(&e->clockSequence, memory_order_relaxed);
    atomic_store_explicit(&e->clockSequence, q + 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    e->clock = (OvClock){ e->position, e->elapsed, hostTime, e->playing && !e->stopping };
    atomic_store_explicit(&e->clockSequence, q + 2, memory_order_release);

    int done = 0;
    while (done < frames) {
        int n = frames - done; if (n > OV_BLOCK) n = OV_BLOCK;
        const OvSnapshot *s = e->current;
        int cycling = 0;
        if (e->playing && s) {
            if (e->position < e->gate) { if (e->gate - e->position < n) n = (int)(e->gate - e->position); }
            else if (s->cycleOn && s->cycleEnd - s->cycleStart >= OV_BLOCK && e->position < s->cycleEnd) {
                cycling = 1;
                if (s->cycleEnd - e->position < n) n = (int)(s->cycleEnd - e->position);
            }
        }
        n = launch(e, n);
        int moves = s && e->playing && e->position >= e->gate;
        block(e, out, channels, done, n);
        if (moves) move_on(e, n);
        done += n; e->time += n;
        if (e->playing) {
            e->position += n; e->elapsed += n;
            if (e->stopping) { e->playing = e->stopping = 0; e->releaseAll = 1; jumped(e); }
            else if (cycling && e->position == s->cycleEnd) {
                e->position = e->gate = s->cycleStart; e->startFade = 1; e->releaseAll = 1; e->cycled = 1; jumped(e);
            }
        }
    }
    show_live(e);
    static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb);
    double used = (double)(mach_absolute_time() - began) * tb.numer / tb.denom * 1e-9;
    raise_peak(&e->load, (float)(used * OV_SAMPLE_RATE / frames));
    fesetenv(&saved);
    return e->current ? e->current->spatial : OV_SPATIAL_OFF;
}

void ov_reset(OvEngine *e) {
    adopt(e); commands(e);
    e->playing = e->stopping = e->liveCount = 0; e->clickLevel = 0; ov_loudness_clear(&e->loudness);
    memset(e->repeats, 0, sizeof e->repeats);
    memset(e->slots, 0, sizeof e->slots); for (int i = 0; i < OV_MAX_SLOTS; i++) e->slots[i].next = OV_NOTHING;
    show_live(e); e->beats = 0; e->jumpCount = 0; jumped(e);
    memset(e->lowState, 0, sizeof e->lowState);
    if (e->current) { empty(e->current->directLine); empty(e->current->clickLine); empty(e->current->lowLine); }
    if (e->current) for (int i = 0; i < e->current->trackCount; i++) {
        const OvTrack *t = &e->current->tracks[i];
        empty(t->line); empty(t->placeLine);
        if (t->instrument.node) t->instrument.node->reset(t->instrument.node);
        for (int f = 0; f < t->fxCount; f++) if (t->fx[f].node) t->fx[f].node->reset(t->fx[f].node);
    }
}

OvNode *ov_node_create(OvNodeType type) {
    switch (type) {
        case OV_NODE_SYNTH: return ov_synth_create();
        case OV_NODE_DRUMS: return ov_drums_create();
        case OV_NODE_SAMPLER: return ov_sampler_create();
        case OV_NODE_AUDIO_UNIT: return NULL;
        default: return ov_effect_create(type);
    }
}
OvLoudness *ov_engine_loudness(OvEngine *e) { return &e->loudness; }
void ov_node_run(OvNode *node, const float *params, float *L, float *R, int32_t n) {
    OvSlot s = { .node = node }; memcpy(s.params, params, sizeof s.params); OvContext c = { .samplesPerQuarter = 24000 };
    node->process(node, &s, &c, NULL, 0, L, R, n);
}
void ov_node_destroy(OvNode *n) { if (n) n->destroy(n); }
