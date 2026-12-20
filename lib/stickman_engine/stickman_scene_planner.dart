
import 'stickman_story_engine.dart';
import 'stickman_models.dart';

class StickmanPlannedScene {
  const StickmanPlannedScene({
    required this.index,
    required this.description,
    required this.startSeconds,
    required this.durationSeconds,
    required this.characterIndex,
    required this.action,
  });

  final int index;
  final String description;
  final int startSeconds;
  final int durationSeconds;
  final int characterIndex;
  final StickmanAction action;
}

class StickmanScenePlanner {
  List<StickmanPlannedScene> plan(StickmanStoryPlan story) {
    final beats = story.beats;
    if (beats.isEmpty) return [];

    final totalWeight = beats.fold<int>(
      0,
      (sum, beat) => sum + beat.durationWeight,
    );

    var elapsed = 0;
    final scenes = <StickmanPlannedScene>[];

    for (var i = 0; i < beats.length; i++) {
      final beat = beats[i];

      final duration = i == beats.length - 1
          ? story.durationSeconds - elapsed
          : (story.durationSeconds *
                  beat.durationWeight /
                  totalWeight)
              .round();

      scenes.add(StickmanPlannedScene(
        index: i,
        description: beat.description,
        startSeconds: elapsed,
        durationSeconds: duration > 0 ? duration : 1,
        characterIndex: beat.characterIndex,
        action: beat.action,
      ));

      elapsed += duration;
    }

    if (scenes.isNotEmpty) {
      final last = scenes.removeLast();
      scenes.add(StickmanPlannedScene(
        index: last.index,
        description: last.description,
        startSeconds: last.startSeconds,
        durationSeconds: story.durationSeconds - last.startSeconds,
        characterIndex: last.characterIndex,
        action: last.action,
      ));
    }

    return scenes;
  }
}
