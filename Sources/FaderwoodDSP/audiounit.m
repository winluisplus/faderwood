#import "internal.h"
#import <AudioToolbox/AudioToolbox.h>

typedef struct {
    OvNode base;
    CFTypeRef unit, render, midi, pull;     // retained; only the blocks are touched while rendering
    BOOL instrument;
    float in[2][OV_BLOCK], out[2][OV_BLOCK];
    int64_t time;
    OvPlace place; int32_t changed; int64_t expected;       // what the plug-in is told while it renders
} Host;

static AUAudioUnitStatus fill(Host *h, AUAudioFrameCount frames, AudioBufferList *io) {
    for (UInt32 i = 0; i < io->mNumberBuffers; i++) {
        if (!io->mBuffers[i].mData) io->mBuffers[i].mData = h->in[i & 1];
        else memcpy(io->mBuffers[i].mData, h->in[i & 1], frames * 4);
        io->mBuffers[i].mDataByteSize = frames * 4;
    }
    return noErr;
}
static void process(OvNode *b, const OvSlot *slot, const OvContext *c, const OvEvent *ev, int count, float *L, float *R, int n) {
    (void)slot; Host *h = (Host *)b;
    if (c->place) {
        h->changed = c->place->playing != h->place.playing || c->place->position != h->expected;
        h->place = *c->place; h->expected = h->place.position + (h->place.playing ? n : 0);
    }
    __unsafe_unretained AUScheduleMIDIEventBlock midi = (__bridge AUScheduleMIDIEventBlock)h->midi;
    __unsafe_unretained AURenderBlock render = (__bridge AURenderBlock)h->render;
    if (midi) for (int i = 0; i < count; i++) {
        uint8_t bytes[3] = { ev[i].status, ev[i].data1, ev[i].data2 };
        int size = (ev[i].status & 0xF0) == 0xC0 || (ev[i].status & 0xF0) == 0xD0 ? 2 : 3;
        midi(AUEventSampleTimeImmediate + ev[i].offset, 0, size, bytes);
    }
    memcpy(h->in[0], L, n * 4); memcpy(h->in[1], R, n * 4);
    struct { UInt32 count; AudioBuffer b[2]; } list = { 2, { { 1, n * 4, h->out[0] }, { 1, n * 4, h->out[1] } } };
    AudioTimeStamp ts = { .mSampleTime = (Float64)h->time, .mFlags = kAudioTimeStampSampleTimeValid };
    AudioUnitRenderActionFlags flags = 0;
    AUAudioUnitStatus s = render(&flags, &ts, n, 0, (AudioBufferList *)&list, h->instrument ? nil : (__bridge AURenderPullInputBlock)h->pull);
    h->time += n;
    if (s != noErr) { if (h->instrument) { memset(L, 0, n * 4); memset(R, 0, n * 4); } return; }
    memcpy(L, list.b[0].mData, n * 4); memcpy(R, list.b[1].mData, n * 4);
}
static void reset(OvNode *b) { [(__bridge AUAudioUnit *)((Host *)b)->unit reset]; }
static void destroy(OvNode *b) {
    Host *h = (Host *)b;
    AUAudioUnit *unit = (__bridge AUAudioUnit *)h->unit;
    [unit deallocateRenderResources]; unit.musicalContextBlock = nil; unit.transportStateBlock = nil;
    if (h->midi) CFRelease(h->midi);
    CFRelease(h->render); CFRelease(h->pull); CFRelease(h->unit); free(h);
}
/// Plug-ins may look only once, when they get ready to play, so this comes first.
static void inform(Host *h, AUAudioUnit *unit) {
    h->place = (OvPlace){ .bpm = 120, .numerator = 4, .denominator = 4 };
    unit.musicalContextBlock = ^BOOL(double *tempo, double *numerator, NSInteger *denominator, double *beat, NSInteger *toNext, double *downbeat) {
        const OvPlace *p = &h->place;
        if (tempo) *tempo = p->bpm;
        if (numerator) *numerator = p->numerator;
        if (denominator) *denominator = p->denominator;
        if (beat) *beat = p->beat;
        if (toNext) *toNext = p->toNextBeat;
        if (downbeat) *downbeat = p->downbeat;
        return YES;
    };
    unit.transportStateBlock = ^BOOL(AUHostTransportStateFlags *flags, double *sample, double *cycleStart, double *cycleEnd) {
        const OvPlace *p = &h->place;
        if (flags) *flags = (h->changed ? AUHostTransportStateChanged : 0) | (p->playing ? AUHostTransportStateMoving : 0) | (p->cycling ? AUHostTransportStateCycling : 0);
        if (sample) *sample = p->position;
        if (cycleStart) *cycleStart = p->cycleStart;
        if (cycleEnd) *cycleEnd = p->cycleEnd;
        return YES;
    };
}
OvNode *ov_node_create_audio_unit(AUAudioUnit *unit, NSError **error) {
    Host *h = calloc(1, sizeof *h);
    inform(h, unit);
    if (![unit allocateRenderResourcesAndReturnError:error]) { unit.musicalContextBlock = nil; unit.transportStateBlock = nil; free(h); return NULL; }
    h->base = (OvNode){ OV_NODE_AUDIO_UNIT, process, reset, destroy };
    h->unit = CFBridgingRetain(unit);
    h->render = CFBridgingRetain([unit.renderBlock copy]);
    h->instrument = unit.componentDescription.componentType == kAudioUnitType_MusicDevice;
    if (unit.scheduleMIDIEventBlock) h->midi = CFBridgingRetain([unit.scheduleMIDIEventBlock copy]);
    AURenderPullInputBlock pull = ^AUAudioUnitStatus(AudioUnitRenderActionFlags *f, const AudioTimeStamp *t, AUAudioFrameCount frames, NSInteger bus, AudioBufferList *io) {
        return fill(h, frames, io);
    };
    h->pull = CFBridgingRetain([pull copy]);
    return &h->base;
}
