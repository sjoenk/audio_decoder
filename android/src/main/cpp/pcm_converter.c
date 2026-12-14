// Channel, sample-rate and bit-depth conversion of 16-bit PCM, in C.
//
// A port of PcmConverter.kt / LinearResampler.kt that produces byte-for-byte
// the same output (native_mp3_test compares both on the device). On a Moto
// e32 the Kotlin version cost about two thirds of a resampling conversion
// once MP3 decoding moved in process.
//
// Built with -ffp-contract=off so the interpolation rounds exactly like the
// JVM's double arithmetic.

#include <jni.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int sourceChannels;
    int outputChannels;
    int outputBits;
    int resample;          // 0 when the sample rates are equal
    double step;           // source frames per output frame
    double srcPos;
    int hasLastFrame;
    int16_t* lastFrame;    // outputChannels samples
    int16_t* input;        // source samples, carried incomplete frame first
    size_t inputCap;
    size_t carried;        // samples of an incomplete frame at the start of input
    int16_t* mixed;
    size_t mixedCap;
    int16_t* resampled;
    size_t resampledCap;
    int hasPendingByte;
    uint8_t pendingByte;
} Converter;

static int ensure(int16_t** buf, size_t* cap, size_t need) {
    if (*cap >= need) return 1;
    int16_t* grown = (int16_t*)realloc(*buf, need * sizeof(int16_t));
    if (grown == NULL) return 0;
    *buf = grown;
    *cap = need;
    return 1;
}

static int16_t clamp16(int v) {
    return (int16_t)(v < -32768 ? -32768 : (v > 32767 ? 32767 : v));
}

// LinearResampler.process: returns output frames written to c->resampled, or -1.
static long resampleChunk(Converter* c, const int16_t* chunk, long frames, int isLast) {
    int ch = c->outputChannels;
    if (frames == 0 && !c->hasLastFrame) return 0;
    long maxFrames = (long)((double)(frames + 1) / c->step) + 2;
    if (!ensure(&c->resampled, &c->resampledCap, (size_t)maxFrames * ch)) return -1;

    long outFrames = 0;
    for (;;) {
        double fl = floor(c->srcPos);
        long idx0 = (long)fl;
        long idx1 = idx0 + 1;
        if (idx0 >= frames) break;
        if (idx1 >= frames && !isLast) break;

        double frac = c->srcPos - (double)idx0;
        int16_t* out = c->resampled + outFrames * ch;
        for (int k = 0; k < ch; k++) {
            int s0 = idx0 < 0 ? (c->hasLastFrame ? c->lastFrame[k] : 0) : chunk[idx0 * ch + k];
            int s1 = idx1 >= frames ? s0 : chunk[idx1 * ch + k];
            double v = (double)s0 + (double)(s1 - s0) * frac;
            // Kotlin's Double.toInt() truncates toward zero; v stays within
            // the int range here, so the C cast does the same.
            out[k] = clamp16((int)v);
        }
        outFrames++;
        c->srcPos += c->step;
    }

    if (frames > 0) {
        memcpy(c->lastFrame, chunk + (frames - 1) * ch, (size_t)ch * sizeof(int16_t));
        c->hasLastFrame = 1;
        c->srcPos -= (double)frames;
    }
    return outFrames;
}

// Writes count samples at the output bit depth into out; returns bytes written.
static size_t encode(const Converter* c, const int16_t* s, size_t count, uint8_t* out) {
    switch (c->outputBits) {
        case 16:
            memcpy(out, s, count * 2);  // every Android ABI is little-endian
            return count * 2;
        case 8:
            for (size_t i = 0; i < count; i++) {
                int v = s[i] / 256 + 128;
                out[i] = (uint8_t)(v < 0 ? 0 : (v > 255 ? 255 : v));
            }
            return count;
        case 24:
            for (size_t i = 0; i < count; i++) {
                int32_t v = (int32_t)s[i] * 256;
                out[i * 3] = (uint8_t)v;
                out[i * 3 + 1] = (uint8_t)(v >> 8);
                out[i * 3 + 2] = (uint8_t)(v >> 16);
            }
            return count * 3;
        default:  // 32
            for (size_t i = 0; i < count; i++) {
                int32_t v = (int32_t)s[i] * 65536;
                out[i * 4] = (uint8_t)v;
                out[i * 4 + 1] = (uint8_t)(v >> 8);
                out[i * 4 + 2] = (uint8_t)(v >> 16);
                out[i * 4 + 3] = (uint8_t)(v >> 24);
            }
            return count * 4;
    }
}

static Converter* fromHandle(jlong handle) { return (Converter*)(intptr_t)handle; }

JNIEXPORT jlong JNICALL
Java_nl_silversoft_audio_1decoder_NativePcmConverter_nativeCreate(
    JNIEnv* env, jclass clazz, jint sourceRate, jint sourceChannels,
    jint outputRate, jint outputChannels, jint outputBits) {
    (void)env; (void)clazz;
    Converter* c = (Converter*)calloc(1, sizeof(Converter));
    if (c == NULL) return 0;
    c->sourceChannels = sourceChannels;
    c->outputChannels = outputChannels;
    c->outputBits = outputBits;
    c->resample = sourceRate != outputRate;
    c->step = (double)sourceRate / (double)outputRate;
    c->lastFrame = (int16_t*)calloc((size_t)outputChannels, sizeof(int16_t));
    if (c->lastFrame == NULL) { free(c); return 0; }
    return (jlong)(intptr_t)c;
}

// Converts length bytes of 16-bit little-endian PCM from in and writes the
// result to out. Returns the number of bytes written, or -1 when out is too
// small or memory ran out.
JNIEXPORT jint JNICALL
Java_nl_silversoft_audio_1decoder_NativePcmConverter_nativeProcess(
    JNIEnv* env, jclass clazz, jlong handle, jbyteArray in, jint length, jbyteArray out) {
    (void)clazz;
    Converter* c = fromHandle(handle);
    jbyte* inBytes = (*env)->GetPrimitiveArrayCritical(env, in, NULL);
    if (inBytes == NULL) return -1;
    const uint8_t* src = (const uint8_t*)inBytes;

    // Read samples after the carried incomplete frame, joining a byte left
    // over from the previous chunk.
    size_t total = c->carried + ((size_t)length + (c->hasPendingByte ? 1 : 0)) / 2;
    if (!ensure(&c->input, &c->inputCap, total + 1)) {
        (*env)->ReleasePrimitiveArrayCritical(env, in, inBytes, JNI_ABORT);
        return -1;
    }
    size_t count = c->carried;
    size_t offset = 0;
    if (c->hasPendingByte && length > 0) {
        c->input[count++] = (int16_t)((uint16_t)c->pendingByte | ((uint16_t)src[0] << 8));
        c->hasPendingByte = 0;
        offset = 1;
    }
    size_t whole = ((size_t)length - offset) / 2;
    memcpy(c->input + count, src + offset, whole * 2);
    count += whole;
    offset += whole * 2;
    if (offset < (size_t)length) {
        c->pendingByte = src[offset];
        c->hasPendingByte = 1;
    }
    (*env)->ReleasePrimitiveArrayCritical(env, in, inBytes, JNI_ABORT);

    long frames = (long)(count / (size_t)c->sourceChannels);

    // Channel conversion.
    const int16_t* samples = c->input;
    size_t sampleCount = (size_t)frames * c->sourceChannels;
    if (c->sourceChannels != c->outputChannels) {
        size_t n = (size_t)frames * c->outputChannels;
        if (!ensure(&c->mixed, &c->mixedCap, n + 1)) return -1;
        const int16_t* in16 = c->input;
        int16_t* dst = c->mixed;
        if (c->outputChannels < c->sourceChannels) {
            for (long f = 0; f < frames; f++) {
                int64_t sum = 0;
                for (int k = 0; k < c->sourceChannels; k++) sum += in16[k];
                int64_t avg = sum / c->sourceChannels;
                int16_t v = (int16_t)(avg < -32768 ? -32768 : (avg > 32767 ? 32767 : avg));
                for (int k = 0; k < c->outputChannels; k++) dst[k] = v;
                in16 += c->sourceChannels;
                dst += c->outputChannels;
            }
        } else {
            for (long f = 0; f < frames; f++) {
                for (int k = 0; k < c->outputChannels; k++) {
                    dst[k] = in16[k < c->sourceChannels ? k : 0];
                }
                in16 += c->sourceChannels;
                dst += c->outputChannels;
            }
        }
        samples = c->mixed;
        sampleCount = n;
    }

    if (c->resample) {
        long outFrames = resampleChunk(c, samples, frames, 0);
        if (outFrames < 0) return -1;
        samples = c->resampled;
        sampleCount = (size_t)outFrames * c->outputChannels;
    }

    size_t needed = sampleCount * (size_t)(c->outputBits / 8);
    jsize outCap = (*env)->GetArrayLength(env, out);
    size_t written = 0;
    if (needed <= (size_t)outCap) {
        jbyte* outBytes = (*env)->GetPrimitiveArrayCritical(env, out, NULL);
        if (outBytes == NULL) return -1;
        written = encode(c, samples, sampleCount, (uint8_t*)outBytes);
        (*env)->ReleasePrimitiveArrayCritical(env, out, outBytes, 0);
    }

    // Keep the incomplete frame for the next chunk.
    size_t used = (size_t)frames * c->sourceChannels;
    c->carried = count - used;
    memmove(c->input, c->input + used, c->carried * sizeof(int16_t));
    return needed <= (size_t)outCap ? (jint)written : -1;
}

// Emits what the resampler still holds after the last chunk.
JNIEXPORT jint JNICALL
Java_nl_silversoft_audio_1decoder_NativePcmConverter_nativeFinish(
    JNIEnv* env, jclass clazz, jlong handle, jbyteArray out) {
    (void)clazz;
    Converter* c = fromHandle(handle);
    if (!c->resample) return 0;
    long outFrames = resampleChunk(c, NULL, 0, 1);
    if (outFrames < 0) return -1;
    size_t count = (size_t)outFrames * c->outputChannels;
    size_t needed = count * (size_t)(c->outputBits / 8);
    if (needed > (size_t)(*env)->GetArrayLength(env, out)) return -1;
    jbyte* outBytes = (*env)->GetPrimitiveArrayCritical(env, out, NULL);
    if (outBytes == NULL) return -1;
    size_t written = encode(c, c->resampled, count, (uint8_t*)outBytes);
    (*env)->ReleasePrimitiveArrayCritical(env, out, outBytes, 0);
    return (jint)written;
}

JNIEXPORT void JNICALL
Java_nl_silversoft_audio_1decoder_NativePcmConverter_nativeDestroy(JNIEnv* env, jclass clazz, jlong handle) {
    (void)env; (void)clazz;
    Converter* c = fromHandle(handle);
    if (c == NULL) return;
    free(c->lastFrame);
    free(c->input);
    free(c->mixed);
    free(c->resampled);
    free(c);
}
