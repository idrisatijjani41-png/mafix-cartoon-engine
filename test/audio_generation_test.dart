import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mafix_ai/cartoon/audio_format_policy.dart';
import 'package:mafix_ai/cartoon/cartoon_api.dart';

void main() {
  group('AudioFormatPolicy', () {
    test('prompt mode requires a prompt but no audio', () {
      expect(
        AudioFormatPolicy.validateRequest(
          audioEnabled: false,
          prompt: '',
        ),
        isNotNull,
      );
      expect(
        AudioFormatPolicy.validateRequest(
          audioEnabled: false,
          prompt: 'A story long enough',
        ),
        isNull,
      );
    });

    test('audio mode accepts audio without validating a prompt', () {
      expect(
        AudioFormatPolicy.validateRequest(
          audioEnabled: true,
          prompt: '',
          audioFileName: 'recording.mp3',
          audioBytes: 4,
        ),
        isNull,
      );
    });

    test('MP3, M4A and AAC retain their MIME types', () {
      expect(AudioFormatPolicy.mimeTypeFor('voice.mp3'), 'audio/mpeg');
      expect(AudioFormatPolicy.mimeTypeFor('voice.m4a'), 'audio/mp4');
      expect(AudioFormatPolicy.mimeTypeFor('voice.aac'), 'audio/aac');
    });

    test('audio mode rejects missing, empty and unsupported files', () {
      expect(
        AudioFormatPolicy.validateRequest(
          audioEnabled: true,
          prompt: '',
        ),
        isNotNull,
      );
      expect(
        AudioFormatPolicy.validateRequest(
          audioEnabled: true,
          prompt: '',
          audioFileName: 'recording.m4a',
          audioBytes: 0,
        ),
        isNotNull,
      );
      expect(
        AudioFormatPolicy.validateRequest(
          audioEnabled: true,
          prompt: '',
          audioFileName: 'recording.wav',
          audioBytes: 4,
        ),
        isNotNull,
      );
    });
  });

  test(
    'audio-only job uploads original bytes and metadata as multipart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mafix-audio-test-',
      );
      final audioBytes = Uint8List.fromList([0, 1, 2, 255, 4]);
      final audioFile = File('${directory.path}/source.mp3');
      await audioFile.writeAsBytes(audioBytes);

      Uint8List? capturedBody;
      late final CartoonApi api;
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/v1/jobs');
        expect(request.headers['x-mafix-key'], 'test-owner-key');
        expect(
          request.headers['authorization'],
          'Bearer test-owner-key',
        );
        capturedBody = request.bodyBytes;

        return http.Response(
          jsonEncode({'job_id': 'job-123'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      api = CartoonApi(ownerKey: 'test-owner-key', client: client);

      addTearDown(() async {
        await api.close();
        await directory.delete(recursive: true);
      });

      final response = await api.createJob(
        prompt: '',
        targetSeconds: 60,
        audioFile: audioFile,
        audioFileName: 'original-voice.mp3',
        audioMimeType: 'audio/mpeg',
        audioMode: 'original',
      );

      expect(api.extractJobId(response), 'job-123');
      expect(capturedBody, isNotNull);

      final body = latin1.decode(capturedBody!);
      expect(body, contains('name="meta"'));
      expect(body, contains('"prompt":""'));
      expect(body, contains('"target_seconds":60'));
      expect(body, contains('filename="original-voice.mp3"'));
      expect(body.toLowerCase(), contains('content-type: audio/mpeg'));
      expect(_containsBytes(capturedBody!, audioBytes), isTrue);
    },
  );

  test(
    'prompt-only job sends the selected duration without an audio part',
    () async {
      String? capturedBody;
      final client = MockClient((request) async {
        capturedBody = latin1.decode(request.bodyBytes);
        return http.Response(
          jsonEncode({'job_id': 'prompt-job-1'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = CartoonApi(ownerKey: 'test-owner-key', client: client);
      addTearDown(api.close);

      final response = await api.createJob(
        prompt: 'A story long enough',
        targetSeconds: 60,
        audioMode: 'generated_tts',
      );

      expect(api.extractJobId(response), 'prompt-job-1');
      expect(capturedBody, contains('"target_seconds":60'));
      expect(capturedBody, contains('"prompt":"A story long enough"'));
      expect(capturedBody, isNot(contains('name="audio"')));
    },
  );
}

bool _containsBytes(List<int> source, List<int> target) {
  if (target.isEmpty || target.length > source.length) return false;

  for (var start = 0; start <= source.length - target.length; start++) {
    var matches = true;
    for (var offset = 0; offset < target.length; offset++) {
      if (source[start + offset] != target[offset]) {
        matches = false;
        break;
      }
    }
    if (matches) return true;
  }

  return false;
}
