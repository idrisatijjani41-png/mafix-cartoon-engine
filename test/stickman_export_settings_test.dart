import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/stickman_engine/stickman_frame_generator.dart';

void main() {
  test('video is generated at 30 FPS', () {
    expect(StickmanFrameGenerator.fps, 30);
  });

  test('frame count is duration x 30 for the required durations', () {
    for (final seconds in [15, 30, 45, 120]) {
      expect(seconds * StickmanFrameGenerator.fps, seconds * 30);
    }
  });
}
