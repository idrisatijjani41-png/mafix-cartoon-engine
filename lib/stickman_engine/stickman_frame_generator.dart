
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

import 'stickman_models.dart';
import 'stickman_renderer.dart';
import 'stickman_subtitle_engine.dart';

class StickmanFrameGenerator {
  StickmanFrameGenerator._();

  static const int width = 1080;
  static const int height = 1920;
  static const int fps = 24;
  static const int animationCycleSeconds = 8;

  static Future<List<String>> generateFrames({
    required StickmanScene scene,
    required int durationSeconds,
    List<Uint8List> backgroundImages = const [],
    List<StickmanSubtitleCue> dialogueCues = const [],
    void Function(double progress)? onProgress,
  }) async {
    if (durationSeconds < 1 || durationSeconds > 300) {
      throw ArgumentError(
        'Duration dole ya kasance tsakanin 1 zuwa 300 seconds.',
      );
    }

    if (scene.characters.length > 6) {
      throw ArgumentError(
        'Adadin characters bai kamata ya wuce 6 ba.',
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

    ui.Codec? activeCodec;
    ui.Image? activeImage;
    int activeBackgroundIndex = -1;

    try {
      for (var frameIndex = 0;
          frameIndex < frameCount;
          frameIndex++) {
        final elapsedSeconds = frameIndex / fps;
        final elapsedMilliseconds =
            (elapsedSeconds * 1000).round();

        final animationPhase =
            (elapsedSeconds % animationCycleSeconds) /
            animationCycleSeconds;

        ui.Image? frameBackground;

        if (backgroundImages.isNotEmpty) {
          final backgroundIndex = (
            frameIndex * backgroundImages.length ~/ frameCount
          ).clamp(0, backgroundImages.length - 1);

          if (backgroundIndex != activeBackgroundIndex) {
            activeImage?.dispose();
            activeImage = null;

            activeCodec?.dispose();
            activeCodec = null;

            final bytes = backgroundImages[backgroundIndex];

            if (bytes.isNotEmpty) {
              activeCodec = await ui.instantiateImageCodec(bytes);
              final decoded = await activeCodec.getNextFrame();
              activeImage = decoded.image;
            }

            activeBackgroundIndex = backgroundIndex;
          }

          frameBackground = activeImage;
        }

        StickmanScene frameScene = scene;

        if (dialogueCues.isNotEmpty) {
          StickmanSubtitleCue? activeCue;

          for (final cue in dialogueCues) {
            if (elapsedMilliseconds >= cue.startMilliseconds &&
                elapsedMilliseconds < cue.endMilliseconds) {
              activeCue = cue;
              break;
            }
          }

          final characters = <StickmanCharacter>[];

          for (final character in scene.characters) {
            var action = character.action;

            if (action == StickmanAction.talk) {
              action = StickmanAction.idle;
            }

            if (activeCue != null &&
                character.index == activeCue.speakerIndex) {
              action = StickmanAction.talk;
            }

            characters.add(
              StickmanCharacter(
                index: character.index,
                color: character.color,
                action: action,
                name: character.name,
              ),
            );
          }

          frameScene = StickmanScene(
            prompt: scene.prompt,
            durationSeconds: scene.durationSeconds,
            characters: characters,
            subtitle: activeCue?.text ?? '',
          );
        }

        final bytes = await StickmanRenderer.renderFrame(
          scene: frameScene,
          progress: animationPhase,
          backgroundImage: frameBackground,
          width: width,
          height: height,
        );

        final file = File(
          '${runDirectory.path}/frame_'
          '${frameIndex.toString().padLeft(6, '0')}.png',
        );

        await file.writeAsBytes(bytes, flush: false);
        framePaths.add(file.path);

        onProgress?.call(
          (frameIndex + 1) / frameCount,
        );
      }

      return framePaths;
    } catch (_) {
      if (await runDirectory.exists()) {
        await runDirectory.delete(recursive: true);
      }

      rethrow;
    } finally {
      activeImage?.dispose();
      activeCodec?.dispose();
    }
  }

  static Future<void> deleteFrames(
    List<String> framePaths,
  ) async {
    if (framePaths.isEmpty) return;

    final firstFile = File(framePaths.first);
    final runDirectory = firstFile.parent;

    if (await runDirectory.exists()) {
      await runDirectory.delete(recursive: true);
    }
  }
}
