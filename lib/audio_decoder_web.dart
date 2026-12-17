import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:web/web.dart' as web;

import 'audio_cancel_token.dart';
import 'audio_decoder_exception.dart';
import 'audio_decoder_platform_interface.dart';
import 'audio_format.dart';
import 'audio_info.dart';
import 'format_options.dart';
import 'waveform_normalization.dart';

/// Standard RIFF/WAV header size in bytes (no extra chunks).
const int _wavHeaderSize = 44;

/// Web platform implementation of audio_decoder using the Web Audio API.
///
/// File-based methods are not supported and throw [UnsupportedError].
/// Use the bytes-based API instead.
final class AudioDecoderWeb extends AudioDecoderPlatform {
  /// Creates an [AudioDecoderWeb] instance.
  AudioDecoderWeb();

  /// Registers this implementation as the web platform instance.
  static void registerWith(Registrar registrar) {
    AudioDecoderPlatform.instance = AudioDecoderWeb();
  }

  // --- File-based methods (not supported on web) ---

  @override
  Future<String> convertToWav(
    String inputPath,
    String outputPath, {
    int? sampleRate,
    int? channels,
    int? bitDepth,
  }) async {
    throw UnsupportedError('File-based operations are not supported on web. Use convertToWavBytes instead.');
  }

  @override
  Future<String> convertToM4a(String inputPath, String outputPath) async {
    throw UnsupportedError('File-based operations are not supported on web. Use convertToM4aBytes instead.');
  }

  @override
  Future<AudioInfo> getAudioInfo(String path) async {
    throw UnsupportedError('File-based operations are not supported on web. Use getAudioInfoBytes instead.');
  }

  @override
  Future<String> trimAudio(String inputPath, String outputPath, Duration start, Duration end) async {
    throw UnsupportedError('File-based operations are not supported on web. Use trimAudioBytes instead.');
  }

  @override
  Future<List<double>> getWaveform(
    String path,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    throw UnsupportedError('File-based operations are not supported on web. Use getWaveformBytes instead.');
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
  }) async {
    throw UnsupportedError('File-based operations are not supported on web. Use convertToBytes instead.');
  }

  @override
  Future<String> trim(
    String inputPath,
    String outputPath,
    Duration start,
    Duration end, {
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    throw UnsupportedError('File-based operations are not supported on web. Use trimBytes instead.');
  }

  // --- Bytes-based methods (Web Audio API) ---

  Future<web.AudioBuffer> _decodeAudioData(Uint8List inputData) async {
    final context = web.AudioContext();
    try {
      // Copy data since decodeAudioData detaches the ArrayBuffer
      final copy = Uint8List.fromList(inputData);
      return await context.decodeAudioData(copy.buffer.toJS).toDart;
    } catch (e) {
      if (e is AudioDecoderException) rethrow;
      throw AudioDecoderException('Failed to decode audio data: $e');
    } finally {
      context.close();
    }
  }

  Uint8List _encodeWav(
    web.AudioBuffer buffer, {
    int? startSample,
    int? endSample,
    int? targetChannels,
    int? targetBitDepth,
    bool includeHeader = true,
  }) {
    final sampleRate = buffer.sampleRate.toInt();
    final srcChannels = buffer.numberOfChannels;
    final numChannels = targetChannels ?? srcChannels;
    final start = startSample ?? 0;
    final end = endSample ?? buffer.length;
    final numFrames = end - start;
    final bitsPerSample = targetBitDepth ?? 16;
    final bytesPerSample = bitsPerSample ~/ 8;
    final blockAlign = numChannels * bytesPerSample;
    final dataSize = numFrames * blockAlign;
    final headerSize = includeHeader ? _wavHeaderSize : 0;
    final fileSize = headerSize + dataSize;

    final channels = <Float32List>[];
    for (var ch = 0; ch < srcChannels; ch++) {
      final full = buffer.getChannelData(ch).toDart;
      channels.add(full.sublist(start, end));
    }

    // Mix channels if needed
    final outChannels = <Float32List>[];
    if (numChannels == srcChannels) {
      outChannels.addAll(channels);
    } else if (numChannels < srcChannels) {
      // Mix down (e.g., stereo to mono)
      final mono = Float32List(numFrames);
      for (var i = 0; i < numFrames; i++) {
        var sum = 0.0;
        for (var ch = 0; ch < srcChannels; ch++) {
          sum += channels[ch][i];
        }
        mono[i] = sum / srcChannels;
      }
      outChannels.add(mono);
      for (var ch = 1; ch < numChannels; ch++) {
        outChannels.add(Float32List.fromList(mono));
      }
    } else {
      // Upmix (e.g., mono to stereo): duplicate first channel
      for (var ch = 0; ch < numChannels; ch++) {
        outChannels.add(channels[ch < srcChannels ? ch : 0]);
      }
    }

    final data = ByteData(fileSize);
    var pos = 0;

    if (includeHeader) {
      void writeString(String s) {
        for (var i = 0; i < s.length; i++) {
          data.setUint8(pos++, s.codeUnitAt(i));
        }
      }

      // RIFF header
      writeString('RIFF');
      data.setUint32(pos, 36 + dataSize, Endian.little);
      pos += 4;
      writeString('WAVE');

      // fmt chunk
      writeString('fmt ');
      data.setUint32(pos, 16, Endian.little);
      pos += 4;
      data.setUint16(pos, 1, Endian.little);
      pos += 2; // PCM
      data.setUint16(pos, numChannels, Endian.little);
      pos += 2;
      data.setUint32(pos, sampleRate, Endian.little);
      pos += 4;
      data.setUint32(pos, sampleRate * blockAlign, Endian.little);
      pos += 4;
      data.setUint16(pos, blockAlign, Endian.little);
      pos += 2;
      data.setUint16(pos, bitsPerSample, Endian.little);
      pos += 2;

      // data chunk
      writeString('data');
      data.setUint32(pos, dataSize, Endian.little);
      pos += 4;
    }

    // Interleaved PCM samples
    final maxVal = (1 << (bitsPerSample - 1)) - 1;
    final minVal = -(1 << (bitsPerSample - 1));
    for (var i = 0; i < numFrames; i++) {
      for (var ch = 0; ch < numChannels; ch++) {
        final sample = (outChannels[ch][i] * maxVal).round().clamp(minVal, maxVal);
        if (bitsPerSample == 8) {
          data.setUint8(pos, (sample + 128) & 0xFF);
          pos += 1;
        } else if (bitsPerSample == 16) {
          data.setInt16(pos, sample, Endian.little);
          pos += 2;
        } else if (bitsPerSample == 24) {
          data.setUint8(pos, sample & 0xFF);
          data.setUint8(pos + 1, (sample >> 8) & 0xFF);
          data.setUint8(pos + 2, (sample >> 16) & 0xFF);
          pos += 3;
        } else if (bitsPerSample == 32) {
          data.setInt32(pos, sample, Endian.little);
          pos += 4;
        }
      }
    }

    return data.buffer.asUint8List();
  }

  @override
  Future<Uint8List> convertToWavBytes(
    Uint8List inputData,
    String formatHint, {
    int? sampleRate,
    int? channels,
    int? bitDepth,
    bool? includeHeader,
  }) async {
    try {
      var buffer = await _decodeAudioData(inputData);
      if (sampleRate != null && sampleRate != buffer.sampleRate.toInt()) {
        buffer = await _resample(buffer, sampleRate);
      }
      return _encodeWav(
        buffer,
        targetChannels: channels,
        targetBitDepth: bitDepth,
        includeHeader: includeHeader ?? true,
      );
    } catch (e) {
      if (e is AudioDecoderException) rethrow;
      throw AudioDecoderException('WAV conversion failed: $e');
    }
  }

  Future<web.AudioBuffer> _resample(web.AudioBuffer buffer, int targetSampleRate) async {
    final duration = buffer.duration;
    final targetLength = (duration * targetSampleRate).ceil();
    final offlineCtx = web.OfflineAudioContext(
      buffer.numberOfChannels.toJS,
      targetLength,
      targetSampleRate.toDouble(),
    );
    final source = offlineCtx.createBufferSource();
    source.buffer = buffer;
    source.connect(offlineCtx.destination);
    source.start();
    return await offlineCtx.startRendering().toDart;
  }

  @override
  Future<Uint8List> convertToM4aBytes(Uint8List inputData, String formatHint) async {
    throw AudioDecoderException(
      'M4A encoding is not supported on web',
      details: 'Browsers do not provide a reliable AAC/M4A encoding API. Use convertToWavBytes instead.',
    );
  }

  @override
  Future<AudioInfo> getAudioInfoBytes(Uint8List inputData, String formatHint) async {
    try {
      final buffer = await _decodeAudioData(inputData);
      final durationMs = (buffer.duration * 1000).round();
      final sampleRate = buffer.sampleRate.toInt();
      final channels = buffer.numberOfChannels;
      final bitRate = buffer.duration > 0 ? ((inputData.length * 8) / buffer.duration).round() : 0;
      return AudioInfo(
        duration: Duration(milliseconds: durationMs),
        sampleRate: sampleRate,
        channels: channels,
        bitRate: bitRate,
        format: formatHint,
      );
    } catch (e) {
      if (e is AudioDecoderException) rethrow;
      throw AudioDecoderException('Failed to get audio info: $e');
    }
  }

  @override
  Future<Uint8List> trimAudioBytes(
    Uint8List inputData,
    String formatHint,
    Duration start,
    Duration end, {
    String outputFormat = 'wav',
  }) async {
    if (outputFormat == 'm4a') {
      throw AudioDecoderException(
        'M4A encoding is not supported on web',
        details: 'Use AudioFormat.wav as outputFormat instead.',
      );
    }
    try {
      final buffer = await _decodeAudioData(inputData);
      final sampleRate = buffer.sampleRate;
      final startSample = (start.inMilliseconds * sampleRate / 1000).round();
      final endSample = min((end.inMilliseconds * sampleRate / 1000).round(), buffer.length);
      return _encodeWav(buffer, startSample: startSample, endSample: endSample);
    } catch (e) {
      if (e is AudioDecoderException) rethrow;
      throw AudioDecoderException('Trim failed: $e');
    }
  }

  @override
  Future<List<double>> getWaveformBytes(
    Uint8List inputData,
    String formatHint,
    int numberOfSamples, {
    WaveformNormalization normalization = WaveformNormalization.perFile,
    ProgressCallback? onProgress,
    AudioCancelToken? cancelToken,
  }) async {
    _throwIfCancelled(cancelToken);
    final result = await _waveformBytes(inputData, numberOfSamples, normalization);
    return _finish(result, onProgress, cancelToken);
  }

  Future<List<double>> _waveformBytes(
    Uint8List inputData,
    int numberOfSamples,
    WaveformNormalization normalization,
  ) async {
    try {
      final buffer = await _decodeAudioData(inputData);
      final channelData = buffer.getChannelData(0).toDart;
      final totalSamples = channelData.length;

      if (totalSamples == 0) {
        return List.filled(numberOfSamples, 0.0);
      }

      final samplesPerWindow = max(1, totalSamples ~/ numberOfSamples);
      final waveform = <double>[];
      var maxRms = 0.0;

      for (var i = 0; i < numberOfSamples; i++) {
        final start = i * totalSamples ~/ numberOfSamples;
        final end = min(start + samplesPerWindow, totalSamples);
        if (start >= totalSamples) break;

        var sumSquares = 0.0;
        for (var j = start; j < end; j++) {
          final s = channelData[j];
          sumSquares += s * s;
        }
        final rms = sqrt(sumSquares / (end - start));
        waveform.add(rms);
        if (rms > maxRms) maxRms = rms;
      }

      // Web Audio API delivers samples already in [-1.0, 1.0], so absolute
      // normalization is the raw RMS value. Per-file normalization scales by
      // the loudest window in this file.
      final List<double> result;
      switch (normalization) {
        case WaveformNormalization.perFile:
          result = waveform.map((rms) => maxRms > 0 ? rms / maxRms : 0.0).toList();
        case WaveformNormalization.absolute:
          result = List<double>.from(waveform);
      }

      while (result.length < numberOfSamples) {
        result.add(0.0);
      }

      return result;
    } catch (e) {
      if (e is AudioDecoderException) rethrow;
      throw AudioDecoderException('Waveform extraction failed: $e');
    }
  }

  // The Web Audio API decodes in one step without reporting progress and
  // cannot be stopped, so these report 1.0 once done, and a call whose token
  // was cancelled meanwhile fails after decoding.

  static void _throwIfCancelled(AudioCancelToken? cancelToken) {
    if (cancelToken?.isCancelled ?? false) {
      throw const AudioDecoderException('Cancelled', code: AudioDecoderException.cancelledCode);
    }
  }

  static T _finish<T>(T result, ProgressCallback? onProgress, AudioCancelToken? cancelToken) {
    _throwIfCancelled(cancelToken);
    onProgress?.call(1.0);
    return result;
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
  }) async {
    _throwIfCancelled(cancelToken);
    final result = switch (format) {
      AudioFormat.wav => await convertToWavBytes(
        inputData,
        formatHint,
        sampleRate: sampleRate,
        channels: channels,
        bitDepth: bitDepth,
        includeHeader: includeHeader,
      ),
      AudioFormat.m4a => await convertToM4aBytes(inputData, formatHint),
    };
    return _finish(result, onProgress, cancelToken);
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
  }) async {
    _throwIfCancelled(cancelToken);
    final result = await trimAudioBytes(inputData, formatHint, start, end, outputFormat: outputFormat.wireValue);
    return _finish(result, onProgress, cancelToken);
  }
}
