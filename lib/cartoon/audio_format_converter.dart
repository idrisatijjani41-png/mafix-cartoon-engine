import 'package:flutter/services.dart';

/// Calls Android MediaExtractor/MediaCodec converter. The source audio is never
/// modified; the resulting WAV is only for local speaker analysis.
class AudioFormatConverter {
  static const MethodChannel _channel = MethodChannel('mafix/cartoon_renderer');

  Future<String> convertToMono16kWav(String sourcePath, {String? outputPath}) async {
    final result = await _channel.invokeMethod<dynamic>('convertAudioToWav', <String, dynamic>{
      'path': sourcePath,
      if (outputPath != null) 'outputPath': outputPath,
    });
    final path = result is String ? result : result is Map ? result['path']?.toString() : null;
    if (path == null || path.isEmpty) throw PlatformException(code: 'AUDIO_CONVERSION_FAILED', message: 'Android returned no WAV path.');
    return path;
  }
}
