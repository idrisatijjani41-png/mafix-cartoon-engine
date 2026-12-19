
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'stickman_ai_scene_engine.dart';
import 'stickman_subtitle_engine.dart';
import 'stickman_voice_service.dart';

class StickmanMultiVoiceService {
  StickmanMultiVoiceService({
    StickmanVoiceService? voiceService,
  }) : _voiceService = voiceService ?? StickmanVoiceService();

  final StickmanVoiceService _voiceService;

  /// Generates a separate WAV file for every dialogue line.
  ///
  /// Each segment contains:
  /// - path: generated WAV file path
  /// - startMilliseconds: timeline position in the video
  Future<List<Map<String, Object?>>> generate({
    required List<StickmanAiSceneCue> aiSceneCues,
    required List<StickmanSubtitleCue> fallbackDialogue,
    required int characterCount,
    required int durationSeconds,
    List<dynamic> characters = const [],
    String language = 'en-US',
  }) async {
    if (characterCount < 1 || characterCount > 6) {
      throw ArgumentError('Character count dole ya kasance 1 zuwa 6.');
    }

    if (durationSeconds < 1 || durationSeconds > 300) {
      throw ArgumentError('Duration dole ya kasance 1 zuwa 300 seconds.');
    }

    final dialogue = <_DialogueItem>[];

    if (aiSceneCues.isNotEmpty) {
      for (final scene in aiSceneCues) {
        for (final line in scene.dialogue) {
          if (line.text.trim().isEmpty) continue;

          dialogue.add(
            _DialogueItem(
              speakerIndex: line.speakerIndex,
              text: line.text.trim(),
              startMilliseconds: line.startMilliseconds,
            ),
          );
        }
      }
    } else {
      for (final line in fallbackDialogue) {
        if (line.text.trim().isEmpty) continue;

        dialogue.add(
          _DialogueItem(
            speakerIndex: line.speakerIndex,
            text: line.text.trim(),
            startMilliseconds: line.startMilliseconds,
          ),
        );
      }
    }

    if (dialogue.isEmpty) return [];

    dialogue.sort(
      (a, b) => a.startMilliseconds.compareTo(b.startMilliseconds),
    );

    final temporaryDirectory = await getTemporaryDirectory();

    final generatedSegments = <Map<String, Object?>>[];

    for (var i = 0; i < dialogue.length; i++) {
      final line = dialogue[i];

      if (line.speakerIndex < 0 ||
          line.speakerIndex >= characterCount) {
        continue;
      }

      final voice = _voiceSettings(
        line.speakerIndex,
        characters,
      );

      final outputFile = File(
        '${temporaryDirectory.path}/'
        'mafix_stickman_character_${line.speakerIndex}_'
        '${DateTime.now().microsecondsSinceEpoch}_$i.wav',
      );

      final audioPath = await _voiceService.synthesizeToFile(
        line.text,
        language: language,
        speechRate: voice.speechRate,
        pitch: voice.pitch,
      );

      if (audioPath == null) {
        throw StateError(
          'An kasa samar da muryar Character '
          '${line.speakerIndex + 1}.',
        );
      }

      final sourceFile = File(audioPath);

      if (!await sourceFile.exists() ||
          await sourceFile.length() <= 44) {
        throw StateError(
          'WAV na Character ${line.speakerIndex + 1} bai cika ba.',
        );
      }

      // Keep each generated WAV separate. Android mixer will position it.
      generatedSegments.add({
        'path': sourceFile.path,
        'startMilliseconds': line.startMilliseconds
            .clamp(0, durationSeconds * 1000),
      });

      // outputFile is intentionally not used: synthesizeToFile already
      // creates a unique temporary WAV path for every utterance.
      if (await outputFile.exists()) {
        await outputFile.delete();
      }
    }

    return generatedSegments;
  }

  _VoiceSettings _voiceSettings(
    int speakerIndex,
    List<dynamic> characters,
  ) {
    String voiceStyle = '';

    if (speakerIndex < characters.length) {
      final character = characters[speakerIndex];

      if (character is Map) {
        voiceStyle = character['voice_style']?.toString() ?? '';
      }
    }

    final style = voiceStyle.toLowerCase();

    var pitch = 0.90 + (speakerIndex * 0.13);
    var speechRate = 0.90;

    if (style.contains('deep') ||
        style.contains('low') ||
        style.contains('male')) {
      pitch = 0.78;
    } else if (style.contains('high') ||
        style.contains('female') ||
        style.contains('bright')) {
      pitch = 1.28;
    } else if (style.contains('child') ||
        style.contains('young')) {
      pitch = 1.42;
      speechRate = 1.02;
    } else if (style.contains('slow') ||
        style.contains('calm')) {
      speechRate = 0.78;
    } else if (style.contains('fast') ||
        style.contains('energetic')) {
      speechRate = 1.12;
    }

    return _VoiceSettings(
      pitch: pitch.clamp(0.5, 2.0).toDouble(),
      speechRate: speechRate.clamp(0.5, 2.0).toDouble(),
    );
  }
}

class _DialogueItem {
  const _DialogueItem({
    required this.speakerIndex,
    required this.text,
    required this.startMilliseconds,
  });

  final int speakerIndex;
  final String text;
  final int startMilliseconds;
}

class _VoiceSettings {
  const _VoiceSettings({
    required this.pitch,
    required this.speechRate,
  });

  final double pitch;
  final double speechRate;
}
