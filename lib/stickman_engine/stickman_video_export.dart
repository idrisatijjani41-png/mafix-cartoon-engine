
import 'package:flutter/services.dart';

/// Connects Flutter Stickman Engine to native Android MP4 encoder.
class StickmanVideoExport {
  StickmanVideoExport();

  static const MethodChannel _channel = MethodChannel(
    'mafix/stickman_video',
  );

  Future<String> exportMp4({
    required List<String> framePaths,
    required int durationSeconds,
    String? audioPath,
    List<Map<String, Object?>> audioSegments = const [],
    void Function(double progress)? onProgress,
  }) async {
    if (framePaths.isEmpty) {
      throw ArgumentError('Ba a samar da frame ba.');
    }

    if (durationSeconds < 1 || durationSeconds > 300) {
      throw ArgumentError(
        'Duration dole ya kasance tsakanin 1 zuwa 300 seconds.',
      );
    }

    if (audioPath != null && audioPath.trim().isEmpty) {
      audioPath = null;
    }

    final validAudioSegments = audioSegments.where((segment) {
      final path = segment['path'];
      final start = segment['startMilliseconds'];

      return path is String &&
          path.trim().isNotEmpty &&
          start is num &&
          start >= 0;
    }).map((segment) {
      return <String, Object?>{
        'path': (segment['path'] as String).trim(),
        'startMilliseconds':
            (segment['startMilliseconds'] as num).toInt(),
      };
    }).toList();

    if (onProgress != null) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'progress') {
          final value = call.arguments;

          if (value is num) {
            onProgress(
              value.toDouble().clamp(0.0, 1.0).toDouble(),
            );
          }
        }
      });
    }

    try {
      final arguments = <String, dynamic>{
        'framePaths': framePaths,
        'durationSeconds': durationSeconds,
      };

      if (validAudioSegments.isNotEmpty) {
        arguments['audioSegments'] = validAudioSegments;
      } else if (audioPath != null) {
        arguments['audioPath'] = audioPath;
      }

      final result = await _channel.invokeMethod<String>(
        'renderFrames',
        arguments,
      );

      if (result == null || result.isEmpty) {
        throw StateError('Android bai dawo da MP4 path ba.');
      }

      return result;
    } on PlatformException catch (error) {
      throw StateError(
        'Stickman MP4 export ya gaza: '
        '${error.message ?? error.code}',
      );
    } finally {
      if (onProgress != null) {
        await _channel.setMethodCallHandler(null);
      }
    }
  }
}
