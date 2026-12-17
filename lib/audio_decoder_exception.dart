/// Exception thrown when audio_decoder cannot convert, trim or analyze audio.
///
/// Contains a human-readable [message], the platform's error [code] when there
/// is one, and optional [details] from the native platform.
///
/// Invalid arguments (such as a negative sample rate or a trim range that ends
/// before it starts) are reported with an [ArgumentError] instead.
final class AudioDecoderException implements Exception {
  /// A human-readable description of the error.
  final String message;

  /// The error code reported by the native platform, such as
  /// `INVALID_ARGUMENTS` or `CONVERSION_ERROR`, or `null` when the error was
  /// raised in Dart.
  final String? code;

  /// Optional platform-specific details about the failure.
  final String? details;

  /// The [code] of a call that was cancelled with an `AudioCancelToken`.
  static const cancelledCode = 'CANCELLED';

  /// Whether the call was cancelled with an `AudioCancelToken`.
  bool get isCancelled => code == cancelledCode;

  /// Creates an [AudioDecoderException] with the given [message] and
  /// optional [code] and [details].
  const AudioDecoderException(this.message, {this.code, this.details});

  @override
  String toString() {
    final buffer = StringBuffer('AudioDecoderException');
    if (code != null) buffer.write(' [$code]');
    buffer.write(': $message');
    if (details != null) buffer.write(' ($details)');
    return buffer.toString();
  }
}
