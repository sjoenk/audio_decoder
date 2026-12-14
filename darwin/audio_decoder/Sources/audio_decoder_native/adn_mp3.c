// In-process MP3 decoding with dr_mp3, as in the Android plugin's
// native_mp3.c.
//
// AVFoundation trims the MP3 decoder delay inconsistently: decoding the same
// file twice can give lengths 529 frames apart, and MPEG-2 files come out
// over a thousand frames longer than on other platforms. dr_mp3 gives the
// same samples every time: on arm64 the same bytes as the Android plugin.

// No fused multiply-add, so the samples match the Android build (which
// compiles with -ffp-contract=off) bit for bit.
#pragma clang fp contract(off)
#pragma STDC FP_CONTRACT OFF

#define DR_MP3_IMPLEMENTATION
#include "dr_mp3.h"

#include <stdlib.h>
#include <string.h>

#include "audio_decoder_native.h"

// Delay of an MP3 decoder (528 samples of the synthesis filter bank plus one).
// A LAME/Xing header states the real delay and padding of the encoder, and
// dr_mp3 removes both. Without such a header Android's MediaCodec still drops
// the first 529 samples and adds 529 samples of silence at the end; the same
// is done here, so every platform gives the same length and alignment.
#define DECODER_DELAY_FRAMES 529

struct adn_mp3 {
    drmp3 mp3;
    // Silent frames still to emit after the last decoded frame.
    drmp3_uint32 trailingSilence;
};

adn_mp3* adn_mp3_open(const char* path) {
    adn_mp3* decoder = (adn_mp3*)calloc(1, sizeof(adn_mp3));
    if (decoder == NULL) return NULL;
    drmp3_bool32 ok = drmp3_init_file(&decoder->mp3, path, NULL);
    if (!ok || decoder->mp3.channels == 0 || decoder->mp3.sampleRate == 0) {
        if (ok) drmp3_uninit(&decoder->mp3);
        free(decoder);
        return NULL;
    }
    if (decoder->mp3.delayInPCMFrames == 0 && decoder->mp3.paddingInPCMFrames == 0) {
        // No LAME header. dr_mp3 applies the delay on read and seek.
        decoder->mp3.delayInPCMFrames = DECODER_DELAY_FRAMES;
        decoder->trailingSilence = DECODER_DELAY_FRAMES;
    }
    return decoder;
}

uint32_t adn_mp3_sample_rate(const adn_mp3* mp3) { return mp3->mp3.sampleRate; }

uint32_t adn_mp3_channels(const adn_mp3* mp3) { return mp3->mp3.channels; }

int adn_mp3_seek(adn_mp3* mp3, uint64_t frame) {
    return drmp3_seek_to_pcm_frame(&mp3->mp3, (drmp3_uint64)frame) ? 1 : 0;
}

size_t adn_mp3_read(adn_mp3* decoder, int16_t* out, size_t max_frames) {
    if (max_frames == 0) return 0;
    drmp3_uint64 read = drmp3_read_pcm_frames_s16(&decoder->mp3, (drmp3_uint64)max_frames, (drmp3_int16*)out);
    if (read < (drmp3_uint64)max_frames && decoder->trailingSilence > 0) {
        drmp3_uint64 silence = (drmp3_uint64)max_frames - read;
        if (silence > decoder->trailingSilence) silence = decoder->trailingSilence;
        memset(out + read * decoder->mp3.channels, 0, (size_t)(silence * decoder->mp3.channels * sizeof(int16_t)));
        decoder->trailingSilence -= (drmp3_uint32)silence;
        read += silence;
    }
    return (size_t)read;
}

void adn_mp3_close(adn_mp3* decoder) {
    if (decoder == NULL) return;
    drmp3_uninit(&decoder->mp3);
    free(decoder);
}
