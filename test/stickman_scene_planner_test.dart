import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/stickman_engine/stickman_dialogue_engine.dart';
import 'package:mafix_ai/stickman_engine/stickman_models.dart';
import 'package:mafix_ai/stickman_engine/stickman_scene_planner.dart';
import 'package:mafix_ai/stickman_engine/stickman_story_engine.dart';

StickmanStoryPlan _story(int seconds, int beats, {int characters = 2}) {
  return StickmanStoryPlan(
    originalPrompt: 'test',
    characterCount: characters,
    durationSeconds: seconds,
    characters: const [],
    beats: [
      for (var i = 0; i < beats; i++)
        StickmanStoryBeat(
          description: 'beat $i',
          action: StickmanAction.idle,
          characterIndex: i,
          durationWeight: 1,
        ),
    ],
  );
}

void main() {
  final planner = StickmanScenePlanner();

  for (final seconds in [1, 5, 15, 30, 45, 120]) {
    for (final beats in [1, 3, 7, 12, 200]) {
      test('durations add up: $seconds s, $beats beats', () {
        final scenes = planner.plan(_story(seconds, beats));
        final sum = scenes.fold<int>(0, (a, s) => a + s.durationSeconds);

        expect(sum, seconds);
        expect(scenes.length, lessThanOrEqualTo(seconds));
        expect(scenes.every((s) => s.durationSeconds >= 1), isTrue);

        var expectedStart = 0;
        for (final scene in scenes) {
          expect(scene.startSeconds, expectedStart);
          expectedStart += scene.durationSeconds;
        }
      });
    }
  }

  test('scene character index is always valid', () {
    final scenes = planner.plan(_story(30, 9, characters: 3));
    expect(scenes.every((s) => s.characterIndex >= 0 && s.characterIndex < 3),
        isTrue);
  });

  test('dialogue speaker IDs are always valid', () {
    final lines = StickmanDialogueEngine().extract(
      'Character 9: "Hello" Character 0: "Hi" "Bye"',
      characterCount: 2,
    );

    expect(lines.length, 3);
    expect(lines.every((l) => l.speakerIndex >= 0 && l.speakerIndex < 2),
        isTrue);
  });

  test('dialogue labels choose the speaker', () {
    final lines = StickmanDialogueEngine().extract(
      'Character 2: "Hello there" Character 1: "Hi"',
      characterCount: 2,
    );

    expect(lines[0].speakerIndex, 1);
    expect(lines[1].speakerIndex, 0);
  });
}
