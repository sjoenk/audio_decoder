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
