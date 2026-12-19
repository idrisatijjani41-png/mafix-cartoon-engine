
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'stickman_models.dart';
import 'stickman_renderer.dart';

class StickmanFrameGenerator {
  static const int width = 1080;
  static const int height = 1920;
  static const int fps = 24;
  static const int animationCycleSeconds = 8;

  /// Generates PNG frames sequentially for MP4 encoding.
  ///
  /// Returns the full paths of all generated frames.
  static Future<List<String>> generateFrames({
    required StickmanScene scene,
    required int durationSeconds,
    void Function(double progress)? onProgress,
  }) async {
    if (durationSeconds < 1 || durationSeconds > 300) {
      throw ArgumentError(
        'Duration dole ya kasance tsakanin 1 zuwa 300 seconds.',
      );
    }

    final frameCount = durationSeconds * fps;

    final tempDirectory = await getTemporaryDirectory();

    final runDirectory = Directory(
      '${tempDirectory.path}/mafix_stickman_frames/'
      '${DateTime.now().microsecondsSinceEpoch}',
    );

    await runDirectory.create(recursive: true);

    final framePaths = <String>[];

    try {
      for (var frameIndex = 0; frameIndex < frameCount; frameIndex++) {
        // Repeat the 8-second animation cycle throughout the video.
        final elapsedSeconds = frameIndex / fps;
        final animationPhase =
            (elapsedSeconds % animationCycleSeconds) /
            animationCycleSeconds;

        final bytes = await StickmanRenderer.renderFrame(
          scene: scene,
          progress: animationPhase,
          width: width,
          height: height,
        );

        final file = File(
          '${runDirectory.path}/frame_'
          '${frameIndex.toString().padLeft(6, '0')}.png',
        );

        await file.writeAsBytes(bytes, flush: false);

        framePaths.add(file.path);

        onProgress?.call((frameIndex + 1) / frameCount);
      }

      return framePaths;
    } catch (_) {
      if (await runDirectory.exists()) {
        await runDirectory.delete(recursive: true);
      }
      rethrow;
    }
  }

  /// Deletes generated PNG frames after MP4 export.
  static Future<void> deleteFrames(List<String> framePaths) async {
    if (framePaths.isEmpty) return;

    final firstFile = File(framePaths.first);
    final runDirectory = firstFile.parent;

    if (await runDirectory.exists()) {
      await runDirectory.delete(recursive: true);
    }
  }
}
