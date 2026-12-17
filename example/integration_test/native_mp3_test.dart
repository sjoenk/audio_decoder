import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:integration_test/integration_test.dart';

import 'package:audio_decoder/audio_decoder.dart';

import 'test_status.dart';

import 'test_helpers.dart';

/// MP3 inputs that cover CBR/VBR, mono/stereo, 16–48 kHz (MPEG-1 and
/// MPEG-2), with and without an ID3v2 tag and a Xing/LAME header.
const mp3Assets = [
  'test_tone.mp3',
  'mp3_vbr_stereo_44k.mp3',
  'mp3_cbr_mono_22k_noxing.mp3',
  'mp3_cbr_stereo_48k_id3.mp3',
  'mp3_mpeg2_stereo_16k.mp3',
];

const _channel = MethodChannel('audio_decoder');

/// Samples and FNV-1a hash of each MP3's default convertToWav PCM. The lengths
/// equal ffmpeg's. The hashes are those of arm64, where Android, iOS and macOS
/// give the same bytes; dr_mp3's x86 SIMD path rounds a little differently.
const _expectedMp3 = <String, ({int samples, int hash})>{
  'test_tone.mp3': (samples: 132300, hash: 0x9c6a6f8b73428598),
  'mp3_vbr_stereo_44k.mp3': (samples: 529200, hash: 0x0a3d7198f6440e1b),
  'mp3_cbr_mono_22k_noxing.mp3': (samples: 133632, hash: 0x84cabd51aef9a95b),
  'mp3_cbr_stereo_48k_id3.mp3': (samples: 576000, hash: 0x6c96a80e4d4f1799),
  'mp3_mpeg2_stereo_16k.mp3': (samples: 192000, hash: 0x47c516f6ed92af59),
};

const _arm64 = {Abi.androidArm64, Abi.iosArm64, Abi.macosArm64};

/// 64-bit FNV-1a, wrapping like the C reference.
int fnv1a64(Uint8List bytes) {
  var h = 0xcbf29ce484222325;
  for (final b in bytes) {
    h ^= b;
    h *= 0x100000001b3;
  }
  return h;
}

/// Switches the Android plugin between the in-process MP3 decoder and
/// MediaCodec. Returns whether the native library is available.
Future<bool> setNativeMp3(bool enabled) async =>
    await _channel.invokeMethod<bool>('setNativeMp3Enabled', {'enabled': enabled}) ?? false;

/// Switches the Android plugin between the C and the Kotlin PCM converter.
Future<bool> setNativeConverter(bool enabled) async =>
    await _channel.invokeMethod<bool>('setNativeConverterEnabled', {'enabled': enabled}) ?? false;

/// How far the native decoder's PCM is from MediaCodec's.
class PcmComparison {
  PcmComparison(Int16List reference, Int16List actual)
    : referenceSamples = reference.length,
      actualSamples = actual.length {
    final n = min(reference.length, actual.length);
    var signal = 0.0;
    var noise = 0.0;
    for (var i = 0; i < n; i++) {
      final r = reference[i];
      final d = (actual[i] - r).abs();
      signal += r * r;
      noise += d * d;
      if (d > maxDiff) maxDiff = d;
      if (d <= 4) within4++;
    }
    compared = n;
    snrDb = noise == 0 ? double.infinity : 10 * log(signal / noise) / ln10;
  }

  final int referenceSamples;
  final int actualSamples;
  int compared = 0;
  int maxDiff = 0;
  int within4 = 0;
  double snrDb = 0;

  double get within4Ratio => compared == 0 ? 0 : within4 / compared;

  @override
  String toString() =>
      'samples $actualSamples vs $referenceSamples, max diff $maxDiff LSB, '
      '${(within4Ratio * 100).toStringAsFixed(3)}% within 4 LSB, SNR ${snrDb.toStringAsFixed(1)} dB';
}

/// The 16-bit samples of a WAV file written by the plugin (44-byte header).
Int16List pcmOf(Uint8List wav) {
  validateWavHeader(wav);
  // Copy so the samples start at offset 0 of their own buffer.
  return Uint8List.fromList(wav.sublist(44)).buffer.asInt16List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    // On iOS only the temp directory itself is writable.
    final base = Platform.isAndroid ? '${Directory.systemTemp.parent.path}/files' : Directory.systemTemp.path;
    tempDir = Directory('$base/audio_decoder_native_test')..createSync(recursive: true);
  });

  tearDownAll(() async {
    await setNativeMp3(true);
    if (Platform.isAndroid) await setNativeConverter(true);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<String> copyAsset(String name) async {
    final data = await rootBundle.load('assets/$name');
    final file = File('${tempDir.path}/$name');
    await file.writeAsBytes(data.buffer.asUint8List());
    return file.path;
  }

  Future<Uint8List> decode(String input, String name, {required bool native, int? sampleRate, int? channels}) async {
    await setNativeMp3(native);
    final out = '${tempDir.path}/$name.${native ? 'native' : 'mediacodec'}.wav';
    await AudioDecoder.convertToWav(input, out, sampleRate: sampleRate, channels: channels);
    return File(out).readAsBytes();
  }

  group('native MP3 decoder matches MediaCodec', skip: !Platform.isAndroid, () {
    testWidgets('native library is available', (tester) async {
      expect(await setNativeMp3(true), isTrue);
    });

    for (final asset in mp3Assets) {
      testWidgets(asset, (tester) async {
        final input = await copyAsset(asset);
        final reference = await decode(input, asset, native: false);
        final actual = await decode(input, asset, native: true);

        final refHeader = validateWavHeader(reference);
        final actHeader = validateWavHeader(actual);
        expect(actHeader['sampleRate'], refHeader['sampleRate']);
        expect(actHeader['channels'], refHeader['channels']);

        final cmp = PcmComparison(pcmOf(reference), pcmOf(actual));
        // ignore: avoid_print
        print('native vs MediaCodec, $asset: $cmp');
        // Same length and alignment, and as close as two MP3 decoders get:
        // float decoders such as dr_mp3, ffmpeg and Apple's all differ from
        // Android's fixed-point decoder by up to ~71 LSB (76 dB SNR) on music.
        expect(cmp.actualSamples, cmp.referenceSamples);
        expect(cmp.snrDb, greaterThanOrEqualTo(70));
        expect(cmp.within4Ratio, greaterThanOrEqualTo(0.99));
        expect(cmp.maxDiff, lessThanOrEqualTo(128));
      });
    }

    testWidgets('resampled mono output stays within the norm', (tester) async {
      final input = await copyAsset('mp3_vbr_stereo_44k.mp3');
      final reference = await decode(input, 'resampled', native: false, sampleRate: 22050, channels: 1);
      final actual = await decode(input, 'resampled', native: true, sampleRate: 22050, channels: 1);
      final cmp = PcmComparison(pcmOf(reference), pcmOf(actual));
      // ignore: avoid_print
      print('native vs MediaCodec, 22.05 kHz mono: $cmp');
      expect(cmp.actualSamples, cmp.referenceSamples);
      expect(cmp.snrDb, greaterThanOrEqualTo(70));
    });
  });

  group('C converter gives the same bytes as the Kotlin one', skip: !Platform.isAndroid, () {
    const configs = <(String, int?, int?, int?)>[
      ('test_tone.wav', 22050, 1, 16),
      ('test_tone.wav', 48000, 2, 24),
      ('test_tone.m4a', 16000, 1, 8),
      ('test_tone.m4a', null, 1, 32),
      ('mp3_vbr_stereo_44k.mp3', 22050, 1, 16),
      ('mp3_vbr_stereo_44k.mp3', 8000, 2, 16),
      ('mp3_cbr_mono_22k_noxing.mp3', 44100, 2, 16),
      ('mp3_mpeg2_stereo_16k.mp3', 44100, 1, 24),
    ];
    for (final (asset, rate, channels, bits) in configs) {
      testWidgets('$asset to ${rate ?? 'source'} Hz, $channels ch, $bits bit', (tester) async {
        await setNativeMp3(true);
        final input = await copyAsset(asset);
        Future<Uint8List> convert(bool native) async {
          await setNativeConverter(native);
          final out = '${tempDir.path}/conv.${native ? 'c' : 'kotlin'}.wav';
          await AudioDecoder.convertToWav(input, out, sampleRate: rate, channels: channels, bitDepth: bits);
          return File(out).readAsBytes();
        }

        final kotlin = await convert(false);
        final c = await convert(true);
        expect(c.length, kotlin.length);
        expect(c, orderedEquals(kotlin));
      });
    }
  });

  // dr_mp3 runs on Android, iOS and macOS. AVFoundation alone trimmed the
  // decoder delay inconsistently, so the same file could decode to lengths
  // 529 frames apart.
  group(
    'MP3 decodes the same on every run and platform',
    skip: !(Platform.isAndroid || Platform.isIOS || Platform.isMacOS),
    () {
      for (final MapEntry(key: asset, value: expected) in _expectedMp3.entries) {
        testWidgets(asset, (tester) async {
          await setNativeMp3(true);
          final input = await copyAsset(asset);
          final first = await decode(input, '$asset.1', native: true);
          final second = await decode(input, '$asset.2', native: true);
          expect(second, orderedEquals(first), reason: 'two decodes differ');
          final pcm = Uint8List.sublistView(first, 44);
          final hash = fnv1a64(pcm);
          // ignore: avoid_print
          print('$asset: ${pcm.length ~/ 2} samples, fnv1a64 ${hash.toUnsigned(64).toRadixString(16)}');
          expect(pcm.length ~/ 2, expected.samples);
          if (_arm64.contains(Abi.current())) {
            expect(hash, expected.hash, reason: 'PCM differs from the arm64 reference decode');
          }
        });
      }

      testWidgets('trim cuts at the requested sample', (tester) async {
        await setNativeMp3(true);
        final input = await copyAsset('mp3_vbr_stereo_44k.mp3');
        final out = '${tempDir.path}/trim.wav';
        await AudioDecoder.trimAudio(
          input,
          out,
          start: const Duration(milliseconds: 1000),
          end: const Duration(milliseconds: 3500),
        );
        final wav = await File(out).readAsBytes();
        validateWavHeader(wav);
        // 2.5 s at 44.1 kHz stereo 16-bit, to the sample.
        expect(wav.length - 44, 110250 * 2 * 2);
      });
    },
  );
}
