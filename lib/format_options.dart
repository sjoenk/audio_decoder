import 'audio_format.dart';

/// Called with the progress of a long-running operation, from 0.0 to 1.0.
///
/// Calls arrive on the main isolate, at most once per percent, and the last
/// call, when the operation succeeds, is always 1.0.
typedef ProgressCallback = void Function(double progress);

/// Settings that only apply to one output [AudioFormat].
///
/// Pass a [WavOptions] or an [M4aOptions] that matches the `format` given to
/// `AudioDecoder.convertTo` or `AudioDecoder.convertToBytes`.
sealed class FormatOptions {
  const FormatOptions();

  /// The output format these options belong to.
  AudioFormat get format;
}

/// Settings for WAV output.
final class WavOptions extends FormatOptions {
  /// Bits per sample: 8, 16, 24 or 32.
  final int bitDepth;

  /// Whether the output starts with the 44-byte RIFF/WAV header. When false,
  /// the output is raw interleaved PCM. Only `convertToBytes` accepts false.
  final bool includeHeader;

  /// Creates WAV settings; the defaults are 16-bit with a header.
  const WavOptions({this.bitDepth = 16, this.includeHeader = true});

  @override
  AudioFormat get format => AudioFormat.wav;
}

/// Settings for M4A (AAC-LC) output.
final class M4aOptions extends FormatOptions {
  /// Target bit rate in bits per second, from 8000 to 320000.
  ///
  /// Encoders round it to a rate they support: Windows supports 96000,
  /// 128000, 160000 and 192000, and uses the nearest of those.
  final int bitRate;

  /// Creates M4A settings; the default bit rate is 128 kbps.
  const M4aOptions({this.bitRate = 128000});

  @override
  AudioFormat get format => AudioFormat.m4a;
}
