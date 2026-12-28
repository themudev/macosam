//
//  AudioRing.h
//  macOSAudioMixer
//
//  Lock-free single-producer / single-consumer audio ring buffers and a fan-out that copies one
//  input device's audio into one ring per output. Used to move audio between Core Audio threads
//  with minimal latency (no AVAudioEngine tap / player queue in between).
//

#ifndef AudioRing_h
#define AudioRing_h

#include <stdint.h>
#include <stdbool.h>
#include <CoreAudio/CoreAudio.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct AudioRing AudioRing;
typedef struct AudioFanout AudioFanout;

// MARK: Ring (SPSC)

AudioRing * _Nullable AudioRingCreate(uint32_t channels, uint32_t capacityFrames);
void AudioRingDestroy(AudioRing * _Nullable ring);

/// Real-time consumer. Fills a NON-interleaved float32 AudioBufferList with `frames` frames.
/// Returns `frames` if audio was delivered, 0 if the ring was still filling (buffers are zeroed).
/// If the ring holds far more than needed (clock drift) the oldest audio is dropped to keep latency low.
uint32_t AudioRingRender(AudioRing * _Nonnull ring, AudioBufferList * _Nonnull abl, uint32_t frames);

// MARK: Fan-out (one producer -> up to 16 rings)

#define AUDIO_FANOUT_MAX 16

AudioFanout * _Nullable AudioFanoutCreate(uint32_t channels);
void AudioFanoutDestroy(AudioFanout * _Nullable fanout);

/// Registers a ring. Returns its slot (0..15) or -1 if full. Not real-time safe (call from main).
int AudioFanoutAdd(AudioFanout * _Nonnull fanout, AudioRing * _Nonnull ring);
void AudioFanoutRemove(AudioFanout * _Nonnull fanout, int slot);
void AudioFanoutSetSilenced(AudioFanout * _Nonnull fanout, int slot, bool silenced);

/// Real-time producer: copies the first `channels` channels of an input buffer list (interleaved or not)
/// into every non-silenced ring. Never blocks. Returns the peak |sample| of the buffer.
float AudioFanoutPush(AudioFanout * _Nonnull fanout, const AudioBufferList * _Nonnull input);

#ifdef __cplusplus
}
#endif

#endif /* AudioRing_h */
