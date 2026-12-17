import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'audio_cancel_token.dart';
import 'audio_decoder_exception.dart';
import 'audio_decoder_platform_interface.dart';
import 'audio_format.dart';
import 'audio_info.dart';
import 'format_options.dart';
import 'waveform_normalization.dart';

/// Platform implementation of audio_decoder that uses a method channel to
/// communicate with native platform code.
final class MethodChannelAudioDecoder extends AudioDecoderPlatform {
  /// The method channel used to talk to the native platform code.
  @visibleForTesting
  final methodChannel = const MethodChannel('audio_decoder');

  /// The event channel on which native code reports progress, as maps with
  /// the `id` of the call (its `progressId` argument) and the `progress`.
  @visibleForTesting
  final progressChannel = const EventChannel('audio_decoder/progress');

  StreamSubscription<Object?>? _progressSubscription;
  final _progressListeners = <int, _ProgressListener>{};
  int _nextProgressId = 0;

  /// Runs [call] with a call id when [onProgress] or [cancelToken] is set.
  ///
  /// Native code reports progress for that id on [progressChannel], which
  /// goes to [onProgress] and ends with 1.0, and stops the call when it gets
  /// a `cancel` call with the id after [cancelToken] is cancelled.
  Future<T> _track<T>(
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
    Future<T> Function(int? progressId) call,
  ) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const AudioDecoderException('Cancelled', code: AudioDecoderException.cancelledCode);
    }
    if (onProgress == null && cancelToken == null) return call(null);
    final id = _nextProgressId++;
    final listener = onProgress == null ? null : _ProgressListener(onProgress);
    if (listener != null) {
      _progressListeners[id] = listener;
      // Listening is a message on the same channel as the call below, so the
      // native side has its event sink before the call starts.
      _progressSubscription ??= progressChannel.receiveBroadcastStream().listen(
        _onProgressEvent,
        // Progress is a courtesy: a broken event channel must not fail calls.
        onError: (Object _) {},
      );
    }
    var running = true;
    unawaited(
      cancelToken?.whenCancelled.then((_) async {
        if (!running) return;
        try {
          await methodChannel.invokeMethod<void>('cancel', {'progressId': id});
        } on Object {
          // A platform without cancel support lets the call finish.
        }
      }),
    );
    try {
      final result = await call(id);
      listener?.report(1.0);
      return result;
    } finally {
      running = false;
      if (listener != null) {
        _progressListeners.remove(id);
        if (_progressListeners.isEmpty) {
          unawaited(_progressSubscription?.cancel());
          _progressSubscription = null;
        }
      }
    }
  }

  void _onProgressEvent(Object? event) {
    if (event is! Map) return;
    final id = event['id'];
    final progress = event['progress'];
    if (id is! int || progress is! num) return;
    _progressListeners[id]?.report(progress.toDouble());
  }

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
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    return _track(onProgress, cancelToken, (progressId) {
      return _invoke('getWaveform', {
        'path': path,
        'numberOfSamples': numberOfSamples,
        'normalization': normalization.wireValue,
        'progressId': ?progressId,
      }, _parseWaveform);
    });
  }

  @override
  Future<Uint8List> convertToWavBytes(
    Uint8List inputData,
    String formatHint, {
    int? sampleRate,
    int? channels,
    int? bitDepth,
    bool? includeHeader,
  }) {
    return _invoke('convertToWavBytes', {
      'inputData': inputData,
      'formatHint': formatHint,
      'sampleRate': ?sampleRate,
      'channels': ?channels,
      'bitDepth': ?bitDepth,
      if (includeHeader == false) 'includeHeader': false,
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
    String outputFormat = 'wav',
  }) {
    return _invoke('trimAudioBytes', {
      'inputData': inputData,
      'formatHint': formatHint,
      'startMs': start.inMilliseconds,
      'endMs': end.inMilliseconds,
      'outputFormat': outputFormat,
    }, (reply) => reply as Uint8List);
  }

  @override
  Future<List<double>> getWaveformBytes(
    Uint8List inputData,
    String formatHint,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    return _track(onProgress, cancelToken, (progressId) {
      return _invoke('getWaveformBytes', {
        'inputData': inputData,
        'formatHint': formatHint,
        'numberOfSamples': numberOfSamples,
        'normalization': normalization.wireValue,
        'progressId': ?progressId,
      }, _parseWaveform);
    });
  }

  @override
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
    return _track(onProgress, cancelToken, (progressId) {
      final method = switch (format) {
        AudioFormat.wav => 'convertToWav',
        AudioFormat.m4a => 'convertToM4a',
      };
      return _invoke(method, {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'sampleRate': ?sampleRate,
        'channels': ?channels,
        if (format == AudioFormat.wav) 'bitDepth': ?bitDepth,
        if (format == AudioFormat.m4a) 'bitRate': ?bitRate,
        'progressId': ?progressId,
      }, (reply) => reply as String);
    });
  }

  @override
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
    return _track(onProgress, cancelToken, (progressId) {
      final method = switch (format) {
        AudioFormat.wav => 'convertToWavBytes',
        AudioFormat.m4a => 'convertToM4aBytes',
      };
      return _invoke(method, {
        'inputData': inputData,
        'formatHint': formatHint,
        'sampleRate': ?sampleRate,
        'channels': ?channels,
        if (format == AudioFormat.wav) 'bitDepth': ?bitDepth,
        if (format == AudioFormat.wav && !includeHeader) 'includeHeader': false,
        if (format == AudioFormat.m4a) 'bitRate': ?bitRate,
        'progressId': ?progressId,
      }, (reply) => reply as Uint8List);
    });
  }

  @override
  Future<String> trim(
    String inputPath,
    String outputPath,
    Duration start,
    Duration end, {
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    return _track(onProgress, cancelToken, (progressId) {
      return _invoke('trimAudio', {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
        'progressId': ?progressId,
      }, (reply) => reply as String);
    });
  }

  @override
  Future<Uint8List> trimBytes(
    Uint8List inputData,
    String formatHint,
    Duration start,
    Duration end, {
    AudioFormat outputFormat = AudioFormat.wav,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) {
    return _track(onProgress, cancelToken, (progressId) {
      return _invoke('trimAudioBytes', {
        'inputData': inputData,
        'formatHint': formatHint,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
        'outputFormat': outputFormat.wireValue,
        'progressId': ?progressId,
      }, (reply) => reply as Uint8List);
    });
  }
}

/// Passes progress to a [ProgressCallback] only when it went up.
class _ProgressListener {
  _ProgressListener(this._callback);

  final ProgressCallback _callback;
  double _last = -1;

  void report(double progress) {
    final value = progress.clamp(0.0, 1.0);
    if (value <= _last) return;
    _last = value;
    _callback(value);
  }
}
