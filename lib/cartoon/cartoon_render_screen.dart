
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'audio_format_converter.dart';
import 'audio_format_policy.dart';
import 'cartoon_api.dart';
import 'cartoon_models.dart';
import 'cartoon_renderer.dart';
import 'speaker_diarization_service.dart';
import 'speaker_model_manager.dart';

class CartoonRenderScreen extends StatefulWidget {
  const CartoonRenderScreen({super.key});

  @override
  State<CartoonRenderScreen> createState() => _CartoonRenderScreenState();
}

class _CartoonRenderScreenState extends State<CartoonRenderScreen> {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  final TextEditingController _promptController =
      TextEditingController();

  final AudioFormatConverter _audioConverter =
      AudioFormatConverter();

  final SpeakerModelManager _modelManager =
      SpeakerModelManager();

  PlatformFile? _audioFile;
  CartoonApi? _api;
  SpeakerDiarizationService? _diarizationService;

  bool _busy = false;
  double _progress = 0;

  String _status = 'Ready';

  String? _error;
  String? _jobId;
  String? _videoPath;
  String? _savedPath;

  void _trace(String message) {
    debugPrint('[MAFIX workflow] $message');
  }

  @override
  void dispose() {
    _promptController.dispose();
    _api?.close();
    _diarizationService?.release();
    super.dispose();
  }

  Future<void> _pickAudio() async {
    if (_busy) return;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: false,
        withData: false,
      );

      if (!mounted || result == null || result.files.isEmpty) {
        return;
      }

      final file = result.files.single;

      if (file.path == null) {
        _showError('Ba a iya karanta audio file ɗin ba.');
        return;
      }

      if (!AudioFormatPolicy.isSupported(file.path!)) {
        _showError('Ana karɓar MP3, AAC da M4A kawai.');
        return;
      }

      if (file.size <= 0) {
        _showError('Audio file ɗin babu komai.');
        return;
      }

      if (file.size > 30 * 1024 * 1024) {
        _showError('Audio ya wuce 30 MB.');
        return;
      }

      setState(() {
        _audioFile = file;
        _error = null;
        _videoPath = null;
        _savedPath = null;
      });
    } catch (e) {
      _showError('An kasa zaɓar audio: $e');
    }
  }

  void _removeAudio() {
    if (_busy) return;

    setState(() {
      _audioFile = null;
      _error = null;
    });
  }

  Future<CartoonApi> _createApi() async {
    final key = await _storage.read(
      key: 'mafix_owner_key',
    );

    if (key == null || key.trim().isEmpty) {
      throw Exception(
        'Da farko saka MAFIX Owner Key a Settings.',
      );
    }

    return CartoonApi(ownerKey: key.trim());
  }

  Future<void> _generate() async {
    if (_busy) return;

    final prompt = _promptController.text.trim();
    final selectedAudio = _audioFile;

    if (prompt.length < 8) {
      _showError('Rubuta prompt mai aƙalla haruffa 8.');
      return;
    }

    if (prompt.length > 4000) {
      _showError('Prompt ya wuce haruffa 4000.');
      return;
    }

    if (selectedAudio == null || selectedAudio.path == null) {
      _showError('Da farko saka MP3, AAC ko M4A audio.');
      return;
    }

    if (!AudioFormatPolicy.isSupported(selectedAudio.path!)) {
      _showError(
        'Audio format ɗin ba ya cikin waɗanda ake tallafawa.',
      );
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Ana fara aikin...';
      _error = null;
      _videoPath = null;
      _savedPath = null;
      _jobId = null;
    });

    CartoonApi? api;
    SpeakerDiarizationService? diarizer;

    try {
      _trace('Stage: creating API client');

      api = await _createApi();

      if (!mounted) {
        api.close();
        return;
      }

      _api = api;

      final originalAudio = File(selectedAudio.path!);

      _trace('Stage: validating selected audio file');

      if (!await originalAudio.exists()) {
        throw Exception('Audio file ɗin bai wanzu ba.');
      }

      // Convert audio only for local Sherpa speaker analysis.
      // The original audio remains the soundtrack for the final MP4.

      _trace('Stage: converting audio for local Sherpa analysis');

      _updateStatus(
        'Ana shirya audio domin gano muryoyi...',
        0.04,
      );

      final wavPath =
          await _audioConverter.convertToMono16kWav(
        originalAudio.path,
      );

      final wavFile = File(wavPath);

      if (!await wavFile.exists() ||
          await wavFile.length() == 0) {
        throw Exception(
          'An kasa samar da 16 kHz WAV file.',
        );
      }

      _trace('Stage complete: audio conversion');

      // Verify and prepare local speaker models.

      _trace('Stage: verifying/downloading Sherpa-ONNX models');

      _updateStatus(
        'Ana tabbatar da Sherpa-ONNX models...',
        0.08,
      );

      final models = await _modelManager.ensureModels();

      _trace('Stage complete: Sherpa-ONNX models ready');

      _updateStatus(
        'Ana gano muryoyin mutane a cikin audio...',
        0.12,
      );

      diarizer = SpeakerDiarizationService(
        segmentationModelPath: models.segmentation,
        embeddingModelPath: models.embedding,
      );

      _diarizationService = diarizer;

      _trace(
        'Stage: detecting local speakers with Sherpa-ONNX',
      );

      final detectedSpeakers = await diarizer.detectSpeakers(
        wavFilePath: wavPath,
      );

      _trace(
        'Stage complete: Sherpa detected '
        '${detectedSpeakers.length} local speaker segments',
      );

      if (detectedSpeakers.isEmpty) {
        throw Exception(
          'Sherpa-ONNX bai gano wata murya ba. '
          'Tabbatar audio ɗin yana da magana.',
        );
      }

      final speakerIds = detectedSpeakers
          .map((item) => item['speaker_id'].toString())
          .toSet();

      _updateStatus(
        'An gano ${speakerIds.length} speaker. '
        'Ana aika original audio...',
        0.18,
      );

      // Upload the unchanged original audio.
      // WAV is only for local speaker detection.

      _trace(
        'Stage: creating job and uploading original audio',
      );

      final created = await api.createJob(
        audioFile: originalAudio,
        prompt: prompt,
        targetSeconds: 60,
        style: '2D cartoon',
        audioMode: 'original',
      );

      _trace(
        'Stage complete: job creation returned',
      );

      late final String jobId;

      try {
        jobId = api.extractJobId(created);
        _trace('Job ID extraction succeeded');
      } catch (error) {
        _trace(
          'Job ID extraction failed: '
          '${error.runtimeType}: $error',
        );
        rethrow;
      }

      if (mounted) {
        setState(() {
          _jobId = jobId;
        });
      }

      _trace(
        'Job ID retained in screen state: '
        '${mounted ? 'yes' : 'no'}',
      );

      // Fetch transcript from Worker.

      _trace('Stage: fetching transcript timeline');

      _updateStatus(
        'An karɓi aikin. Ana haɗa transcript '
        'da muryoyin da aka gano...',
        0.23,
      );

      final timeline = await api.getTimeline(jobId);

      final output = CartoonOutput.fromJson(timeline);

      _trace(
        'Stage complete: timeline keys='
        '${timeline.keys.join(', ')}; '
        'transcript segments=${output.segments.length}',
      );

      if (output.segments.isEmpty) {
        throw Exception(
          'Worker bai dawo da transcript segments ba. '
          'Ba za a iya haɗa muryoyi da dialogue ba.',
        );
      }

      // Match each transcript segment to the local Sherpa speaker
      // using the greatest overlapping speech duration.

      _trace(
        'Stage: matching transcript speakers '
        'to local Sherpa detections',
      );

      final assignments = _buildTimelineAssignments(
        output.segments,
        detectedSpeakers,
      );

      _trace(
        'Stage complete: generated '
        '${assignments.length} speaker assignments',
      );

      if (assignments.isEmpty) {
        throw Exception(
          'Ba a iya haɗa transcript da muryoyin audio ba.',
        );
      }

      _updateStatus(
        'Ana danganta muryoyi da dialogue...',
        0.28,
      );

      _trace('Stage: submitting speaker assignments');

      await api.assignSpeakers(
        jobId: jobId,
        assignments: assignments,
      );

      _trace(
        'Stage complete: speaker assignments submitted',
      );

      // Fetch animation data.

      _updateStatus(
        'Ana karɓar character animation data...',
        0.34,
      );

      _trace('Stage: fetching animation');

      final animation = await api.getAnimation(jobId);

      _trace(
        'Stage complete: animation characters='
        '${animation.characters.length}',
      );

      if (animation.characters.isEmpty) {
        throw Exception(
          'Worker bai dawo da character animation data ba.',
        );
      }

      // Generate character still images.

      _updateStatus(
        'Ana samar da hotunan characters...',
        0.40,
      );

      _trace('Stage: requesting still images');

      final stills = await api.generateStills(jobId);

      _trace('Stage complete: stills response returned');

      // Fetch render manifest.

      _updateStatus(
        'Ana karɓar render manifest...',
        0.48,
      );

      final manifest = await api.getRenderManifest(jobId);

      if (manifest.characters.isEmpty) {
        throw Exception(
          'Ba a samu characters a render manifest ba.',
        );
      }

      final directory = await getTemporaryDirectory();

      final renderCharacters =
          <Map<String, dynamic>>[];

      for (final character in manifest.characters) {
        var imagePath = character.imagePath;

        if (imagePath.isEmpty &&
            character.imageUrl.isNotEmpty) {
          imagePath = await _downloadImage(
            character.imageUrl,
            directory.path,
            character.id,
          );
        }

        if (imagePath.isEmpty) {
          imagePath = _findStillPath(
            stills,
            character.id,
          );
        }

        if (imagePath.isEmpty) {
          final stillUrl = _findStillUrl(
            stills,
            character.id,
          );

          if (stillUrl.isNotEmpty) {
            imagePath = await _downloadImage(
              stillUrl,
              directory.path,
              character.id,
            );
          }
        }

        if (imagePath.isEmpty ||
            !await File(imagePath).exists()) {
          _trace(
            'Skipping character ${character.id}: '
            'no usable image file',
          );
          continue;
        }

        final matchingAnimation = animation.characters
            .where(
              (item) => item.characterId == character.id,
            )
            .toList();

        final animationCharacter =
            matchingAnimation.isEmpty
                ? null
                : matchingAnimation.first;

        final speakerId = _characterSpeakerId(
          character,
          animationCharacter,
        );

        final localMouthCurve = speakerId.isEmpty
            ? <Map<String, dynamic>>[]
            : _buildMouthCurve(
                speakerId,
                detectedSpeakers,
                animation.durationSeconds,
              );

        final mouthCurve = localMouthCurve.isNotEmpty
            ? localMouthCurve
            : animationCharacter?.mouthCurve
                    .map((point) => point.toJson())
                    .toList() ??
                <Map<String, dynamic>>[];

        renderCharacters.add({
          'characterId': character.id,
          'imagePath': imagePath,
          'mouthCurve': mouthCurve,
        });
      }

      if (renderCharacters.isEmpty) {
        throw Exception(
          'Ba a samu hotunan characters da za a iya amfani da su ba.',
        );
      }

      final hasMouthData = renderCharacters.any(
        (character) {
          final curve = character['mouthCurve'];
          return curve is List && curve.isNotEmpty;
        },
      );

      if (!hasMouthData) {
        throw Exception(
          'Ba a samu mouth animation data ba. '
          'Ba za a samar da video mara mouth movement ba.',
        );
      }

      // Render the final MP4 locally on Android.

      _updateStatus(
        'Ana ƙirƙirar MP4 a wayarka...',
        0.50,
      );

      CartoonRenderer.setProgressListener((value) {
        if (!mounted) return;

        setState(() {
          _progress = (0.50 + value * 0.50)
              .clamp(0.50, 1.0)
              .toDouble();
        });
      });

      final duration =
          animation.durationSeconds > 0
              ? animation.durationSeconds
              : 60.0;

      final video = await CartoonRenderer.render(
        arguments: {
          'audioPath': originalAudio.path,
          'audioMode': 'original',
          'durationSeconds': duration,
          'characters': renderCharacters,
        },
      );

      final videoFile = File(video);

      if (!await videoFile.exists()) {
        throw Exception(
          'Ba a sami MP4 file bayan render ba.',
        );
      }

      if (await videoFile.length() == 0) {
        throw Exception('MP4 file ɗin babu komai.');
      }

      if (!mounted) return;

      setState(() {
        _jobId = jobId;
        _videoPath = video;
        _progress = 1;
        _status = 'An kammala ƙirƙirar MP4.';
      });

      _showMessage('An ƙirƙiri MP4 a wayarka.');
    } catch (error, stackTrace) {
      _trace(
        'WORKFLOW FAILED: '
        '${error.runtimeType}: $error',
      );

      debugPrintStack(
        stackTrace: stackTrace,
        label: '[MAFIX workflow] Stack trace',
      );

      _showError(error.toString());
    } finally {
      CartoonRenderer.setProgressListener(null);

      diarizer?.release();

      if (identical(_diarizationService, diarizer)) {
        _diarizationService = null;
      }

      api?.close();

      if (identical(_api, api)) {
        _api = null;
      }

      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  /// Creates one backend assignment for every transcript segment.
  ///
  /// Sherpa speaker IDs are zero-based:
  /// speaker_0, speaker_1, speaker_2...
  ///
  /// Worker aliases are one-based:
  /// speaker_1, speaker_2, speaker_3...
  ///
  /// Each assignment must contain:
  /// segment_id and speaker.

  List<Map<String, dynamic>> _buildTimelineAssignments(
    List<CartoonSegment> transcript,
    List<Map<String, dynamic>> diarization,
  ) {
    final assignments = <Map<String, dynamic>>[];

    for (final segment in transcript) {
      if (segment.id.isEmpty ||
          segment.end <= segment.start) {
        continue;
      }

      final overlapTotals = <String, double>{};

      for (final detected in diarization) {
        final localSpeaker =
            detected['speaker_id']?.toString() ?? '';

        final detectedStart =
            _number(detected['start']);

        final detectedEnd =
            _number(detected['end']);

        if (localSpeaker.isEmpty ||
            detectedEnd <= detectedStart) {
          continue;
        }

        final overlapStart =
            segment.start > detectedStart
                ? segment.start
                : detectedStart;

        final overlapEnd =
            segment.end < detectedEnd
                ? segment.end
                : detectedEnd;

        final overlap = overlapEnd - overlapStart;

        if (overlap > 0) {
          overlapTotals[localSpeaker] =
              (overlapTotals[localSpeaker] ?? 0) +
                  overlap;
        }
      }

      if (overlapTotals.isEmpty) continue;

      final ranked = overlapTotals.entries.toList()
        ..sort(
          (a, b) => b.value.compareTo(a.value),
        );

      final backendSpeaker =
          _backendSpeakerAlias(ranked.first.key);

      if (backendSpeaker == null) continue;

      assignments.add({
        'segment_id': segment.id,
        'speaker': backendSpeaker,
      });
    }

    return assignments;
  }

  /// Converts Sherpa speaker_0 to Worker speaker_1.

  String? _backendSpeakerAlias(
    String localSpeakerId,
  ) {
    final match = RegExp(
      r'^speaker_(\d+)$',
    ).firstMatch(localSpeakerId);

    if (match == null) return null;

    final index = int.tryParse(match.group(1)!);

    if (index == null || index < 0 || index > 3) {
      return null;
    }

    return 'speaker_${index + 1}';
  }

  /// Converts Worker speaker_1 back to Sherpa speaker_0.

  String _localSpeakerId(String speakerId) {
    final match = RegExp(
      r'^speaker_(\d+)$',
    ).firstMatch(speakerId);

    if (match == null) return speakerId;

    final index = int.tryParse(match.group(1)!);

    if (index == null || index < 1 || index > 4) {
      return speakerId;
    }

    return 'speaker_${index - 1}';
  }

  String _characterSpeakerId(
    CartoonCharacter character,
    AnimationCharacter? animation,
  ) {
    if (character.speakerId.isNotEmpty) {
      return _localSpeakerId(character.speakerId);
    }

    if (animation != null &&
        animation.speakerId.isNotEmpty) {
      return _localSpeakerId(animation.speakerId);
    }

    if (character.speakerRole.startsWith('speaker_')) {
      return _localSpeakerId(character.speakerRole);
    }

    if (animation != null &&
        animation.speakerRole.startsWith('speaker_')) {
      return _localSpeakerId(animation.speakerRole);
    }

    return '';
  }

  /// Builds mouth open/closed events from local speaker activity.

  List<Map<String, dynamic>> _buildMouthCurve(
    String speakerId,
    List<Map<String, dynamic>> diarization,
    double duration,
  ) {
    final events = <Map<String, dynamic>>[
      {
        't': 0.0,
        'state': 'closed',
      },
    ];

    for (final segment in diarization) {
      if (segment['speaker_id']?.toString() != speakerId) {
        continue;
      }

      final start = _number(segment['start']);
      final end = _number(segment['end']);

      if (end <= start || start < 0) continue;

      final safeEnd =
          duration > 0 && end > duration
              ? duration
              : end;

      if (safeEnd <= start) continue;

      events.add({
        't': start,
        'state': 'open',
      });

      events.add({
        't': safeEnd,
        'state': 'closed',
      });
    }

    events.sort((a, b) {
      final timeCompare = _number(a['t'])
          .compareTo(_number(b['t']));

      if (timeCompare != 0) return timeCompare;

      final aState = a['state']?.toString() ?? '';
      final bState = b['state']?.toString() ?? '';

      if (aState == bState) return 0;

      return aState == 'closed' ? -1 : 1;
    });

    return events;
  }

  double _number(dynamic value) {
    return value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  void _updateStatus(
    String status,
    double progress,
  ) {
    if (!mounted) return;

    setState(() {
      _status = status;
      _progress = progress.clamp(0.0, 1.0).toDouble();
    });
  }

  String _findStillPath(
    Map<String, dynamic> response,
    String characterId,
  ) {
    for (final item in _findCharacterItems(response)) {
      final id = (
        item['character_id'] ??
        item['characterId'] ??
        item['id']
      )?.toString();

      if (id != characterId) continue;

      final path = (
        item['local_path'] ??
        item['image_path'] ??
        item['path']
      )?.toString();

      if (path != null && path.isNotEmpty) {
        return path;
      }
    }

    return '';
  }

  String _findStillUrl(
    Map<String, dynamic> response,
    String characterId,
  ) {
    for (final item in _findCharacterItems(response)) {
      final id = (
        item['character_id'] ??
        item['characterId'] ??
        item['id']
      )?.toString();

      if (id != characterId) continue;

      final url = (
        item['image_url'] ??
        item['url'] ??
        item['image']
      )?.toString();

      if (url != null &&
          (url.startsWith('https://') ||
              url.startsWith('http://'))) {
        return url;
      }
    }

    return '';
  }

  List<Map<String, dynamic>> _findCharacterItems(
    Map<String, dynamic> source,
  ) {
    final found = <Map<String, dynamic>>[];

    void visit(dynamic value) {
      if (value is Map) {
        final map = Map<String, dynamic>.from(value);

        final hasId =
            map.containsKey('character_id') ||
            map.containsKey('characterId') ||
            map.containsKey('id');

        final hasImage =
            map.containsKey('image_url') ||
            map.containsKey('image_path') ||
            map.containsKey('local_path') ||
            map.containsKey('url');

        if (hasId && hasImage) {
          found.add(map);
        }

        for (final child in map.values) {
          visit(child);
        }
      } else if (value is List) {
        for (final child in value) {
          visit(child);
        }
      }
    }

    visit(source);

    return found;
  }

  Future<String> _downloadImage(
    String url,
    String directory,
    String characterId,
  ) async {
    final uri = Uri.tryParse(url);

    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      return '';
    }

    final response = await http.get(uri).timeout(
      const Duration(seconds: 60),
    );

    if (response.statusCode != 200 ||
        response.bodyBytes.isEmpty) {
      return '';
    }

    final safeId = characterId.replaceAll(
      RegExp(r'[^a-zA-Z0-9_-]'),
      '_',
    );

    final file = File(
      '$directory/mafix_character_$safeId.png',
    );

    await file.writeAsBytes(
      response.bodyBytes,
      flush: true,
    );

    return file.path;
  }

  Future<void> _saveVideo() async {
    final path = _videoPath;

    if (path == null || _busy) return;

    try {
      final saved = await CartoonRenderer.saveToDownloads(
        videoPath: path,
      );

      if (!mounted) return;

      setState(() {
        _savedPath = saved;
      });

      _showMessage('An ajiye video a Downloads.');
    } catch (e) {
      _showError('An kasa ajiye video: $e');
    }
  }

  Future<void> _openVideo() async {
    final path = _savedPath ?? _videoPath;

    if (path == null) return;

    try {
      await CartoonRenderer.openInPlayer(
        videoPath: path,
      );
    } catch (e) {
      _showError('An kasa buɗe video: $e');
    }
  }

  void _showError(String message) {
    if (!mounted) return;

    setState(() {
      _error = message;
      _status = 'Aikin bai kammala ba.';
    });
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MAFIX Cartoon Creator'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Create 2D Cartoon Video',
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 8),

          const Text(
            'Rubuta prompt ka ƙara original audio '
            'domin ƙirƙirar cartoon.',
          ),

          const SizedBox(height: 20),

          TextField(
            controller: _promptController,
            minLines: 4,
            maxLines: 7,
            maxLength: 4000,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Cartoon prompt',
              hintText:
                  'Describe the characters and cartoon scene...',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),

          const SizedBox(height: 12),

          Card(
            child: ListTile(
              leading: const Icon(
                Icons.audio_file,
                size: 32,
              ),
              title: Text(
                _audioFile?.name ??
                    'Add MP3 / AAC / M4A audio',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _audioFile == null
                    ? 'Original audio ake buƙata.'
                    : '${(_audioFile!.size / (1024 * 1024)).toStringAsFixed(2)} MB • Original audio',
              ),
              trailing: _audioFile == null
                  ? IconButton(
                      onPressed: _busy ? null : _pickAudio,
                      icon: const Icon(Icons.upload_file),
                    )
                  : IconButton(
                      onPressed: _busy ? null : _removeAudio,
                      icon: const Icon(Icons.close),
                    ),
            ),
          ),

          if (_audioFile != null) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: _busy ? null : _pickAudio,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Change audio'),
            ),
          ],

          const SizedBox(height: 16),

          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _busy ? null : _generate,
              icon: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.movie_creation),
              label: Text(
                _busy
                    ? 'PROCESSING...'
                    : 'GENERATE CARTOON',
              ),
            ),
          ),

          if (_busy) ...[
            const SizedBox(height: 22),

            LinearProgressIndicator(
              value: _progress,
            ),

            const SizedBox(height: 10),

            Text(_status),

            const SizedBox(height: 4),

            Text(
              '${(_progress * 100).toStringAsFixed(0)}%',
            ),
          ] else if (_status != 'Ready') ...[
            const SizedBox(height: 16),
            Text(_status),
          ],

          if (_jobId != null) ...[
            const SizedBox(height: 8),
            SelectableText('Job ID: $_jobId'),
          ],

          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: const TextStyle(
                color: Colors.red,
              ),
            ),
          ],

          if (_videoPath != null) ...[
            const SizedBox(height: 22),

            const Text(
              'MP4 video is ready',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),

            const SizedBox(height: 8),

            SelectableText(_videoPath!),

            const SizedBox(height: 12),

            FilledButton.icon(
              onPressed: _saveVideo,
              icon: const Icon(Icons.download),
              label: const Text(
                'SAVE MP4 TO DOWNLOADS',
              ),
            ),

            OutlinedButton.icon(
              onPressed: _openVideo,
              icon: const Icon(Icons.play_arrow),
              label: const Text('OPEN VIDEO'),
            ),

            if (_savedPath != null) ...[
              const SizedBox(height: 6),
              SelectableText('Saved: $_savedPath'),
            ],
          ],
        ],
      ),
    );
  }
}
