import 'package:flutter_test/flutter_test.dart';
import 'package:mafix_ai/cartoon/cartoon_models.dart';
import 'package:mafix_ai/cartoon/speaker_diarization_service.dart';

void main() {
  group('Worker response parsing', () {
    test('parses each supported timeline response shape', () {
      final shapes = <Map<String, dynamic>>[
        {
          'segments': [
            {'id': 's1', 'start': 0, 'end': 1, 'speaker_id': 'a'},
          ],
        },
        {
          'dialogue_segments': [
            {'id': 's1', 'start': 0, 'end': 1, 'speaker_id': 'a'},
          ],
        },
        {
          'timeline': [
            {'id': 's1', 'start': 0, 'end': 1, 'speaker_id': 'a'},
          ],
        },
        {
          'timeline': {
            'segments': [
              {'id': 's1', 'start': 0, 'end': 1, 'speaker_id': 'a'},
            ],
          },
        },
        {
          'data': {
            'timeline': {
              'segments': [
                {'id': 's1', 'start': 0, 'end': 1, 'speaker_id': 'a'},
              ],
            },
          },
        },
      ];

      for (final shape in shapes) {
        expect(CartoonOutput.fromJson(shape).segments.single.id, 's1');
      }
    });

    test('rejects invalid segment IDs and timestamps', () {
      expect(
        () => CartoonOutput.fromJson({
          'segments': [
            {'id': '', 'start': 1, 'end': 1, 'speaker_id': 'a'},
          ],
        }),
        throwsFormatException,
      );
    });

    test('parses base64 stills, image URLs, and missing character IDs', () {
      final result = StillsResult.fromJson({
        'data': {
          'images': [
            {
              'character_id': 'c1',
              'image_base64': 'aGVsbG8=',
              'role': 'wife',
            },
            {
              'character_id': 'c2',
              'image_url': 'https://example.test/c2.png',
              'scene_url': 'https://example.test/scene.png',
            },
          ],
          'missing_character_ids': ['c3'],
        },
      });

      expect(result.stills[0].characterId, 'c1');
      expect(result.stills[0].imageBase64, 'aGVsbG8=');
      expect(result.stills[1].imageUrl, 'https://example.test/c2.png');
      expect(result.missingCharacterIds, ['c3']);
    });

    test('preserves mouth-curve points and manifest character IDs', () {
      final animation = AnimationManifest.fromJson({
        'data': {
          'characters': [
            {
              'character_id': 'c1',
              'speaker_id': 'speaker_0',
              'mouth_curve': [
                {'t': 0.2, 'state': 'open'},
                {'t': 0.1, 'state': 'closed'},
              ],
            },
          ],
        },
      });
      expect(animation.characters.single.characterId, 'c1');
      expect(animation.characters.single.mouthCurve.map((p) => p.t), [0.1, 0.2]);
      expect(animation.characters.single.stateAt(0.25), 'open');
    });

    test('parses render readiness, timeline, audio metadata, and image refs', () {
      final manifest = RenderManifest.fromJson({
        'data': {
          'ready': true,
          'job_id': 'job-1',
          'characters': [
            {
              'character_id': 'c1',
              'image_url': 'https://example.test/c1.png',
              'speaker_role': 'wife',
            },
          ],
          'timeline': [
            {'id': 's1', 'start': 0, 'end': 1},
          ],
          'audio': {'duration_seconds': 1.0, 'mime_type': 'audio/mpeg'},
          'unassigned_segments': [],
        },
      });

      expect(manifest.ready, isTrue);
      expect(manifest.jobId, 'job-1');
      expect(manifest.characters.single.id, 'c1');
      expect(manifest.characters.single.imageUrl, 'https://example.test/c1.png');
      expect(manifest.timeline['segments'], hasLength(1));
      expect(manifest.audioMetadata['mime_type'], 'audio/mpeg');
    });
  });

  group('Speaker timeline matching', () {
    final ranges = [
      {'start': 0.0, 'end': 1.0, 'speaker_id': 'speaker_0'},
      {'start': 0.8, 'end': 2.0, 'speaker_id': 'speaker_1'},
    ];

    test('matches transcript intervals by temporal overlap', () {
      expect(
        SpeakerDiarizationService.speakerForInterval(
          start: 0.1,
          end: 0.7,
          ranges: ranges,
        ),
        'speaker_0',
      );
      expect(
        SpeakerDiarizationService.speakerForInterval(
          start: 1.1,
          end: 1.8,
          ranges: ranges,
        ),
        'speaker_1',
      );
    });

    test('handles overlapping ranges and leaves silent characters unassigned', () {
      expect(
        SpeakerDiarizationService.speakerForInterval(
          start: 0.7,
          end: 1.1,
          ranges: ranges,
        ),
        isNull,
      );
      expect(
        SpeakerDiarizationService.speakerForInterval(
          start: 3,
          end: 4,
          ranges: ranges,
        ),
        isNull,
      );
    });

    test('limits detected voices to the prompt-defined character count', () {
      final fourVoices = List.generate(
        4,
        (index) => {
          'start': index.toDouble(),
          'end': index + 0.5,
          'speaker_id': 'speaker_$index',
        },
      );

      // Extra/background voices must never create extra characters.
      expect(
        SpeakerDiarizationService.mapDetectedRanges(ranges: fourVoices),
        {
          'speaker_0': 'husband',
          'speaker_1': 'wife',
          'speaker_2': 'char_husband',
        },
      );
      expect(
        SpeakerDiarizationService.mapDetectedRanges(
          ranges: fourVoices,
          expectedSpeakerCount: 2,
        ),
        {
          'speaker_0': 'husband',
          'speaker_1': 'wife',
        },
      );
      expect(
        () => SpeakerDiarizationService.mapDetectedRanges(
          ranges: fourVoices,
          expectedSpeakerCount: 4,
        ),
        throwsArgumentError,
      );
      expect(SpeakerDiarizationService.mapDetectedRanges(ranges: []), isEmpty);
      expect(
        SpeakerDiarizationService.speakerForInterval(
          start: 1,
          end: 1,
          ranges: ranges,
        ),
        isNull,
      );
    });
  });

  test('speaker role choices map each detected voice to one character', () {
    final detected = {'speaker_0': 'husband', 'speaker_1': 'wife'};
    expect(
      SpeakerDiarizationService.validateRoleAssignments(
        detectedSpeakers: detected,
        assignments: {'speaker_0': 'wife', 'speaker_1': 'husband'},
      ),
      {'speaker_0': 'wife', 'speaker_1': 'husband'},
    );
    expect(
      () => SpeakerDiarizationService.validateRoleAssignments(
        detectedSpeakers: detected,
        assignments: {'speaker_0': 'wife', 'speaker_1': 'wife'},
      ),
      throwsArgumentError,
    );
    expect(
      () => SpeakerDiarizationService.validateRoleAssignments(
        detectedSpeakers: detected,
        assignments: {'speaker_0': 'wife'},
      ),
      throwsArgumentError,
    );
  });
}
