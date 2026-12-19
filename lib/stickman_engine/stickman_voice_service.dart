
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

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

  /// Generates dialogue as an audio file on the device.
  ///
  /// Returns the generated audio file path.
  /// Returns null if synthesis fails.
  Future<String?> synthesizeToFile(
    String text, {
    String language = 'en-US',
    double speechRate = 0.9,
    double pitch = 1.0,
  }) async {
    final dialogue = text.trim();

    if (dialogue.isEmpty) return null;

    try {
      final directory = await getTemporaryDirectory();

      final outputFile = File(
        '${directory.path}/mafix_stickman_voice_${DateTime.now().microsecondsSinceEpoch}.wav',
      );

      final result = await _channel.invokeMethod<String>(
        'synthesizeToFile',
        {
          'text': dialogue,
          'outputPath': outputFile.path,
          'language': language,
          'speechRate': speechRate,
          'pitch': pitch,
        },
      );

      if (result == null || result.isEmpty) {
        return null;
      }

      final generatedFile = File(result);

      if (!await generatedFile.exists()) {
        return null;
      }

      if (await generatedFile.length() <= 0) {
        return null;
      }

      return generatedFile.path;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on FileSystemException {
      return null;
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
