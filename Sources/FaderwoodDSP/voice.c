// Finds the notes in a recording of one voice, and moves them. Runs in the background, never on the audio thread.
#include "internal.h"

#define HOP OV_VOICE_HOP
#define LOW 12000                   // the coarse search runs at a quarter of the rate
#define LAG_MIN 11                  // about 1,090 Hz
#define LAG_MAX 190                 // about 63 Hz
#define WINDOW 300                  // 25 ms
#define PICKS 6

static inline float frame_at(const OvSource *s, int64_t i, int c) {
    if (i < 0 || i >= s->frames) return 0;
    int64_t k = i * s->channels + (c < s->channels ? c : 0);
    return s->f32 ? s->f32[k] : s->i16[k] * (1.0f / 32768);
}
static float *mono(const OvSource *s) {
    float *x = malloc((size_t)(s->frames + 1) * sizeof(float)); if (!x) return NULL;
    for (int64_t i = 0; i < s->frames; i++) x[i] = s->channels == 2 ? 0.5f * (frame_at(s, i, 0) + frame_at(s, i, 1)) : frame_at(s, i, 0);
    return x;
}
/// A quarter of the samples, without what is above 3 kHz. Sample k is centred on 4k.
static float *quarter(const float *x, int64_t n, int64_t *count) {
    enum { R = 32 }; float h[2 * R + 1], sum = 0;
    for (int i = -R; i <= R; i++) { double t = M_PI * i * 6000.0 / OV_SAMPLE_RATE; h[i + R] = (float)((i ? sin(t) / t : 1) * (0.5 + 0.5 * cos(M_PI * i / (R + 1)))); sum += h[i + R]; }
    *count = n / 4; float *y = malloc((size_t)(*count + 1) * sizeof(float)); if (!y) return NULL;
    for (int64_t k = 0; k < *count; k++) {
        float a = 0; int64_t c = k * 4;
        if (c >= R && c + R < n) for (int i = 0; i <= 2 * R; i++) a += h[i] * x[c - R + i];
        else for (int i = -R; i <= R; i++) if (c + i >= 0 && c + i < n) a += h[i + R] * x[c + i];
        y[k] = a / sum;
    }
    return y;
}
/// How different the sound is from itself `lag` later, over `w` samples around `c`.
static float differ(const float *x, int64_t n, int64_t c, int lag, int w) {
    int64_t a = c - (w + lag) / 2; if (a < 0 || a + w + lag > n) return -1;
    const float *p = x + a, *q = p + lag; float d = 0;
    for (int j = 0; j < w; j++) { float e = p[j] - q[j]; d += e * e; }
    return d;
}
static float dip(float a, float b, float c) { float k = a - 2 * b + c; return k > 1e-12f ? ov_clamp(0.5f * (a - c) / k, -0.5f, 0.5f) : 0; }

typedef struct { float lag, cost; } Pick;

int ov_voice_track(const OvSource *s, float *pitch, float *level, int32_t count) {
    int64_t n = s->frames, m = 0; float *x = mono(s), *y = x ? quarter(x, n, &m) : NULL;
    Pick *picks = calloc((size_t)count * PICKS + 1, sizeof(Pick)); uint8_t *from = calloc((size_t)count * (PICKS + 1) + 1, 1);
    if (!x || !y || !picks || !from) { free(x); free(y); free(picks); free(from); return 0; }
    float loudest = -120;
    for (int32_t i = 0; i < count; i++) {
        int64_t c = (int64_t)i * HOP; float e = 1e-12f; int got = 0;
        for (int64_t k = c - 480 < 0 ? 0 : c - 480; k < c + 480 && k < n; k++, got++) e += x[k] * x[k];
        level[i] = 10 * log10f(e / (got ? got : 1)); if (level[i] > loudest) loudest = level[i];
    }
    float quiet = fmaxf(loudest - 45, -65);
    // Every frame offers a few periods it could have.
    for (int32_t i = 0; i < count; i++) {
        Pick *p = picks + (size_t)i * PICKS; for (int k = 0; k < PICKS; k++) p[k].cost = 1e9f;
        if (level[i] < quiet) continue;
        float d[LAG_MAX + 2] = { 0 }, sum = 0; int fits = 1;
        for (int l = 1; l <= LAG_MAX + 1 && fits; l++) { float v = differ(y, m, (int64_t)i * HOP / 4, l, WINDOW); if (v < 0) { fits = 0; break; } sum += v; d[l] = sum > 1e-12f ? v * l / sum : 1; }
        if (!fits) continue;
        for (int l = LAG_MIN; l <= LAG_MAX; l++) {
            if (d[l] > d[l - 1] || d[l] >= d[l + 1] || d[l] > 0.5f) continue;
            float o = dip(d[l - 1], d[l], d[l + 1]), v = d[l] - 0.25f * (d[l - 1] - d[l + 1]) * o;
            Pick one = { l + o, fmaxf(v, 0) + 0.04f * log2f((l + o) / LAG_MIN) };           // twice the period fits as well; prefer the shorter
            for (int k = 0; k < PICKS; k++) if (one.cost < p[k].cost) { Pick t = p[k]; p[k] = one; one = t; }
        }
    }
    // The cheapest way through: voices glide, they don't jump about. State PICKS means no pitch.
    float best[PICKS + 1], next[PICKS + 1]; for (int k = 0; k <= PICKS; k++) best[k] = 0;
    for (int32_t i = 0; i < count; i++) {
        const Pick *p = picks + (size_t)i * PICKS, *was = i ? p - PICKS : NULL;
        for (int k = 0; k <= PICKS; k++) {
            float own = k == PICKS ? 0.38f : p[k].cost, low = 1e30f; int arg = PICKS;
            for (int j = 0; j <= PICKS; j++) {
                float move = !was || (j == PICKS && k == PICKS) ? 0 : j == PICKS || k == PICKS ? 0.35f : was[j].cost > 1e8f || p[k].cost > 1e8f ? 1e9f : fminf(fabsf(log2f(p[k].lag / was[j].lag)) * 3, 1.2f);
                if (best[j] + move < low) { low = best[j] + move; arg = j; }
            }
            next[k] = low + own; from[(size_t)i * (PICKS + 1) + k] = (uint8_t)arg;
        }
        float low = next[0]; for (int k = 1; k <= PICKS; k++) low = fminf(low, next[k]);
        for (int k = 0; k <= PICKS; k++) best[k] = next[k] - low;
    }
    int state = 0; for (int k = 1; k <= PICKS; k++) if (best[k] < best[state]) state = k;
    for (int32_t i = count - 1; i >= 0; i--) {
        pitch[i] = 0;
        if (state < PICKS) {
            // Measured again at the full rate, for a few hundredths of a semitone.
            float lag = picks[(size_t)i * PICKS + state].lag * 4; int l = (int)lrintf(lag), at = 0; float d[13], low = 1e30f; int ok = 1;
            for (int k = -6; k <= 6; k++) { float v = differ(x, n, (int64_t)i * HOP, l + k, 1200); if (v < 0) { ok = 0; break; } d[k + 6] = v; if (v < low) { low = v; at = k; } }
            if (ok && at > -6 && at < 6) lag = l + at + dip(d[at + 5], d[at + 6], d[at + 7]);
            pitch[i] = 69 + 12 * log2f(OV_SAMPLE_RATE / lag / 440);
        }
        state = from[(size_t)i * (PICKS + 1) + state];
    }
    free(x); free(y); free(picks); free(from); return 1;
}

static int order(const void *a, const void *b) { float x = *(const float *)a, y = *(const float *)b; return (x > y) - (x < y); }
static float middle(const float *pitch, int from, int to) {
    int skip = (to - from) / 8, n = 0; float *v = malloc((size_t)(to - from + 1) * sizeof(float)); if (!v) return 0;
    for (int i = from + skip; i < to - skip; i++) if (pitch[i] > 0) v[n++] = pitch[i];
    if (!n) for (int i = from; i < to; i++) if (pitch[i] > 0) v[n++] = pitch[i];
    qsort(v, (size_t)n, sizeof(float), order); float m = n ? 0.5f * (v[n / 2] + v[(n - 1) / 2]) : 0; free(v); return m;
}

int32_t ov_voice_notes(const float *pitch, const float *level, int32_t count, OvSungNote *out, int32_t most) {
    enum { STATES = 288, SHORT = 12 };          // quarter semitones from 24 to 96; the shortest note is 60 ms
    const float change = 13;                    // what a new note costs, in semitones × frames: more than vibrato ever saves
    int32_t made = 0; int32_t *cuts = malloc((size_t)(count + 2) * sizeof(int32_t)); uint16_t *back = malloc((size_t)(count + 1) * STATES * sizeof(uint16_t));
    if (!cuts || !back) { free(cuts); free(back); return 0; }
    for (int32_t a = 0; a < count;) {
        if (pitch[a] <= 0) { a++; continue; }
        // A run of voice. Gaps of up to 25 ms don't end it.
        int32_t b = a + 1, last = a; while (b < count && b - last <= 5) { if (pitch[b] > 0) last = b; b++; } b = last + 1;
        int32_t n = b - a, parts = 0;
        if (n >= SHORT) {
            float cost[STATES] = { 0 };
            for (int32_t i = 0; i < n; i++) {
                int low = 0; for (int k = 1; k < STATES; k++) if (cost[k] < cost[low]) low = k;
                float jump = cost[low] + (i ? change : 0), p = pitch[a + i], base = cost[low];
                for (int k = 0; k < STATES; k++) {
                    int stay = cost[k] <= jump; back[(size_t)i * STATES + k] = (uint16_t)(stay ? k : low);
                    cost[k] = (stay ? cost[k] : jump) - base + (p > 0 ? fminf(fabsf(p - (24 + k * 0.25f)), 2.5f) : 0);
                }
            }
            int k = 0; for (int j = 1; j < STATES; j++) if (cost[j] < cost[k]) k = j;
            cuts[parts++] = b;
            for (int32_t i = n - 1; i > 0; i--) { int j = back[(size_t)i * STATES + k]; if (j != k) cuts[parts++] = a + i; k = j; }
            cuts[parts++] = a;
            for (int i = 0; i < parts / 2; i++) { int32_t t = cuts[i]; cuts[i] = cuts[parts - 1 - i]; cuts[parts - 1 - i] = t; }
            // The same pitch sung again: the voice drops and comes back.
            for (int q = 0; q + 1 < parts; q++) {
                int32_t from = cuts[q], to = cuts[q + 1], at = -1; float deepest = 8;
                for (int32_t i = from + SHORT; i < to - SHORT; i++) {
                    float l = -200, r = -200; for (int32_t j = i - 40 > from ? i - 40 : from; j < i; j++) l = fmaxf(l, level[j]); for (int32_t j = i + 1; j < to && j < i + 40; j++) r = fmaxf(r, level[j]);
                    float d = fminf(l, r) - level[i]; if (d > deepest) { deepest = d; at = i; }
                }
                if (at >= 0) { memmove(cuts + q + 2, cuts + q + 1, (size_t)(parts - q - 1) * sizeof(int32_t)); cuts[q + 1] = at; parts++; q--; }
            }
            // Slides between notes belong to the neighbour they sound most like.
            for (int q = 0; q + 1 < parts && parts > 2;) {
                if (cuts[q + 1] - cuts[q] >= SHORT) { q++; continue; }
                float own = middle(pitch, cuts[q], cuts[q + 1]);
                float l = q > 0 ? fabsf(own - middle(pitch, cuts[q - 1], cuts[q])) : 1e9f, r = q + 2 < parts ? fabsf(own - middle(pitch, cuts[q + 1], cuts[q + 2])) : 1e9f;
                int gone = l <= r ? q : q + 1; memmove(cuts + gone, cuts + gone + 1, (size_t)(parts - gone - 1) * sizeof(int32_t)); parts--; if (q) q--;
            }
            for (int q = 0; q + 1 < parts && made < most; q++) {
                float p = middle(pitch, cuts[q], cuts[q + 1]);
                if (p > 0) out[made++] = (OvSungNote){ (int64_t)cuts[q] * HOP, (int64_t)cuts[q + 1] * HOP, p, 0, 0 };
            }
        }
        a = b;
    }
    free(cuts); free(back); return made;
}

float ov_voice_middle(const float *pitch, int32_t from, int32_t to) { return middle(pitch, from, to); }

void ov_voice_shifts(const float *pitch, int32_t count, const OvSungNote *notes, int32_t noteCount, float *shift) {
    float *raw = calloc((size_t)count + 1, sizeof(float)); memset(shift, 0, (size_t)count * sizeof(float)); if (!raw) return;
    for (int32_t k = 0; k < noteCount; k++) {
        const OvSungNote *t = notes + k; if (t->shift == 0 && t->steady == 0) continue;
        int32_t a = (int32_t)((t->start + HOP - 1) / HOP), b = (int32_t)((t->end + HOP - 1) / HOP); if (a < 0) a = 0; if (b > count) b = count;
        for (int32_t i = a; i < b; i++) if (pitch[i] > 0) raw[i] = t->shift + t->steady * ov_clamp(t->pitch - pitch[i], -6, 6);     // further off than that is a misreading, not wavering
    }
    // A voice takes a moment to get from one note to the next: 45 ms from start to finish.
    for (int32_t i = 0; i < count; i++) {
        if (pitch[i] <= 0) continue;
        float sum = raw[i] * 5, w = 5; int l = 1, r = 1;
        for (int k = 1; k < 5; k++) {
            if (l && i - k >= 0 && pitch[i - k] > 0) { sum += raw[i - k] * (5 - k); w += 5 - k; } else l = 0;
            if (r && i + k < count && pitch[i + k] > 0) { sum += raw[i + k] * (5 - k); w += 5 - k; } else r = 0;
        }
        shift[i] = sum / w;
    }
    free(raw);
}

/// Adds one vibration of the voice, centred on `a` in the recording, at `at`. Its sides fade over `left` and `right`.
static void grain(const OvSource *s, double a, double at, double left, double right, float gain, float *wet, int64_t from, int64_t frames, int channels) {
    enum { R = 12 }; double move = a - at; int64_t whole = (int64_t)floor(move + 1e-4); double part = move - whole; int plain = part < 2e-4; float h[2 * R];
    if (!plain) for (int i = 0; i < 2 * R; i++) { double t = i - R + 1 - part; h[i] = (float)(sin(M_PI * t) / (M_PI * t) * (0.5 + 0.5 * cos(M_PI * t / R))); }
    int64_t first = (int64_t)ceil(at - left), last = (int64_t)floor(at + right); if (first < from) first = from; if (last >= from + frames) last = from + frames - 1;
    for (int64_t i = first; i <= last; i++) {
        double d = i - at; float w = gain * (float)(0.5 + 0.5 * cos(M_PI * d / (d < 0 ? left : right)));
        for (int c = 0; c < channels; c++) {
            float v = 0; if (plain) v = frame_at(s, i + whole, c); else for (int k = 0; k < 2 * R; k++) v += h[k] * frame_at(s, i + whole + k - R + 1, c);
            wet[(i - from) * channels + c] += w * v;
        }
    }
}

int ov_voice_retune(const OvSource *s, const float *pitch, int32_t count, const OvSungNote *notes, int32_t noteCount, float *out) {
    int64_t n = s->frames; int ch = s->channels, ok = 0; float *x = mono(s), *shift = malloc(((size_t)count + 1) * sizeof(float)); double *marks = NULL; float *wet = NULL;
    if (!x || !shift) goto done;
    for (int64_t i = 0; i < n; i++) for (int c = 0; c < ch; c++) out[i * ch + c] = frame_at(s, i, c);
    ov_voice_shifts(pitch, count, notes, noteCount, shift);
    for (int32_t a = 0; a < count;) {
        if (pitch[a] <= 0) { a++; continue; }
        int32_t b = a, moved = 0; while (b < count && pitch[b] > 0) { if (fabsf(shift[b]) > 0.003f) moved = 1; b++; }
        if (!moved || b - a < 4) { a = b; continue; }
        #define PERIOD(t) (OV_SAMPLE_RATE / (440 * pow(2, (pitch[(int32_t)fmin(fmax(rint((t) / HOP), a), b - 1)] - 69) / 12)))
        int64_t lo = (int64_t)a * HOP, hi = (int64_t)(b - 1) * HOP;
        // One mark for each vibration, outwards from the loudest one.
        int64_t top = lo; float peak = 0; for (int64_t i = lo; i <= hi && i < n; i++) if (fabsf(x[i]) > peak) { peak = fabsf(x[i]); top = i; }
        size_t room = (size_t)((hi - lo) / 30 + 64), before = 0, after = 0; free(marks); marks = malloc(2 * room * sizeof(double)); if (!marks) goto done;
        for (int way = -1; way <= 1; way += 2) {
            double at = top; size_t *k = way < 0 ? &before : &after; double *list = way < 0 ? marks : marks + room;
            while (*k < room) {
                double T = PERIOD(at + way * 0.5 * PERIOD(at)); int64_t c = llrint(at); int half = (int)(T * 0.6), reach = (int)(T * 0.12) + 2, l0 = (int)lrint(T); float score[160], high = -9; int arg = 0; if (reach > 78) reach = 78;
                if (c - half - l0 - reach < 0 || c + half + l0 + reach >= n) break;
                float e = 1e-12f; for (int j = -half; j <= half; j++) e += x[c + j] * x[c + j];
                for (int d = -reach; d <= reach; d++) {
                    const float *p = x + c, *q = x + c + way * (l0 + d); float r = 0, f = 1e-12f; for (int j = -half; j <= half; j++) { r += p[j] * q[j]; f += q[j] * q[j]; }
                    float v = r / sqrtf(e * f) - 0.05f * (float)(d * d) / (float)(reach * reach); score[d + reach] = v; if (v > high) { high = v; arg = d + reach; }
                }
                double step = l0 + arg - reach; if (high < 0.3f) step = T; else if (arg > 0 && arg < 2 * reach) step += dip(-score[arg - 1], -score[arg], -score[arg + 1]);
                at += way * step; if (at < lo || at > hi) break; list[(*k)++] = at;
            }
        }
        size_t total = before + 1 + after; double *m = malloc((total + 1) * sizeof(double)); if (!m) goto done;
        for (size_t i = 0; i < before; i++) m[i] = marks[before - 1 - i]; m[before] = top; for (size_t i = 0; i < after; i++) m[before + 1 + i] = marks[room + i];
        if (total >= 4) {
            double end = m[total - 1], tail = PERIOD(end), lead = m[1] - m[0]; int64_t from = (int64_t)floor(m[0] - lead) - 2, frames = (int64_t)ceil(end + tail) + 2 - from;
            free(wet); wet = calloc((size_t)(frames * ch) + 1, sizeof(float)); if (!wet) { free(m); goto done; }
            size_t k = 0;
            for (double at = m[0]; at < end + tail;) {
                while (k + 1 < total && m[k + 1] <= at + 1e-6) k++;
                size_t near = k + 1 < total && m[k + 1] - at < at - m[k] ? k + 1 : k;
                double here = k + 1 < total ? m[k + 1] - m[k] : tail, left = near ? m[near] - m[near - 1] : lead, right = near + 1 < total ? m[near + 1] - m[near] : tail;
                double f = fmin(fmax(at / HOP, a), b - 1); int32_t i = (int32_t)f, j = i + 1 < b ? i + 1 : i; double r = pow(2, (shift[i] + (shift[j] - shift[i]) * (f - i)) / 12);
                // Past the last mark the final vibration repeats, moving along with the time, under the fade below.
                grain(s, m[near], at, left, right, (float)(1 / sqrt(r)), wet, from, frames, ch);
                at += here / r;
            }
            for (int64_t i = 0; i < frames; i++) {
                int64_t t = i + from; if (t < 0 || t >= n) continue;
                double in = t >= m[0] ? 1 : 0.5 + 0.5 * cos(M_PI * fmin((m[0] - t) / lead, 1)), off = t <= end ? 1 : 0.5 + 0.5 * cos(M_PI * fmin((t - end) / tail, 1));
                for (int c = 0; c < ch; c++) out[t * ch + c] = (float)(out[t * ch + c] * (1 - in * off) + wet[i * ch + c] * off);
            }
        }
        free(m); a = b;
        #undef PERIOD
    }
    ok = 1;
done:
    free(x); free(shift); free(marks); free(wet); return ok;
}
