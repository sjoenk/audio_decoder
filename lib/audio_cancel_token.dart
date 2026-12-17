import 'dart:async';

/// Cancels a running conversion, trim or waveform call.
///
/// Pass the token as `cancelToken` to one or more calls, and call [cancel]
/// to stop them. A cancelled call fails with an `AudioDecoderException` whose
/// `isCancelled` is true, and a file it was writing is removed. A call that
/// gets a token that is already cancelled fails without starting.
///
/// Cancelling is best effort: a call that finishes before the platform sees
/// the cancel completes normally.
final class AudioCancelToken {
  /// Creates a token that is not cancelled yet.
  AudioCancelToken();

  final _cancelled = Completer<void>();

  /// Whether [cancel] has been called.
  bool get isCancelled => _cancelled.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _cancelled.future;

  /// Cancels the calls that use this token. Calling it again does nothing.
  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}
