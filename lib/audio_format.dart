/// An audio format that audio_decoder can write.
enum AudioFormat {
  /// Uncompressed PCM in a RIFF/WAV container.
  wav('wav'),

  /// AAC in an MPEG-4 (M4A) container. Not available on web.
  m4a('m4a');

  const AudioFormat(this.wireValue);

  /// Stable identifier used to communicate the format to the native platform
  /// implementations. Pinned so it survives Dart-side renames of the enum
  /// constants.
  final String wireValue;
}
