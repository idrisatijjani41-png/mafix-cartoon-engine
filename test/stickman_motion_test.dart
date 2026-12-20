import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/stickman_engine/stickman_ai_scene_engine.dart';
import 'package:mafix_ai/stickman_engine/stickman_animation.dart';
import 'package:mafix_ai/stickman_engine/stickman_models.dart';

void main() {
  test('walking character travels across the screen and faces its goal', () {
    const cue = StickmanAiActionCue(
      characterIndex: 0,
      action: StickmanAction.walk,
      startX: 0.2,
      beats: [
        StickmanAiBeat(
          startSeconds: 0,
          action: StickmanAction.walk,
          toX: 0.7,
        ),
        StickmanAiBeat(
          startSeconds: 4,
          action: StickmanAction.wave,
        ),
      ],
    );

    final start = cue.resolve(0, 8);
    final middle = cue.resolve(2, 8);
    final arrived = cue.resolve(5, 8);

    expect(start.x, closeTo(0.2, 0.001));
    expect(middle.x, greaterThan(0.3));
    expect(middle.x, lessThan(0.7));
    expect(middle.facing, 1.0);
    expect(middle.action, StickmanAction.walk);
    expect(arrived.x, closeTo(0.7, 0.001));
    expect(arrived.action, StickmanAction.wave);
    expect(arrived.previousAction, StickmanAction.walk);
  });

  test('character walking left faces left', () {
    const cue = StickmanAiActionCue(
      characterIndex: 1,
      action: StickmanAction.walk,
      startX: 0.8,
      beats: [
        StickmanAiBeat(
          startSeconds: 0,
          action: StickmanAction.walk,
          toX: 0.3,
        ),
      ],
    );

    expect(cue.resolve(1, 6).facing, -1.0);
  });

  test('walking limbs complete a step cycle about every second', () {
    final a = StickmanAnimation.poseAt(StickmanAction.walk, 0.1);
    final b = StickmanAnimation.poseAt(StickmanAction.walk, 0.1 + 0.95);
    final c = StickmanAnimation.poseAt(StickmanAction.walk, 0.1 + 0.475);

    expect(a.leftArm, closeTo(b.leftArm, 0.0001));
    expect(a.leftArm, isNot(closeTo(c.leftArm, 0.05)));
  });

  test('pose blending glides between actions', () {
    final start = StickmanAnimation.blended(
      StickmanAction.idle,
      StickmanAction.wave,
      1.0,
      0.0,
    );
    final end = StickmanAnimation.blended(
      StickmanAction.idle,
      StickmanAction.wave,
      1.0,
      0.5,
    );

    expect(start.rightArm, isNot(closeTo(end.rightArm, 0.1)));
  });
}
