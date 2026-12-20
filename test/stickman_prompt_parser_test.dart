import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/stickman_engine/prompt_parser.dart';

void main() {
  group('StickmanPromptParser', () {
    test('reads a five-second prompt', () {
      final scene = StickmanPromptParser.parse(
        'Create a 5 seconds video with 2 stickmen walking.',
      );

      expect(scene.durationSeconds, 5);
      expect(scene.characters, hasLength(2));
    });

    test('converts minutes to seconds', () {
      expect(
        StickmanPromptParser.readDuration('Make a 2 minutes video.'),
        120,
      );
    });

    test('uses the default duration when none is specified', () {
      expect(
        StickmanPromptParser.readDuration('Two characters are talking.'),
        30,
      );
    });
  });
}
