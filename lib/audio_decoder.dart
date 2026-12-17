import 'dart:typed_data';

import 'audio_cancel_token.dart';
import 'audio_decoder_exception.dart';
import 'audio_decoder_platform_interface.dart';
import 'audio_format.dart';
import 'audio_info.dart';
import 'format_options.dart';
import 'waveform_normalization.dart';

export 'audio_cancel_token.dart';
export 'audio_conversion_exception.dart';
export 'audio_decoder_exception.dart';
export 'audio_format.dart';
export 'audio_info.dart';
export 'format_options.dart';
export 'waveform_normalization.dart';

/// A lightweight audio decoder and converter using native platform APIs.
///
/// Provides static methods for converting, trimming, analyzing, and extracting
/// waveform data from audio files and in-memory audio bytes.
///
/// Every method reports failures through the returned [Future]: an
/// [ArgumentError] for invalid arguments and an [AudioDecoderException] when
/// the platform cannot read, decode or write the audio.
///
/// The conversion, trim and waveform methods take an `onProgress` callback
/// and an [AudioCancelToken] to stop them; a cancelled call fails with an
/// [AudioDecoderException] whose [AudioDecoderException.isCancelled] is true.
///
/// On web only the bytes-based methods are available; the file-based methods
/// fail with an [UnsupportedError]. M4A output (`convertToM4aBytes`, and
/// `trimBytes` with [AudioFormat.m4a]) is not available on web either.
final class AudioDecoder {
  /// [AudioDecoder] only has static methods, so there is no reason to create
  /// one.
  @Deprecated('AudioDecoder only has static methods. This constructor will be removed in 1.0.0.')
  const AudioDecoder();

  /// Converts an audio file (MP3, M4A, AAC, etc.) to WAV format.
  ///
  /// [inputPath] is the absolute path to the source audio file.
  /// [outputPath] is the absolute path where the WAV file will be written.
  /// [sampleRate] optionally sets the output sample rate (e.g., 44100). Defaults to source sample rate.
  /// [channels] optionally sets the number of output channels (e.g., 1 for mono, 2 for stereo). Defaults to source channels.
  /// [bitDepth] optionally sets the output bit depth (e.g., 16, 24). Defaults to 16.
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Returns the output path on success.
  /// Throws [ArgumentError] if [sampleRate], [channels], or [bitDepth] is invalid.
  /// Throws [AudioDecoderException] on failure.
  static Future<String> convertToWav(
    String inputPath,
    String outputPath, {
    int? sampleRate,
    int? channels,
    int? bitDepth,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateWavParameters(sampleRate: sampleRate, channels: channels, bitDepth: bitDepth);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.convertTo(
      inputPath,
      outputPath,
      format: AudioFormat.wav,
      sampleRate: sampleRate,
      channels: channels,
      bitDepth: bitDepth,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Converts an audio file to [format].
  ///
  /// [inputPath] is the absolute path to the source audio file, in any format
  /// the platform can decode. [outputPath] is the absolute path where the
  /// output will be written.
  /// [sampleRate] and [channels] optionally set the output sample rate and
  /// channel count; they default to the source's.
  /// [options] holds settings for one format: [WavOptions] (bit depth) or
  /// [M4aOptions] (bit rate). It must match [format].
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// M4A output is AAC-LC. Encoders accept common rates from 8000 to 48000
  /// Hz and one or two channels; on Windows the rate must be 44100 or 48000.
  ///
  /// Returns the output path on success.
  /// Throws [ArgumentError] if an argument is invalid, or if [options] is a
  /// [WavOptions] with `includeHeader: false` (only [convertToBytes] can leave
  /// out the header).
  /// Throws [AudioDecoderException] on failure.
  static Future<String> convertTo(
    String inputPath,
    String outputPath, {
    required AudioFormat format,
    int? sampleRate,
    int? channels,
    FormatOptions? options,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateFormatOptions(format, options);
    if (options case WavOptions(includeHeader: false)) {
      throw ArgumentError.value(options, 'options', 'includeHeader: false is only supported by convertToBytes');
    }
    _validateOutputParameters(format, sampleRate: sampleRate, channels: channels, options: options);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.convertTo(
      inputPath,
      outputPath,
      format: format,
      sampleRate: sampleRate,
      channels: channels,
      bitDepth: options is WavOptions ? options.bitDepth : null,
      bitRate: options is M4aOptions ? options.bitRate : null,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Converts audio bytes to [format].
  ///
  /// [inputData] is the raw bytes of the source audio file, and [formatHint]
  /// its format (e.g., 'mp3', 'm4a').
  /// [sampleRate], [channels] and [options] work as in [convertTo]; with
  /// `WavOptions(includeHeader: false)` the result is raw interleaved PCM.
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// [AudioFormat.m4a] is not available on web.
  ///
  /// Returns the encoded bytes.
  /// Throws [ArgumentError] if an argument is invalid.
  /// Throws [AudioDecoderException] on failure.
  static Future<Uint8List> convertToBytes(
    Uint8List inputData, {
    required String formatHint,
    required AudioFormat format,
    int? sampleRate,
    int? channels,
    FormatOptions? options,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateFormatOptions(format, options);
    _validateOutputParameters(format, sampleRate: sampleRate, channels: channels, options: options);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.convertToBytes(
      inputData,
      formatHint,
      format: format,
      sampleRate: sampleRate,
      channels: channels,
      bitDepth: options is WavOptions ? options.bitDepth : null,
      includeHeader: options is WavOptions ? options.includeHeader : true,
      bitRate: options is M4aOptions ? options.bitRate : null,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  static void _validateFormatOptions(AudioFormat format, FormatOptions? options) {
    if (options != null && options.format != format) {
      throw ArgumentError.value(options, 'options', 'Must be options for $format');
    }
  }

  static void _validateOutputParameters(
    AudioFormat format, {
    int? sampleRate,
    int? channels,
    FormatOptions? options,
  }) {
    switch (options) {
      case WavOptions(:final bitDepth):
        _validateWavParameters(sampleRate: sampleRate, channels: channels, bitDepth: bitDepth);
      case M4aOptions(:final bitRate):
        _validateWavParameters(sampleRate: sampleRate, channels: channels);
        if (bitRate < 8000 || bitRate > 320000) {
          throw ArgumentError.value(bitRate, 'bitRate', 'Must be between 8000 and 320000');
        }
      case null:
        _validateWavParameters(sampleRate: sampleRate, channels: channels);
    }
  }

  /// Converts an audio file (MP3, WAV, FLAC, etc.) to M4A (AAC) format.
  ///
  /// [inputPath] is the absolute path to the source audio file.
  /// [outputPath] is the absolute path where the M4A file will be written.
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Returns the output path on success.
  /// Throws [AudioDecoderException] on failure.
  static Future<String> convertToM4a(
    String inputPath,
    String outputPath, {
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.convertTo(
      inputPath,
      outputPath,
      format: AudioFormat.m4a,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Returns metadata about the audio file at [path].
  ///
  /// Includes duration, sample rate, channel count, bit rate, and format.
  /// Throws [AudioDecoderException] if the file cannot be read.
  static Future<AudioInfo> getAudioInfo(String path) {
    return AudioDecoderPlatform.instance.getAudioInfo(path);
  }

  /// Trims the audio file to the specified time range.
  ///
  /// [inputPath] is the absolute path to the source audio file.
  /// [outputPath] is the absolute path where the trimmed file will be written.
  /// The output format is determined by the file extension (.wav or .m4a).
  /// [start] and [end] define the time range to extract, with millisecond
  /// precision.
  ///
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Returns the output path on success.
  /// Throws [ArgumentError] if [start] is negative or [end] is not after [start].
  /// Throws [AudioDecoderException] on failure.
  static Future<String> trim(
    String inputPath,
    String outputPath, {
    required Duration start,
    required Duration end,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateTrimRange(start, end);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.trim(
      inputPath,
      outputPath,
      start,
      end,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Trims the audio file to the specified time range.
  ///
  /// Unlike [trim], it leaves checking the range to the platform.
  ///
  /// Use [trim] instead, which takes `start:` and `end:` as named parameters:
  /// `trimAudio(input, output, start, end)` becomes
  /// `trim(input, output, start: start, end: end)`.
  @Deprecated(
    'Use trim(inputPath, outputPath, start: start, end: end) instead. '
    'trimAudio will be removed in 1.0.0.',
  )
  static Future<String> trimAudio(String inputPath, String outputPath, Duration start, Duration end) =>
      AudioDecoderPlatform.instance.trimAudio(inputPath, outputPath, start, end);

  /// Extracts waveform amplitude data from the audio file.
  ///
  /// Returns a list of [numberOfSamples] amplitude values in the range 0.0–1.0.
  /// Useful for rendering waveform visualizations.
  ///
  /// [normalization] controls how the amplitudes are scaled. The default
  /// [WaveformNormalization.perFile] rescales each waveform so its loudest
  /// window equals 1.0 — best for single-track UI. Use
  /// [WaveformNormalization.absolute] when you want to compare loudness across
  /// multiple tracks (a quiet recording will visibly look quieter).
  ///
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Throws [AudioDecoderException] if the file cannot be decoded.
  static Future<List<double>> getWaveform(
    String path, {
    int numberOfSamples = 100,
    WaveformNormalization normalization = WaveformNormalization.perFile,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateNumberOfSamples(numberOfSamples);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.getWaveform(
      path,
      numberOfSamples,
      normalization: normalization,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Fails like a cancelled call when [cancelToken] is already cancelled.
  static void _throwIfCancelled(AudioCancelToken? cancelToken) {
    if (cancelToken?.isCancelled ?? false) {
      throw const AudioDecoderException('Cancelled', code: AudioDecoderException.cancelledCode);
    }
  }

  /// Validates [sampleRate], [channels], and [bitDepth] parameters
  /// shared by all WAV conversion methods.
  static void _validateWavParameters({int? sampleRate, int? channels, int? bitDepth}) {
    if (sampleRate != null && sampleRate <= 0) {
      throw ArgumentError.value(sampleRate, 'sampleRate', 'Must be positive');
    }
    if (channels != null && channels <= 0) {
      throw ArgumentError.value(channels, 'channels', 'Must be positive');
    }
    if (bitDepth != null && !const [8, 16, 24, 32].contains(bitDepth)) {
      throw ArgumentError.value(bitDepth, 'bitDepth', 'Must be 8, 16, 24, or 32');
    }
  }

  /// Known audio extensions that can be converted to WAV.
  ///
  /// The native decoders may support additional formats beyond this list.
  /// You can always call [convertToWav] directly — it will throw an
  /// [AudioDecoderException] if the platform cannot decode the file.
  static const supportedExtensions = {
    '.mp3',
    '.m4a',
    '.aac',
    '.mp4',
    '.ogg',
    '.oga',
    '.opus',
    '.flac',
    '.wma',
    '.aiff',
    '.aif',
    '.amr',
    '.caf',
    '.alac',
    '.webm',
  };

  /// Returns true if the file at [path] needs conversion to WAV.
  ///
  /// Returns `false` for files that are already WAV. Returns `true` for
  /// known audio formats in [supportedExtensions]. Returns `false` for
  /// unknown extensions (you can still try [convertToWav] directly).
  static bool needsConversion(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.wav') || lower.endsWith('.wave')) {
      return false;
    }
    return supportedExtensions.any((ext) => lower.endsWith(ext));
  }

  /// Converts audio bytes to WAV format.
  ///
  /// [inputData] is the raw bytes of the source audio file.
  /// [formatHint] indicates the input format (e.g., 'mp3', 'm4a', 'aac').
  /// [sampleRate] optionally sets the output sample rate (e.g., 44100). Defaults to source sample rate.
  /// [channels] optionally sets the number of output channels (e.g., 1 for mono, 2 for stereo). Defaults to source channels.
  /// [bitDepth] optionally sets the output bit depth (e.g., 16, 24). Defaults to 16.
  /// [includeHeader] when true (default), returns a complete WAV file with the
  /// 44-byte RIFF/WAV header. When false, returns only raw interleaved PCM data.
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Returns the WAV file bytes (or raw PCM bytes if [includeHeader] is false).
  /// Throws [ArgumentError] if [sampleRate], [channels], or [bitDepth] is invalid.
  /// Throws [AudioDecoderException] on failure.
  static Future<Uint8List> convertToWavBytes(
    Uint8List inputData, {
    required String formatHint,
    int? sampleRate,
    int? channels,
    int? bitDepth,
    bool includeHeader = true,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateWavParameters(sampleRate: sampleRate, channels: channels, bitDepth: bitDepth);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.convertToBytes(
      inputData,
      formatHint,
      format: AudioFormat.wav,
      sampleRate: sampleRate,
      channels: channels,
      bitDepth: bitDepth,
      includeHeader: includeHeader,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Converts audio bytes to M4A (AAC) format.
  ///
  /// [inputData] is the raw bytes of the source audio file.
  /// [formatHint] indicates the input format (e.g., 'mp3', 'wav', 'flac').
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Returns the M4A file bytes.
  /// Throws [AudioDecoderException] on failure.
  static Future<Uint8List> convertToM4aBytes(
    Uint8List inputData, {
    required String formatHint,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.convertToBytes(
      inputData,
      formatHint,
      format: AudioFormat.m4a,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Returns metadata about the audio data in [inputData].
  ///
  /// [formatHint] indicates the input format (e.g., 'mp3', 'm4a').
  /// Includes duration, sample rate, channel count, bit rate, and format.
  /// Throws [AudioDecoderException] if the data cannot be read.
  static Future<AudioInfo> getAudioInfoBytes(Uint8List inputData, {required String formatHint}) {
    return AudioDecoderPlatform.instance.getAudioInfoBytes(inputData, formatHint);
  }

  /// Trims audio bytes to the specified time range.
  ///
  /// [inputData] is the raw bytes of the source audio file.
  /// [formatHint] indicates the input format (e.g., 'mp3', 'm4a').
  /// [start] and [end] define the time range to extract, with millisecond
  /// precision.
  /// [outputFormat] determines the output encoding. [AudioFormat.m4a] is not
  /// available on web.
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Returns the trimmed audio bytes.
  /// Throws [ArgumentError] if [start] is negative or [end] is not after [start].
  /// Throws [AudioDecoderException] on failure.
  static Future<Uint8List> trimBytes(
    Uint8List inputData, {
    required String formatHint,
    required Duration start,
    required Duration end,
    AudioFormat outputFormat = AudioFormat.wav,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateTrimRange(start, end);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.trimBytes(
      inputData,
      formatHint,
      start,
      end,
      outputFormat: outputFormat,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Trims audio bytes to the specified time range.
  ///
  /// Unlike [trimBytes], it leaves checking the range to the platform.
  ///
  /// Use [trimBytes] instead, which takes an [AudioFormat] as `outputFormat`:
  /// `outputFormat: 'm4a'` becomes `outputFormat: AudioFormat.m4a`.
  @Deprecated(
    'Use trimBytes(..., outputFormat: AudioFormat.wav) instead. '
    'trimAudioBytes will be removed in 1.0.0.',
  )
  static Future<Uint8List> trimAudioBytes(
    Uint8List inputData, {
    required String formatHint,
    required Duration start,
    required Duration end,
    String outputFormat = 'wav',
  }) {
    return AudioDecoderPlatform.instance.trimAudioBytes(inputData, formatHint, start, end, outputFormat: outputFormat);
  }

  /// Extracts waveform amplitude data from audio bytes.
  ///
  /// [inputData] is the raw bytes of the source audio file.
  /// [formatHint] indicates the input format (e.g., 'mp3', 'm4a').
  /// Returns a list of [numberOfSamples] amplitude values in the range 0.0–1.0.
  ///
  /// [normalization] controls how the amplitudes are scaled. See [getWaveform]
  /// for details on the available modes. Defaults to
  /// [WaveformNormalization.perFile].
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  ///
  /// Throws [AudioDecoderException] if the data cannot be decoded.
  static Future<List<double>> getWaveformBytes(
    Uint8List inputData, {
    required String formatHint,
    int numberOfSamples = 100,
    WaveformNormalization normalization = WaveformNormalization.perFile,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _validateNumberOfSamples(numberOfSamples);
    _throwIfCancelled(cancelToken);
    return AudioDecoderPlatform.instance.getWaveformBytes(
      inputData,
      formatHint,
      numberOfSamples,
      normalization: normalization,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Validates the time range of `trim` / `trimBytes`.
  static void _validateTrimRange(Duration start, Duration end) {
    if (start.isNegative) {
      throw ArgumentError.value(start, 'start', 'Must not be negative');
    }
    if (end <= start) {
      throw ArgumentError.value(end, 'end', 'Must be after start ($start)');
    }
  }

  /// Validates [numberOfSamples] for `getWaveform` / `getWaveformBytes`.
  ///
  /// Most native implementations divide window sizes by this value, so 0 or
  /// a negative number would crash or throw deep in platform code.
  static void _validateNumberOfSamples(int numberOfSamples) {
    if (numberOfSamples <= 0) {
      throw ArgumentError.value(
        numberOfSamples,
        'numberOfSamples',
        'Must be positive',
      );
    }
  }
}
