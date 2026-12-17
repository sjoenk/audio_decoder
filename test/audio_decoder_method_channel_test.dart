import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';

import 'package:audio_decoder/audio_cancel_token.dart';
import 'package:audio_decoder/audio_decoder_method_channel.dart';
import 'package:audio_decoder/audio_decoder_exception.dart';
import 'package:audio_decoder/audio_format.dart';
import 'package:audio_decoder/waveform_normalization.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MethodChannelAudioDecoder platform = MethodChannelAudioDecoder();
  const MethodChannel channel = MethodChannel('audio_decoder');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('convertToWav sends correct arguments and returns path', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'convertToWav');
      expect(methodCall.arguments['inputPath'], '/input/test.mp3');
      expect(methodCall.arguments['outputPath'], '/output/test.wav');
      return '/output/test.wav';
    });

    expect(
      await platform.convertToWav('/input/test.mp3', '/output/test.wav'),
      '/output/test.wav',
    );
  });

  test('convertToWav sends optional parameters when provided', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'convertToWav');
      expect(methodCall.arguments['inputPath'], '/input/test.mp3');
      expect(methodCall.arguments['outputPath'], '/output/test.wav');
      expect(methodCall.arguments['sampleRate'], 44100);
      expect(methodCall.arguments['channels'], 1);
      expect(methodCall.arguments['bitDepth'], 24);
      return '/output/test.wav';
    });

    expect(
      await platform.convertToWav('/input/test.mp3', '/output/test.wav', sampleRate: 44100, channels: 1, bitDepth: 24),
      '/output/test.wav',
    );
  });

  test('convertToWav omits null optional parameters', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'convertToWav');
      expect(methodCall.arguments.containsKey('sampleRate'), false);
      expect(methodCall.arguments.containsKey('channels'), false);
      expect(methodCall.arguments.containsKey('bitDepth'), false);
      return '/output/test.wav';
    });

    expect(
      await platform.convertToWav('/input/test.mp3', '/output/test.wav'),
      '/output/test.wav',
    );
  });

  test('convertToWav throws AudioDecoderException on PlatformException', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      throw PlatformException(
        code: 'CONVERSION_ERROR',
        message: 'File not found',
      );
    });

    expect(
      () => platform.convertToWav('/input/missing.mp3', '/output/test.wav'),
      throwsA(isA<AudioDecoderException>()),
    );
  });

  test('AudioDecoderException carries the platform error code and details', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      throw PlatformException(code: 'TRIM_ERROR', message: 'Bad range', details: 'more');
    });

    await expectLater(
      platform.trimAudio('/in.mp3', '/out.wav', Duration.zero, const Duration(seconds: 1)),
      throwsA(
        isA<AudioDecoderException>()
            .having((e) => e.code, 'code', 'TRIM_ERROR')
            .having((e) => e.message, 'message', 'Bad range')
            .having((e) => e.details, 'details', 'more'),
      ),
    );
  });

  test('an unexpected native reply becomes an AudioDecoderException', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      return {'durationMs': 'not a number'};
    });

    await expectLater(platform.getAudioInfo('/in.mp3'), throwsA(isA<AudioDecoderException>()));
  });

  test('getWaveform accepts integer amplitudes from native code', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      return [0, 0.5, 1];
    });

    expect(await platform.getWaveform('/in.mp3', 3), [0.0, 0.5, 1.0]);
  });

  test('convertToM4a sends correct arguments and returns path', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'convertToM4a');
      expect(methodCall.arguments, {
        'inputPath': '/input/test.wav',
        'outputPath': '/output/test.m4a',
      });
      return '/output/test.m4a';
    });

    expect(
      await platform.convertToM4a('/input/test.wav', '/output/test.m4a'),
      '/output/test.m4a',
    );
  });

  test('getAudioInfo sends correct arguments and returns AudioInfo', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'getAudioInfo');
      expect(methodCall.arguments, {'path': '/input/test.mp3'});
      return <String, dynamic>{
        'durationMs': 5000,
        'sampleRate': 44100,
        'channels': 2,
        'bitRate': 128000,
        'format': 'mp3',
      };
    });

    final info = await platform.getAudioInfo('/input/test.mp3');
    expect(info.duration, const Duration(seconds: 5));
    expect(info.sampleRate, 44100);
    expect(info.channels, 2);
    expect(info.bitRate, 128000);
    expect(info.format, 'mp3');
  });

  test('trimAudio sends correct arguments and returns path', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'trimAudio');
      expect(methodCall.arguments, {
        'inputPath': '/input/test.mp3',
        'outputPath': '/output/trimmed.wav',
        'startMs': 1000,
        'endMs': 3000,
      });
      return '/output/trimmed.wav';
    });

    expect(
      await platform.trimAudio(
        '/input/test.mp3',
        '/output/trimmed.wav',
        const Duration(seconds: 1),
        const Duration(seconds: 3),
      ),
      '/output/trimmed.wav',
    );
  });

  test('getWaveform sends correct arguments and returns list', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'getWaveform');
      expect(methodCall.arguments, {
        'path': '/input/test.mp3',
        'numberOfSamples': 50,
        'normalization': 'perFile',
      });
      return List<double>.filled(50, 0.5);
    });

    final waveform = await platform.getWaveform('/input/test.mp3', 50);
    expect(waveform.length, 50);
    expect(waveform.first, 0.5);
  });

  test('getWaveform sends absolute normalization when requested', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      expect(methodCall.method, 'getWaveform');
      expect(methodCall.arguments['normalization'], 'absolute');
      return List<double>.filled(50, 0.5);
    });

    await platform.getWaveform(
      '/input/test.mp3',
      50,
      normalization: WaveformNormalization.absolute,
    );
  });

  test('getWaveform converts native PlatformException to AudioDecoderException', () async {
    // Exercises the error path the native side uses for any failure during
    // waveform extraction, including the explicit throw on an unrecognized
    // normalization value. That defense-in-depth branch is unreachable
    // through the enum-typed public Dart API, but stays reachable from
    // direct method-channel callers, so the conversion contract still
    // needs coverage.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      throw PlatformException(
        code: 'WAVEFORM_ERROR',
        message: 'Unknown waveform normalization: foobar',
      );
    });

    expect(
      () => platform.getWaveform('/input/test.mp3', 50),
      throwsA(isA<AudioDecoderException>()),
    );
  });

  test('convertToWav throws when native returns null', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      return null;
    });

    expect(
      () => platform.convertToWav('/input/test.mp3', '/output/test.wav'),
      throwsA(isA<AudioDecoderException>()),
    );
  });

  test('getAudioInfo throws on PlatformException', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      MethodCall methodCall,
    ) async {
      throw PlatformException(
        code: 'INFO_ERROR',
        message: 'File not found',
      );
    });

    expect(
      () => platform.getAudioInfo('/input/missing.mp3'),
      throwsA(isA<AudioDecoderException>()),
    );
  });

  group('bytes API', () {
    final testInput = Uint8List.fromList([1, 2, 3, 4]);

    test('convertToWavBytes sends correct arguments and returns bytes', () async {
      final wavBytes = Uint8List.fromList([0x52, 0x49, 0x46, 0x46]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'convertToWavBytes');
        expect(methodCall.arguments['formatHint'], 'mp3');
        expect(methodCall.arguments['inputData'], isA<Uint8List>());
        return wavBytes;
      });

      final result = await platform.convertToWavBytes(testInput, 'mp3');
      expect(result, wavBytes);
    });

    test('convertToM4aBytes sends correct arguments and returns bytes', () async {
      final m4aBytes = Uint8List.fromList([0x00, 0x00, 0x00, 0x20]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'convertToM4aBytes');
        expect(methodCall.arguments['formatHint'], 'wav');
        expect(methodCall.arguments['inputData'], isA<Uint8List>());
        return m4aBytes;
      });

      final result = await platform.convertToM4aBytes(testInput, 'wav');
      expect(result, m4aBytes);
    });

    test('getAudioInfoBytes sends correct arguments and returns AudioInfo', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'getAudioInfoBytes');
        expect(methodCall.arguments['formatHint'], 'mp3');
        expect(methodCall.arguments['inputData'], isA<Uint8List>());
        return <String, dynamic>{
          'durationMs': 3000,
          'sampleRate': 48000,
          'channels': 1,
          'bitRate': 192000,
          'format': 'mp3',
        };
      });

      final info = await platform.getAudioInfoBytes(testInput, 'mp3');
      expect(info.duration, const Duration(seconds: 3));
      expect(info.sampleRate, 48000);
      expect(info.channels, 1);
      expect(info.bitRate, 192000);
      expect(info.format, 'mp3');
    });

    test('trimAudioBytes sends correct arguments and returns bytes', () async {
      final trimmed = Uint8List.fromList([5, 6, 7]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'trimAudioBytes');
        expect(methodCall.arguments['formatHint'], 'mp3');
        expect(methodCall.arguments['startMs'], 1000);
        expect(methodCall.arguments['endMs'], 3000);
        expect(methodCall.arguments['outputFormat'], 'wav');
        expect(methodCall.arguments['inputData'], isA<Uint8List>());
        return trimmed;
      });

      final result = await platform.trimAudioBytes(
        testInput,
        'mp3',
        const Duration(seconds: 1),
        const Duration(seconds: 3),
      );
      expect(result, trimmed);
    });

    test('trimAudioBytes sends m4a as outputFormat', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.arguments['outputFormat'], 'm4a');
        return Uint8List(1);
      });

      await platform.trimAudioBytes(
        testInput,
        'mp3',
        Duration.zero,
        const Duration(seconds: 1),
        outputFormat: 'm4a',
      );
    });

    test('getWaveformBytes sends correct arguments and returns list', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'getWaveformBytes');
        expect(methodCall.arguments['formatHint'], 'mp3');
        expect(methodCall.arguments['numberOfSamples'], 50);
        expect(methodCall.arguments['normalization'], 'perFile');
        expect(methodCall.arguments['inputData'], isA<Uint8List>());
        return List<double>.filled(50, 0.7);
      });

      final waveform = await platform.getWaveformBytes(testInput, 'mp3', 50);
      expect(waveform.length, 50);
      expect(waveform.first, 0.7);
    });

    test('getWaveformBytes sends absolute normalization when requested', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.arguments['normalization'], 'absolute');
        return List<double>.filled(50, 0.7);
      });

      await platform.getWaveformBytes(
        testInput,
        'mp3',
        50,
        normalization: WaveformNormalization.absolute,
      );
    });

    test('getWaveformBytes converts native PlatformException to AudioDecoderException', () async {
      // Same defence-in-depth coverage as getWaveform — verifies the error
      // path triggered by any native throw (including unknown normalization).
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        throw PlatformException(
          code: 'WAVEFORM_ERROR',
          message: 'Unknown waveform normalization: foobar',
        );
      });

      expect(
        () => platform.getWaveformBytes(testInput, 'mp3', 50),
        throwsA(isA<AudioDecoderException>()),
      );
    });

    test('convertToWavBytes throws AudioDecoderException on PlatformException', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        throw PlatformException(code: 'CONVERSION_ERROR', message: 'Failed');
      });

      expect(
        () => platform.convertToWavBytes(testInput, 'mp3'),
        throwsA(isA<AudioDecoderException>()),
      );
    });

    test('convertToWavBytes throws when native returns null', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        return null;
      });

      expect(
        () => platform.convertToWavBytes(testInput, 'mp3'),
        throwsA(isA<AudioDecoderException>()),
      );
    });

    test('convertToWavBytes sends optional parameters when provided', () async {
      final wavBytes = Uint8List.fromList([0x52, 0x49, 0x46, 0x46]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'convertToWavBytes');
        expect(methodCall.arguments['sampleRate'], 22050);
        expect(methodCall.arguments['channels'], 1);
        expect(methodCall.arguments['bitDepth'], 8);
        return wavBytes;
      });

      final result = await platform.convertToWavBytes(testInput, 'mp3', sampleRate: 22050, channels: 1, bitDepth: 8);
      expect(result, wavBytes);
    });

    test('convertToWavBytes sends includeHeader when false', () async {
      final pcmBytes = Uint8List.fromList([0x01, 0x02]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'convertToWavBytes');
        expect(methodCall.arguments['includeHeader'], false);
        return pcmBytes;
      });

      final result = await platform.convertToWavBytes(testInput, 'mp3', includeHeader: false);
      expect(result, pcmBytes);
    });

    test('convertToWavBytes omits includeHeader when null (default)', () async {
      final wavBytes = Uint8List.fromList([0x52, 0x49, 0x46, 0x46]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        MethodCall methodCall,
      ) async {
        expect(methodCall.method, 'convertToWavBytes');
        expect(methodCall.arguments.containsKey('includeHeader'), false);
        return wavBytes;
      });

      final result = await platform.convertToWavBytes(testInput, 'mp3');
      expect(result, wavBytes);
    });
  });

  group('convertTo and progress', () {
    const progressChannel = EventChannel('audio_decoder/progress');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MockStreamHandlerEventSink? sink;
    var listening = false;

    setUp(() {
      sink = null;
      listening = false;
      messenger.setMockStreamHandler(
        progressChannel,
        MockStreamHandler.inline(
          onListen: (arguments, events) {
            sink = events;
            listening = true;
          },
          onCancel: (arguments) => listening = false,
        ),
      );
    });

    tearDown(() => messenger.setMockStreamHandler(progressChannel, null));

    test('convertTo M4A sends the M4A settings to convertToM4a', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, 'convertToM4a');
        expect(call.arguments['sampleRate'], 48000);
        expect(call.arguments['channels'], 1);
        expect(call.arguments['bitRate'], 96000);
        expect(call.arguments.containsKey('bitDepth'), false);
        expect(call.arguments.containsKey('progressId'), false);
        return '/out.m4a';
      });

      final result = await platform.convertTo(
        '/in.mp3',
        '/out.m4a',
        format: AudioFormat.m4a,
        sampleRate: 48000,
        channels: 1,
        bitRate: 96000,
      );
      expect(result, '/out.m4a');
      expect(listening, isFalse, reason: 'No progress requested, so no listener');
    });

    test('convertTo WAV sends bitDepth to convertToWav', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, 'convertToWav');
        expect(call.arguments['bitDepth'], 24);
        expect(call.arguments.containsKey('bitRate'), false);
        return '/out.wav';
      });

      await platform.convertTo('/in.mp3', '/out.wav', format: AudioFormat.wav, bitDepth: 24, bitRate: 1);
    });

    test('getWaveform reports progress for its call', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, 'getWaveform');
        final id = call.arguments['progressId'] as int;
        sink!.success({'id': id, 'progress': 0.5});
        await pumpEventQueue();
        return [0.1, 0.2];
      });

      final progress = <double>[];
      final result = await platform.getWaveform('/in.mp3', 2, onProgress: progress.add);
      expect(result, [0.1, 0.2]);
      expect(progress, [0.5, 1.0]);
    });

    test('a cancelToken alone sends a progressId but does not listen', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.arguments['progressId'], isA<int>());
        return Uint8List(1);
      });

      await platform.convertToBytes(Uint8List(1), 'mp3', format: AudioFormat.wav, cancelToken: AudioCancelToken());
      expect(listening, isFalse);
    });

    test('an already cancelled token fails without calling native code', () async {
      var called = false;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        called = true;
        return '/out.wav';
      });

      final token = AudioCancelToken()..cancel();
      await expectLater(
        platform.trim('/in.mp3', '/out.wav', Duration.zero, const Duration(seconds: 1), cancelToken: token),
        throwsA(isA<AudioDecoderException>().having((e) => e.isCancelled, 'isCancelled', isTrue)),
      );
      expect(called, isFalse);
    });

    test('cancelling sends cancel with the id of the running call', () async {
      final started = Completer<int>();
      final cancelled = Completer<int>();
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'cancel') {
          cancelled.complete(call.arguments['progressId'] as int);
          return null;
        }
        started.complete(call.arguments['progressId'] as int);
        final id = await cancelled.future;
        throw PlatformException(code: 'CANCELLED', message: 'Cancelled for $id');
      });

      final token = AudioCancelToken();
      final call = platform.getWaveformBytes(Uint8List(1), 'mp3', 10, cancelToken: token);
      final id = await started.future;
      token.cancel();
      await expectLater(
        call,
        throwsA(isA<AudioDecoderException>().having((e) => e.isCancelled, 'isCancelled', isTrue)),
      );
      expect(await cancelled.future, id);
    });

    test('a token cancelled after the call finished sends no cancel', () async {
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        methods.add(call.method);
        return '/out.wav';
      });

      final token = AudioCancelToken();
      await platform.convertTo('/in.mp3', '/out.wav', format: AudioFormat.wav, cancelToken: token);
      token.cancel();
      await pumpEventQueue();
      expect(methods, ['convertToWav']);
    });

    test('progress events for the call reach onProgress, ending at 1.0', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        final id = call.arguments['progressId'] as int;
        sink!.success({'id': id, 'progress': 0.25});
        sink!.success({'id': id + 1000, 'progress': 0.9}); // another call
        sink!.success({'id': id, 'progress': 0.5});
        sink!.success({'id': id, 'progress': 0.4}); // never goes back
        await Future<void>.delayed(Duration.zero);
        return Uint8List(1);
      });

      final progress = <double>[];
      await platform.convertToBytes(
        Uint8List(1),
        'mp3',
        format: AudioFormat.wav,
        onProgress: progress.add,
      );

      expect(progress, [0.25, 0.5, 1.0]);
      await Future<void>.delayed(Duration.zero);
      expect(listening, isFalse, reason: 'The listener is removed after the last call');
    });

    test('a failed call reports no final progress', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        throw PlatformException(code: 'TRIM_ERROR', message: 'Bad');
      });

      final progress = <double>[];
      await expectLater(
        platform.trim('/in.mp3', '/out.wav', Duration.zero, const Duration(seconds: 1), onProgress: progress.add),
        throwsA(isA<AudioDecoderException>()),
      );
      expect(progress, isEmpty);
    });

    test('trimBytes sends the AudioFormat wire value', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, 'trimAudioBytes');
        expect(call.arguments['outputFormat'], 'm4a');
        return Uint8List(1);
      });

      await platform.trimBytes(
        Uint8List(1),
        'mp3',
        Duration.zero,
        const Duration(seconds: 1),
        outputFormat: AudioFormat.m4a,
      );
    });
  });
}
