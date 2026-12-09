import 'dart:io';

import 'package:flutter/services.dart';

/// Uses Android's media codecs to create the mono 16 kHz WAV required by
/// Sherpa-ONNX. The source file is never modified; it remains the audio used
/// for upload and the final MP4 soundtrack.
class AudioFormatConverter {
  static const MethodChannel _channel =
      MethodChannel('mafix/audio_converter');

  Future<String> convertToMono16kWav(String audioPath) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError(
        'Audio conversion for local speaker detection is supported on Android.',
      );
    }

    if (audioPath.trim().isEmpty) {
      throw ArgumentError.value(audioPath, 'audioPath', 'Must not be empty.');
    }

    try {
      final path = await _channel.invokeMethod<String>(
        'convertToMono16kWav',
        {'path': audioPath},
      );
      if (path == null || path.trim().isEmpty) {
        throw StateError('Android did not return a converted WAV path.');
      }
      return path;
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'Could not convert audio to WAV.');
    } on MissingPluginException {
      throw StateError('The Android audio converter is not available.');
    }
  }
}
