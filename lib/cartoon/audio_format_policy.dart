import 'dart:io';

import 'package:flutter/services.dart';

/// Audio format handling helpers shared by tests and native integration.
class AudioFormatPolicy {
  static const supportedExtensions = {'mp3', 'aac', 'm4a'};

  static bool isSupported(String path) {
    final name = path.trim().toLower();
    final dot = name.lastIndexOf('.');
    if (dot < 0) return false;
    return supportedExtensions.contains(name.substring(dot + 1));
  }

  static Future<void> verifyNonEmptyFile(String path) async {
    final file = File(path);
    if (!await file.exists()) throw Exception('Audio file does not exist.');
    if (await file.length() <= 0) throw Exception('Audio file is empty.');
  }
}
