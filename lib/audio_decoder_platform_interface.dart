import 'dart:typed_data';

import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'audio_decoder_method_channel.dart';
import 'audio_info.dart';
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
  Future<List<double>> getWaveform(
    String path,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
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
  Future<List<double>> getWaveformBytes(
    Uint8List inputData,
    String formatHint,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
  }) {
    throw UnimplementedError('getWaveformBytes() has not been implemented.');
  }
}
