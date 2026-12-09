import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';

/// Converts Android-supported audio to mono 16 kHz PCM WAV.
class AudioFormatConverter {
  static const MethodChannel _channel = MethodChannel('mafix/cartoon_renderer');

  Future<String> convertToMono16kWav(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists() || await source.length() <= 0) {
      throw Exception('Audio file is missing or empty.');
    }

    final dir = await getTemporaryDirectory();
    final output = '${dir.path}/mafix_diarization_${DateTime.now().microsecondsSinceEpoch}.wav';
    final result = await _channel.invokeMethod<dynamic>('convertAudioToWav', {
      'path': source.absolute.path,
      'outputPath': output,
    });

    final path = result is String
        ? result
        : (result is Map ? result['path']?.toString() : null);
    if (path == null || path.isEmpty) throw Exception('Native WAV conversion returned no output.');
    final file = File(path);
    if (!await file.exists() || await file.length() <= 44) {
      throw Exception('Native WAV conversion produced no usable PCM audio.');
    }
    return file.path;
  }
}
