import 'dart:typed_data';

import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'audio_cancel_token.dart';
import 'audio_decoder_method_channel.dart';
import 'audio_format.dart';
import 'audio_info.dart';
import 'format_options.dart';
import 'waveform_normalization.dart';

/// The interface that platform-specific implementations of audio_decoder must
/// extend.
///
/// The `base` modifier ensures platform implementations extend this class
/// rather than implement it, so new methods can be added without breaking
/// existing implementations.
abstract base class AudioDecoderPlatform extends PlatformInterface {
  /// Constructs an [AudioDecoderPlatform].
  AudioDecoderPlatform() : super(token: _token);

  static final Object _token = Object();

  static AudioDecoderPlatform _instance = MethodChannelAudioDecoder();

  /// The current platform-specific implementation.
  static AudioDecoderPlatform get instance => _instance;

  /// Sets the platform-specific implementation to use.
  static set instance(AudioDecoderPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  /// Converts the file at [inputPath] to WAV at [outputPath] and returns [outputPath].
  ///
  /// The public `AudioDecoder` methods validate their arguments before they
  /// call the platform.
  Future<String> convertToWav(String inputPath, String outputPath, {int? sampleRate, int? channels, int? bitDepth}) {
    throw UnimplementedError('convertToWav() has not been implemented.');
  }

  /// Converts the file at [inputPath] to M4A (AAC) at [outputPath] and returns [outputPath].
  Future<String> convertToM4a(String inputPath, String outputPath) {
    throw UnimplementedError('convertToM4a() has not been implemented.');
  }

  /// Returns metadata about the audio file at [path].
  Future<AudioInfo> getAudioInfo(String path) {
    throw UnimplementedError('getAudioInfo() has not been implemented.');
  }

  /// Writes the range [start]–[end] of [inputPath] to [outputPath], in the
  /// format given by its extension, and returns [outputPath].
  Future<String> trimAudio(String inputPath, String outputPath, Duration start, Duration end) {
    throw UnimplementedError('trimAudio() has not been implemented.');
  }

  /// Returns [numberOfSamples] amplitudes in the range 0.0–1.0 for the file at [path].
  ///
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  Future<List<double>> getWaveform(
    String path,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    throw UnimplementedError('getWaveform() has not been implemented.');
  }

  /// Converts [inputData] to WAV bytes, or to raw PCM when [includeHeader] is false.
  Future<Uint8List> convertToWavBytes(
    Uint8List inputData,
    String formatHint, {
    int? sampleRate,
    int? channels,
    int? bitDepth,
    bool? includeHeader,
  }) {
    throw UnimplementedError('convertToWavBytes() has not been implemented.');
  }

  /// Converts [inputData] to M4A (AAC) bytes.
  Future<Uint8List> convertToM4aBytes(Uint8List inputData, String formatHint) {
    throw UnimplementedError('convertToM4aBytes() has not been implemented.');
  }

  /// Returns metadata about the audio in [inputData].
  Future<AudioInfo> getAudioInfoBytes(Uint8List inputData, String formatHint) {
    throw UnimplementedError('getAudioInfoBytes() has not been implemented.');
  }

  /// Returns the range [start]–[end] of [inputData], encoded as [outputFormat]
  /// (`'wav'` or `'m4a'`, the `AudioFormat.wireValue`).
  Future<Uint8List> trimAudioBytes(
    Uint8List inputData,
    String formatHint,
    Duration start,
    Duration end, {
    String outputFormat = 'wav',
  }) {
    throw UnimplementedError('trimAudioBytes() has not been implemented.');
  }

  /// Returns [numberOfSamples] amplitudes in the range 0.0–1.0 for [inputData].
  ///
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  Future<List<double>> getWaveformBytes(
    Uint8List inputData,
    String formatHint,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    throw UnimplementedError('getWaveformBytes() has not been implemented.');
  }

  // The methods below back the API added in 0.9.2. Their default
  // implementations call the methods above, so a platform implementation
  // written for an earlier version keeps working, without progress reports,
  // cancelling and M4A settings. The public `AudioDecoder.convertToWav`,
  // `convertToM4a` and their bytes versions call `convertTo` and
  // `convertToBytes`.

  /// Converts the file at [inputPath] to [format] at [outputPath] and returns
  /// [outputPath].
  ///
  /// [bitDepth] only applies to WAV and [bitRate] only to M4A. [onProgress]
  /// receives the progress from 0.0 to 1.0, and [cancelToken] can cancel the
  /// call.
  Future<String> convertTo(
    String inputPath,
    String outputPath, {
    required AudioFormat format,
    int? sampleRate,
    int? channels,
    int? bitDepth,
    int? bitRate,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    switch (format) {
      case AudioFormat.wav:
        return convertToWav(inputPath, outputPath, sampleRate: sampleRate, channels: channels, bitDepth: bitDepth);
      case AudioFormat.m4a:
        if (sampleRate != null || channels != null || bitRate != null) {
          throw UnimplementedError('convertTo() with M4A settings has not been implemented.');
        }
        return convertToM4a(inputPath, outputPath);
    }
  }

  /// Converts [inputData] to [format] and returns the encoded bytes.
  ///
  /// [bitDepth] and [includeHeader] only apply to WAV and [bitRate] only to
  /// M4A. [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  Future<Uint8List> convertToBytes(
    Uint8List inputData,
    String formatHint, {
    required AudioFormat format,
    int? sampleRate,
    int? channels,
    int? bitDepth,
    bool includeHeader = true,
    int? bitRate,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    switch (format) {
      case AudioFormat.wav:
        return convertToWavBytes(
          inputData,
          formatHint,
          sampleRate: sampleRate,
          channels: channels,
          bitDepth: bitDepth,
          includeHeader: includeHeader,
        );
      case AudioFormat.m4a:
        if (sampleRate != null || channels != null || bitRate != null) {
          throw UnimplementedError('convertToBytes() with M4A settings has not been implemented.');
        }
        return convertToM4aBytes(inputData, formatHint);
    }
  }

  /// Writes the range [start]–[end] of [inputPath] to [outputPath], in the
  /// format given by its extension, and returns [outputPath].
  ///
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  Future<String> trim(
    String inputPath,
    String outputPath,
    Duration start,
    Duration end, {
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    return trimAudio(inputPath, outputPath, start, end);
  }

  /// Returns the range [start]–[end] of [inputData], encoded as [outputFormat].
  ///
  /// [onProgress] receives the progress from 0.0 to 1.0, and [cancelToken]
  /// can cancel the call.
  Future<Uint8List> trimBytes(
    Uint8List inputData,
    String formatHint,
    Duration start,
    Duration end, {
    AudioFormat outputFormat = AudioFormat.wav,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    return trimAudioBytes(inputData, formatHint, start, end, outputFormat: outputFormat.wireValue);
  }
}
