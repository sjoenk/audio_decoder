import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'audio_decoder_exception.dart';
import 'audio_decoder_platform_interface.dart';
import 'audio_format.dart';
import 'audio_info.dart';
import 'waveform_normalization.dart';

/// Platform implementation of audio_decoder that uses a method channel to
/// communicate with native platform code.
final class MethodChannelAudioDecoder extends AudioDecoderPlatform {
  /// The method channel used to talk to the native platform code.
  @visibleForTesting
  final methodChannel = const MethodChannel('audio_decoder');

  /// Invokes [method] and turns the reply into a [T] with [parse].
  ///
  /// Every failure reaches the caller as an [AudioDecoderException]: a
  /// [PlatformException] from native code, a `null` reply, and a reply that
  /// [parse] cannot read.
  Future<T> _invoke<T>(String method, Map<String, Object?> arguments, T Function(Object reply) parse) async {
    final Object? reply;
    try {
      reply = await methodChannel.invokeMethod<Object>(method, arguments);
    } on PlatformException catch (e) {
      throw AudioDecoderException(
        e.message ?? 'Unknown error in $method',
        code: e.code,
        details: e.details?.toString(),
      );
    }
    if (reply == null) {
      throw AudioDecoderException('Native $method returned null');
    }
    try {
      return parse(reply);
    } on TypeError catch (e) {
      throw AudioDecoderException('Native $method returned an unexpected reply', details: e.toString());
    }
  }

  static AudioInfo _parseAudioInfo(Object reply) {
    final map = reply as Map;
    return AudioInfo(
      duration: Duration(milliseconds: (map['durationMs'] as num).toInt()),
      sampleRate: (map['sampleRate'] as num).toInt(),
      channels: (map['channels'] as num).toInt(),
      bitRate: (map['bitRate'] as num).toInt(),
      format: map['format'] as String,
    );
  }

  static List<double> _parseWaveform(Object reply) =>
      (reply as List).map((value) => (value as num).toDouble()).toList(growable: false);

  @override
  Future<String> convertToWav(
    String inputPath,
    String outputPath, {
    int? sampleRate,
    int? channels,
    int? bitDepth,
  }) {
    return _invoke('convertToWav', {
      'inputPath': inputPath,
      'outputPath': outputPath,
      'sampleRate': ?sampleRate,
      'channels': ?channels,
      'bitDepth': ?bitDepth,
    }, (reply) => reply as String);
  }

  @override
  Future<String> convertToM4a(String inputPath, String outputPath) {
    return _invoke('convertToM4a', {
      'inputPath': inputPath,
      'outputPath': outputPath,
    }, (reply) => reply as String);
  }

  @override
  Future<AudioInfo> getAudioInfo(String path) {
    return _invoke('getAudioInfo', {'path': path}, _parseAudioInfo);
  }

  @override
  Future<String> trimAudio(String inputPath, String outputPath, Duration start, Duration end) {
    return _invoke('trimAudio', {
      'inputPath': inputPath,
      'outputPath': outputPath,
      'startMs': start.inMilliseconds,
      'endMs': end.inMilliseconds,
    }, (reply) => reply as String);
  }

  @override
  Future<List<double>> getWaveform(
    String path,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
  }) {
    return _invoke('getWaveform', {
      'path': path,
      'numberOfSamples': numberOfSamples,
      'normalization': normalization.wireValue,
    }, _parseWaveform);
  }

  @override
  Future<Uint8List> convertToWavBytes(
    Uint8List inputData,
    String formatHint, {
    int? sampleRate,
    int? channels,
    int? bitDepth,
    bool includeHeader = true,
  }) {
    return _invoke('convertToWavBytes', {
      'inputData': inputData,
      'formatHint': formatHint,
      'sampleRate': ?sampleRate,
      'channels': ?channels,
      'bitDepth': ?bitDepth,
      if (!includeHeader) 'includeHeader': false,
    }, (reply) => reply as Uint8List);
  }

  @override
  Future<Uint8List> convertToM4aBytes(Uint8List inputData, String formatHint) {
    return _invoke('convertToM4aBytes', {
      'inputData': inputData,
      'formatHint': formatHint,
    }, (reply) => reply as Uint8List);
  }

  @override
  Future<AudioInfo> getAudioInfoBytes(Uint8List inputData, String formatHint) {
    return _invoke('getAudioInfoBytes', {
      'inputData': inputData,
      'formatHint': formatHint,
    }, _parseAudioInfo);
  }

  @override
  Future<Uint8List> trimAudioBytes(
    Uint8List inputData,
    String formatHint,
    Duration start,
    Duration end, {
    AudioFormat outputFormat = AudioFormat.wav,
  }) {
    return _invoke('trimAudioBytes', {
      'inputData': inputData,
      'formatHint': formatHint,
      'startMs': start.inMilliseconds,
      'endMs': end.inMilliseconds,
      'outputFormat': outputFormat.wireValue,
    }, (reply) => reply as Uint8List);
  }

  @override
  Future<List<double>> getWaveformBytes(
    Uint8List inputData,
    String formatHint,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
  }) {
    return _invoke('getWaveformBytes', {
      'inputData': inputData,
      'formatHint': formatHint,
      'numberOfSamples': numberOfSamples,
      'normalization': normalization.wireValue,
    }, _parseWaveform);
  }
}
