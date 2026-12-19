
import 'dart:typed_data';

import 'stickman_story_engine.dart';
import 'stickman_scene_planner.dart';
import 'stickman_dialogue_engine.dart';
import 'stickman_subtitle_engine.dart';
import 'stickman_worker_api.dart';

class StickmanGenerationResult {
  const StickmanGenerationResult({
    required this.story,
    required this.scenes,
    required this.dialogue,
    required this.subtitles,
  });

  final StickmanStoryPlan story;
  final List<StickmanPlannedScene> scenes;
  final List<StickmanDialogueLine> dialogue;
  final List<StickmanSubtitleCue> subtitles;
}

class StickmanGenerationService {
  StickmanGenerationService({
    StickmanWorkerApi? workerApi,
  }) : _workerApi = workerApi;

  final StickmanWorkerApi? _workerApi;

  final StickmanStoryEngine _storyEngine =
      StickmanStoryEngine();

  final StickmanScenePlanner _scenePlanner =
      StickmanScenePlanner();

  final StickmanDialogueEngine _dialogueEngine =
      StickmanDialogueEngine();

  final StickmanSubtitleEngine _subtitleEngine =
      StickmanSubtitleEngine();

  /// Existing local story generation.
  StickmanGenerationResult generate(String prompt) {
    if (prompt.trim().isEmpty) {
      throw ArgumentError('Please enter a story prompt.');
    }

    final story = _storyEngine.createPlan(prompt);
    final scenes = _scenePlanner.plan(story);

    final dialogue = _dialogueEngine.extract(
      prompt,
      characterCount: story.characterCount,
    );

    final subtitles = _subtitleEngine.createCues(
      dialogue,
      totalDurationSeconds: story.durationSeconds,
    );

    return StickmanGenerationResult(
      story: story,
      scenes: scenes,
      dialogue: dialogue,
      subtitles: subtitles,
    );
  }

  /// AI generation through the Cloudflare Worker.
  ///
  /// The prompt is the only source of story instructions.
  /// Legacy optional arguments remain accepted for compatibility,
  /// but are deliberately never forwarded to the Worker.
  Future<Map<String, dynamic>> generateWithAI({
    required String prompt,
    int? durationSeconds,
    int? characterCount,
  }) async {
    final cleanPrompt = prompt.trim();

    if (cleanPrompt.length < 8) {
      throw ArgumentError(
        'Rubuta cikakken prompt na Stickman.',
      );
    }

    final api = _requireWorker();

    return api.createPlan(
      prompt: cleanPrompt,
    );
  }

  /// Creates a background image for an AI-generated scene.
  Future<Uint8List> generateBackground({
    required String prompt,
  }) async {
    final cleanPrompt = prompt.trim();

    if (cleanPrompt.isEmpty) {
      throw ArgumentError(
        'Background prompt ba zai zama babu komai ba.',
      );
    }

    final api = _requireWorker();

    return api.generateBackground(cleanPrompt);
  }

  StickmanWorkerApi _requireWorker() {
    final api = _workerApi;

    if (api == null) {
      throw StateError(
        'StickmanWorkerApi bai samu ownerKey ba.',
      );
    }

    return api;
  }

  void dispose() {
    _workerApi?.close();
  }
}
