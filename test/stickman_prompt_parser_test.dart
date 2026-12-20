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

    test('does not invent a duration when prompt omits it', () {
      expect(
        StickmanPromptParser.readDuration('Two characters are talking.'),
        isNull,
      );
      // Local preview model keeps a safe display value; the Worker API does
      // not use this fallback for the exported video duration.
      expect(
        StickmanPromptParser.parse('Two characters are talking.')
            .durationSeconds,
        30,
      );
    });

    test('reads hyphenated durations such as 15-second and 2-minute', () {
      expect(
        StickmanPromptParser.readDuration('Create a 15-second video.'),
        15,
      );
      expect(
        StickmanPromptParser.readDuration('Create a 2-minute video.'),
        120,
      );
      expect(
        StickmanPromptParser.readDuration('Create a 45-second video.'),
        45,
      );
    });

    test('keeps an explicitly requested thirty seconds', () {
      expect(
        StickmanPromptParser.readDuration('Make a 30 seconds video.'),
        30,
      );
    });
  });
}
