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

  test('AI plan parser recognises expanded turn and action vocabulary', () {
    final cues = StickmanAiSceneEngine().parsePlan(
      {
        'characters': [
          {'id': 'hero', 'name': 'Hero'},
        ],
        'scenes': [
          {
            'duration_seconds': 4,
            'characters': [
              {
                'character_id': 'hero',
                'action': 'spin',
                'start_x': 0.5,
                'beats': [
                  {'t': 0, 'action': 'spin'},
                  {'t': 2, 'action': 'kick'},
                ],
              },
            ],
            'dialogue': [],
          },
        ],
      },
      totalDurationSeconds: 4,
      characterCount: 1,
    );

    expect(cues.single.actions.single.action, StickmanAction.spin);
    expect(cues.single.actions.single.beats[1].action, StickmanAction.kick);
  });

  test('turn and spin actions rotate the complete character body', () {
    final turn = StickmanAnimation.pose(StickmanAction.turn, 0.25);
    final spin = StickmanAnimation.pose(StickmanAction.spin, 0.5);

    expect(turn.rotation.abs(), closeTo(3.1415926535, 0.0001));
    expect(spin.rotation, closeTo(3.1415926535, 0.0001));
  });

  test('expanded human actions have dedicated animated poses', () {
    final kick = StickmanAnimation.pose(StickmanAction.kick, 0.3);
    final punch = StickmanAnimation.pose(StickmanAction.punch, 0.3);
    final crouch = StickmanAnimation.pose(StickmanAction.crouch, 0.3);

    expect(kick.leftLeg, isNot(closeTo(punch.leftLeg, 0.05)));
    expect(punch.rightArm, isNot(closeTo(crouch.rightArm, 0.05)));
    expect(crouch.leftKnee, greaterThan(0.5));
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
