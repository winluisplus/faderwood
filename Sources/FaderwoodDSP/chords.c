// Finds the notes inside chords, and moves single ones. Runs in the background, never on the audio thread.
#include "internal.h"
#include <Accelerate/Accelerate.h>
#include <dispatch/dispatch.h>

#define N 8192                      // 171 ms, bins 5.9 Hz apart
#define LOGN 13
#define HOP 1024
#define BIN ((double)OV_SAMPLE_RATE / N)
#define KEY0 33                     // A1
#define KEYS 64                     // to C7
#define NOISES 6                    // broad templates for hits and breath, so that they aren't taken for notes
#define COLS (KEYS + NOISES)
#define TOP 900                     // bins that are looked at, up to 5.3 kHz
#define PARTIALS 24
#define CHUNK 1024                  // readings that are explained together, 22 s

static double hz(double pitch) { return 440 * pow(2, (pitch - 69) / 12); }
static inline float frame_at(const OvSource *s, int64_t i, int c) {
    if (i < 0 || i >= s->frames) return 0;
    int64_t k = i * s->channels + (c < s->channels ? c : 0);
    return s->f32 ? s->f32[k] : s->i16[k] * (1.0f / 32768);
}
typedef struct { FFTSetup fft; float *window, *in; DSPSplitComplex z; } Spectrum;
static int spectrum_open(Spectrum *s) {
    s->fft = vDSP_create_fftsetup(LOGN, kFFTRadix2); s->window = malloc(N * 4); s->in = malloc(N * 4); s->z.realp = malloc(N * 2 + 16); s->z.imagp = malloc(N * 2 + 16);
    if (!s->fft || !s->window || !s->in || !s->z.realp || !s->z.imagp) return 0;
    for (int i = 0; i < N; i++) s->window[i] = (float)(0.5 - 0.5 * cos(2 * M_PI * i / N));
    return 1;
}
static void spectrum_close(Spectrum *s) { if (s->fft) vDSP_destroy_fftsetup(s->fft); free(s->window); free(s->in); free(s->z.realp); free(s->z.imagp); }
/// The spectrum around a sample, scaled so that a tone of level a shows as a, with phases measured at that sample. `c` < 0 mixes the channels.
static void spectrum_at(Spectrum *s, const OvSource *x, int64_t centre, int c) {
    for (int i = 0; i < N; i++) { int64_t k = centre - N / 2 + i; s->in[i] = s->window[i] * (c >= 0 ? frame_at(x, k, c) : x->channels == 2 ? 0.5f * (frame_at(x, k, 0) + frame_at(x, k, 1)) : frame_at(x, k, 0)); }
    vDSP_ctoz((DSPComplex *)s->in, 2, &s->z, 1, N / 2); vDSP_fft_zrip(s->fft, &s->z, 1, LOGN, FFT_FORWARD); s->z.imagp[0] = 0;
    float g = 2.0f / N; vDSP_vsmul(s->z.realp, 1, &g, s->z.realp, 1, N / 2); vDSP_vsmul(s->z.imagp, 1, &g, s->z.imagp, 1, N / 2);
    for (int k = 1; k < N / 2; k += 2) { s->z.realp[k] = -s->z.realp[k]; s->z.imagp[k] = -s->z.imagp[k]; }
}
/// How a steady tone `d` bins away shows in a bin.
static inline double lobe(double d) { double a = fabs(d); if (a < 1e-6) return 1; if (fabs(a - 1) < 1e-6) return 0.5; return sin(M_PI * d) / (M_PI * d) / (1 - d * d); }

// MARK: Finding notes

typedef struct { float *W, amp[KEYS][PARTIALS + 1]; int count[KEYS]; } Model;   // W: TOP x COLS

static void model_fill(Model *m) {
    memset(m->W, 0, TOP * COLS * 4);
    for (int k = 0; k < KEYS; k++) {
        double f0 = hz(KEY0 + k) / BIN;
        for (int h = 1; h <= m->count[k]; h++) {
            double f = h * f0, wide = f * 0.012, a = m->amp[k][h];         // a little wider than a tone, for instruments that aren't quite in tune
            for (int b = (int)(f - wide - 2.5); b <= f + wide + 2.5; b++) { if (b < 1 || b >= TOP) continue; double d = fabs(b - f) - wide; m->W[b * COLS + k] += (float)(a * (d <= 0 ? 1 : fmax(lobe(d), 0))); }
        }
    }
    for (int j = 0; j < NOISES; j++) for (int b = 1; b < TOP; b++) { double x = log2(b / 8.0) - j * 1.15; m->W[b * COLS + KEYS + j] = (float)(0.15 * exp(-x * x * 1.2)); }
}
/// Explains `t` spectra (V, TOP x t) by how strongly each key sounds (H, COLS x t), learning how the instrument sounds as it goes.
static void explain(Model *m, const float *V, float *H, int t, int rounds) {
    size_t cells = (size_t)TOP * t; float *A = malloc(cells * 4), *P = malloc(cells * 4), *Q = malloc(cells * 4), *num = malloc((size_t)COLS * t * 4), *den = malloc((size_t)COLS * t * 4), *U = malloc(TOP * COLS * 4), *D = malloc(TOP * COLS * 4);
    if (A && P && Q && num && den && U && D) for (int r = 0; r < rounds; r++) {
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, TOP, t, COLS, 1, m->W, COLS, H, t, 0, A, t);
        for (size_t i = 0; i < cells; i++) { float a = A[i] + 1e-7f, q = 1 / sqrtf(a); Q[i] = q; P[i] = V[i] * q / a; }
        cblas_sgemm(CblasRowMajor, CblasTrans, CblasNoTrans, COLS, t, TOP, 1, m->W, COLS, P, t, 0, num, t);
        cblas_sgemm(CblasRowMajor, CblasTrans, CblasNoTrans, COLS, t, TOP, 1, m->W, COLS, Q, t, 0, den, t);
        for (int i = 0; i < COLS * t; i++) H[i] *= sqrtf(num[i] / (den[i] + 1e-9f));
        if (r < 8 || r % 4 || r > rounds - 8) continue;
        // How loud each overtone is, for every key and as its neighbours suggest.
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, TOP, COLS, t, 1, P, t, H, t, 0, U, COLS);
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, TOP, COLS, t, 1, Q, t, H, t, 0, D, COLS);
        float own[KEYS][PARTIALS + 1], use[KEYS];
        for (int k = 0; k < KEYS; k++) {
            float s = 0; for (int i = 0; i < t; i++) s += H[k * t + i]; use[k] = s; double f0 = hz(KEY0 + k) / BIN;
            for (int h = 1; h <= m->count[k]; h++) { double f = h * f0, wide = f * 0.012 + 1.5; float n = 0, d = 1e-12f; for (int b = (int)(f - wide); b <= f + wide + 1; b++) if (b > 0 && b < TOP) { n += U[b * COLS + k]; d += D[b * COLS + k]; } own[k][h] = m->amp[k][h] * ov_clamp(n / d, 0.2f, 5); }
        }
        for (int k = 0; k < KEYS; k++) {
            float next[PARTIALS + 1], sum = 0;
            for (int h = 1; h <= m->count[k]; h++) {
                float s = 0, w = 1e-12f; for (int j = 0; j < KEYS; j++) if (h <= m->count[j]) { float d = (float)(j - k) / 7, g = use[j] * expf(-d * d); s += g * own[j][h]; w += g; }
                next[h] = 0.35f * own[k][h] + 0.65f * s / w; sum += next[h];
            }
            for (int h = 1; h <= m->count[k]; h++) m->amp[k][h] = 0.5f * m->amp[k][h] + 0.5f * next[h] / (sum + 1e-12f);
        }
        model_fill(m);
    }
    free(A); free(P); free(Q); free(num); free(den); free(U); free(D);
}
/// The strongest place near a frequency, in bins. Negative if there is no peak.
static double peak_near(const float *p, double f, double reach, float *level) {
    int from = (int)fmax(f - reach, 1), to = (int)fmin(f + reach + 1, N / 2 - 2), at = -1; float best = 0;
    for (int b = from; b <= to; b++) if (p[b] > p[b - 1] && p[b] >= p[b + 1] && p[b] > best && fabs(b - f) <= reach + 0.5) { best = p[b]; at = b; }
    if (at < 0) return -1;
    double a = log(p[at - 1] + 1e-20), b = log(p[at] + 1e-20), c = log(p[at + 1] + 1e-20), d = a - 2 * b + c, o = d < -1e-9 ? 0.5 * (a - c) / d : 0; if (level) *level = (float)sqrt(best); return at + fmax(fmin(o, 0.5), -0.5);
}
/// The average power of a few moments in a note, where it has settled.
static void portrait(Spectrum *s, const OvSource *x, int64_t from, int64_t to, float *p) {
    int64_t a = from + N * 3 / 8, b = fmin(to - N / 4, from + 40000); if (b < a) b = a; memset(p, 0, N * 2); int n = (int)fmin(6, 1 + (b - a) / 2048);
    for (int i = 0; i < n; i++) { spectrum_at(s, x, n > 1 ? a + (b - a) * i / (n - 1) : a, -1); for (int k = 0; k < N / 2; k++) p[k] += (s->z.realp[k] * s->z.realp[k] + s->z.imagp[k] * s->z.imagp[k]) / n; }
}
static int by_start(const void *a, const void *b) { const OvChordNote *p = a, *q = b; return p->start != q->start ? (p->start > q->start) - (p->start < q->start) : p->key - q->key; }

/// How much louder it gets, every 2.7 ms: for finding the moment a note is struck.
static float *attacks(const OvSource *x, int64_t *count) {
    int64_t n = x->frames / 128 + 1; float *e = calloc((size_t)n + 8, 4), *o = calloc((size_t)n + 8, 4); *count = n; if (!e || !o) { free(e); free(o); return NULL; }
    float was = 0; for (int64_t i = 0; i < n; i++) { float s = 0; for (int64_t k = i * 128; k < i * 128 + 128 && k < x->frames; k++) { float v = frame_at(x, k, 0) + (x->channels == 2 ? frame_at(x, k, 1) : 0), d = v - 0.6f * was; was = v; s += d * d; } e[i] = s; }
    for (int64_t i = 4; i + 4 < n; i++) { float a = 0, b = 0; for (int j = 1; j <= 4; j++) { a += e[i - j]; b += e[i + j - 1]; } a = sqrtf(a); b = sqrtf(b); o[i] = b > a * 2 + 1e-4f ? b - a : 0; }
    free(e); return o;
}

/// The strongest attack between two moments, or 0.
static int64_t struck(const float *hit, int64_t hits, int64_t from, int64_t to) {
    int64_t best = 0; float b = 0; for (int64_t k = from < 0 ? 0 : from / 128; k <= to / 128 && k < hits; k++) if (hit[k] > b) { b = hit[k]; best = k * 128 + 1; }
    return best;
}
/// Finds the exact moment and pitch of each note, and drops the ones that are only the overtones or the attack of others.
static int settle(Spectrum *s, const OvSource *x, OvChordNote *out, int found, const float *hit, int64_t hits, float *p) {
    float (*l)[PARTIALS + 1] = calloc((size_t)found + 1, sizeof *l); uint8_t *drop = calloc((size_t)found + 1, 1); if (!l || !drop) { free(l); free(drop); return 0; }
    // Pieces of one key without a new attack between them are one note. They come key by key, in order.
    int whole = 0;
    for (int i = 0; i < found; i++) {
        OvChordNote *q = whole ? out + whole - 1 : NULL, *n = out + i;
        if (q && q->key == n->key && n->start - q->end <= 7200 && !struck(hit, hits, n->start - 3072, n->start + 3072)) { q->end = n->end; q->level = fmaxf(q->level, n->level); } else out[whole++] = *n;
    }
    found = whole;
    for (int i = 0; i < found; i++) {
        OvChordNote *n = out + i; int64_t a = struck(hit, hits, n->start - 2560, n->start + 3584); if (!a) a = struck(hit, hits, n->start - 10240, n->start - 2560);
        if (a && i && out[i - 1].key == n->key && a < out[i - 1].end) { if (a > out[i - 1].start + 4096) out[i - 1].end = a; else a = 0; }
        if (a && a < n->end - 4096) n->start = a;
        if (n->end > x->frames) n->end = x->frames;
        portrait(s, x, n->start, n->end, p); double f0 = hz(n->key) / BIN, sum = 0, w = 0;
        for (int h = 1; h <= 16 && h * f0 < N / 2 - 8; h++) { float v = 0; double q = peak_near(p, h * f0, fmax(h * f0 * 0.02, 0.8), &v); if (q > 0) { l[i][h] = v; if (h <= 6) { sum += v * q / h; w += v; } } }
        // A tone stands far above what is around it; noise doesn't.
        float clear = 0; for (int h = 1; h <= 4; h++) { int b = (int)(h * f0 + 0.5), low = 0; float r = 0, around = 0; if (b > N / 2 - 14 || l[i][h] <= 0) continue; for (int k = b > 13 ? b - 12 : 1; k <= b + 12; k++) r += sqrtf(p[k]) / 25; for (int k = b > 13 ? b - 12 : 1; k <= b + 12; k++) if (sqrtf(p[k]) <= r) { around += sqrtf(p[k]); low++; } clear = fmaxf(clear, l[i][h] * low / (around + 1e-9f)); }
        if (clear < 5) drop[i] = 1;
        n->pitch = w > 0 ? (float)(69 + 12 * log2(sum / w * BIN / 440)) : n->key;
    }
    for (int i = 0; i < found; i++) { float top = 0; for (int h = 1; h <= 8; h++) top = fmaxf(top, l[i][h]); drop[i] |= l[i][1] <= top * (out[i].key < 45 ? 0.03f : 0.15f); }       // the noise of an attack
    // One tone that two neighbouring keys claim belongs to the louder.
    for (int i = 0; i < found; i++) for (int j = 0; j < found; j++) if (abs(out[i].key - out[j].key) == 1 && !drop[i] && !drop[j] && out[i].level < out[j].level && fabsf(out[i].pitch - out[j].pitch) < 0.4f && out[i].start < out[j].end && out[i].end > out[j].start) drop[i] = 1;
    // Quiet ones first: is it anything that a lower note doesn't explain?
    for (int pass = 0; pass < 3; pass++) for (int i = 0; i < found; i++) {
        OvChordNote *n = out + i; if (drop[i]) continue; float all = 1e-9f, own = 0, loud = n->level, over = 0; int octave = 0;
        for (int j = 0; j < found; j++) if (!drop[j] && out[j].start < n->end && out[j].end > n->start - 9600 && out[j].level > loud) loud = out[j].level;
        for (int h = 1; h <= 16; h++) {
            all += l[i][h]; int shared = 0; double f = h * hz(n->key);
            for (int j = 0; j < found && !shared; j++) if (j != i && !drop[j] && out[j].level > n->level * 0.35f && out[j].key != n->key && out[j].start < n->end - 2048 && out[j].end > n->start + 4096) { double g = hz(out[j].key), k = round(f / g); if (k >= 1 && k <= 16 && fabs(f - k * g) < fmax(f * 0.012, BIN * 1.5)) shared = 1; }
            if (!shared) own += l[i][h];
        }
        // How loud it would be as nothing but an overtone of the lower notes that start along with it or before it.
        for (int j = 0; j < found; j++) {
            const OvChordNote *q = out + j; if (drop[j] || q->key >= n->key || q->start > n->start + 3840 || q->end < n->start + 4800) continue;
            double r = hz(n->key) / hz(q->key), k = floor(r + 0.5); if (k < 2 || k > 14 || fabs(r / k - 1) > 0.012 || l[j][1] <= 0) continue; octave |= k == 2;
            int h = (int)k; float a = l[j][h - 1], b = h < 16 ? l[j][h + 1] : 0; over += fmaxf(sqrtf(a * b), 0.5f * fmaxf(a, b));
        }
        // Quiet octaves are played often, but a quiet twelfth or more above others is nearly always an overtone.
        float part = n->level / loud, beyond = over > 0 ? l[i][1] / over : 99; own /= all;
        int brief = 0; if (n->end - n->start < 8700) for (int j = 0; j < found; j++) if (!drop[j] && llabs(out[j].start - n->start) < 3000 && out[j].end - out[j].start > 2 * (n->end - n->start)) brief = 1;
        if (part < 0.06f || brief || (over > 0 && ((own < 0.12f && part < 0.17f) || (own < 0.2f && part < 0.4f && beyond < 1.3f) || (!octave && own < 0.2f && part < 0.22f)))) drop[i] = brief || part < (pass + 1) * 0.1f || pass == 2;
    }
    int kept = 0;
    for (int i = 0; i < found; i++) if (!drop[i]) {
        out[kept++] = out[i];
    }
    found = kept;
    free(l); free(drop); return found;
}

int32_t ov_chord_notes(const OvSource *x, OvChordNote *out, int32_t most) {
    int t = (int)(x->frames / HOP) + 1, found = 0; int64_t hits = 0;
    Spectrum s = { 0 }; Model m = { malloc(TOP * COLS * 4) }; float *V = malloc((size_t)TOP * CHUNK * 4), *H = malloc((size_t)COLS * CHUNK * 4), *all = calloc((size_t)KEYS * t, 4), *p = malloc(N * 2), *hit = attacks(x, &hits);
    if (!spectrum_open(&s) || !m.W || !V || !H || !all || !p || !hit) goto done;
    for (int k = 0; k < KEYS; k++) { m.count[k] = (int)fmin(PARTIALS, (TOP - 3) / (hz(KEY0 + k) / BIN)); float sum = 0; for (int h = 1; h <= m.count[k]; h++) sum += m.amp[k][h] = powf(h, -1.0f); for (int h = 1; h <= m.count[k]; h++) m.amp[k][h] /= sum; }
    float peak = 0;
    for (int from = 0; from < t; from += CHUNK) {
        int n = (int)fmin(CHUNK, t - from); float loud = 0;
        for (int i = 0; i < n; i++) { spectrum_at(&s, x, (int64_t)(from + i) * HOP, -1); for (int b = 0; b < TOP; b++) { float v = sqrtf(s.z.realp[b] * s.z.realp[b] + s.z.imagp[b] * s.z.imagp[b]); V[b * n + i] = b ? v : 0; if (b && v > loud) loud = v; } }
        if (loud < 1e-5f) continue;
        for (int i = 0; i < COLS * n; i++) H[i] = loud;
        // A key whose own tone can't be heard is not being played: what looks like it are the notes above.
        for (int k = 0; k < KEYS; k++) { double f0 = hz(KEY0 + k) / BIN; for (int i = 0; i < n; i++) {
            float own = 0, most = 0; for (int h = 1; h <= 6 && h <= m.count[k]; h++) { double f = h * f0, w = fmax(f * 0.015, 0.7); for (int b = (int)ceil(f - w); b <= f + w; b++) { float v = V[b * n + i]; if (h == 1) own = fmaxf(own, v); most = fmaxf(most, v); } }
            if (own < most * (KEY0 + k < 40 ? 0.04f : 0.12f)) H[k * n + i] = 0;
        } }
        model_fill(&m); explain(&m, V, H, n, 60);
        for (int k = 0; k < KEYS; k++) for (int i = 0; i < n; i++) { float v = H[k * n + i]; all[(size_t)k * t + from + i] = v; if (v > peak) peak = v; }
    }
    if (peak < 1e-4f) goto done;
    for (int k = 0; k < KEYS && found < most; k++) {
        float *h = all + (size_t)k * t; int on = -1; float top = 0, low = 0;
        for (int i = 0; i <= t && found < most; i++) {
            float v = i < t ? h[i] : 0, now = 0; if (i < t) for (int j = 0; j < KEYS; j++) now = fmaxf(now, all[(size_t)j * t + i]);
            float start = fmaxf(peak * 0.02f, now * 0.12f);
            int again = on >= 0 && i + 1 < t && i - on > 5 && fmaxf(v, h[i + 1]) > low * 1.8f && fmaxf(v, h[i + 1]) - low > fmaxf(start, top * 0.2f);
            if (again) again = struck(hit, hits, (int64_t)i * HOP - 1024, (int64_t)i * HOP + 3072) > 0;       // struck again
            if (on >= 0 && (v < fmaxf(peak * 0.006f, top * 0.06f) || again)) {
                if (i - on >= 7) out[found++] = (OvChordNote){ (int64_t)on * HOP, (int64_t)i * HOP, KEY0 + k, 0, KEY0 + k, top };
                on = -1;
            }
            if (on < 0 && v > start) { on = i; top = low = v; }
            if (on >= 0) { if (v > top) { top = v; low = v; } low = fminf(low, v); }
        }
    }
    found = settle(&s, x, out, found, hit, hits, p);
done:
    spectrum_close(&s); free(m.W); free(V); free(H); free(all); free(p); free(hit); return found;
}

// MARK: Moving notes
//
// Every overtone of a note is lifted out of the spectrum as a slow curve around its own frequency. Turning that curve faster or
// slower moves it; adding the difference to the recording leaves everything else exactly as it was. Overtones that several notes
// share are divided by how loud each note's own ones are.

#define STEP 128                    // samples between two points of a curve
#define MOST 40                     // overtones of one note
#define STRIDE (N / 8)
#define TAIL 14400                  // a note rings on after it ends
#define REACH 14

typedef struct { double f; float loud; int reach; float *re, *im; } Overtone;     // f in bins; loud 0 when it is hidden behind others
typedef struct { int64_t start, end, from, stop; double ratio; int count, points, moved, first, before, after; Overtone o[MOST]; } Voice;   // before, after: the same key played again while it rings, -1 for none. stop: when that happens
typedef struct { double f; int voice, h; float share; double re, im; } Line;

static int by_line(const void *a, const void *b) { double d = ((const Line *)a)->f - ((const Line *)b)->f; return (d > 0) - (d < 0); }
/// How much of a tone that starts suddenly is lifted out near its start, by points after it.
static void rise(float *g, int points, int reach) {
    memset(g, 0, (size_t)points * 4); double norm = 0; for (int i = 0; i < N; i += STRIDE) { double w = 0.5 - 0.5 * cos(2 * M_PI * i / N); norm += w * w; }
    float wave[N / STEP]; double *part = malloc(N * sizeof(double) / 16 + 16); int n = N / 16;       // the window, coarsely
    for (int phase = 0; phase < 4; phase++) for (int64_t c = -N / 2 + phase * STRIDE / 4; c < N / 2 + points * STEP; c += STRIDE) {
        for (int i = 0; i < n; i++) { int64_t t = c - N / 2 + i * 16 + 8; part[i] = t >= 0 ? 0.5 - 0.5 * cos(2 * M_PI * (i * 16 + 8) / N) : 0; }
        memset(wave, 0, sizeof wave);
        for (int j = 0; j <= reach; j++) {
            double re = 0, im = 0; for (int i = 0; i < n; i++) { double a = 2 * M_PI * j * (i * 16 + 8 - N / 2) / N; re += part[i] * cos(a); im -= part[i] * sin(a); }
            for (int p = 0; p < N / STEP; p++) { double a = 2 * M_PI * j * (p * STEP - N / 2) / N; wave[p] += (float)((j ? 2 : 1) * (re * cos(a) - im * sin(a)) / n); }
        }
        for (int p = 0; p < N / STEP; p++) { int64_t t = c - N / 2 + p * STEP; if (t < 0) continue; int64_t k = t / STEP; if (k < points) g[k] += (float)(wave[p] * (0.5 - 0.5 * cos(2 * M_PI * p * STEP / N)) / norm / 4); }
    }
    free(part);
}
/// Where the overtones of a note are, and how loud.
static void learn(Spectrum *s, const OvSource *x, const OvChordNote *n, Voice *v, float *p) {
    portrait(s, x, n->start, n->end, p); double f0 = hz(n->pitch) / BIN, stiff = 0, sum = 0, w = 0; v->count = 0;
    for (int h = 1; h <= MOST; h++) {
        double f = h * f0 * sqrt(1 + stiff * h * h); if (f > N / 2 - REACH - 4 || f * BIN > 16000) break;
        float l = 0; double q = peak_near(p, f, fmin(fmax(1, f * 0.006), 3), &l); Overtone *o = v->o + v->count++; o->f = q > 0 ? q : f; o->loud = l; o->re = o->im = NULL;
        o->reach = (int)fmin(REACH, fmax(5, f * 0.02));
        if (q > 0 && h > 2) { double e = (q / (h * f0)) * (q / (h * f0)) - 1; e /= h * h; if (e > -2e-5 && e < 1.5e-3) { double k = l * h * h; sum += k * e; w += k; stiff = fmax(sum / w, 0); } }
    }
}
/// Solves for the strength of tones that stand close together. a is n x n, symmetric.
static void solve(double *a, double *re, double *im, int n) {
    for (int i = 0; i < n; i++) {
        double d = 1 / a[i * n + i]; for (int j = i + 1; j < n; j++) { double k = a[j * n + i] * d; if (k == 0) continue; for (int c = i; c < n; c++) a[j * n + c] -= k * a[i * n + c]; re[j] -= k * re[i]; im[j] -= k * im[i]; }
    }
    for (int i = n - 1; i >= 0; i--) { for (int c = i + 1; c < n; c++) { re[i] -= a[i * n + c] * re[c]; im[i] -= a[i * n + c] * im[c]; } re[i] /= a[i * n + i]; im[i] /= a[i * n + i]; }
}

typedef float Eight __attribute__((ext_vector_type(8)));
/// Adds the difference that moving the overtones of one note makes.
static void turn(const Voice *v, float *out, int stride, int64_t frames, const float *gain) {
    int64_t a = v->start, b = (int64_t)fmin(frames, v->end + TAIL);
    for (int h = 0; h < v->count; h++) {
        const Overtone *o = v->o + h; if (!o->re) continue;
        double w = 2 * M_PI * o->f / N, d = w * (v->ratio - 1); if (w * v->ratio > M_PI * 0.96) d = 0;
        // Two turning pointers, eight samples at a time: where the overtone was, and where it goes. Both start afresh at every point.
        int silent = d == 0; Eight aw, bw, ad, bd; for (int i = 0; i < 8; i++) { aw[i] = (float)cos(w * i); bw[i] = (float)sin(w * i); ad[i] = (float)cos(d * i); bd[i] = (float)sin(d * i); }
        float cw = (float)cos(w * 8), sw = (float)sin(w * 8), cd = (float)cos(d * 8), sd = (float)sin(d * 8);
        for (int64_t t = a; t < b;) {
            int64_t k = (t - v->from) / STEP, next = v->from + (k + 1) * STEP; int i = (int)k, im1 = i ? i - 1 : 0; if (i + 2 >= v->points) break; if (next > b) next = b;
            float p0 = o->re[im1], p1 = o->re[i], p2 = o->re[i + 1], p3 = o->re[i + 2], q0 = o->im[im1], q1 = o->im[i], q2 = o->im[i + 1], q3 = o->im[i + 2];
            double f0 = remainder(w * (double)(t - v->from), 2 * M_PI), d0 = remainder(d * (double)(t - a), 2 * M_PI); float cf = (float)cos(f0), sf = (float)sin(f0), cg = (float)cos(d0), sg = (float)sin(d0);
            Eight c0 = aw * cf - bw * sf, s0 = aw * sf + bw * cf, c1 = ad * cg - bd * sg, s1 = ad * sg + bd * cg, u = (Eight){ 0, 1, 2, 3, 4, 5, 6, 7 } / STEP + (float)((t - v->from) - k * STEP) / STEP;
            for (; t < next; t += 8) {
                Eight re = p1 + 0.5f * u * (p2 - p0 + u * (2 * p0 - 5 * p1 + 4 * p2 - p3 + u * (3 * (p1 - p2) + p3 - p0))), im = q1 + 0.5f * u * (q2 - q0 + u * (2 * q0 - 5 * q1 + 4 * q2 - q3 + u * (3 * (q1 - q2) + q3 - q0)));
                Eight x = re * c0 - im * s0, y = re * s0 + im * c0, z = silent ? -x : x * (c1 - 1) - y * s1; int n = (int)(next - t < 8 ? next - t : 8);
                for (int l = 0; l < n; l++) out[(t + l) * stride] += gain[t + l - a] * z[l];
                Eight e = c0 * cw - s0 * sw; s0 = c0 * sw + s0 * cw; c0 = e; e = c1 * cd - s1 * sd; s1 = c1 * sd + s1 * cd; c1 = e; u += 8.0f / STEP;
            }
            t = next;
        }
    }
}

static int move_channel(const OvSource *x, const Voice *known, int count, int c, float *out) {
    Spectrum s = { 0 }; Voice *voices = malloc((size_t)count * sizeof(Voice)); Line *lines = malloc((size_t)count * MOST * sizeof(Line)); int fine = 0;
    double *own = malloc((size_t)count * 8), *usual = malloc((size_t)count * 8); float *left_re = malloc(N * 2), *left_im = malloc(N * 2), *weight = malloc(N * 2), *gain = NULL, *curve[REACH + 1] = { 0 }; int points = (N + 4 * STEP) / STEP; int64_t room = 0;
    double norm = 0; for (int i = 0; i < N; i += STRIDE) { double w = 0.5 - 0.5 * cos(2 * M_PI * i / N); norm += w * w; }
    if (!spectrum_open(&s) || !voices || !lines || !own || !usual || !left_re || !left_im || !weight) goto done;
    memcpy(voices, known, (size_t)count * sizeof(Voice));
    static float cosines[N], sines[N]; static dispatch_once_t once; dispatch_once(&once, ^{ for (int i = 0; i < N; i++) { cosines[i] = (float)cos(2 * M_PI * i / N); sines[i] = (float)sin(2 * M_PI * i / N); } });
    int first = 0, last = 0;        // the notes that can be sounding
    for (int64_t m = 0; m * STRIDE < x->frames + N + TAIL + STRIDE; m++) {
        int64_t centre = m * STRIDE; int busy = 0, n = 0;
        while (last < count && voices[last].start < centre + N / 2) {
            Voice *v = voices + last++; if (!v->moved) continue;
            v->from = v->start - v->start % STEP - N / 2 - STEP; v->points = (int)((v->end + TAIL + N / 2 - v->from) / STEP) + 4;
            for (int h = 0; h < v->count; h++) { v->o[h].re = calloc((size_t)v->points, 4); v->o[h].im = calloc((size_t)v->points, 4); if (!v->o[h].re || !v->o[h].im) goto done; }
        }
        for (int i = first; i < last; i++) {
            Voice *v = voices + i; if (!v->moved || v->moved == 2) continue;
            if (centre - N / 2 > v->end + TAIL) {
                // All of it is known: put it where it belongs.
                int64_t length = v->end + TAIL - v->start + 1; if (length > room) { free(gain); room = length; if (!(gain = malloc((size_t)room * 4))) goto done; }
                for (int h = 0; h < v->count; h++) {
                    Overtone *o = v->o + h; if (v->first) {     // a sudden start is lifted out too softly at first
                        if (!curve[o->reach]) { if (!(curve[o->reach] = malloc((size_t)points * 4))) goto done; rise(curve[o->reach], points, o->reach); }
                        const float *g = curve[o->reach]; int64_t k0 = (v->start - v->from) / STEP; for (int k = 0; k < points && k0 + k < v->points; k++) { float z = 1 / ov_clamp(g[k], 0.4f, 1.2f); o->re[k0 + k] *= z; o->im[k0 + k] *= z; }
                    }
                }
                int64_t body = v->end - v->start; for (int64_t t = 0; t < length; t++) gain[t] = fminf(1, t / 192.0f) * (t < body ? 1 : 0.5f + 0.5f * cosf((float)M_PI * (t - body) / TAIL)) * ov_clamp(1 - (float)(v->start + t - v->stop) / 192, 0, 1);
                turn(v, out + c, x->channels, x->frames, gain); for (int h = 0; h < v->count; h++) { free(v->o[h].re); free(v->o[h].im); v->o[h].re = v->o[h].im = NULL; } v->moved = 2; continue;
            }
            busy = 1;
        }
        while (first < last && centre - N / 2 > voices[first].end + TAIL && voices[first].moved != 1) first++;
        if (!busy) continue;
        spectrum_at(&s, x, centre, c); memcpy(left_re, s.z.realp, N * 2); memcpy(left_im, s.z.imagp, N * 2); memset(weight, 0, N * 2);
        for (int i = first; i < last; i++) { const Voice *v = voices + i; if (centre + N * 3 / 8 < v->start || centre - N * 3 / 8 > v->end + TAIL / 2) continue; if (v->after >= 0 && centre + N * 3 / 8 >= voices[v->after].start) continue; for (int h = 0; h < v->count; h++) lines[n++] = (Line){ v->o[h].f, i, h, 1, 0, 0 }; }
        qsort(lines, (size_t)n, sizeof *lines, by_line);
        // Tones closer than their width are solved together. What can't be told apart is one tone, divided afterwards.
        for (int i = 0; i < n;) {
            enum { MAX = 16 }; double f[MAX], a[MAX * MAX], re[MAX], im[MAX]; int begin[MAX + 1], k = 0, j = i;
            while (j < n && k < MAX) { if (k && lines[j].f - f[k - 1] > 4) break; begin[k] = j; double g = 0; int q = 0; while (j < n && lines[j].f - lines[begin[k]].f < 0.9) { g += lines[j].f; q++; j++; } f[k++] = g / q; }
            begin[k] = j;
            for (int p = 0; p < k; p++) { re[p] = im[p] = 0; for (int b = (int)f[p] - 2; b <= (int)f[p] + 3; b++) if (b > 0 && b < N / 2) { double l = lobe(b - f[p]); re[p] += l * s.z.realp[b]; im[p] += l * s.z.imagp[b]; }
                for (int q = 0; q < k; q++) { double g = 0; for (int b = (int)f[p] - 2; b <= (int)f[p] + 3; b++) g += lobe(b - f[p]) * lobe(b - f[q]); a[p * k + q] = g + (p == q ? 0.02 : 0); } }
            solve(a, re, im, k);
            for (int p = 0; p < k; p++) {
                for (int b = (int)f[p] - REACH; b <= (int)f[p] + REACH; b++) if (b > 0 && b < N / 2) { double l = lobe(b - f[p]); left_re[b] -= (float)(l * re[p]); left_im[b] -= (float)(l * im[p]); }
                for (int q = begin[p]; q < begin[p + 1]; q++) { lines[q].re = re[p]; lines[q].im = im[p]; lines[q].share = begin[p + 1] - begin[p]; }
            }
            i = j;
        }
        // How loud each note is now, from the overtones it has to itself.
        for (int i = first; i < last; i++) own[i] = usual[i] = 0;
        for (int i = 0; i < n; i++) if (lines[i].share == 1 && voices[lines[i].voice].o[lines[i].h].loud > 0) { own[lines[i].voice] += hypot(lines[i].re, lines[i].im); usual[lines[i].voice] += voices[lines[i].voice].o[lines[i].h].loud; }
        for (int i = 0; i < n;) {
            int k = (int)lines[i].share; if (k <= 1) { i++; continue; }
            double want[64], sum = 0, all = hypot(lines[i].re, lines[i].im), sure = 0; int hidden = 0; if (k > 64) { i += k; continue; }
            for (int q = 0; q < k; q++) {
                const Line *l = lines + i + q; const Voice *v = voices + l->voice; double lo = 0, hi = 0;
                // What the overtones on either side suggest, where those are its own (one that is shared has none).
                for (int h = l->h - 1; h >= 0 && !lo; h--) if (v->o[h].loud > 0) lo = v->o[h].loud;
                for (int h = l->h + 1; h < v->count && !hi; h++) if (v->o[h].loud > 0) hi = v->o[h].loud;
                want[q] = usual[l->voice] > 0 ? (lo && hi ? sqrt(lo * hi) : lo ? lo * 0.6 : hi) * own[l->voice] / usual[l->voice] : -1; if (want[q] < 0) hidden++; else sure += want[q];
            }
            for (int q = 0; q < k; q++) { if (want[q] < 0) want[q] = fmax(all - sure, 0.1 * all) / hidden; sum += want[q]; }
            for (int q = 0; q < k; q++) lines[i + q].share = sum > 1e-12 ? (float)(want[q] / sum) : 1.0f / k;
            i += k;
        }
        for (int i = 0; i < n; i++) { Line *l = lines + i; l->re *= l->share; l->im *= l->share; }
        // What the tones don't explain (their attack, their vibrato) goes to the nearest strong one.
        for (int i = 0; i < n; i++) { const Line *l = lines + i; int r = voices[l->voice].o[l->h].reach; float e = (float)(l->re * l->re + l->im * l->im); for (int b = (int)(l->f + 0.5) - r; b <= (int)(l->f + 0.5) + r; b++) if (b > 0 && b < N / 2) { float d = (float)(b - l->f); weight[b] += e / ((1 + d * d) * (1 + d * d)); } }
        for (int i = 0; i < n; i++) {
            const Line *l = lines + i;
            // A key that is played again while it rings is one tone. Only the moment tells the two apart, so both get all of it.
            for (int a = l->voice; a >= 0; a = voices[a].before) {
            Voice *v = voices + a; if (a != l->voice && v->stop + 192 < centre - N / 2) break; if (v->moved != 1 || l->h >= v->count) continue; Overtone *o = v->o + l->h; int r = o->reach, mid = (int)(l->f + 0.5);
            float yr[2 * REACH + 1], yi[2 * REACH + 1], e = (float)(l->re * l->re + l->im * l->im);
            for (int j = -r; j <= r; j++) { int b = mid + j; if (b < 1 || b >= N / 2) { yr[j + r] = yi[j + r] = 0; continue; } float d = (float)(b - l->f), g = e / ((1 + d * d) * (1 + d * d)) / (weight[b] + 1e-30f), t = (float)lobe(d); yr[j + r] = (float)l->re * t + g * left_re[b]; yi[j + r] = (float)l->im * t + g * left_im[b]; }
            // From bins to points in time, turning along with the overtone.
            int64_t begin = centre - N / 2, k0 = (begin - v->from + STEP - 1) / STEP; if (begin < v->from) k0 = 0;
            double z0 = 2 * M_PI * remainder(((double)mid * (double)(v->from + k0 * STEP - centre) - o->f * (double)(k0 * STEP)) / N, 1), dz = 2 * M_PI * (mid - o->f) * STEP / N; float cz = (float)cos(z0), sz = (float)sin(z0), cd = (float)cos(dz), sd = (float)sin(dz);
            for (int64_t k = k0; k < v->points; k++) {
                int64_t t = v->from + k * STEP; int at = (int)(t - centre); if (at >= N / 2) break;
                float re = 0, im = 0; for (int j = -r; j <= r; j++) { int q = (int)(((int64_t)j * at) & (N - 1)); re += yr[j + r] * cosines[q] - yi[j + r] * sines[q]; im += yr[j + r] * sines[q] + yi[j + r] * cosines[q]; }
                float w = (float)(0.5 * s.window[at + N / 2] / norm);
                o->re[k] += w * (re * cz - im * sz); o->im[k] += w * (re * sz + im * cz); float e = cz * cd - sz * sd; sz = cz * sd + sz * cd; cz = e;
            }
            }
        }
    }
    fine = 1;
done:
    if (voices) for (int i = 0; i < last; i++) if (voices[i].moved == 1) for (int h = 0; h < voices[i].count; h++) { free(voices[i].o[h].re); free(voices[i].o[h].im); }
    for (int i = 0; i <= REACH; i++) free(curve[i]);
    spectrum_close(&s); free(voices); free(lines); free(own); free(usual); free(left_re); free(left_im); free(weight); free(gain); return fine;
}

int ov_chord_retune(const OvSource *x, const OvChordNote *given, int32_t count, float *out) {
    for (int64_t i = 0; i < x->frames; i++) for (int c = 0; c < x->channels; c++) out[i * x->channels + c] = frame_at(x, i, c);
    if (count < 1) return 1;
    OvChordNote *notes = malloc((size_t)count * sizeof *notes); Voice *voices = calloc((size_t)count, sizeof *voices); float *p = malloc(N * 2); int64_t hits = 0; float *hit = attacks(x, &hits); Spectrum s = { 0 }; int fine = 0;
    if (!notes || !voices || !p || !hit || !spectrum_open(&s)) goto done;
    memcpy(notes, given, (size_t)count * sizeof *notes); qsort(notes, (size_t)count, sizeof *notes, by_start);
    for (int i = 0; i < count; i++) {
        Voice *v = voices + i; const OvChordNote *n = notes + i; v->start = n->start; v->end = n->end; v->ratio = pow(2, n->shift / 12); v->moved = fabsf(n->shift) > 0.001f; int near = v->moved;
        for (int j = 0; j < count && !near; j++) near = fabsf(notes[j].shift) > 0.001f && notes[j].start < n->end + 2 * N + TAIL && notes[j].end + 2 * N + TAIL > n->start;
        if (near) learn(&s, x, n, v, p);
        v->first = struck(hit, hits, n->start - 512, n->start + 512) > 0; for (int j = 0; j < i; j++) if (notes[j].key == n->key && notes[j].end > n->start - N / 2) v->first = 0;
        v->before = v->after = -1; v->stop = INT64_MAX; for (int j = i - 1; j >= 0; j--) if (notes[j].key == n->key) { if (n->start < notes[j].end + TAIL && v->count && voices[j].count) { voices[j].after = i; voices[j].stop = n->start; v->before = j; } break; }
    }
    // Loudness counts only where a note has an overtone to itself.
    for (int i = 0; i < count; i++) for (int h = 0; h < voices[i].count; h++) { Overtone *o = voices[i].o + h; for (int j = 0; j < count; j++) if (j != i && voices[j].count && voices[j].start < voices[i].end && voices[j].end > voices[i].start) { int k = (int)(o->f / voices[j].o[0].f + 0.5); for (int q = k - 1; q <= k + 1; q++) if (q >= 1 && q <= voices[j].count && fabs(voices[j].o[q - 1].f - o->f) < 1.6) o->loud = 0; } }
    { __block int ok = 1; dispatch_apply((size_t)x->channels, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t c) { if (!move_channel(x, voices, count, (int)c, out)) ok = 0; }); fine = ok; }
done:
    spectrum_close(&s); free(notes); free(voices); free(p); free(hit); return fine;
}
