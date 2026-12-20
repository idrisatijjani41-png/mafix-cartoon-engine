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

/// Splits the video into scenes whose durations always add up to exactly
/// the requested video length. Every scene lasts at least one second, so
/// when the story has more beats than seconds, the extra beats are merged
/// into the last scenes instead of producing a longer video.
class StickmanScenePlanner {
  List<StickmanPlannedScene> plan(StickmanStoryPlan story) {
    final total = story.durationSeconds;
    if (story.beats.isEmpty || total < 1) return [];

    final beats = _limitBeats(story.beats, total);
    final durations = _allocate(beats, total);

    final scenes = <StickmanPlannedScene>[];
    var elapsed = 0;

    for (var i = 0; i < beats.length; i++) {
      final beat = beats[i];

      scenes.add(StickmanPlannedScene(
        index: i,
        description: beat.description,
        startSeconds: elapsed,
        durationSeconds: durations[i],
        characterIndex: _safeCharacter(
          beat.characterIndex,
          story.characterCount,
        ),
        action: beat.action,
      ));

      elapsed += durations[i];
    }

    return scenes;
  }

  List<StickmanStoryBeat> _limitBeats(
    List<StickmanStoryBeat> beats,
    int total,
  ) {
    if (beats.length <= total) return beats;

    final kept = beats.sublist(0, total - 1);
    final rest = beats.sublist(total - 1);

    kept.add(StickmanStoryBeat(
      description: rest.map((b) => b.description).join(' '),
      action: rest.first.action,
      characterIndex: rest.first.characterIndex,
      durationWeight: rest.fold<int>(
        0,
        (sum, b) => sum + (b.durationWeight < 1 ? 1 : b.durationWeight),
      ),
    ));

    return kept;
  }

  /// Largest-remainder allocation: whole seconds, minimum 1 each,
  /// sum equals [total] exactly.
  List<int> _allocate(List<StickmanStoryBeat> beats, int total) {
    final count = beats.length;
    final weights = beats
        .map((b) => b.durationWeight < 1 ? 1 : b.durationWeight)
        .toList();
    final weightSum = weights.fold<int>(0, (a, b) => a + b);

    final spare = total - count;
    final result = List<int>.filled(count, 1);
    if (spare <= 0) return result;

    final remainders = <MapEntry<int, double>>[];
    var given = 0;

    for (var i = 0; i < count; i++) {
      final exact = spare * weights[i] / weightSum;
      final whole = exact.floor();
      result[i] += whole;
      given += whole;
      remainders.add(MapEntry(i, exact - whole));
    }

    remainders.sort((a, b) {
      final byRemainder = b.value.compareTo(a.value);
      return byRemainder != 0 ? byRemainder : a.key.compareTo(b.key);
    });

    var left = spare - given;
    var cursor = 0;

    while (left > 0) {
      result[remainders[cursor % count].key] += 1;
      cursor++;
      left--;
    }

    return result;
  }

  int _safeCharacter(int index, int count) {
    if (count < 1) return 0;
    if (index < 0) return 0;
    if (index >= count) return count - 1;
    return index;
  }
}
