import 'audio_decoder_exception.dart';

/// The name [AudioDecoderException] had before 1.0.0.
///
/// `on AudioConversionException catch (e)` keeps working, because both names
/// refer to the same class.
@Deprecated('Use AudioDecoderException instead. This alias will be removed in 1.0.0.')
typedef AudioConversionException = AudioDecoderException;
