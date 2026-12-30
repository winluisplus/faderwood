#include "internal.h"
#include <AudioToolbox/AudioToolbox.h>

// Channels, in the order Atmos beds use: L R C LFE, sides, rears, then front and rear ceiling.
int32_t ov_spatial_channels(int32_t layout) { return layout == OV_SPATIAL_5_1 ? 6 : layout == OV_SPATIAL_7_1 ? 8 : layout == OV_SPATIAL_7_1_4 ? 12 : 2; }

static void share(float t, float *a, float *b) { t = ov_clamp(t, 0, 1) * 1.57079633f; *a = cosf(t); *b = sinf(t); }

/// How loud a sound at a point of the room is in every speaker. The squares always add up to one.
/// x: -1 left, 1 right. y: -1 back, 1 front. z: 0 at ear height, 1 on the ceiling.
void ov_spatial_gains(int32_t layout, float x, float y, float z, float *g) {
    memset(g, 0, ov_spatial_channels(layout) * sizeof(float));
    float left, right, l = 0, c = 0, r = 0, front, side, rear = 0, floor = 1, ceiling = 0;
    x = ov_clamp(x, -1, 1); y = ov_clamp(y, -1, 1);
    share((x + 1) * 0.5f, &left, &right);
    if (x < 0) share(x + 1, &l, &c); else share(x, &c, &r);
    if (layout == OV_SPATIAL_5_1 || y >= 0) share(1 - y, &front, &side); else { front = 0; share(-y, &side, &rear); }
    if (layout == OV_SPATIAL_7_1_4) share(z, &floor, &ceiling);
    g[0] = l * front * floor; g[1] = r * front * floor; g[2] = c * front * floor;
    g[4] = left * side * floor; g[5] = right * side * floor;
    if (layout == OV_SPATIAL_5_1) return;
    g[6] = left * rear * floor; g[7] = right * rear * floor;
    if (layout == OV_SPATIAL_7_1) return;
    float ahead, behind; share(0.5f - y, &ahead, &behind);
    g[8] = left * ahead * ceiling; g[9] = right * ahead * ceiling; g[10] = left * behind * ceiling; g[11] = right * behind * ceiling;
}

// MARK: headphones

// macOS places twelve speakers around the head. Its mixer asks for input; it is given what the engine just made.
struct OvBinaural { AudioUnit unit; const float *const *in; int32_t from; double time; int32_t delay; };

static OSStatus feed(void *ref, AudioUnitRenderActionFlags *f, const AudioTimeStamp *t, UInt32 bus, UInt32 n, AudioBufferList *io) {
    (void)f; (void)t; (void)bus; OvBinaural *b = ref;
    for (UInt32 c = 0; c < io->mNumberBuffers && c < 12; c++) memcpy(io->mBuffers[c].mData, b->in[c] + b->from, n * 4);
    return noErr;
}
OvBinaural *ov_binaural_create(void) {
    AudioComponentDescription d = { kAudioUnitType_Mixer, kAudioUnitSubType_SpatialMixer, kAudioUnitManufacturer_Apple, 0, 0 };
    AudioComponent k = AudioComponentFindNext(NULL, &d); if (!k) return NULL;
    OvBinaural *b = calloc(1, sizeof *b);
    if (AudioComponentInstanceNew(k, &b->unit)) { free(b); return NULL; }
    AudioUnit u = b->unit;
    AudioStreamBasicDescription a = { OV_SAMPLE_RATE, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, 12, 32, 0 }, o = a; o.mChannelsPerFrame = 2;
    AudioChannelLayout room = { .mChannelLayoutTag = kAudioChannelLayoutTag_Atmos_7_1_4 };
    UInt32 one = 1, most = 4096, how = kSpatializationAlgorithm_UseOutputType, bed = kSpatialMixerSourceMode_AmbienceBed, ears = kSpatialMixerOutputType_Headphones;
    AURenderCallbackStruct call = { feed, b };
    OSStatus bad = AudioUnitSetProperty(u, kAudioUnitProperty_ElementCount, kAudioUnitScope_Input, 0, &one, 4)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &a, sizeof a)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_AudioChannelLayout, kAudioUnitScope_Input, 0, &room, sizeof room)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &o, sizeof o)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_SpatialMixerOutputType, kAudioUnitScope_Global, 0, &ears, 4)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_SpatializationAlgorithm, kAudioUnitScope_Input, 0, &how, 4)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_SpatialMixerSourceMode, kAudioUnitScope_Input, 0, &bed, 4)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &most, 4)
        ?: AudioUnitSetProperty(u, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &call, sizeof call)
        ?: AudioUnitInitialize(u);
    if (bad) { ov_binaural_destroy(b); return NULL; }
    Float64 late = 0; UInt32 size = sizeof late;
    if (!AudioUnitGetProperty(u, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &late, &size)) b->delay = (int32_t)lround(late * OV_SAMPLE_RATE);
    return b;
}
void ov_binaural_destroy(OvBinaural *b) { if (b) { AudioUnitUninitialize(b->unit); AudioComponentInstanceDispose(b->unit); free(b); } }
int32_t ov_binaural_delay(const OvBinaural *b) { return b->delay; }
void ov_binaural_reset(OvBinaural *b) { AudioUnitReset(b->unit, kAudioUnitScope_Global, 0); b->time = 0; }
void ov_binaural_render(OvBinaural *b, const float *const *in, float *left, float *right, int32_t frames) {
    b->in = in;
    for (int32_t at = 0; at < frames;) {
        int32_t n = frames - at > 4096 ? 4096 : frames - at; b->from = at;
        struct { AudioBufferList list; AudioBuffer second; } out;
        out.list.mNumberBuffers = 2; out.list.mBuffers[0] = (AudioBuffer){ 1, n * 4, left + at }; (&out.list.mBuffers[0])[1] = (AudioBuffer){ 1, n * 4, right + at };
        AudioTimeStamp t = { .mSampleTime = b->time, .mFlags = kAudioTimeStampSampleTimeValid }; AudioUnitRenderActionFlags f = 0;
        if (AudioUnitRender(b->unit, &f, &t, 0, n, &out.list)) { memset(left + at, 0, n * 4); memset(right + at, 0, n * 4); }
        else if (out.list.mBuffers[0].mData != left + at) { memcpy(left + at, out.list.mBuffers[0].mData, n * 4); memcpy(right + at, (&out.list.mBuffers[0])[1].mData, n * 4); }
        b->time += n; at += n;
    }
}
/// Twelve speakers folded into two.
void ov_spatial_fold(const float *const *in, float *left, float *right, int32_t frames) {
    for (int k = 0; k < frames; k++) {
        float c = in[2][k] * 0.7071f;
        left[k] = in[0][k] + c + 0.7071f * (in[4][k] + in[6][k] + in[8][k] + in[10][k]);
        right[k] = in[1][k] + c + 0.7071f * (in[5][k] + in[7][k] + in[9][k] + in[11][k]);
    }
}
