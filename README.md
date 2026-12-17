# audio_decoder

[![pub package](https://img.shields.io/pub/v/audio_decoder.svg)](https://pub.dev/packages/audio_decoder)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![pub points](https://img.shields.io/pub/points/audio_decoder)](https://pub.dev/packages/audio_decoder/score)
[![likes](https://img.shields.io/pub/likes/audio_decoder)](https://pub.dev/packages/audio_decoder/score)

A lightweight Flutter plugin for converting, trimming, and analyzing audio files using native platform APIs. No FFmpeg dependency required.

## Features

- Convert MP3, M4A, AAC, FLAC, OGG, WMA, AIFF, and more to WAV
- Convert any audio format to M4A (AAC) — compressed output
- Choose the output sample rate, channels, bit depth (WAV) and bit rate (M4A)
- Get audio metadata (duration, sample rate, channels, bit rate, format)
- Trim audio files to a specific time range
- Extract waveform amplitude data for visualization
- Progress callbacks, and cancelling a running call with `AudioCancelToken`
- Check whether a file needs converting (`needsConversion`)
- Typed errors (`AudioDecoderException`) with a platform error code
- **Bytes API** — work with in-memory audio (`Uint8List`) without file paths
- Uses native platform APIs — no FFmpeg or other heavy dependencies (Android bundles a ~60 KB MP3 decoder, see below)
- Supports Android, iOS, macOS, Windows, Linux, and Web
- Minimal app size impact (~500KB vs ~15-30MB for FFmpeg)

## Example

The example app demonstrates all features with a Material 3 interface and waveform visualization:

<img src="screenshots/example_waveform.png" alt="Example App" width="400">

## Platform APIs

| Platform | Native API |
|----------|------------|
| iOS | AVFoundation (AVAssetReader); MP3 through [dr_mp3](https://github.com/mackron/dr_libs) |
| macOS | AVFoundation (AVAssetReader); MP3 through [dr_mp3](https://github.com/mackron/dr_libs) |
| Android | MediaExtractor + MediaCodec; MP3 through [dr_mp3](https://github.com/mackron/dr_libs) |
| Windows | Media Foundation (IMFSourceReader) |
| Linux | GStreamer |
| Web | Web Audio API |

### Android: MP3 decoding and resampling in native code

MediaCodec hands over one MP3 frame (about 26 ms of audio) per buffer round trip, which makes MP3 decoding slow on low-end phones. The plugin therefore decodes MP3 in process with dr_mp3 (public domain / MIT-0), built with the NDK, and also resamples and mixes channels in C. On a Moto e32, a 4.5-minute MP3 converts to WAV in about 1.5 s instead of about a minute.

- The output has the same length and alignment as MediaCodec's: encoder delay and padding are removed, from the LAME header when there is one. The samples differ by a few LSB at most, as between any two MP3 decoders (about 76 dB SNR).
- `trim` on an MP3 cuts at the exact sample.
- If the native library cannot be loaded or a file cannot be opened, the plugin falls back to MediaCodec.
- The native library adds about 60 KB per ABI (arm64-v8a). Building the plugin needs the Android NDK, which Flutter's Gradle setup installs on demand (`ndkVersion` 28.2).

### iOS and macOS: MP3 through the same decoder

AVFoundation trims the MP3 decoder delay inconsistently: the same file can decode to lengths 529 frames apart from one call to the next. iOS and macOS therefore decode MP3 with the same dr_mp3 and conversion code as Android, for `convertToWav`, `trim` to WAV and `getWaveform`. The output is the same on every run, and on arm64 (every iPhone, Apple silicon Macs) byte for byte the same as on Android. M4A output still goes through AVFoundation.

## Getting started

Add `audio_decoder` to your `pubspec.yaml`:

```yaml
dependencies:
  audio_decoder: ^0.9.3
```

Or install via the command line:

```sh
flutter pub add audio_decoder
```

The plugin requires Flutter 3.44 or later (Dart 3.10). No additional setup is needed — it uses built-in platform APIs.

On **Linux**, GStreamer is required (pre-installed on most distributions). If needed:

```sh
sudo apt install libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-libav
```

M4A output needs a GStreamer AAC encoder. The plugin uses `avenc_aac` from gst-libav when it is installed, and otherwise `fdkaacenc` or `voaacenc` from gst-plugins-bad. Without any of them, M4A conversion fails with an error that says what to install.

## Usage

```dart
import 'package:audio_decoder/audio_decoder.dart';

// Convert to WAV (lossless)
final wavPath = await AudioDecoder.convertToWav(
  '/path/to/song.mp3',
  '/path/to/output.wav',
);

// Convert to WAV with custom encoding
final wavPath2 = await AudioDecoder.convertToWav(
  '/path/to/song.mp3',
  '/path/to/output.wav',
  sampleRate: 44100,  // optional: target sample rate
  channels: 1,        // optional: 1 = mono, 2 = stereo
  bitDepth: 24,       // optional: 8, 16, 24, or 32
);

// Convert to M4A (AAC compressed)
final m4aPath = await AudioDecoder.convertToM4a(
  '/path/to/song.wav',
  '/path/to/output.m4a',
);

// Check if a file needs conversion
if (AudioDecoder.needsConversion('song.mp3')) {
  // ...
}
```

### Convert with format settings and progress

`convertTo` and `convertToBytes` take the output format as an `AudioFormat`, with settings for that format in `WavOptions` or `M4aOptions`. M4A output can change the sample rate, channel count and bit rate too.

```dart
await AudioDecoder.convertTo(
  '/path/to/song.mp3',
  '/path/to/output.m4a',
  format: AudioFormat.m4a,
  sampleRate: 44100,                         // optional
  channels: 1,                               // optional
  options: const M4aOptions(bitRate: 96000), // optional, default 128 kbps
  onProgress: (progress) => print('${(progress * 100).round()}%'),
);

final pcm = await AudioDecoder.convertToBytes(
  mp3Bytes,
  formatHint: 'mp3',
  format: AudioFormat.wav,
  options: const WavOptions(bitDepth: 24, includeHeader: false),
);
```

`onProgress` receives values from 0.0 to 1.0, at most once per percent, and 1.0 when the call succeeds. Since 0.9.3 every conversion, trim and waveform method takes it, `convertToWav`, `convertToM4a` and `getWaveform` included. On web, where the browser decodes in one step, it only reports 1.0.

M4A output is AAC-LC: encoders accept the common sample rates from 8000 to 48000 Hz and one or two channels. The Windows encoder only accepts 44100 and 48000 Hz, and rounds the bit rate to 96, 128, 160 or 192 kbps.

### Cancel a running call

Pass an `AudioCancelToken` as `cancelToken` to any conversion, trim or waveform method, and call `cancel()` to stop it. The call then fails with an `AudioDecoderException` whose `isCancelled` is true, and a file it was writing is removed.

```dart
final token = AudioCancelToken();

final conversion = AudioDecoder.convertTo(
  '/path/to/long_recording.mp3',
  '/path/to/output.m4a',
  format: AudioFormat.m4a,
  cancelToken: token,
);

// Later, for example when the user leaves the screen:
token.cancel();

try {
  await conversion;
} on AudioDecoderException catch (e) {
  if (!e.isCancelled) rethrow;
}
```

`token.isCancelled` tells whether `cancel()` was called, and `token.whenCancelled` is a `Future` that completes when it is. One token can cancel several calls. Cancelling is best effort: a call that finishes before the platform sees the cancel completes normally. On web the browser cannot stop decoding, so a cancelled call fails once decoding is done.

### Get audio info

```dart
final info = await AudioDecoder.getAudioInfo('/path/to/song.mp3');
print(info.duration);   // Duration(seconds: 183)
print(info.sampleRate); // 44100
print(info.channels);   // 2
print(info.bitRate);    // 320000
print(info.format);     // "mp3"
```

### Trim audio

```dart
// Trim to a specific time range — output format is based on file extension
final trimmed = await AudioDecoder.trim(
  '/path/to/song.mp3',
  '/path/to/clip.wav',         // .wav or .m4a
  start: Duration(seconds: 10),
  end: Duration(seconds: 30),
  onProgress: (progress) {},   // optional
);
```

### Get waveform

```dart
// Extract normalized amplitude data (0.0–1.0) for visualization
final waveform = await AudioDecoder.getWaveform(
  '/path/to/song.mp3',
  numberOfSamples: 100,
);
// waveform = [0.12, 0.45, 0.87, 0.23, ...]
```

By default (`WaveformNormalization.perFile`) each waveform is rescaled
per file so its loudest window equals 1.0 — best for showing a single track in isolation. When you
need to compare loudness across multiple tracks (e.g. a music app
showing several songs side by side), pass
`WaveformNormalization.absolute` to preserve relative loudness across
files instead:

```dart
final waveform = await AudioDecoder.getWaveform(
  '/path/to/song.mp3',
  numberOfSamples: 100,
  normalization: WaveformNormalization.absolute,
);
```

### Bytes API (in-memory)

Work directly with audio bytes — no file paths needed. Ideal for network responses, Flutter assets, or other in-memory sources.

```dart
import 'dart:typed_data';

// Load audio bytes from any source
final Uint8List mp3Bytes = await fetchFromNetwork();

// Convert bytes to WAV
final wavBytes = await AudioDecoder.convertToWavBytes(
  mp3Bytes,
  formatHint: 'mp3',
);

// Convert bytes to WAV with custom encoding
final wavBytes2 = await AudioDecoder.convertToWavBytes(
  mp3Bytes,
  formatHint: 'mp3',
  sampleRate: 22050,
  channels: 1,
  bitDepth: 16,
);

// Get raw PCM bytes (no WAV header)
final pcmBytes = await AudioDecoder.convertToWavBytes(
  mp3Bytes,
  formatHint: 'mp3',
  includeHeader: false,  // returns raw interleaved PCM samples only
);

// Convert bytes to M4A (not available on web)
final m4aBytes = await AudioDecoder.convertToM4aBytes(
  mp3Bytes,
  formatHint: 'mp3',
);

// Get metadata from bytes
final info = await AudioDecoder.getAudioInfoBytes(
  mp3Bytes,
  formatHint: 'mp3',
);

// Trim audio bytes
final trimmed = await AudioDecoder.trimBytes(
  mp3Bytes,
  formatHint: 'mp3',
  start: Duration(seconds: 10),
  end: Duration(seconds: 30),
  outputFormat: AudioFormat.wav, // default; AudioFormat.m4a is not available on web
);

// Extract waveform from bytes (also accepts an optional `normalization` parameter)
final waveform = await AudioDecoder.getWaveformBytes(
  mp3Bytes,
  formatHint: 'mp3',
  numberOfSamples: 100,
);
```

The `formatHint` parameter tells the native decoder what format the bytes are in (e.g., `'mp3'`, `'m4a'`, `'wav'`, `'aac'`).

### Error handling

Every method reports failures through the returned `Future`:

- `ArgumentError` for invalid arguments, such as a sample rate of 0 or a trim range whose end is not after its start.
- `AudioDecoderException` when the platform cannot read, decode or write the audio. Its `code` holds the platform's error code (for example `CONVERSION_ERROR` or `INVALID_ARGUMENTS`), and `details` any extra information. A call cancelled with an `AudioCancelToken` has the code `CANCELLED`, and `isCancelled` is true.
- `UnsupportedError` for the file-based methods on web.

The native platforms use these codes:

| Code | Meaning |
|---|---|
| `INVALID_ARGUMENTS` | A required argument is missing |
| `CONVERSION_ERROR` | `convertToWav`, `convertToM4a`, `convertTo` or a bytes version failed |
| `TRIM_ERROR` | `trim` or `trimBytes` failed |
| `INFO_ERROR` | `getAudioInfo` or `getAudioInfoBytes` failed |
| `WAVEFORM_ERROR` | `getWaveform` or `getWaveformBytes` failed |
| `CANCELLED` | The call was cancelled with an `AudioCancelToken` |

On web, errors from the browser have no code, except `CANCELLED`.

```dart
try {
  await AudioDecoder.convertToWav(inputPath, outputPath);
} on AudioDecoderException catch (e) {
  print('Conversion failed (${e.code}): ${e.message}');
}
```

## Deprecated APIs (removed in 1.0.0)

1.0.0 will remove the names below, which are deprecated since 0.9.2. They keep working until then, with a warning in your IDE that shows the new form. Once those warnings are gone, moving to 1.0.0 needs no further changes.

| Deprecated since 0.9.2 | Use instead |
|---|---|
| `trimAudio(input, output, start, end)` | `trim(input, output, start: start, end: end)` |
| `trimAudioBytes(..., outputFormat: 'm4a')` | `trimBytes(..., outputFormat: AudioFormat.m4a)` |
| `AudioConversionException` | `AudioDecoderException` (the same class) |
| `AudioDecoder()` | Nothing: call the static methods directly |

If you extend `AudioDecoderPlatform` yourself, 1.0.0 also removes `trimAudio` and `trimAudioBytes` from it: override `trim` and `trimBytes` instead.

## Supported formats

The plugin decodes whatever the platform's own decoders can read, so the input formats differ per platform. Typical support:

| Platform | Input formats |
|---|---|
| Android | MP3, AAC/M4A, WAV, FLAC, Ogg Vorbis, Opus, AMR |
| iOS, macOS | MP3, AAC/M4A, ALAC, WAV, AIFF, CAF, FLAC |
| Windows | MP3, AAC/M4A, WAV, WMA; FLAC and ALAC on Windows 10 and later |
| Linux | Whatever the installed GStreamer plugins decode (`-good`, `-bad`, `-ugly`, `-libav`) |
| Web | Whatever the browser's Web Audio API decodes; MP3, AAC/M4A and WAV everywhere |

The exact list depends on the OS version and installed codecs. You can always call a method on any file: it fails with an `AudioDecoderException` if the platform cannot decode it.

`AudioDecoder.needsConversion(path)` returns true for these extensions (`AudioDecoder.supportedExtensions`), and false for `.wav` and `.wave`:

`.mp3` `.m4a` `.aac` `.mp4` `.ogg` `.oga` `.opus` `.flac` `.wma` `.aiff` `.aif` `.amr` `.caf` `.alac` `.webm`

## Output formats

### WAV
- PCM signed little-endian (16-bit by default, configurable to 8, 24, or 32-bit)
- Sample rate and channel count default to source values, optionally overridable
- Standard 44-byte RIFF/WAVE header (can be omitted for raw PCM output with `includeHeader: false` in `convertToWavBytes`, or `WavOptions(includeHeader: false)` in `convertToBytes`)

### M4A
- AAC-LC encoding at 128 kbps, configurable with `M4aOptions(bitRate: ...)` in `convertTo` / `convertToBytes`
- Sample rate and channel count default to source values, optionally overridable with `convertTo` / `convertToBytes`
- MPEG-4 container

## Platform requirements

| Platform | Minimum version |
|----------|----------------|
| iOS | 13.0 |
| macOS | 10.15 |
| Android | API 24 |
| Windows | 7+ (on "N" editions, with the Media Feature Pack installed) |
| Linux | GStreamer 1.0+ with the plugins for your formats (e.g. `gstreamer1.0-plugins-good`, `-bad`, `-ugly`, `-libav`) |
| Web | Modern browser with Web Audio API |

### Web limitations

- **File-based methods** (`convertToWav`, `convertToM4a`, `getAudioInfo`, `trim`, `getWaveform`) are not available on web. Use the bytes-based API instead.
- **M4A encoding** is not supported on web — browsers do not provide a reliable AAC/M4A encoding API. Use `convertToWavBytes` instead.
- **Trimming** output is always WAV on web.

## License

See [LICENSE](LICENSE) for details.
