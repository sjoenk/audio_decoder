## 0.9.4

A patch release with two fixes for missing system components. The API is the same as 0.9.3. 0.8.2 and 0.7.5 have the same fixes.

**Linux**

* M4A output falls back to `fdkaacenc` or `voaacenc` when gst-libav's `avenc_aac` is not installed, and fails before decoding with a clear message when no AAC encoder is available. The requested bit rate is applied to whichever encoder is used. Based on the fallback by Jinwoo Lee (@potatosalad775).
* The README's install line includes `gstreamer1.0-libav`.

**Windows**

* Apps start on Windows N editions without the Media Feature Pack. The plugin's calls then fail with a message that says to install it.

## 0.9.3

Nothing breaks for apps in this release. Platform implementations that extend `AudioDecoderPlatform` need a small change; see below.

**New**

* **Cancel a running call.** Every conversion, trim and waveform method takes a `cancelToken`. Calling `AudioCancelToken.cancel()` stops the call, which then fails with an `AudioDecoderException` whose `isCancelled` is true (code `CANCELLED`), and removes a file it was writing. A token that is already cancelled fails the call before it starts. On web the browser cannot stop decoding, so the call fails once decoding is done.
* **Progress for every long-running method.** `getWaveform`, `getWaveformBytes`, `convertToWav`, `convertToM4a`, `convertToWavBytes` and `convertToM4aBytes` take an `onProgress` callback too, like `convertTo`, `trim` and their bytes versions since 0.9.2.

**Improvements**

* iOS and macOS: the Swift package depends on Flutter's `FlutterFramework` package, as Flutter 3.41 and later expect, so Flutter no longer warns about it and the plugin builds after the Flutter framework.
* Linux: a cancel also stops the AAC encoder of an M4A conversion.
* The example app has a "Progress & cancel" section: three minutes of audio converted to M4A with `convertTo`, with the progress and a Cancel button.
* The README and API documentation cover progress, cancelling and the format settings.

**For platform implementations**

If you do not extend `AudioDecoderPlatform` yourself, nothing here affects you.

* `getWaveform` and `getWaveformBytes` take `onProgress` and `cancelToken`, and `convertTo`, `convertToBytes`, `trim` and `trimBytes` take `cancelToken`. An override has to add these named parameters.
* `AudioDecoder.convertToWav`, `convertToM4a` and their bytes versions now call `convertTo` and `convertToBytes`, whose default implementations still call the old methods.
* Native code gets a `cancel` call with the `progressId` of the call to stop, and answers a stopped call with the error code `CANCELLED`.
* 1.0.0 will also remove `trimAudio` and `trimAudioBytes` from `AudioDecoderPlatform`. Override `trim` and `trimBytes` instead.

## 0.9.2

Nothing breaks in this release. A few names are deprecated and will be removed in 1.0.0; see **Coming in 1.0.0** below.

**New**

* **Format settings for every output format** (#13). `convertTo` and `convertToBytes` take the output format as an `AudioFormat`, with settings for it in `WavOptions` (bit depth, header) or `M4aOptions` (bit rate). M4A output can now change the sample rate, channel count and bit rate, which `convertToM4a` could not.
* **Progress callback** (#16). `convertTo`, `convertToBytes`, `trim` and `trimBytes` take an `onProgress` callback that receives the progress from 0.0 to 1.0, at most once per percent, and 1.0 when the call succeeds. On web, where the browser decodes in one step, it only reports 1.0.
* `trim(input, output, start: ..., end: ...)` replaces `trimAudio`, with `start` and `end` as named parameters like the bytes API.
* `trimBytes(..., outputFormat: AudioFormat.m4a)` replaces `trimAudioBytes`, with the new `AudioFormat` enum instead of the strings `'wav'` and `'m4a'`.
* `AudioDecoderException` replaces `AudioConversionException`. The old name is an alias of the same class, so existing `catch` clauses keep working.
* `AudioDecoderException.code` holds the platform's error code (such as `CONVERSION_ERROR` or `INVALID_ARGUMENTS`), and the constructor is `const`.
* `AudioInfo` has value equality (`==` and `hashCode`).

**Improvements**

* `trim` and `trimBytes` reject a negative `start`, or an `end` that is not after `start`, with an `ArgumentError` before anything is decoded. Each platform used to report this in its own way.
* Invalid arguments are reported through the returned `Future`. `convertToWav`, `convertToWavBytes`, `getWaveform` and `getWaveformBytes` used to throw their `ArgumentError` synchronously.
* A reply from native code that cannot be read fails with an `AudioDecoderException` instead of a `TypeError`.
* iOS and macOS encode M4A with AVAssetReader and AVAssetWriter instead of the AVAssetExportSession preset, so the sample rate, channel count and bit rate can be chosen. Without settings the output keeps the source's sample rate and channels, as before, up to 48 kHz and two channels.
* Windows: `convertToM4a` goes through the same streaming encoder as `trimAudio` to M4A.
* The API documentation says which methods are not available on web, and documents the methods of `AudioDecoderPlatform`.
* For platform implementations: `AudioDecoderPlatform` has `convertTo`, `convertToBytes`, `trim` and `trimBytes`. Their default implementations call the existing methods, so implementations written for 0.9.1 keep working, without progress and M4A settings.

**Coming in 1.0.0**

1.0.0 removes the names deprecated in this release, and nothing else in the API breaks. Your IDE already shows a warning with the new form for each of them, so once those warnings are gone, moving to 1.0.0 needs no further changes. `convertToWav`, `convertToM4a` and their bytes versions stay.

| Deprecated in 0.9.2 | Use instead |
|---|---|
| `trimAudio(input, output, start, end)` | `trim(input, output, start: start, end: end)` |
| `trimAudioBytes(..., outputFormat: 'm4a')` | `trimBytes(..., outputFormat: AudioFormat.m4a)` |
| `AudioConversionException` | `AudioDecoderException` (the same class) |
| `AudioDecoder()` | Nothing: call the static methods directly |

## 0.9.1

* **Android: built-in Kotlin, no Kotlin Gradle Plugin.** The plugin no longer applies the Kotlin Gradle Plugin (KGP) or puts it on its build classpath, so Flutter no longer warns that it "applies Kotlin Gradle Plugin (KGP)" (future Flutter versions will refuse such plugins). With AGP 9, AGP compiles the plugin's Kotlin itself; on AGP 8, or with `android.builtInKotlin=false`, the Flutter Gradle Plugin applies the app's KGP to it. Kotlin still targets JVM 17, minSdk is still 24, and nothing changes on devices.
* Requires Flutter 3.44 or later, the first version whose Gradle plugin applies KGP to plugins that do not apply it themselves. Older Flutter versions keep resolving to 0.9.0.
* The example app uses built-in Kotlin too.

## 0.9.0

* **Android is much faster on low-end phones.** Measured on a Moto e32 with a 4:26 MP3 (44.1 kHz stereo), profile build, same run:

  | | MediaCodec | 0.9.0 |
  |---|---|---|
  | MP3 → WAV | 61 s | 1.5 s |
  | MP3 → WAV, 22.05 kHz mono | 64 s | 1.6 s |
  | MP3 `getWaveform` | 68 s | 3.2 s |
  | WAV → M4A (old vs new encoder loop) | 136 s | 24 s |

  * MP3 is decoded in process with [dr_mp3](https://github.com/mackron/dr_libs) (public domain / MIT-0) instead of MediaCodec, which costs a buffer round trip per 26 ms frame. The output has the same length and alignment as MediaCodec's (encoder delay and padding removed, from the LAME header when there is one) and differs from it by a few LSB, as any two MP3 decoders do (78–86 dB SNR on the test files, 76.6 dB on music). If the library or a file cannot be opened, MediaCodec is used.
  * `trimAudio` on an MP3 cuts at the exact sample.
  * Channel mixing, resampling and bit-depth conversion run in C, with byte-for-byte the same output as before.
  * The MediaCodec decoder loop keeps every free input buffer filled instead of waiting for one output buffer per input buffer; the AAC encoder loop of `convertToM4a` no longer waits on the encoder for every frame.
  * WAV output is written through a 256 KB buffer, and decode jobs run on reused threads just below normal priority (nice 9), so the UI and audio threads come first.
  * The plugin now builds a small native library (~60 KB per ABI) with the Android NDK 28.2.
* **iOS and macOS: MP3 decodes to the same samples every time.** AVFoundation trimmed the MP3 decoder delay inconsistently (the same file decoded to lengths 529 frames apart from one call to the next, and MPEG-2 files came out over a thousand frames too long). `convertToWav`, `trimAudio` to WAV and `getWaveform` now decode MP3 with the same dr_mp3 and conversion code as Android, so the output matches Android's, byte for byte on arm64. `trimAudio` on an MP3 cuts at the exact sample here too. It is also faster: a 4:26 MP3 converts to WAV in 0.2 s instead of 0.45 s on an iPhone 17 Pro.
* Android: `convertToWav`, `convertToM4a` and `trimAudio` use the sample rate and channel count the decoder actually outputs, which can differ from the container (e.g. HE-AAC, parametric stereo). Decoders that output float PCM are converted to 16-bit.
* Android: decoder output in 8, 24 or 32-bit integer PCM (for example 24-bit WAV or FLAC on Android 12 and later) is converted to 16-bit. 0.8.x treated such output as 16-bit and wrote a corrupt file. Any other encoding, or a decoder that changes its output format mid-stream, now fails with an error.
* **Android Gradle Plugin 9 with built-in Kotlin** (#51, #52 by @MjnMixael) — the Kotlin Gradle Plugin is only applied when AGP does not compile Kotlin itself, so apps can turn on `android.builtInKotlin`.
* **Fix `OutOfMemoryError` on Android for long recordings** (#49) — `convertToM4a` collected the entire decoded track before encoding started, so a three hour file needed ~1.9 GB of PCM in memory and crashed on the Android heap limit. Decoding and AAC encoding now run interleaved, keeping peak memory independent of the audio duration.
  * `trimAudio` no longer buffers the trimmed range either (both the M4A and the WAV output path stream to disk), on Android and Windows.
  * `getWaveform` / `getWaveformBytes` fold RMS energy into a bounded set of buckets while decoding instead of collecting every sample — the old Android path stored boxed `Short` values (~16 bytes per sample) and ran out of memory well before an hour of audio. Implemented on Android, iOS, macOS, Linux and Windows.
  * For files long enough to exceed the bucket resolution the waveform is now approximated: values stay within ~0.001 of the previous result for regular material, while an extremely short and loud transient can spread into one neighbouring window.
* Windows: `trimAudio` no longer decodes the input twice for WAV output.
* Linux: a file GStreamer cannot decode now fails with an error instead of hanging, method channel replies are sent from the main thread, and the plugin links libstdc++ statically so its errors no longer abort the app under Flutter 3.50.
* Windows: googletest 1.17 for the plugin's unit tests, which CMake 4 requires.
* Requires Flutter 3.38 / Dart 3.10 or later.
* Android: M4A timestamps are derived from the running frame count instead of accumulated per-buffer deltas, which drifted on long recordings; the encoder, muxer and extractor are now released on failure and a partially written output file is removed.

## 0.8.2

A patch release with the fixes from 0.9.x that need no new API and no newer Flutter. The API is the same as 0.8.1. 0.9.x is faster on Android (native MP3 decoding) and adds new API; see its changelog.

**Android**

* **Fix `OutOfMemoryError` for long recordings** (#49). `convertToM4a` collected the entire decoded track before encoding started, so a three hour file needed ~1.9 GB of PCM in memory and crashed on the heap limit. Decoding and AAC encoding now run interleaved, keeping peak memory independent of the audio duration. `trimAudio` no longer buffers the trimmed range either.
* **Android Gradle Plugin 9 with built-in Kotlin** (#51, #52 by @MjnMixael). The Kotlin Gradle Plugin is only applied when AGP does not compile Kotlin itself, so apps can turn on `android.builtInKotlin`.
* Decoder output in 8, 24 or 32-bit integer PCM (for example 24-bit WAV or FLAC on Android 12 and later) is converted to 16-bit. 0.8.1 treated such output as 16-bit and wrote a corrupt file. Any other encoding, or a decoder that changes its output format mid-stream, now fails with an error.
* `convertToWav`, `convertToM4a` and `trimAudio` use the sample rate and channel count the decoder actually outputs, which can differ from the container (e.g. HE-AAC, parametric stereo). Decoders that output float PCM are converted to 16-bit.
* M4A timestamps are derived from the running frame count instead of accumulated per-buffer deltas, which drifted on long recordings. The encoder, muxer and extractor are released on failure and a partially written output file is removed.
* The AAC encoder loop of the M4A output no longer waits on the encoder for every frame: WAV to M4A of a 4.5 minute song took 136 s on a Moto e32, and 24 s now.
* The decoder loop keeps every free input buffer filled, conversion works on reused arrays (byte-for-byte the same output), WAV output is written through a 256 KB buffer, and decode jobs run on reused threads just below normal priority.

**iOS and macOS**

* **MP3 decodes to the same samples every time.** AVFoundation trimmed the MP3 decoder delay inconsistently (the same file decoded to lengths 529 frames apart from one call to the next, and MPEG-2 files came out over a thousand frames too long). `convertToWav`, `trimAudio` to WAV and `getWaveform` now decode MP3 with [dr_mp3](https://github.com/mackron/dr_libs) (public domain / MIT-0). `trimAudio` on an MP3 cuts at the exact sample. Other formats and M4A output still use AVFoundation.

**Linux**

* A file GStreamer cannot decode fails with an error instead of hanging, and method channel replies are sent from the main thread.
* The plugin links libstdc++ statically, so its errors no longer abort the app under Flutter 3.50.
* M4A output falls back to `fdkaacenc` or `voaacenc` when gst-libav's `avenc_aac` is not installed, and fails before decoding with a clear message when no AAC encoder is available.

**Windows**

* Apps start on Windows N editions without the Media Feature Pack; the plugin's calls then fail with a message that says to install it.
* `trimAudio` no longer decodes the input twice for WAV output, and no longer buffers the trimmed range.
* googletest 1.17 for the plugin's unit tests, which CMake 4 requires.

**All platforms**

* `getWaveform` / `getWaveformBytes` fold RMS energy into a bounded set of buckets while decoding instead of collecting every sample, so long files no longer run out of memory. For files long enough to exceed the bucket resolution the waveform is approximated: values stay within ~0.001 of the previous result for regular material.
* `convertToWav`, `convertToWavBytes`, `getWaveform` and `getWaveformBytes` report invalid arguments through the returned `Future` instead of throwing synchronously.
* A reply from native code that cannot be read fails with an `AudioConversionException` instead of a `TypeError`.

## 0.8.1

* **Fix `IndexOutOfBoundsException` on Android for long files** (#45) — `getWaveform` / `getWaveformBytes` crashed on medium-to-large audio (e.g. a 5-minute MP3) because the per-window offset `i * totalSamples` overflowed a 32-bit `Int` and wrapped to a negative index. The window bounds are now computed with 64-bit arithmetic.
* **Web: file-based methods reject their `Future` instead of throwing synchronously** — `convertToWav`, `convertToM4a`, `getAudioInfo`, `trimAudio`, and `getWaveform` are unsupported on web; the `UnsupportedError` is now delivered through the returned `Future`, so `await` / `.catchError` handle it consistently.
* Example app: file-based actions are disabled on web with an explanatory note, since they rely on `dart:io` (use the bytes-based API instead).

## 0.8.0

* **`WaveformNormalization` option** — opt into absolute amplitude scaling on `getWaveform` / `getWaveformBytes` to preserve loudness differences between tracks (useful for music apps that show several songs side by side).
  * `WaveformNormalization.perFile` (default) keeps the existing 0.7.x behavior: each waveform is rescaled so its loudest window equals 1.0.
  * `WaveformNormalization.absolute` divides by the maximum signed 16-bit PCM magnitude (32768), so a quiet recording stays visibly quieter than a loud one.
  * Implemented across all platforms: Android, iOS/macOS, Linux, Windows, Web.
* Validate `numberOfSamples` (`> 0`) on the public Dart API before dispatching to the platform.
* Fix cross-platform build failures (contributed by @navidicted):
  * **Linux**: add the missing forward `typedef`s for `G_DEFINE_TYPE` so the plugin compiles with GCC 15.2.1.
  * **Windows**: parenthesize `std::min` / `std::max` to avoid the MSVC `min`/`max` macro clash, cast `MF_SOURCE_READER_MEDIASOURCE` to `DWORD`, include `<cctype>` and `<flutter/encodable_value.h>`, and fix a `std::tolower` data-loss warning.

## 0.7.5

A patch release with the fixes from 0.8.x and 0.9.x that need no new API and no newer Flutter. The API is the same as 0.7.4. `WaveformNormalization` (0.8.0) and the new API and faster Android MP3 decoding of 0.9.x are not in it; see their changelogs.

**Fixes from 0.8.0 and 0.8.1**

* **Fix `IndexOutOfBoundsException` on Android for long files** (#45). `getWaveform` / `getWaveformBytes` crashed on medium-to-large audio (e.g. a 5-minute MP3) because a window offset overflowed a 32-bit `Int`.
* Windows: `trimAudio` on AAC (M4A) input no longer overshoots a WMF chunk boundary, and an empty trim window gives empty output.
* Linux: builds with GCC 15 (missing `typedef`s for `G_DEFINE_TYPE`).
* Windows: builds with current MSVC and Flutter (`std::min` / `std::max` macro clash, `DWORD` cast, missing includes, `std::tolower` warning).
* Web: file-based methods reject their `Future` instead of throwing synchronously.
* `numberOfSamples` of `getWaveform` / `getWaveformBytes` must be positive; 0 or a negative number used to crash or fail deep in platform code.

**Android**

* **Fix `OutOfMemoryError` for long recordings** (#49). `convertToM4a` collected the entire decoded track before encoding started, so a three hour file needed ~1.9 GB of PCM in memory and crashed on the heap limit. Decoding and AAC encoding now run interleaved, keeping peak memory independent of the audio duration. `trimAudio` no longer buffers the trimmed range either.
* **Android Gradle Plugin 9 with built-in Kotlin** (#51, #52 by @MjnMixael). The Kotlin Gradle Plugin is only applied when AGP does not compile Kotlin itself, so apps can turn on `android.builtInKotlin`.
* Decoder output in 8, 24 or 32-bit integer PCM (for example 24-bit WAV or FLAC on Android 12 and later) is converted to 16-bit. 0.7.4 treated such output as 16-bit and wrote a corrupt file. Any other encoding, or a decoder that changes its output format mid-stream, now fails with an error.
* `convertToWav`, `convertToM4a` and `trimAudio` use the sample rate and channel count the decoder actually outputs, which can differ from the container (e.g. HE-AAC, parametric stereo). Decoders that output float PCM are converted to 16-bit.
* M4A timestamps are derived from the running frame count instead of accumulated per-buffer deltas, which drifted on long recordings. The encoder, muxer and extractor are released on failure and a partially written output file is removed.
* The AAC encoder loop of the M4A output no longer waits on the encoder for every frame: WAV to M4A of a 4.5 minute song took 136 s on a Moto e32, and 24 s now.
* The decoder loop keeps every free input buffer filled, conversion works on reused arrays (byte-for-byte the same output), WAV output is written through a 256 KB buffer, and decode jobs run on reused threads just below normal priority.

**iOS and macOS**

* **MP3 decodes to the same samples every time.** AVFoundation trimmed the MP3 decoder delay inconsistently (the same file decoded to lengths 529 frames apart from one call to the next, and MPEG-2 files came out over a thousand frames too long). `convertToWav`, `trimAudio` to WAV and `getWaveform` now decode MP3 with [dr_mp3](https://github.com/mackron/dr_libs) (public domain / MIT-0). `trimAudio` on an MP3 cuts at the exact sample. Other formats and M4A output still use AVFoundation.

**Linux**

* A file GStreamer cannot decode fails with an error instead of hanging, and method channel replies are sent from the main thread.
* The plugin links libstdc++ statically, so its errors no longer abort the app under Flutter 3.50.
* M4A output falls back to `fdkaacenc` or `voaacenc` when gst-libav's `avenc_aac` is not installed, and fails before decoding with a clear message when no AAC encoder is available.

**Windows**

* Apps start on Windows N editions without the Media Feature Pack; the plugin's calls then fail with a message that says to install it.
* `trimAudio` no longer decodes the input twice for WAV output, and no longer buffers the trimmed range.
* googletest 1.17 for the plugin's unit tests, which CMake 4 requires.

**All platforms**

* `getWaveform` / `getWaveformBytes` fold RMS energy into a bounded set of buckets while decoding instead of collecting every sample, so long files no longer run out of memory. For files long enough to exceed the bucket resolution the waveform is approximated: values stay within ~0.001 of the previous result for regular material.
* `convertToWav`, `convertToWavBytes`, `getWaveform` and `getWaveformBytes` report invalid arguments through the returned `Future` instead of throwing synchronously.
* A reply from native code that cannot be read fails with an `AudioConversionException` instead of a `TypeError`.

## 0.7.4

* **Swift Package Manager support** for iOS and macOS — plugin can now be consumed via SPM in addition to CocoaPods.
* Add Apple privacy manifest (`PrivacyInfo.xcprivacy`) for iOS 17+ compliance.
* Restyle example app waveform widget with responsive `AspectRatio` layout.
* Replace pub.dev screenshot with package logo.
* Documentation and code cleanup (formatter unification, constant extraction, CHANGELOG correction).

## 0.7.3

* **Documentation & presentation improvements** (no API changes)
  * Added screenshot of example app with waveform visualization for pub.dev.
  * Redesigned example app with Material 3 design system (color-coded status, modern buttons, gradient waveform).
  * Enhanced code documentation with helpful comments at all API call sites.
  * Added pub.dev quality badges (license, pub points, likes) to README.

## 0.7.2

* **Android: streaming resampling** — replace in-memory resampling with chunk-based streaming to avoid OOM on large files.
* Fix trailing sample loss when EOS arrives on an empty MediaCodec buffer.
* Pre-allocate resampler output buffer instead of using `ByteArrayOutputStream` to reduce GC pressure.
* Cap maximum target sample rate at 384 kHz to prevent pathological allocations.
* Add `MAX_WAV_DATA_SIZE` validation to the resampler flush path.

## 0.7.1

* Fix iOS build failure (`Module 'audio_decoder' not found`) when used as a pub dependency.
* Use `sharedDarwinSource` for shared iOS/macOS podspec resolution.
* Remove orphaned platform-specific podspec files.

## 0.7.0

* **Streaming WAV conversion** — decoded PCM chunks are now streamed directly to disk during WAV conversion, significantly reducing peak memory usage for large files.
  * Implemented on Android, iOS, macOS, Linux, and Windows.
* Add Dart-level input validation for `convertToWav` and `convertToWavBytes` parameters.
  * `sampleRate`, `channels`, and `bitDepth` are validated before calling native code, throwing `ArgumentError` for invalid values.
* Consolidate duplicate iOS/macOS Swift plugin code into shared source under `darwin/audio_decoder/Sources/audio_decoder/`.

## 0.6.0

* Add `includeHeader` parameter to `convertToWavBytes` (default `true`).
* When `false`, returns only raw interleaved PCM data without the 44-byte RIFF/WAV header.
* Useful for real-time audio pipelines, direct hardware interfaces, and custom audio processing.
* Supported on all platforms: Android, iOS, macOS, Windows, Linux, and Web.
* Add Dart 3 class modifiers to all library classes.
* `AudioDecoderPlatform` is now `abstract base class` — enforces extension over implementation.
* `MethodChannelAudioDecoder`, `AudioDecoderWeb`, `AudioDecoder`, `AudioConversionException`, and `AudioInfo` are now `final class` — prevents unintended subclassing.

## 0.5.0

* Add optional `sampleRate`, `channels`, and `bitDepth` parameters to `convertToWav` and `convertToWavBytes`.
* Control output sample rate (e.g., 44100, 22050), channel count (1 for mono, 2 for stereo), and bit depth (8, 16, 24, 32).
* When omitted, defaults to the source sample rate/channels and 16-bit depth.
* Supported on all platforms: Android, iOS, macOS, Windows, Linux, and Web.

## 0.4.0

* Add web support using the Web Audio API.
* Bytes-based methods (`convertToWavBytes`, `getAudioInfoBytes`, `trimAudioBytes`, `getWaveformBytes`) are fully supported on web.
* File-based methods throw `UnsupportedError` on web — use the bytes API instead.
* M4A encoding is not available on web (browser limitation).

## 0.3.0

* Add Linux support using GStreamer.
* All file-based and bytes-based methods are now available on Linux.
* Requires GStreamer 1.0+ (pre-installed on most Linux distributions).

## 0.2.0

* Add bytes-based API for in-memory audio processing — no file paths needed.
  * `convertToWavBytes` — convert audio bytes to WAV format.
  * `convertToM4aBytes` — convert audio bytes to M4A format.
  * `getAudioInfoBytes` — retrieve metadata from audio bytes.
  * `trimAudioBytes` — trim audio bytes to a time range.
  * `getWaveformBytes` — extract waveform data from audio bytes.
* All bytes methods accept a `formatHint` parameter to indicate the input format.
* Ideal for network responses, Flutter assets, and other in-memory audio sources.

## 0.1.0

* Initial release of `audio_decoder`.
* Convert audio files to WAV format (`convertToWav`) — supports MP3, M4A, AAC, OGG, OPUS, FLAC, WMA, AIFF, AMR, CAF, ALAC, and WebM.
* Convert audio files to M4A/AAC format (`convertToM4a`).
* Retrieve audio metadata (`getAudioInfo`) — duration, sample rate, channels, bit rate, and format.
* Trim audio files to a specific time range (`trimAudio`).
* Extract waveform amplitude data for visualizations (`getWaveform`).
* Platform support: Android, iOS, macOS, and Windows.
* Typed exception handling via `AudioConversionException`.
