import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:audio_decoder/audio_decoder.dart';

import 'test_helpers.dart';

/// Samples and FNV-1a hash of each MP3's default convertToWav PCM. The lengths
/// equal ffmpeg's. The hashes are those of arm64; dr_mp3's x86 SIMD path
/// rounds a little differently.
const _expectedMp3 = <String, ({int samples, int hash})>{
  'test_tone.mp3': (samples: 132300, hash: 0x9c6a6f8b73428598),
  'mp3_vbr_stereo_44k.mp3': (samples: 529200, hash: 0x0a3d7198f6440e1b),
  'mp3_cbr_mono_22k_noxing.mp3': (samples: 133632, hash: 0x84cabd51aef9a95b),
  'mp3_cbr_stereo_48k_id3.mp3': (samples: 576000, hash: 0x6c96a80e4d4f1799),
  'mp3_mpeg2_stereo_16k.mp3': (samples: 192000, hash: 0x47c516f6ed92af59),
};

const _arm64 = {Abi.iosArm64, Abi.macosArm64};

const _channel = MethodChannel('audio_decoder');

/// 64-bit FNV-1a, wrapping like the C reference.
int fnv1a64(Uint8List bytes) {
  var h = 0xcbf29ce484222325;
  for (final b in bytes) {
    h ^= b;
    h *= 0x100000001b3;
  }
  return h;
}

// iOS and macOS decode MP3 with dr_mp3. AVFoundation alone trimmed the
// decoder delay inconsistently, so the same file could decode to lengths 529
// frames apart.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory('${Directory.systemTemp.path}/audio_decoder_apple_mp3_test')..createSync(recursive: true);
    if (Platform.isIOS || Platform.isMacOS) {
      await _channel.invokeMethod<bool>('setNativeMp3Enabled', {'enabled': true});
    }
  });

  tearDownAll(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<String> copyAsset(String name) async {
    final data = await rootBundle.load('assets/$name');
    final file = File('${tempDir.path}/$name');
    await file.writeAsBytes(data.buffer.asUint8List());
    return file.path;
  }

  Future<Uint8List> decode(String input, String name) async {
    final out = '${tempDir.path}/$name.wav';
    await AudioDecoder.convertToWav(input, out);
    return File(out).readAsBytes();
  }

  group('MP3 decodes the same on every run', skip: !(Platform.isIOS || Platform.isMacOS), () {
    for (final MapEntry(key: asset, value: expected) in _expectedMp3.entries) {
      testWidgets(asset, (tester) async {
        final input = await copyAsset(asset);
        final first = await decode(input, '$asset.1');
        final second = await decode(input, '$asset.2');
        expect(second, orderedEquals(first), reason: 'two decodes differ');
        validateWavHeader(first);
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
      final input = await copyAsset('mp3_vbr_stereo_44k.mp3');
      final out = '${tempDir.path}/trim.wav';
      await AudioDecoder.trimAudio(
        input,
        out,
        const Duration(milliseconds: 1000),
        const Duration(milliseconds: 3500),
      );
      final wav = await File(out).readAsBytes();
      validateWavHeader(wav);
      // 2.5 s at 44.1 kHz stereo 16-bit, to the sample.
      expect(wav.length - 44, 110250 * 2 * 2);
    });
  });
}
