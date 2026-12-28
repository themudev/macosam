//
//  AudioRing.c
//  macOSAudioMixer
//

#include "AudioRing.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <os/lock.h>

#define MAX_CH 2

struct AudioRing {
    float *data[MAX_CH];
    uint32_t channels;
    uint32_t capacity;      // power of two
    uint32_t mask;
    _Atomic uint64_t writePos;
    _Atomic uint64_t readPos;
};

struct AudioFanout {
    os_unfair_lock lock;
    AudioRing *rings[AUDIO_FANOUT_MAX];
    atomic_bool silenced[AUDIO_FANOUT_MAX];
    uint32_t channels;
};

AudioRing *AudioRingCreate(uint32_t channels, uint32_t capacityFrames) {
    if (channels == 0 || channels > MAX_CH) return NULL;
    uint32_t cap = 1024;
    while (cap < capacityFrames) cap <<= 1;
    AudioRing *r = calloc(1, sizeof(AudioRing));
    if (!r) return NULL;
    r->channels = channels;
    r->capacity = cap;
    r->mask = cap - 1;
    for (uint32_t c = 0; c < channels; c++) {
        r->data[c] = calloc(cap, sizeof(float));
        if (!r->data[c]) { AudioRingDestroy(r); return NULL; }
    }
    atomic_init(&r->writePos, 0);
    atomic_init(&r->readPos, 0);
    return r;
}

void AudioRingDestroy(AudioRing *r) {
    if (!r) return;
    for (uint32_t c = 0; c < MAX_CH; c++) free(r->data[c]);
    free(r);
}

static void ringWrite(AudioRing *r, const float *const *src, const uint32_t *stride, uint32_t frames) {
    uint64_t w = atomic_load_explicit(&r->writePos, memory_order_relaxed);
    uint64_t rd = atomic_load_explicit(&r->readPos, memory_order_acquire);
    uint64_t freeFrames = r->capacity - (w - rd);
    uint32_t n = frames < freeFrames ? frames : (uint32_t)freeFrames;
    for (uint32_t c = 0; c < r->channels; c++) {
        float *dst = r->data[c];
        const float *s = src[c];
        uint32_t st = stride[c];
        for (uint32_t i = 0; i < n; i++) {
            dst[(w + i) & r->mask] = s[(uint64_t)i * st];
        }
    }
    atomic_store_explicit(&r->writePos, w + n, memory_order_release);
}

uint32_t AudioRingRender(AudioRing *r, AudioBufferList *abl, uint32_t frames) {
    uint64_t w = atomic_load_explicit(&r->writePos, memory_order_acquire);
    uint64_t rd = atomic_load_explicit(&r->readPos, memory_order_relaxed);
    uint64_t avail = w - rd;
    
    // Clock drift / stale audio after an engine restart: drop the oldest audio, keep latency small.
    if (avail > (uint64_t)frames * 4) {
        rd = w - (uint64_t)frames * 2;
        avail = (uint64_t)frames * 2;
    }
    
    if (avail < frames) {
        // Still filling (start-up or underrun): output silence, consume nothing.
        for (uint32_t b = 0; b < abl->mNumberBuffers; b++) {
            memset(abl->mBuffers[b].mData, 0, abl->mBuffers[b].mDataByteSize);
        }
        atomic_store_explicit(&r->readPos, rd, memory_order_release);
        return 0;
    }
    
    for (uint32_t b = 0; b < abl->mNumberBuffers; b++) {
        float *out = (float *)abl->mBuffers[b].mData;
        uint32_t src = b < r->channels ? b : 0;
        const float *in = r->data[src];
        for (uint32_t i = 0; i < frames; i++) {
            out[i] = in[(rd + i) & r->mask];
        }
        abl->mBuffers[b].mDataByteSize = frames * sizeof(float);
    }
    atomic_store_explicit(&r->readPos, rd + frames, memory_order_release);
    return frames;
}

// MARK: Fan-out

AudioFanout *AudioFanoutCreate(uint32_t channels) {
    if (channels == 0 || channels > MAX_CH) return NULL;
    AudioFanout *f = calloc(1, sizeof(AudioFanout));
    if (!f) return NULL;
    f->lock = OS_UNFAIR_LOCK_INIT;
    f->channels = channels;
    for (int i = 0; i < AUDIO_FANOUT_MAX; i++) atomic_init(&f->silenced[i], false);
    return f;
}

void AudioFanoutDestroy(AudioFanout *f) { free(f); }

int AudioFanoutAdd(AudioFanout *f, AudioRing *ring) {
    os_unfair_lock_lock(&f->lock);
    int slot = -1;
    for (int i = 0; i < AUDIO_FANOUT_MAX; i++) {
        if (f->rings[i] == NULL) { f->rings[i] = ring; atomic_store(&f->silenced[i], false); slot = i; break; }
    }
    os_unfair_lock_unlock(&f->lock);
    return slot;
}

void AudioFanoutRemove(AudioFanout *f, int slot) {
    if (slot < 0 || slot >= AUDIO_FANOUT_MAX) return;
    os_unfair_lock_lock(&f->lock);
    f->rings[slot] = NULL;
    os_unfair_lock_unlock(&f->lock);
}

void AudioFanoutSetSilenced(AudioFanout *f, int slot, bool silenced) {
    if (slot < 0 || slot >= AUDIO_FANOUT_MAX) return;
    atomic_store(&f->silenced[slot], silenced);
}

float AudioFanoutPush(AudioFanout *f, const AudioBufferList *in) {
    if (in->mNumberBuffers == 0) return 0;
    
    // Build a planar view of the first `channels` logical channels.
    const float *src[MAX_CH] = {0};
    uint32_t stride[MAX_CH] = {1, 1};
    uint32_t frames = 0;
    uint32_t logical = 0;
    for (uint32_t b = 0; b < in->mNumberBuffers && logical < f->channels; b++) {
        const AudioBuffer *buf = &in->mBuffers[b];
        uint32_t nch = buf->mNumberChannels ? buf->mNumberChannels : 1;
        uint32_t bufFrames = buf->mDataByteSize / (sizeof(float) * nch);
        if (!buf->mData || bufFrames == 0) continue;
        if (frames == 0 || bufFrames < frames) frames = bufFrames;
        for (uint32_t c = 0; c < nch && logical < f->channels; c++) {
            src[logical] = (const float *)buf->mData + c;
            stride[logical] = nch;
            logical++;
        }
    }
    if (logical == 0 || frames == 0) return 0;
    while (logical < f->channels) { src[logical] = src[0]; stride[logical] = stride[0]; logical++; }
    
    float peak = 0;
    for (uint32_t c = 0; c < f->channels; c++) {
        for (uint32_t i = 0; i < frames; i++) {
            float v = fabsf(src[c][(uint64_t)i * stride[c]]);
            if (v > peak) peak = v;
        }
    }
    
    // Never block the real-time thread: if main is (rarely) changing the sink list, skip this cycle.
    if (os_unfair_lock_trylock(&f->lock)) {
        for (int i = 0; i < AUDIO_FANOUT_MAX; i++) {
            if (f->rings[i] && !atomic_load_explicit(&f->silenced[i], memory_order_relaxed)) {
                ringWrite(f->rings[i], src, stride, frames);
            }
        }
        os_unfair_lock_unlock(&f->lock);
    }
    return peak;
}
