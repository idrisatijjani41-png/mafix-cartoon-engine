
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

import 'stickman_animation.dart';
import 'stickman_models.dart';
import 'stickman_renderer.dart';
import 'stickman_subtitle_engine.dart';
import 'stickman_ai_scene_engine.dart';

class StickmanFrameGenerator {
  StickmanFrameGenerator._();

  static const int width = 1080;
  static const int height = 1920;
  static const int fps = 30;
  static const int animationCycleSeconds = 8;

  static Future<List<String>> generateFrames({
    required StickmanScene scene,
    required int durationSeconds,
    List<Uint8List> backgroundImages = const [],
    Map<int, Uint8List> aiSceneBackgrounds = const {},
    List<StickmanAiSceneCue> aiSceneCues = const [],
    List<StickmanSubtitleCue> dialogueCues = const [],
    void Function(double progress)? onProgress,
    // When set, every frame is handed over as raw RGBA pixels the moment it
    // is drawn and nothing is written to disk.
    Future<void> Function(Uint8List rgba, int frameIndex)? onFrame,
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

    if (onFrame == null) {
      await runDirectory.create(recursive: true);
    }

    final framePaths = <String>[];

    ui.Codec? activeCodec;
    ui.Image? activeImage;
    int activeBackgroundKey = -1;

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

        StickmanAiSceneCue? activeAiScene;

        for (final cue in aiSceneCues) {
          if (elapsedMilliseconds >= cue.startMilliseconds &&
              elapsedMilliseconds < cue.endMilliseconds) {
            activeAiScene = cue;
            break;
          }
        }

        Uint8List? selectedBackground;
        int selectedBackgroundKey = -1;

        if (activeAiScene != null &&
            aiSceneBackgrounds.containsKey(activeAiScene.index)) {
          selectedBackground =
              aiSceneBackgrounds[activeAiScene.index];

          selectedBackgroundKey = 100000 + activeAiScene.index;
        } else if (aiSceneCues.isEmpty && backgroundImages.isNotEmpty) {
          final fallbackIndex = (
            frameIndex * backgroundImages.length ~/ frameCount
          ).clamp(0, backgroundImages.length - 1).toInt();

          selectedBackground = backgroundImages[fallbackIndex];
          selectedBackgroundKey = fallbackIndex;
        }

        if (selectedBackgroundKey != activeBackgroundKey) {
          activeImage?.dispose();
          activeImage = null;

          activeCodec?.dispose();
          activeCodec = null;

          if (selectedBackground != null &&
              selectedBackground.isNotEmpty) {
            activeCodec = await ui.instantiateImageCodec(
              selectedBackground,
            );

            final decoded = await activeCodec.getNextFrame();
            activeImage = decoded.image;
          }

          activeBackgroundKey = selectedBackgroundKey;
        }

        final frameBackground = activeImage;

        StickmanSubtitleCue? activeSubtitle;

        for (final cue in dialogueCues) {
          if (elapsedMilliseconds >= cue.startMilliseconds &&
              elapsedMilliseconds < cue.endMilliseconds) {
            activeSubtitle = cue;
            break;
          }
        }

        StickmanAiDialogueCue? activeAiDialogue;

        if (activeAiScene != null) {
          for (final cue in activeAiScene.dialogue) {
            if (elapsedMilliseconds >= cue.startMilliseconds &&
                elapsedMilliseconds < cue.endMilliseconds) {
              activeAiDialogue = cue;
              break;
            }
          }
        }

        // Collect AI position and emotion instructions.
        final characterPositions = <int, String>{};
        final characterEmotions = <int, String>{};

        if (activeAiScene != null) {
          for (final actionCue in activeAiScene.actions) {
            characterPositions[actionCue.characterIndex] =
                actionCue.position;

            characterEmotions[actionCue.characterIndex] =
                actionCue.emotion;
          }
        }

        final characters = <StickmanCharacter>[];
        final characterPoses = <int, StickmanPose>{};
        final characterX = <int, double>{};
        final characterFacing = <int, double>{};
        final characterTargets = <int, String>{};
        final characterDetails = <int, String>{};
        final characterBeatSeconds = <int, double>{};
        final speakingCharacters = <int>{};

        final sceneSeconds = activeAiScene == null
            ? 0.0
            : (activeAiScene.endMilliseconds -
                    activeAiScene.startMilliseconds) /
                1000.0;

        final sceneElapsed = activeAiScene == null
            ? 0.0
            : (elapsedMilliseconds - activeAiScene.startMilliseconds) /
                1000.0;

        for (final character in scene.characters) {
          var action = character.action;
          String? activeObject;

          StickmanAiActionCue? actionCue;

          if (activeAiScene != null) {
            actionCue = activeAiScene.actions
                .where(
                  (cue) => cue.characterIndex == character.index,
                )
                .firstOrNull;

            if (actionCue != null) {
              action = actionCue.action;
            }
          }

          final aiSpeakerIsActive =
              activeAiDialogue != null &&
              activeAiDialogue.speakerIndex == character.index;

          final subtitleSpeakerIsActive =
              activeSubtitle != null &&
              activeSubtitle.speakerIndex == character.index;

          final speaking = aiSpeakerIsActive || subtitleSpeakerIsActive;

          if (speaking) speakingCharacters.add(character.index);

          StickmanAction previousAction = action;
          double sinceChange = 99;

          if (actionCue != null && actionCue.hasTimeline) {
            final resolved = actionCue.resolve(sceneElapsed, sceneSeconds);

            action = resolved.action;
            previousAction = resolved.previousAction;
            sinceChange = resolved.secondsInBeat;

            characterX[character.index] = resolved.x;
            characterFacing[character.index] = resolved.facing;

            if (resolved.emotion.isNotEmpty) {
              characterEmotions[character.index] = resolved.emotion;
            }
            if (resolved.object.isNotEmpty) {
              activeObject = resolved.object;
            }
            if (resolved.target.isNotEmpty) {
              characterTargets[character.index] = resolved.target;
            }
            if (resolved.detail.isNotEmpty) {
              characterDetails[character.index] = resolved.detail;
            }
            characterBeatSeconds[character.index] = resolved.secondsInBeat;
          }

          if (action == StickmanAction.talk) {
            action = StickmanAction.idle;
          }

          // A speaker who is standing still gestures while talking; one who
          // is walking, running or jumping keeps moving while the mouth works.
          final standing = action == StickmanAction.idle ||
              action == StickmanAction.shrug ||
              action == StickmanAction.think;

          if (speaking && standing) {
            action = StickmanAction.talk;
          }

          if (previousAction == StickmanAction.talk) {
            previousAction = StickmanAction.idle;
          }

          characterPoses[character.index] = StickmanAnimation.blended(
            previousAction,
            action,
            elapsedSeconds + character.index * 0.31,
            sinceChange,
          );

          characters.add(
            StickmanCharacter(
              index: character.index,
              color: character.color,
              action: action,
              name: character.name,
              outfit: character.outfit,
              props: activeObject ?? character.props,
            ),
          );
        }

        final subtitleText =
            activeAiDialogue?.text ??
            activeSubtitle?.text ??
            '';

        final frameScene = StickmanScene(
          prompt: scene.prompt,
          durationSeconds: scene.durationSeconds,
          characters: characters,
          subtitle: subtitleText,
        );

        // Send all AI scene instructions to the renderer.
        final bytes = await StickmanRenderer.renderFrame(
          scene: frameScene,
          progress: animationPhase,
          backgroundImage: frameBackground,
          width: width,
          height: height,
          characterPositions: characterPositions,
          characterEmotions: characterEmotions,
          characterPoses: characterPoses,
          characterX: characterX,
          characterFacing: characterFacing,
          characterTargets: characterTargets,
          characterDetails: characterDetails,
          characterBeatSeconds: characterBeatSeconds,
          speakingCharacters: speakingCharacters,
          timeSeconds: elapsedSeconds,
          camera: activeAiScene?.camera ??
              'Static cinematic camera',
          lighting: activeAiScene?.lighting ??
              'Soft cinematic lighting',
          rawRgba: onFrame != null,
        );

        if (onFrame != null) {
          await onFrame(bytes, frameIndex);
          onProgress?.call((frameIndex + 1) / frameCount);
          continue;
        }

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
