// In-process MP3 decoding and PCM conversion for the iOS and macOS plugin.
//
// The same C code as the Android plugin (android/src/main/cpp), without the
// JNI glue, so MP3 decodes to the same samples as on Android (bit for bit on
// arm64).

#ifndef AUDIO_DECODER_NATIVE_H
#define AUDIO_DECODER_NATIVE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct adn_mp3 adn_mp3;

/// Opens an MP3 file; NULL when dr_mp3 cannot decode it.
adn_mp3* adn_mp3_open(const char* path);
uint32_t adn_mp3_sample_rate(const adn_mp3* mp3);
uint32_t adn_mp3_channels(const adn_mp3* mp3);
/// Moves to an exact PCM frame; 0 when the frame lies past the end.
int adn_mp3_seek(adn_mp3* mp3, uint64_t frame);
/// Decodes up to max_frames frames of interleaved 16-bit PCM into out and
/// returns how many were written; 0 at the end of the stream.
size_t adn_mp3_read(adn_mp3* mp3, int16_t* out, size_t max_frames);
void adn_mp3_close(adn_mp3* mp3);

typedef struct adn_converter adn_converter;

/// Channel, sample-rate and bit-depth conversion of 16-bit PCM; NULL when
/// out of memory or an argument is invalid.
adn_converter* adn_converter_create(int source_rate, int source_channels,
                                    int output_rate, int output_channels,
                                    int output_bits);
/// Converts length bytes of 16-bit little-endian PCM. On success returns the
/// number of output bytes and points *out at them (valid until the next
/// call); -1 when out of memory.
long adn_converter_process(adn_converter* c, const uint8_t* in, size_t length,
                           const uint8_t** out);
/// Emits what the resampler still holds after the last chunk.
long adn_converter_finish(adn_converter* c, const uint8_t** out);
void adn_converter_destroy(adn_converter* c);

#ifdef __cplusplus
}
#endif

#endif
