import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'audio_format_policy.dart';
import 'cartoon_api.dart';
import 'cartoon_models.dart';
import 'cartoon_renderer.dart';
import 'audio_format_converter.dart';
import 'mouth_curve_builder.dart';
import 'speaker_diarization_service.dart';
import 'speaker_model_manager.dart';

typedef CartoonProgressCallback = void Function(String stage, double progress);
typedef CartoonJobCallback = void Function(String jobId);
typedef CartoonJobStatusCallback = void Function(Map<String, dynamic> job);
typedef CartoonSpeakerAssignmentCallback =
    Future<Map<String, String>?> Function(Map<String, String> suggestions);

class CartoonPipelineService {
  final String ownerKey;

  CartoonPipelineService({required this.ownerKey});

  static const List<String> _speakerRoles = [
    'husband',
    'wife',
    'char_husband',
  ];

  Future<String> generate({
    required String prompt,
    required int targetSeconds,
    File? originalAudio,
    String? originalAudioFileName,
    String? originalAudioMimeType,
    List<File> characterImages = const [],
    CartoonProgressCallback? onProgress,
    CartoonJobCallback? onJobCreated,
    CartoonJobStatusCallback? onJobStatus,
    void Function(String error)? onStatusError,
    CartoonSpeakerAssignmentCallback? onSpeakerAssignments,
  }) async {
    final api = CartoonApi(ownerKey: ownerKey);

    File? workingAudio;
    File? generatedAudio;
    File? temporaryWav;
    final temporaryImages = <File>[];
    SpeakerDiarizationService? diarization;
    double? originalAudioDuration;
    List<Map<String, dynamic>>? detectedSpeakers;
    Timer? statusTimer;
    Future<void>? activeStatusPoll;
    String? backendFailure;

    try {
      if (prompt.trim().isEmpty) {
        throw ArgumentError('A rubuta prompt kafin fara ƙirƙirar cartoon.');
      }
      if (targetSeconds <= 0) {
        throw ArgumentError.value(targetSeconds, 'targetSeconds');
      }
      if (characterImages.length > 8) {
        throw Exception('Ba za a iya saka hotuna fiye da 8 ba.');
      }

      for (final image in characterImages) {
        if (!await image.exists()) {
          throw Exception('Daya daga cikin hotunan da aka zaɓa bai wanzu ba.');
        }
        final imageSize = await image.length();
        if (imageSize <= 0 || imageSize > CartoonApi.maxCharacterImageBytes) {
          throw Exception('Kowane hoton cartoon dole ya kasance ƙasa da 8 MB.');
        }
        final extension =
            image.uri.pathSegments.last.split('.').last.toLowerCase();
        if (!const ['jpg', 'jpeg', 'png', 'webp'].contains(extension)) {
          throw Exception('A saka hotunan JPG, PNG ko WebP kawai.');
        }
      }

      final directory = await getTemporaryDirectory();

      if (originalAudio != null) {
        if (!await originalAudio.exists()) {
          throw Exception('Audio file bai wanzu ba.');
        }

        final size = await originalAudio.length();
        if (size <= 0 || size > CartoonApi.maxAudioBytes) {
          throw Exception('Audio dole ya kasance ƙasa da 12 MB.');
        }

        final fileName =
            originalAudioFileName ?? originalAudio.uri.pathSegments.last;
        final extension = fileName.split('.').last.toLowerCase();
        if (!AudioFormatPolicy.isSupported(fileName)) {
          throw Exception('A saka MP3, AAC ko M4A audio kawai.');
        }

        workingAudio = File(
          '${directory.path}/mafix_original_'
          '${DateTime.now().microsecondsSinceEpoch}.$extension',
        );
        await originalAudio.copy(workingAudio.path);
      }

      // The prompt defines the cast. Send the same cast metadata to the
      // Worker that is used to constrain speaker diarization.
      final promptCharacters = _charactersFromPrompt(prompt);
      final expectedSpeakerCount = workingAudio == null
          ? null
          : _expectedSpeakerCountFromPrompt(prompt);
      final diarizationSpeakerCount = expectedSpeakerCount ??
          promptCharacters.where((character) => character['silent'] != true).length;

      _progress(onProgress, 'Ana aika prompt zuwa backend...', 0.03);

      final created = await api.createJob(
        prompt: prompt.trim(),
        targetSeconds: targetSeconds,
        audioFile: workingAudio,
        audioFileName: originalAudioFileName,
        audioMimeType: originalAudioMimeType,
        style: 'flat 2D cartoon',
        audioMode: workingAudio == null ? 'generated_tts' : 'original',
        characters: promptCharacters,
      );

      final jobId = api.extractJobId(created);
      onJobCreated?.call(jobId);
      onJobStatus?.call(_jobSnapshot(created));

      Future<void> pollJobStatus() async {
        try {
          final response = await api.getJob(jobId);
          final job = _jobSnapshot(response);
          if (job.isEmpty) return;
          onJobStatus?.call(job);

          final status = job['status']?.toString().toLowerCase();
          if (status == 'failed' ||
              status == 'cancelled' ||
              status == 'canceled') {
            backendFailure = job['error']?.toString() ??
                job['message']?.toString() ??
                'Backend job status: $status';
          }
        } catch (error) {
          onStatusError?.call(error.toString());
        }
      }

      void scheduleStatusPoll() {
        if (activeStatusPoll != null) return;
        final poll = pollJobStatus();
        activeStatusPoll = poll;
        unawaited(
          poll.whenComplete(() {
            if (identical(activeStatusPoll, poll)) {
              activeStatusPoll = null;
            }
          }),
        );
      }

      scheduleStatusPoll();
      statusTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => scheduleStatusPoll(),
      );

      File audioForRender;

      if (workingAudio == null) {
        await _runBuildSteps(
          api: api,
          jobId: jobId,
          onProgress: onProgress,
          onJobStatus: onJobStatus,
        );

        _progress(onProgress, 'Ana sauke generated TTS audio...', 0.34);
        final audioBytes = await api.downloadAudio(jobId);
        if (audioBytes.isEmpty) {
          throw Exception('Backend bai samar da TTS audio ba.');
        }

        generatedAudio = File(
          '${directory.path}/mafix_generated_'
          '${DateTime.now().microsecondsSinceEpoch}.mp3',
        );
        await generatedAudio.writeAsBytes(audioBytes, flush: true);
        audioForRender = generatedAudio;
      } else {
        originalAudioDuration = await CartoonRenderer.getAudioDuration(
          audioPath: workingAudio.path,
        );
        if (originalAudioDuration <= 0) {
          throw Exception('Ba a iya tantance tsawon ainihin audio ba.');
        }

        final wavPath = await AudioFormatConverter().convertToMono16kWav(
          workingAudio.path,
        );
        temporaryWav = File(wavPath);
        if (!await temporaryWav.exists() || await temporaryWav.length() <= 44) {
          throw Exception(
            'Android bai samar da ingantaccen WAV ga speaker detection ba.',
          );
        }

        _progress(onProgress, 'Ana sauke/kimanta speaker models...', 0.36);
        final models = await SpeakerModelManager().ensureModels();
        diarization = SpeakerDiarizationService(
          segmentationModelPath: models.segmentation,
          embeddingModelPath: models.embedding,
        );

        try {
          detectedSpeakers = await diarization.detectSpeakers(
            wavFilePath: temporaryWav.path,
            expectedSpeakerCount: diarizationSpeakerCount,
          );
        } catch (error) {
          throw Exception(
            'Speaker diarization bai iya farawa ko inferencing ba: $error',
          );
        }

        final allowedRoles = SpeakerDiarizationService.mapDetectedRanges(
          ranges: detectedSpeakers,
          expectedSpeakerCount: diarizationSpeakerCount,
        );
        final allowedSpeakerIds = allowedRoles.keys.toSet();
        detectedSpeakers = detectedSpeakers
            .where((range) {
              final id = (range['speaker_id'] ?? range['speakerId'])
                      ?.toString() ??
                  '';
              return allowedSpeakerIds.contains(id);
            })
            .toList();

        if (detectedSpeakers.isEmpty || allowedRoles.isEmpty) {
          throw Exception(
            'Speaker diarization ya kasa gano magana a cikin audio.',
          );
        }

        audioForRender = workingAudio;
      }

      _progress(onProgress, 'Ana karɓar dialogue timeline...', 0.42);
      final timelineResponse = await api.getTimeline(jobId);
      _checkJobId(jobId, _responseJobId(timelineResponse), 'timeline');

      final segments = CartoonOutput.fromJson(timelineResponse).segments;
      if (segments.isEmpty) {
        throw Exception('Ba a samu dialogue segments daga backend ba.');
      }
      if (workingAudio == null &&
          segments.any((segment) => segment.speakerId.trim().isEmpty)) {
        throw Exception('Akwai dialogue segment mara speaker ID.');
      }

      var speakerRoles = workingAudio == null
          ? _makeSpeakerRoles(segments)
          : _makeDiarizedSpeakerRoles(
              detectedSpeakers ?? const [],
              expectedSpeakerCount: diarizationSpeakerCount,
            );

      if (workingAudio != null && onSpeakerAssignments != null) {
        final selected = await onSpeakerAssignments(
          Map.unmodifiable(speakerRoles),
        );
        if (selected == null) {
          throw StateError('Speaker-to-character assignment was cancelled.');
        }
        speakerRoles = SpeakerDiarizationService.validateRoleAssignments(
          detectedSpeakers: speakerRoles,
          assignments: selected,
        );
      }

      _progress(onProgress, 'Ana haɗa speakers da characters...', 0.47);
      final assignments = <Map<String, String>>[];

      for (final segment in segments) {
        if (segment.id.isEmpty) {
          throw Exception('Akwai dialogue segment mara ID.');
        }

        if (workingAudio == null && segment.speakerId.isEmpty) {
          throw Exception('Akwai dialogue segment mara speaker ID.');
        }

        final resolvedId = workingAudio == null
            ? segment.speakerId
            : _detectedSpeakerIdForSegment(
                segment,
                detectedSpeakers ?? const [],
                speakerRoles,
              );
        final role = speakerRoles[resolvedId];
        if (role == null) {
          throw Exception('Ba a samu role ga ${segment.speakerId} ba.');
        }
        assignments.add({'segment_id': segment.id, 'speaker': role});
      }

      final speakerResponse = await api.assignSpeakers(
        jobId: jobId,
        assignments: assignments,
      );
      _checkJobId(jobId, _responseJobId(speakerResponse), 'speakers');

      _progress(
        onProgress,
        'Ana karɓar animation bayan speaker assignment...',
        0.51,
      );
      final animationResponse = await api.getAnimation(jobId);
      final animation = AnimationManifest.fromJson(animationResponse);
      _checkJobId(jobId, animation.jobId, 'animation');
      if (animation.characters.isEmpty) {
        throw Exception('Worker bai dawo da character animation data ba.');
      }
      _checkUniqueIds(
        animation.characters.map((item) => item.characterId),
        'animation',
      );

      if (characterImages.length > animation.characters.length) {
        throw Exception(
          'Hotunan da aka zaɓa sun fi adadin characters da aka gano. '
          'A rage hotuna ko a tabbatar prompt ya ambaci duk characters.',
        );
      }

      for (var imageIndex = 0;
          imageIndex < characterImages.length;
          imageIndex++) {
        final animationCharacter = animation.characters[imageIndex];
        _progress(
          onProgress,
          'Ana ɗora hoton character ${imageIndex + 1} cikin '
              '${characterImages.length}...',
          0.52 +
              ((imageIndex + 1) /
                      (characterImages.isEmpty ? 1 : characterImages.length)) *
                  0.02,
        );
        await api.uploadCharacterImage(
          jobId: jobId,
          characterId: animationCharacter.characterId,
          imageFile: characterImages[imageIndex],
        );
      }

      _progress(onProgress, 'Ana samar da character images...', 0.54);
      final stillsById = <String, SavedStill>{};
      var have = <String>[];
      var completedStills = false;
      var attemptsWithoutProgress = 0;

      for (var attempt = 0; attempt < 6; attempt++) {
        final response = await api.generateStills(jobId: jobId, have: have);
        _checkJobId(jobId, _responseJobId(response), 'stills');

        final result = StillsResult.fromJson(response);
        if (!result.ok) {
          throw Exception(
            result.message.isEmpty
                ? 'Worker could not generate character stills.'
                : result.message,
          );
        }

        for (final still in result.stills) {
          if (still.characterId.isEmpty) {
            throw Exception('Worker returned a character still without an ID.');
          }
          stillsById[still.characterId] = still;
        }

        final missing = result.missingCharacterIds;
        _progress(
          onProgress,
          missing.isEmpty
              ? 'An gama samar da character images.'
              : 'Ana sake gwada images da suka rage...',
          0.54 + ((attempt + 1) * 0.025),
        );

        if (missing.isEmpty) {
          completedStills = true;
          break;
        }

        final nextHave = stillsById.keys.toList();
        if (nextHave.length == have.length) {
          attemptsWithoutProgress++;
        } else {
          attemptsWithoutProgress = 0;
        }

        if (attemptsWithoutProgress >= 2) {
          throw Exception(
            'Wasu character images ba su samu ba: ${missing.join(', ')}',
          );
        }
        have = nextHave;
      }

      if (!completedStills) {
        throw Exception('Ba a iya kammala samar da duk character images ba.');
      }

      String? sceneImagePath;

      _progress(onProgress, 'Ana karɓar render manifest...', 0.70);
      final manifestResponse = await api.getRenderManifest(jobId);
      final manifest = RenderManifest.fromJson(manifestResponse);
      _checkJobId(jobId, manifest.jobId, 'render-manifest');

      if (!manifest.ready) {
        throw Exception('Render manifest bai nuna ready=true ba.');
      }

      final sceneUrl = manifest.raw['scene_url']?.toString().trim();
      if (sceneUrl != null && sceneUrl.isNotEmpty) {
        _progress(onProgress, 'Ana sauke background scene...', 0.71);
        final sceneBytes = await api.downloadImageBytes(sceneUrl);
        if (sceneBytes.isEmpty || sceneBytes.length > 12 * 1024 * 1024) {
          throw Exception('Worker ya dawo da background scene mara inganci ko ya wuce 12 MB.');
        }
        final sceneFile = File(
          '${directory.path}/mafix_scene_${DateTime.now().microsecondsSinceEpoch}.png',
        );
        await sceneFile.writeAsBytes(sceneBytes, flush: true);
        temporaryImages.add(sceneFile);
        sceneImagePath = sceneFile.path;
      }
      if (manifest.unassignedSegments.isNotEmpty) {
        throw Exception('Akwai dialogue segments da ba a sanya musu speaker ba.');
      }
      if (manifest.characters.isEmpty) {
        throw Exception('Render manifest bai dawo da characters ba.');
      }
      if (manifest.timeline.isEmpty) {
        throw Exception('Render manifest bai ƙunshi timeline data ba.');
      }
      if (manifest.jobId.isEmpty) {
        throw Exception('Render manifest bai ƙunshi job_id ba.');
      }

      _checkUniqueIds(
        manifest.characters.map((item) => item.id),
        'render-manifest',
      );

      final characterRoles = <String, String>{};
      for (final character in manifest.characters) {
        final animationCharacter = _findAnimationCharacter(
          animation.characters,
          character.id,
        );
        final speakerId = character.speakerId.isNotEmpty
            ? character.speakerId
            : animationCharacter?.speakerId ?? '';
        final role = _characterSpeakerRole(
          character,
          speakerId,
          speakerRoles,
        );
        if (role.isNotEmpty) {
          if (characterRoles.containsKey(role)) {
            throw Exception(
              'Render manifest assigns speaker role $role to multiple characters.',
            );
          }
          characterRoles[role] = character.id;
        }
      }

      final missingRoles = speakerRoles.values
          .where((role) => !characterRoles.containsKey(role))
          .toSet();
      if (missingRoles.isNotEmpty) {
        throw Exception(
          'Render manifest has no character for assigned speaker roles: '
          '${missingRoles.join(', ')}.',
        );
      }

      final renderCharacters = <Map<String, dynamic>>[];
      for (var i = 0; i < manifest.characters.length; i++) {
        final character = manifest.characters[i];
        if (character.id.isEmpty) {
          throw Exception('Character mara ID a render manifest.');
        }

        final animationCharacter = _findAnimationCharacter(
          animation.characters,
          character.id,
        );
        final still = stillsById[character.id];
        final imagePath = await _resolveImage(
          api: api,
          character: character,
          still: still,
          directory: directory.path,
          temporaryFiles: temporaryImages,
        );
        if (imagePath.isEmpty) {
          throw Exception('Ba a iya sauke image na ${character.name} ba.');
        }

        final speakerId = character.speakerId.isNotEmpty
            ? character.speakerId
            : animationCharacter?.speakerId ?? '';
        final speakerRole = _characterSpeakerRole(
          character,
          speakerId,
          speakerRoles,
        );

        final speakingRanges = <Map<String, dynamic>>[
          if (speakerRole.isNotEmpty)
            for (final range in detectedSpeakers ?? const [])
              if (speakerRoles[range['speaker_id']?.toString() ??
                      range['speakerId']?.toString() ?? ''] ==
                  speakerRole)
                {'start': range['start'], 'end': range['end']},
        ];

        final mouthPosition = _mouthPosition(character, animationCharacter);
        List<Map<String, dynamic>>? audioMouthCurve;
        final wavFile = temporaryWav;
        if (speakingRanges.isNotEmpty && wavFile != null) {
          audioMouthCurve = MouthCurveBuilder.build(
            wav: await wavFile.readAsBytes(),
            ranges: speakingRanges,
          );
        }

        renderCharacters.add({
          'characterId': character.id,
          'speakerId': speakerId,
          if (speakerRole.isNotEmpty) 'speakerRole': speakerRole,
          'imagePath': imagePath,
          'mouthCurve': audioMouthCurve ??
              animationCharacter?.mouthCurve
                  .map((point) => point.toJson())
                  .toList() ??
              <Map<String, dynamic>>[],
          'tracks': animationCharacter?.tracks ??
              animationCharacter?.raw ??
              <String, dynamic>{},
          'raw': animationCharacter?.raw ?? <String, dynamic>{},
          'speakingRanges': speakingRanges,
          'mouthPosition': mouthPosition,
        });

        _progress(
          onProgress,
          'Ana shirya characters don rendering...',
          0.72 + ((i + 1) / manifest.characters.length) * 0.08,
        );
      }

      if (renderCharacters.isEmpty) {
        throw Exception('Babu characters da za a iya render.');
      }
      if (backendFailure != null) {
        throw Exception(backendFailure);
      }

      final duration = workingAudio == null
          ? await CartoonRenderer.getAudioDuration(
              audioPath: generatedAudio!.path,
            )
          : (originalAudioDuration ??
              await CartoonRenderer.getAudioDuration(
                audioPath: workingAudio.path,
              ));

      if (duration <= 0) {
        throw Exception(
          'Ba a iya tantance tsawon audio da za a yi rendering ba.',
        );
      }

      _progress(onProgress, 'Android yana ƙirƙirar MP4...', 0.82);
      CartoonRenderer.setProgressListener((value) {
        final safeValue = value.clamp(0.0, 1.0);
        _progress(
          onProgress,
          'Android MP4 rendering...',
          0.82 + (safeValue * 0.18),
        );
      });

      final output = await CartoonRenderer.render(
        arguments: {
          'audioPath': audioForRender.path,
          'audioMode': workingAudio == null ? 'generated_tts' : 'original',
          'durationSeconds': duration,
          'characters': renderCharacters,
          'cast': RegExp(
            r'smart\s*boy|teacher|malam',
            caseSensitive: false,
          ).hasMatch(prompt)
              ? 'school'
              : 'family',
          'timeline': manifest.timeline,
          'dialogueSegments': segments
              .map(
                (segment) => {
                  'text': segment.text,
                  'start': segment.start,
                  'end': segment.end,
                },
              )
              .toList(),
          'renderManifest': manifest.raw,
          'animation': animation.raw,
          'scenes': _scenesForRender(manifest.raw, sceneImagePath),
          'backgrounds': _extractBackgrounds(manifest.raw),
        },
      );

      final outputFile = File(output);
      if (!await outputFile.exists() || await outputFile.length() <= 0) {
        throw Exception('Ba a samar da MP4 mai inganci ba.');
      }
      if (backendFailure != null) {
        await outputFile.delete();
        throw Exception(backendFailure);
      }

      _progress(onProgress, 'An kammala ƙirƙirar MP4.', 1.0);
      return output;
    } finally {
      statusTimer?.cancel();
      await activeStatusPoll;
      CartoonRenderer.setProgressListener(null);
      diarization?.release();
      await api.close();

      for (final file in [
        workingAudio,
        generatedAudio,
        temporaryWav,
        ...temporaryImages,
      ]) {
        if (file != null) {
          try {
            await file.delete();
          } catch (_) {
            // Temporary file cleanup is best effort.
          }
        }
      }
    }
  }

  /// Extracts prompt-defined characters and their speaking status.
  /// An explicitly silent character remains in the cast but is not diarized.
  List<Map<String, dynamic>> _charactersFromPrompt(String prompt) {
    final names = <String>[];

    final castLine = RegExp(
      r'(?:^|\n)\s*(?:characters?|cast)\s*:\s*([^\n]+)',
      caseSensitive: false,
    ).firstMatch(prompt);

    if (castLine != null) {
      final rawNames = castLine.group(1)!
          .replaceAll(RegExp(r'[.;].*$'), '')
          .split(RegExp(r'\s*(?:,|&|\band\b|\bplus\b)\s*'));
      for (final raw in rawNames) {
        final name = raw.trim().replaceAll(RegExp(r'^[\-•\d.)\s]+'), '');
        if (name.isNotEmpty && !names.any((n) => n.toLowerCase() == name.toLowerCase())) {
          names.add(name);
        }
      }
    }

    if (names.isEmpty) {
      const knownCharacters = <String>[
        'Smart Boy',
        'Teacher',
        'Husband',
        'Wife',
        'Malam',
        'Student',
        'Mother',
        'Father',
        'Girl',
        'Boy',
      ];
      for (final name in knownCharacters) {
        final pattern = name == 'Boy'
            ? RegExp(r'\bboy\b', caseSensitive: false)
            : RegExp(RegExp.escape(name), caseSensitive: false);
        if (pattern.hasMatch(prompt) &&
            !names.any((n) => n.toLowerCase() == name.toLowerCase())) {
          names.add(name);
        }
      }
    }

    if (names.isEmpty) {
      throw FormatException(
        'Ba a gano sunayen characters a prompt ba. '
        'Ka rubuta "Characters: Smart Boy, Teacher".',
      );
    }
    if (names.length > 8) {
      throw FormatException('Prompt ya ƙunshi characters fiye da 8.');
    }

    return names.map((name) {
      final escaped = RegExp.escape(name);
      final silent = RegExp(
        '(?:silent|does not speak|never speaks|no dialogue)[^\\n]{0,80}$escaped'
        '|$escaped[^\\n]{0,80}(?:silent|does not speak|never speaks|no dialogue)',
        caseSensitive: false,
      ).hasMatch(prompt);
      final normalized = name.toLowerCase();
      final role = normalized.contains('teacher') || normalized == 'malam'
          ? 'husband'
          : normalized.contains('wife') || normalized.contains('mother')
              ? 'wife'
              : normalized.contains('smart boy') ||
                      normalized == 'boy' ||
                      normalized.contains('student')
                  ? 'char_husband'
                  : '';
      return <String, dynamic>{
        'name': name,
        if (role.isNotEmpty) 'role': role,
        'silent': silent,
      };
    }).toList(growable: false);
  }

  /// Reads only the prompt's cast declaration. Audio never defines cast size.
  int _expectedSpeakerCountFromPrompt(String prompt) {
    final characters = _charactersFromPrompt(prompt);
    final speakingCount =
        characters.where((character) => character['silent'] != true).length;
    if (speakingCount < 1 || speakingCount > 3) {
      throw FormatException(
        'Audio mode yana bukatar characters masu magana 1 zuwa 3. '
        'An gano $speakingCount.',
      );
    }
    return speakingCount;
  }

  Future<void> _runBuildSteps({
    required CartoonApi api,
    required String jobId,
    CartoonProgressCallback? onProgress,
    CartoonJobStatusCallback? onJobStatus,
  }) async {
    const maxSteps = 80;

    for (var step = 0; step < maxSteps; step++) {
      final response = await api.buildJob(jobId);
      final jobSnapshot = _jobSnapshot(response);
      if (jobSnapshot.isNotEmpty) onJobStatus?.call(jobSnapshot);

      if (response['ok'] == false) {
        throw Exception(
          response['error']?.toString() ??
              'Backend ya kasa aiwatar da build step.',
        );
      }

      final nestedJob = response['job'] is Map
          ? Map<String, dynamic>.from(response['job'])
          : <String, dynamic>{};
      final nestedData = response['data'] is Map
          ? Map<String, dynamic>.from(response['data'])
          : <String, dynamic>{};

      final doneValue =
          response['done'] ?? nestedData['done'] ?? nestedJob['done'];
      final done = _toBool(doneValue);
      final rawProgress =
          response['progress'] ?? nestedData['progress'] ?? nestedJob['progress'];
      final numericProgress = rawProgress is num
          ? rawProgress.toDouble()
          : double.tryParse('$rawProgress');
      final stage = (response['step'] ??
              response['stage'] ??
              nestedData['step'] ??
              nestedJob['stage'] ??
              'Building story and audio')
          .toString();
      final estimated = numericProgress == null
          ? (step + 1) / maxSteps
          : (numericProgress > 1 ? numericProgress / 100 : numericProgress);
      _progress(
        onProgress,
        'Backend: $stage',
        0.05 + (estimated.clamp(0.0, 1.0) * 0.27),
      );

      if (done) return;
      final next = (response['next'] ??
              nestedData['next'] ??
              nestedJob['next'] ??
              '')
          .toString()
          .toLowerCase();
      if (next.contains('/animation') ||
          next.contains('/stills') ||
          next.contains('awaiting_speakers')) {
        return;
      }
    }

    throw Exception(
      'Build bai kammala ba bayan matakai 80. '
      'An dakatar domin kada app ya ci gaba ba iyaka.',
    );
  }

  Map<String, dynamic> _jobSnapshot(Map<String, dynamic> response) {
    dynamic value = response['job'] ?? response['data'];
    if (value is Map && value['job'] is Map) value = value['job'];
    if (value is Map) return Map<String, dynamic>.from(value);
    return response;
  }

  Map<String, String> _makeSpeakerRoles(List<CartoonSegment> segments) {
    final names = <String, String>{};
    for (final segment in segments) {
      if (segment.speakerId.isNotEmpty) {
        names.putIfAbsent(segment.speakerId, () => segment.speakerName);
      }
    }
    if (names.isEmpty) throw Exception('Ba a samu speaker IDs ba.');
    if (names.length > _speakerRoles.length) {
      throw Exception(
        'An samu speakers ${names.length}; renderer yana tallafa wa '
        'characters uku kawai.',
      );
    }

    final result = <String, String>{};
    final used = <String>{};
    for (final entry in names.entries) {
      final id = entry.key.toLowerCase();
      final name = entry.value.toLowerCase();
      String? role;

      if (_speakerRoles.contains(id) && !used.contains(id)) {
        role = id;
      } else if ((name.contains('teacher') || name.contains('male')) &&
          !used.contains('husband')) {
        role = 'husband';
      } else if ((name.contains('smart boy') ||
              name == 'boy' ||
              name.contains('student')) &&
          !used.contains('char_husband')) {
        role = 'char_husband';
      } else if ((name.contains('girl') ||
              name.contains('wife') ||
              name.contains('mother')) &&
          !used.contains('wife')) {
        role = 'wife';
      } else {
        for (final candidate in _speakerRoles) {
          if (!used.contains(candidate)) {
            role = candidate;
            break;
          }
        }
      }

      if (role == null) {
        throw Exception('Ba a iya sanya role ga speaker $id ba.');
      }
      result[entry.key] = role;
      used.add(role);
    }
    return result;
  }

  Map<String, String> _makeDiarizedSpeakerRoles(
    List<Map<String, dynamic>> detected, {
    required int expectedSpeakerCount,
  }) {
    if (detected.isEmpty) {
      throw Exception('Speaker diarization returned no detected speech ranges.');
    }
    final roles = SpeakerDiarizationService.mapDetectedRanges(
      ranges: detected,
      expectedSpeakerCount: expectedSpeakerCount,
    );
    if (roles.isEmpty) {
      throw Exception('Speaker diarization returned invalid speech ranges.');
    }
    return roles;
  }

  String _detectedSpeakerIdForSegment(
    CartoonSegment segment,
    List<Map<String, dynamic>> detected,
    Map<String, String> speakerRoles,
  ) {
    final ranges = detected
        .map((item) {
          final rawId =
              item['speaker_id']?.toString() ??
              item['speakerId']?.toString() ??
              '';
          return <String, dynamic>{
            'start': _doubleDiarization(item['start']),
            'end': _doubleDiarization(item['end']),
            'speaker_id': rawId,
          };
        })
        .where(
          (item) =>
              (item['end'] as double) > (item['start'] as double) &&
              (item['speaker_id'] as String).isNotEmpty &&
              speakerRoles.containsKey(item['speaker_id']),
        )
        .toList();

    final match = _bestDetectedRange(segment, ranges);
    if (match == null) {
      throw Exception(
        'Dialogue segment ${segment.id} has no reliable diarized speech overlap.',
      );
    }
    final detectedId = match['speaker_id'] as String;
    if (!speakerRoles.containsKey(detectedId)) {
      throw Exception(
        'Detected speaker $detectedId was not assigned to a prompt character.',
      );
    }
    return detectedId;
  }

  Map<String, dynamic>? _bestDetectedRange(
    CartoonSegment segment,
    List<Map<String, dynamic>> ranges,
  ) {
    final speakerId = SpeakerDiarizationService.speakerForInterval(
      start: segment.start,
      end: segment.end,
      ranges: ranges,
    );
    if (speakerId == null) return null;
    return {'speaker_id': speakerId};
  }

  double _doubleDiarization(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  List<Map<String, dynamic>> _scenesForRender(
    Map<String, dynamic> manifest,
    String? localScenePath,
  ) {
    final scenes = List<Map<String, dynamic>>.of(
  _extractScenes(manifest),
);
    if (localScenePath == null || localScenePath.isEmpty) return scenes;

    // Android's renderer needs a local file path, not the Worker's remote URL.
    scenes.insert(0, <String, dynamic>{
      'start': 0,
      'imagePath': localScenePath,
    });
    return scenes;
  }

  List<Map<String, dynamic>> _extractScenes(Map<String, dynamic> manifest) {
    final data = manifest['data'] is Map
        ? Map<String, dynamic>.from(manifest['data'] as Map)
        : const <String, dynamic>{};
    final raw = manifest['scenes'] ??
        manifest['scene_timeline'] ??
        manifest['backgrounds'] ??
        data['scenes'] ??
        data['scene_timeline'] ??
        data['backgrounds'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    if (raw is Map) {
      return raw.values
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return const [];
  }

  List<Map<String, dynamic>> _extractBackgrounds(
    Map<String, dynamic> manifest,
  ) {
    final data = manifest['data'] is Map
        ? Map<String, dynamic>.from(manifest['data'] as Map)
        : const <String, dynamic>{};
    final raw = manifest['backgrounds'] ??
        manifest['background_images'] ??
        manifest['scenes'] ??
        data['backgrounds'] ??
        data['background_images'] ??
        data['scenes'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    if (raw is Map) {
      return raw.entries
          .map(
            (entry) => <String, dynamic>{
              'key': entry.key.toString(),
              if (entry.value is Map)
                ...Map<String, dynamic>.from(entry.value as Map),
              if (entry.value is! Map) 'value': entry.value,
            },
          )
          .toList();
    }
    return const [];
  }

  Future<String> _resolveImage({
    required CartoonApi api,
    required CartoonCharacter character,
    required SavedStill? still,
    required String directory,
    required List<File> temporaryFiles,
  }) async {
    final localPaths = [character.imagePath, still?.localPath ?? ''];
    for (final path in localPaths) {
      if (path.isNotEmpty && await File(path).exists()) return path;
    }

    final imageBase64 = still?.imageBase64.isNotEmpty == true
        ? still!.imageBase64
        : character.imageBase64;
    if (imageBase64.isNotEmpty) {
      final encoded = imageBase64.contains(',')
          ? imageBase64.substring(imageBase64.indexOf(',') + 1)
          : imageBase64;
      final bytes = base64Decode(encoded);
      if (bytes.isEmpty) {
        throw Exception('Worker returned an empty image for ${character.id}.');
      }
      final safeId = character.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final file = File('$directory/mafix_character_$safeId.png');
      await file.writeAsBytes(bytes, flush: true);
      temporaryFiles.add(file);
      return file.path;
    }

    final urls = [character.imageUrl, still?.imageUrl ?? ''];
    for (final url in urls) {
      if (url.isEmpty) continue;
      final uri = Uri.tryParse(url);
      if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
        continue;
      }
      final bytes = await api.downloadImageBytes(url);
      if (bytes.isEmpty) continue;
      final safeId = character.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final file = File('$directory/mafix_character_$safeId.png');
      await file.writeAsBytes(bytes, flush: true);
      temporaryFiles.add(file);
      return file.path;
    }
    return '';
  }

  Map<String, dynamic> _mouthPosition(
    CartoonCharacter character,
    AnimationCharacter? animation,
  ) {
    final source = animation?.raw ?? const <String, dynamic>{};
    final value = source['mouth_position'] ??
        source['mouthPosition'] ??
        source['face'] ??
        character.raw['mouth_position'] ??
        character.raw['mouthPosition'] ??
        character.raw['face'];
    if (value is Map) {
      final mouth = value['mouth'];
      if (mouth is Map) return Map<String, dynamic>.from(mouth);
      return Map<String, dynamic>.from(value);
    }
    return const <String, dynamic>{};
  }

  String _characterSpeakerRole(
    CartoonCharacter character,
    String speakerId,
    Map<String, String> speakerRoles,
  ) {
    if (character.speakerRole.isNotEmpty) return character.speakerRole;
    return speakerRoles[speakerId] ??
        (speakerRoles.values.contains(speakerId) ? speakerId : '');
  }

  AnimationCharacter? _findAnimationCharacter(
    List<AnimationCharacter> characters,
    String id,
  ) {
    for (final character in characters) {
      if (character.characterId == id) return character;
    }
    return null;
  }

  String? _responseJobId(Map<String, dynamic> response) {
    final data = response['data'] is Map
        ? Map<String, dynamic>.from(response['data'] as Map)
        : const <String, dynamic>{};
    final value = response['job_id'] ??
        response['jobId'] ??
        response['id'] ??
        data['job_id'] ??
        data['jobId'] ??
        data['id'];
    return value?.toString();
  }

  void _checkJobId(String expected, String? actual, String endpoint) {
    if (actual != null && actual.isNotEmpty && actual != expected) {
      throw Exception('Job ID bai dace ba a $endpoint.');
    }
  }

  void _checkUniqueIds(Iterable<String> ids, String endpoint) {
    final values = ids.toList();
    if (values.any((id) => id.isEmpty)) {
      throw Exception('$endpoint ya ƙunshi ID mara komai.');
    }
    if (values.toSet().length != values.length) {
      throw Exception('$endpoint ya ƙunshi ID da aka maimaita.');
    }
  }

  bool _toBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = value?.toString().toLowerCase();
    return text == 'true' || text == '1' || text == 'yes';
  }

  void _progress(
    CartoonProgressCallback? callback,
    String stage,
    double value,
  ) {
    callback?.call(stage, value.clamp(0.0, 1.0).toDouble());
  }
}
