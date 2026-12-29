#include "internal.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <stdatomic.h>
#define SIZE (1 << 19)      // about eleven seconds: a slow disk never costs audio
#define FRAMES 8192

struct OvInput {
    AudioUnit unit; OvEngine *engine; double rate; int channels, left, right;
    float *ring; _Atomic int64_t written, read, dropped;
    _Atomic uint32_t sequence; OvAnchor anchor;
    _Atomic float peak;
    AudioBufferList *list; float *scratch;
};

void ov_input_feed(OvInput *in, const float *l, const float *r, int32_t n, uint64_t host) {
    int64_t w = atomic_load_explicit(&in->written, memory_order_relaxed), rd = atomic_load_explicit(&in->read, memory_order_acquire);
    float pk = 0;
    if (w + n - rd <= SIZE) {
        for (int32_t i = 0; i < n; i++) { int64_t k = (w + i) & (SIZE - 1); in->ring[k * 2] = l[i]; in->ring[k * 2 + 1] = r[i]; }
        uint32_t q = atomic_load_explicit(&in->sequence, memory_order_relaxed);
        atomic_store_explicit(&in->sequence, q + 1, memory_order_relaxed); atomic_thread_fence(memory_order_release);
        in->anchor = (OvAnchor){ w, host };
        atomic_store_explicit(&in->sequence, q + 2, memory_order_release);
        atomic_store_explicit(&in->written, w + n, memory_order_release);
    } else atomic_fetch_add(&in->dropped, n);
    for (int32_t i = 0; i < n; i++) { float a = fabsf(l[i]), b = fabsf(r[i]); if (a > pk) pk = a; if (b > pk) pk = b; }
    if (pk > atomic_load_explicit(&in->peak, memory_order_relaxed)) atomic_store_explicit(&in->peak, pk, memory_order_relaxed);
    if (in->engine) ov_monitor_write(in->engine, l, r, n);
}
OvInput *ov_input_create_fed(OvEngine *engine, double rate) {
    OvInput *in = calloc(1, sizeof *in); in->engine = engine; in->rate = rate; in->ring = calloc(SIZE * 2, 4);
    if (engine) ov_monitor_configure(engine, rate);
    return in;
}

static OSStatus capture(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus, UInt32 n, AudioBufferList *io) {
    (void)io; OvInput *in = ref; if (n > FRAMES) return kAudioUnitErr_TooManyFramesToProcess;
    for (int c = 0; c < in->channels; c++) { in->list->mBuffers[c].mData = in->scratch + c * FRAMES; in->list->mBuffers[c].mDataByteSize = n * 4; }
    OSStatus s = AudioUnitRender(in->unit, flags, ts, bus, n, in->list);
    if (s) return s;
    const float *l = in->scratch + in->left * FRAMES, *r = in->scratch + (in->right < 0 ? in->left : in->right) * FRAMES;
    ov_input_feed(in, l, r, (int32_t)n, ts->mHostTime);
    return noErr;
}

#define TRY(x) do { OSStatus e_ = (x); if (e_) { *status = e_; ov_input_destroy(in); return NULL; } } while (0)
OvInput *ov_input_create(OvEngine *engine, uint32_t device, int32_t left, int32_t right, int32_t *status) {
    OvInput *in = calloc(1, sizeof *in); in->engine = engine; *status = 0;
    AudioComponentDescription d = { kAudioUnitType_Output, kAudioUnitSubType_HALOutput, kAudioUnitManufacturer_Apple, 0, 0 };
    TRY(AudioComponentInstanceNew(AudioComponentFindNext(NULL, &d), &in->unit));
    UInt32 on = 1, off = 0, size = sizeof(AudioStreamBasicDescription), most = FRAMES;
    TRY(AudioUnitSetProperty(in->unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, 4));
    TRY(AudioUnitSetProperty(in->unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, 4));
    TRY(AudioUnitSetProperty(in->unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, 4));
    AudioStreamBasicDescription hw = { 0 };
    TRY(AudioUnitGetProperty(in->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hw, &size));
    if (hw.mChannelsPerFrame == 0 || hw.mSampleRate <= 0) TRY(kAudioUnitErr_FormatNotSupported);
    in->rate = hw.mSampleRate; in->channels = hw.mChannelsPerFrame;
    in->left = left >= 0 && left < in->channels ? left : 0; in->right = right < in->channels ? right : -1;
    AudioStreamBasicDescription f = { in->rate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, in->channels, 32, 0 };
    TRY(AudioUnitSetProperty(in->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &f, sizeof f));
    TRY(AudioUnitSetProperty(in->unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &most, 4));
    in->ring = calloc(SIZE * 2, 4); in->scratch = calloc((size_t)in->channels * FRAMES, 4);
    in->list = calloc(1, sizeof(AudioBufferList) + in->channels * sizeof(AudioBuffer)); in->list->mNumberBuffers = in->channels;
    for (int c = 0; c < in->channels; c++) in->list->mBuffers[c].mNumberChannels = 1;
    AURenderCallbackStruct cb = { capture, in };
    TRY(AudioUnitSetProperty(in->unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb, sizeof cb));
    TRY(AudioUnitInitialize(in->unit));
    if (engine) ov_monitor_configure(engine, in->rate);
    return in;
}
int32_t ov_input_start(OvInput *in) { return !in->unit ? 0 : AudioOutputUnitStart(in->unit); }
void ov_input_destroy(OvInput *in) {
    if (!in) return;
    if (in->unit) { AudioOutputUnitStop(in->unit); AudioUnitUninitialize(in->unit); AudioComponentInstanceDispose(in->unit); }
    free(in->ring); free(in->scratch); free(in->list); free(in);
}
double ov_input_rate(OvInput *in) { return in->rate; }
int32_t ov_input_read(OvInput *in, float *out, int32_t most) {
    int64_t r = atomic_load_explicit(&in->read, memory_order_relaxed), n = atomic_load_explicit(&in->written, memory_order_acquire) - r;
    if (n > most) n = most;
    for (int64_t i = 0; i < n; i++) { int64_t k = (r + i) & (SIZE - 1); out[i * 2] = in->ring[k * 2]; out[i * 2 + 1] = in->ring[k * 2 + 1]; }
    atomic_store_explicit(&in->read, r + n, memory_order_release); return (int32_t)n;
}
OvAnchor ov_input_anchor(OvInput *in) {
    OvAnchor a; uint32_t x, y;
    do { x = atomic_load_explicit(&in->sequence, memory_order_acquire); a = in->anchor; atomic_thread_fence(memory_order_acquire);
         y = atomic_load_explicit(&in->sequence, memory_order_relaxed); } while (x != y || (x & 1));
    return a;
}
float ov_input_take_peak(OvInput *in) { return atomic_exchange(&in->peak, 0); }
int64_t ov_input_dropped(OvInput *in) { return atomic_load(&in->dropped); }
