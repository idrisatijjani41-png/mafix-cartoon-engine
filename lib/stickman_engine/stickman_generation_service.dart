
import 'stickman_story_engine.dart';
import 'stickman_scene_planner.dart';
import 'stickman_dialogue_engine.dart';
import 'stickman_subtitle_engine.dart';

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
  final StickmanStoryEngine _storyEngine = StickmanStoryEngine();
  final StickmanScenePlanner _scenePlanner = StickmanScenePlanner();
  final StickmanDialogueEngine _dialogueEngine =
      StickmanDialogueEngine();
  final StickmanSubtitleEngine _subtitleEngine =
      StickmanSubtitleEngine();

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
}
