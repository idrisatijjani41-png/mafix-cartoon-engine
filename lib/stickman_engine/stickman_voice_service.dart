
import 'package:flutter/services.dart';

class StickmanVoiceService {
  static const MethodChannel _channel =
      MethodChannel('mafix/stickman_tts');

  Future<bool> isAvailable() async {
    try {
      final result = await _channel.invokeMethod<bool>('isAvailable');
      return result ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> speak(
    String text, {
    String language = 'en-US',
    double speechRate = 0.9,
    double pitch = 1.0,
  }) async {
    if (text.trim().isEmpty) return false;

    try {
      final result = await _channel.invokeMethod<bool>(
        'speak',
        {
          'text': text,
          'language': language,
          'speechRate': speechRate,
          'pitch': pitch,
        },
      );

      return result ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // TTS may not be available.
    } on MissingPluginException {
      // Native TTS channel is not registered.
    }
  }
}
