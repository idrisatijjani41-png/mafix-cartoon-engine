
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
  State<CartoonRenderScreen> createState() =>
      _CartoonRenderScreenState();
}

class _CartoonRenderScreenState extends State<CartoonRenderScreen> {
  static const FlutterSecureStorage _storage =
      FlutterSecureStorage();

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
        _showError(
          'Ana karɓar MP3, AAC da M4A kawai.',
        );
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
      _showError('Audio format ɗin ba ya cikin waɗanda ake tallafawa.');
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
      api = await _createApi();

      if (!mounted) {
        api.close();
        return;
      }

      _api = api;

      final originalAudio = File(selectedAudio.path!);

      if (!await originalAudio.exists()) {
        throw Exception('Audio file ɗin bai wanzu ba.');
      }

      // STEP 1: Convert source audio to mono 16 kHz WAV.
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

      // STEP 2: Download/reuse the Sherpa-ONNX models.
      _updateStatus(
        'Ana tabbatar da Sherpa-ONNX models...',
        0.08,
      );

      final models = await _modelManager.ensureModels();

      // STEP 3: Run genuine local speaker diarization.
      _updateStatus(
        'Ana gano muryoyin mutane a cikin audio...',
        0.12,
      );

      diarizer = SpeakerDiarizationService(
        segmentationModelPath: models.segmentation,
        embeddingModelPath: models.embedding,
      );

      _diarizationService = diarizer;

      final detectedSpeakers =
          await diarizer.detectSpeakers(
        wavFilePath: wavPath,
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
        'An gano ${speakerIds.length} speaker. Ana aika original audio...',
        0.18,
      );

      // STEP 4: Send the ORIGINAL audio to the Worker.
      // WAV is only for local speaker analysis.
      final created = await api.createJob(
        audioFile: originalAudio,
        prompt: prompt,
        targetSeconds: 60,
        style: '2D cartoon',
        audioMode: 'original',
      );

      final jobId = api.extractJobId(created);

      if (mounted) {
        setState(() {
          _jobId = jobId;
        });
      }

      // STEP 5: Read the Worker transcript timeline.
      _updateStatus(
        'An karɓi aikin. Ana haɗa transcript da muryoyin da aka gano...',
        0.23,
      );

      final timeline = await api.getTimeline(jobId);
      final output = CartoonOutput.fromJson(timeline);

      if (output.segments.isEmpty) {
        throw Exception(
          'Worker bai dawo da transcript segments ba. '
          'Ba za a iya haɗa muryoyi da dialogue ba.',
        );
      }

      // Map each Worker transcript speaker to the dominant
      // local Sherpa speaker based on overlapping timestamps.
      final assignments = _buildTimelineAssignments(
        output.segments,
        detectedSpeakers,
      );

      if (assignments.isEmpty) {
        throw Exception(
          'Ba a iya haɗa transcript da muryoyin audio ba.',
        );
      }

      // STEP 6: Tell the Worker which speaker owns each
      // transcript speaker ID.
      _updateStatus(
        'Ana danganta muryoyi da dialogue...',
        0.28,
      );

      await api.assignSpeakers(
        jobId: jobId,
        assignments: assignments,
      );

      // STEP 7: Get animation and character information
      // after speaker assignment.
      _updateStatus(
        'Ana karɓar character animation data...',
        0.34,
      );

      final animation = await api.getAnimation(jobId);

      if (animation.characters.isEmpty) {
        throw Exception(
          'Worker bai dawo da character animation data ba.',
        );
      }

      // STEP 8: Generate character still images.
      _updateStatus(
        'Ana samar da hotunan characters...',
        0.40,
      );

      final stills = await api.generateStills(jobId);

      // STEP 9: Get final render manifest.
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

      // STEP 10: Prepare character images and local
      // speaker-based mouth curves.
      for (final character in manifest.characters) {
        String imagePath = character.imagePath;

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
          continue;
        }

        final matchingAnimation =
            animation.characters.where(
          (item) => item.characterId == character.id,
        ).toList();

        final animationCharacter =
            matchingAnimation.isEmpty
                ? null
                : matchingAnimation.first;

        final speakerId = _characterSpeakerId(
          character,
          animationCharacter,
        );

        // Create mouth movement from actual local
        // diarization timestamps.
        final localMouthCurve = speakerId.isEmpty
            ? <Map<String, dynamic>>[]
            : _buildMouthCurve(
                speakerId,
                detectedSpeakers,
                animation.durationSeconds,
              );

        // Use Worker curve only when no matching local
        // speaker ID was supplied for this character.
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

      // STEP 11: Render MP4 locally using ORIGINAL audio.
      _updateStatus(
        'Ana ƙirƙirar MP4 a wayarka...',
        0.50,
      );

      CartoonRenderer.setProgressListener((value) {
        if (!mounted) return;

        setState(() {
          _progress =
              (0.50 + (value * 0.50))
                  .clamp(0.50, 1.0)
                  .toDouble();
        });
      });

      final duration = animation.durationSeconds > 0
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

      if (!await File(video).exists()) {
        throw Exception(
          'Ba a sami MP4 file bayan render ba.',
        );
      }

      if (await File(video).length() == 0) {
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
    } catch (e) {
      _showError(e.toString());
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

  /// For each Worker speaker ID, find the Sherpa speaker
  /// with the greatest total overlapping dialogue duration.
  List<Map<String, dynamic>> _buildTimelineAssignments(
    List<CartoonSegment> transcript,
    List<Map<String, dynamic>> diarization,
  ) {
    final overlapTotals =
        <String, Map<String, double>>{};

    for (final segment in transcript) {
      if (segment.speakerId.isEmpty) continue;

      final totals = overlapTotals.putIfAbsent(
        segment.speakerId,
        () => <String, double>{},
      );

      for (final detected in diarization) {
        final localSpeaker =
            detected['speaker_id']?.toString() ?? '';

        final start = _number(detected['start']);
        final end = _number(detected['end']);

        if (localSpeaker.isEmpty || end <= start) {
          continue;
        }

        final overlapStart =
            segment.start > start ? segment.start : start;

        final overlapEnd =
            segment.end < end ? segment.end : end;

        final overlap = overlapEnd - overlapStart;

        if (overlap > 0) {
          totals[localSpeaker] =
              (totals[localSpeaker] ?? 0) + overlap;
        }
      }
    }

    final assignments =
        <Map<String, dynamic>>[];

    for (final entry in overlapTotals.entries) {
      if (entry.value.isEmpty) continue;

      final sorted = entry.value.entries.toList()
        ..sort(
          (a, b) => b.value.compareTo(a.value),
        );

      assignments.add({
        'speaker_id': entry.key,
        'speaker': sorted.first.key,
      });
    }

    return assignments;
  }

  /// Gets the speaker ID associated with a character.
  String _characterSpeakerId(
    CartoonCharacter character,
    AnimationCharacter? animation,
  ) {
    if (character.speakerId.isNotEmpty) {
      return character.speakerId;
    }

    if (animation != null &&
        animation.speakerId.isNotEmpty) {
      return animation.speakerId;
    }

    if (character.speakerRole.startsWith('speaker_')) {
      return character.speakerRole;
    }

    if (animation != null &&
        animation.speakerRole.startsWith('speaker_')) {
      return animation.speakerRole;
    }

    return '';
  }

  /// Builds mouth-open and mouth-closed events from
  /// Sherpa's actual speaker timestamps.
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
      final id = segment['speaker_id']?.toString() ?? '';

      if (id != speakerId) continue;

      final start = _number(segment['start']);
      final end = _number(segment['end']);

      if (end <= start || start < 0) continue;

      final safeEnd = duration > 0 && end > duration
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
      final timeCompare =
          _number(a['t']).compareTo(_number(b['t']));

      if (timeCompare != 0) return timeCompare;

      // At the same timestamp, open must come after closed.
      final aState = a['state']?.toString() ?? '';
      final bState = b['state']?.toString() ?? '';

      if (aState == bState) return 0;
      if (aState == 'closed') return -1;
      return 1;
    });

    return events;
  }

  double _number(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  void _updateStatus(
    String status,
    double progress,
  ) {
    if (!mounted) return;

    setState(() {
      _status = status;
      _progress =
          progress.clamp(0.0, 1.0).toDouble();
    });
  }

  String _findStillPath(
    Map<String, dynamic> response,
    String characterId,
  ) {
    final items = _findCharacterItems(response);

    for (final item in items) {
      final id = (item['character_id'] ??
              item['characterId'] ??
              item['id'])
          ?.toString();

      if (id != characterId) continue;

      final path = (item['local_path'] ??
              item['image_path'] ??
              item['path'])
          ?.toString();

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
    final items = _findCharacterItems(response);

    for (final item in items) {
      final id = (item['character_id'] ??
              item['characterId'] ??
              item['id'])
          ?.toString();

      if (id != characterId) continue;

      final url = (item['image_url'] ??
              item['url'] ??
              item['image'])
          ?.toString();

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

        final hasId = map.containsKey('character_id') ||
            map.containsKey('characterId') ||
            map.containsKey('id');

        final hasImage = map.containsKey('image_url') ||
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
        (uri.scheme != 'https' &&
            uri.scheme != 'http')) {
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
      final saved =
          await CartoonRenderer.saveToDownloads(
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
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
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
            'Rubuta prompt ka ƙara original audio domin ƙirƙirar cartoon.',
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
                _audioFile?.name ?? 'Add MP3 / AAC / M4A audio',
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
                _busy ? 'PROCESSING...' : 'GENERATE CARTOON',
              ),
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 22),
            LinearProgressIndicator(value: _progress),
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
              style: const TextStyle(color: Colors.red),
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
            const SizedBox(height: 12),
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: _openVideo,
                icon: const Icon(Icons.play_arrow),
                label: const Text('PLAY VIDEO'),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _savedPath == null ? _saveVideo : null,
              icon: const Icon(Icons.download),
              label: Text(
                _savedPath == null
                    ? 'SAVE TO DOWNLOADS'
                    : 'SAVED TO DOWNLOADS',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
