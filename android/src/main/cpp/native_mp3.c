// In-process MP3 decoding for the Android plugin.
//
// MediaCodec runs the MP3 decoder in a separate codec process and every
// buffer (one MP3 frame of 1152 samples) is a round trip to it: about 10,000
// per song, which a profile on a low-end phone showed to be most of the
// conversion time. dr_mp3 decodes in this process instead and hands out PCM
// in large chunks.

#define DR_MP3_IMPLEMENTATION
#include "dr_mp3.h"

#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// Delay of an MP3 decoder (528 samples of the synthesis filter bank plus one).
// A LAME/Xing header states the real delay and padding of the encoder, and
// dr_mp3 removes both. Without such a header Android's MediaCodec still drops
// the first 529 samples and adds 529 samples of silence at the end, keeping
// the length a whole number of MP3 frames. The same is done here, so the
// output matches MediaCodec's in length and alignment for every MP3.
#define DECODER_DELAY_FRAMES 529

typedef struct {
    drmp3 mp3;
    // Silent frames still to emit after the last decoded frame.
    drmp3_uint32 trailingSilence;
} NativeMp3;

static NativeMp3* fromHandle(jlong handle) {
    return (NativeMp3*)(intptr_t)handle;
}

// Opens the file and returns a handle, or 0 when it is not an MP3 stream
// dr_mp3 can decode (the caller then falls back to MediaCodec).
JNIEXPORT jlong JNICALL
Java_nl_silversoft_audio_1decoder_NativeMp3Decoder_nativeOpen(JNIEnv* env, jclass clazz, jstring path) {
    (void)clazz;
    const char* cPath = (*env)->GetStringUTFChars(env, path, NULL);
    if (cPath == NULL) return 0;
    NativeMp3* decoder = (NativeMp3*)calloc(1, sizeof(NativeMp3));
    if (decoder == NULL) {
        (*env)->ReleaseStringUTFChars(env, path, cPath);
        return 0;
    }
    drmp3_bool32 ok = drmp3_init_file(&decoder->mp3, cPath, NULL);
    (*env)->ReleaseStringUTFChars(env, path, cPath);
    if (!ok || decoder->mp3.channels == 0 || decoder->mp3.sampleRate == 0) {
        if (ok) drmp3_uninit(&decoder->mp3);
        free(decoder);
        return 0;
    }
    if (decoder->mp3.delayInPCMFrames == 0 && decoder->mp3.paddingInPCMFrames == 0) {
        // No LAME header. dr_mp3 applies the delay on read and seek.
        decoder->mp3.delayInPCMFrames = DECODER_DELAY_FRAMES;
        decoder->trailingSilence = DECODER_DELAY_FRAMES;
    }
    return (jlong)(intptr_t)decoder;
}

JNIEXPORT jint JNICALL
Java_nl_silversoft_audio_1decoder_NativeMp3Decoder_nativeSampleRate(JNIEnv* env, jclass clazz, jlong handle) {
    (void)env; (void)clazz;
    return (jint)fromHandle(handle)->mp3.sampleRate;
}

JNIEXPORT jint JNICALL
Java_nl_silversoft_audio_1decoder_NativeMp3Decoder_nativeChannels(JNIEnv* env, jclass clazz, jlong handle) {
    (void)env; (void)clazz;
    return (jint)fromHandle(handle)->mp3.channels;
}

// Moves to an exact PCM frame; false when the frame lies past the end.
JNIEXPORT jboolean JNICALL
Java_nl_silversoft_audio_1decoder_NativeMp3Decoder_nativeSeek(JNIEnv* env, jclass clazz, jlong handle, jlong frame) {
    (void)env; (void)clazz;
    if (frame < 0) return JNI_FALSE;
    return drmp3_seek_to_pcm_frame(&fromHandle(handle)->mp3, (drmp3_uint64)frame) ? JNI_TRUE : JNI_FALSE;
}

// Decodes up to maxFrames frames as interleaved little-endian 16-bit PCM into
// out and returns how many frames were written; 0 at the end of the stream.
JNIEXPORT jint JNICALL
Java_nl_silversoft_audio_1decoder_NativeMp3Decoder_nativeRead(
    JNIEnv* env, jclass clazz, jlong handle, jbyteArray out, jint maxFrames) {
    (void)clazz;
    NativeMp3* decoder = fromHandle(handle);
    jsize capacity = (*env)->GetArrayLength(env, out);
    jlong bytesPerFrame = (jlong)decoder->mp3.channels * 2;
    jlong frames = maxFrames;
    if (frames * bytesPerFrame > capacity) frames = capacity / bytesPerFrame;
    if (frames <= 0) return 0;

    // Every Android ABI is little-endian, so int16 samples are already in WAV
    // byte order.
    jbyte* bytes = (*env)->GetByteArrayElements(env, out, NULL);
    if (bytes == NULL) return 0;
    drmp3_uint64 read = drmp3_read_pcm_frames_s16(&decoder->mp3, (drmp3_uint64)frames, (drmp3_int16*)bytes);
    if (read < (drmp3_uint64)frames && decoder->trailingSilence > 0) {
        drmp3_uint64 silence = (drmp3_uint64)frames - read;
        if (silence > decoder->trailingSilence) silence = decoder->trailingSilence;
        memset(bytes + read * bytesPerFrame, 0, (size_t)(silence * bytesPerFrame));
        decoder->trailingSilence -= (drmp3_uint32)silence;
        read += silence;
    }
    (*env)->ReleaseByteArrayElements(env, out, bytes, 0);
    return (jint)read;
}

JNIEXPORT void JNICALL
Java_nl_silversoft_audio_1decoder_NativeMp3Decoder_nativeClose(JNIEnv* env, jclass clazz, jlong handle) {
    (void)env; (void)clazz;
    NativeMp3* decoder = fromHandle(handle);
    if (decoder == NULL) return;
    drmp3_uninit(&decoder->mp3);
    free(decoder);
}
