
import 'package:flutter/services.dart';

class StickmanVoiceService {
  StickmanVoiceService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('mafix/stickman_tts');

  final MethodChannel _channel;

  Future<bool> isAvailable() async {
    final result = await _channel.invokeMethod<bool>('isAvailable');
    return result ?? false;
  }

  Future<void> speak(
    String text, {
    String language = 'en-US',
    double speechRate = 0.9,
    double pitch = 1.0,
  }) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;

    await _channel.invokeMethod<void>('speak', {
      'text': cleaned,
      'language': language,
      'speechRate': speechRate.clamp(0.5, 2.0),
      'pitch': pitch.clamp(0.5, 2.0),
    });
  }

  Future<void> stop() async {
    await _channel.invokeMethod<void>('stop');
  }
}
