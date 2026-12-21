import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/stickman_engine/stickman_ai_scene_engine.dart';
import 'package:mafix_ai/stickman_engine/stickman_models.dart';

void main() {
  test('visual interaction beats retain object and target metadata', () {
    final cues = StickmanAiSceneEngine().parsePlan(
      {
        'duration_seconds': 8,
        'characters': [
          {'id': 'hero', 'name': 'Hero'},
        ],
        'scenes': [
          {
            'duration_seconds': 8,
            'location': 'room',
            'background_prompt': 'plain white',
            'characters': [
              {
                'character_id': 'hero',
                'start_x': 0.5,
                'beats': [
                  {
                    't': 0,
                    'action': 'pick_up',
                    'object': 'phone',
                    'target': 'table',
                    'detail': 'bend, reach, grasp and lift the phone',
                  },
                  {
                    't': 3,
                    'action': 'carry',
                    'object': 'phone',
                    'target': 'ear',
                    'detail': 'raise the phone to the ear',
                  },
                  {
                    't': 6,
                    'action': 'put_down',
                    'object': 'phone',
                    'target': 'table',
                    'detail': 'lower and release the phone',
                  },
                ],
              },
            ],
            'dialogue': [],
          },
        ],
      },
      totalDurationSeconds: 8,
      characterCount: 1,
    );

    final action = cues.single.actions.single;
    final pickup = action.resolve(1, 8);
    final carry = action.resolve(4, 8);
    final putdown = action.resolve(7, 8);

    expect(pickup.action, StickmanAction.pickUp);
    expect(pickup.object, 'phone');
    expect(pickup.target, 'table');
    expect(pickup.detail, 'bend, reach, grasp and lift the phone');
    expect(pickup.secondsInBeat, 1);
    expect(carry.action, StickmanAction.carry);
    expect(carry.object, 'phone');
    expect(putdown.action, StickmanAction.putDown);
    expect(putdown.target, 'table');
  });
}
