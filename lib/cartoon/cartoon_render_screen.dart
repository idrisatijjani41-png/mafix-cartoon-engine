
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'cartoon_api.dart';
import 'cartoon_models.dart';
import 'cartoon_renderer.dart';

class CartoonRenderScreen extends StatefulWidget {
  const CartoonRenderScreen({super.key});

  @override
  State<CartoonRenderScreen> createState() => _CartoonRenderScreenState();
}

class _CartoonRenderScreenState extends State<CartoonRenderScreen> {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const int _maxAudioBytes = 12 * 1024 * 1024;

  static const Map<String, String> _speakerLabels = {
    'husband': 'Husband',
    'wife': 'Wife',
    'char_husband': 'Character Husband',
    'speaker_1': 'Speaker 1',
  };

  final TextEditingController _promptController = TextEditingController();

  PlatformFile? _audioFile;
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

      if (!mounted || result == null || result.files.isEmpty) return;

      final file = result.files.single;
      final extension = (file.extension ?? '').toLowerCase();

      if (extension != 'aac' && extension != 'm4a') {
        _showError('A saka AAC audio (.aac ko .m4a) kawai.');
        return;
      }

      if (file.path == null || file.path!.trim().isEmpty) {
        _showError('Ba a iya karanta audio file ɗin ba.');
        return;
      }

      if (file.size <= 0 || file.size > _maxAudioBytes) {
        _showError('Audio dole ya kasance tsakanin 1 byte da 12 MB.');
        return;
      }

      setState(() {
        _audioFile = file;
        _error = null;
      });
    } catch (error) {
      _showError('An kasa zaɓar audio: $error');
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
    final key = await _storage.read(key: 'mafix_owner_key');

    if (key == null || key.trim().isEmpty) {
      throw Exception('Da farko saka MAFIX Owner Key a Settings.');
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
      _showError('Saka original AAC audio kafin ƙirƙirar cartoon.');
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Ana shirya audio...';
      _error = null;
      _videoPath = null;
      _savedPath = null;
      _jobId = null;
    });

    CartoonApi? api;
    String? stagedAudioPath;

    try {
      api = await _createApi();

      final selectedFile = File(selectedAudio.path!);

      if (!await selectedFile.exists()) {
        throw Exception('Audio file ɗin bai wanzu ba.');
      }

      final audioSize = await selectedFile.length();

      if (audioSize <= 0 || audioSize > _maxAudioBytes) {
        throw Exception('Audio dole ya kasance ƙasa da 12 MB.');
      }

      final tempDirectory = await getTemporaryDirectory();
      final extension = (selectedAudio.extension ?? 'aac').toLowerCase();

      final stagedAudio = File(
        '${tempDirectory.path}/mafix_original_${DateTime.now().microsecondsSinceEpoch}.$extension',
      );

      await selectedFile.copy(stagedAudio.path);
      stagedAudioPath = stagedAudio.path;

      _updateStatus('Ana aika prompt da audio zuwa Worker...', 0.05);

      final created = await api.createJob(
        audioFile: stagedAudio,
        prompt: prompt,
        targetSeconds: 60,
        style: 'flat 2D cartoon',
        audioMode: 'original',
      );

      final jobId = api.extractJobId(created);

      if (mounted) {
        setState(() => _jobId = jobId);
      }

      _updateStatus('Ana karɓar animation data...', 0.14);

      final animationResponse = await api.getAnimation(jobId);
      final animation = AnimationManifest.fromJson(animationResponse);

      _requireMatchingJobId(jobId, animation.jobId, 'animation');

      if (animation.characters.isEmpty) {
        throw Exception('Worker bai dawo da character animation data ba.');
      }

      _requireUniqueCharacterIds(
        animation.characters.map((item) => item.characterId),
        'animation',
      );

      _updateStatus('Ana karɓar transcript timeline...', 0.20);

      final timelineResponse = await api.getTimeline(jobId);

      _requireMatchingJobId(
        jobId,
        _responseJobId(timelineResponse),
        'timeline',
      );

      final segments = CartoonOutput.fromJson(timelineResponse).segments;

      if (segments.isEmpty) {
        throw Exception('Worker bai dawo da transcript segments ba.');
      }

      final speakerIds = segments
          .map((segment) => segment.speakerId)
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      if (segments.any((segment) => segment.id.isEmpty)) {
        throw Exception('Akwai transcript segment mara ID.');
      }

      if (segments.any((segment) => segment.speakerId.isEmpty)) {
        throw Exception('Akwai transcript segment mara speaker ID.');
      }

      if (speakerIds.isEmpty) {
        throw Exception('Ba a samu speaker IDs ba.');
      }

      if (speakerIds.length > _speakerLabels.length) {
        throw Exception(
          'An samu speakers ${speakerIds.length}. '
          'A halin yanzu ana iya zaɓar roles huɗu kawai.',
        );
      }

      final speakerTags = await _chooseSpeakerTags(speakerIds);

      if (speakerTags == null) {
        throw Exception('An soke zaɓin speaker tags.');
      }

      // Aika kowane transcript segment da ainihin segment ID ɗinsa.
      final assignments = <Map<String, String>>[];

      for (final segment in segments) {
        final role = speakerTags[segment.speakerId];

        if (role == null || role.isEmpty) {
          throw Exception(
            'Ba a zaɓi role ga speaker ${segment.speakerId} ba.',
          );
        }

        assignments.add({
          'segment_id': segment.id,
          'speaker': role,
        });
      }

      _updateStatus('Ana danganta speakers da transcript...', 0.25);

      final speakerResult = await api.assignSpeakers(
        jobId: jobId,
        assignments: assignments,
      );

      _requireMatchingJobId(
        jobId,
        _responseJobId(speakerResult),
        'speakers',
      );

      _updateStatus('Ana samar da character still images...', 0.34);

      final stillsResponse = await api.generateStills(
        jobId: jobId,
        have: const [],
      );

      _requireMatchingJobId(
        jobId,
        _responseJobId(stillsResponse),
        'stills',
      );

      final stills = StillsResult.fromJson(stillsResponse);

      if (stills.stills.isEmpty) {
        throw Exception(
          'Worker bai dawo da still images ba. ${stills.message}',
        );
      }

      _updateStatus('Ana karɓar render manifest...', 0.43);

      final manifestResponse = await api.getRenderManifest(jobId);
      final manifest = RenderManifest.fromJson(manifestResponse);

      _requireMatchingJobId(jobId, manifest.jobId, 'render-manifest');

      if (!manifest.ready) {
        throw Exception(
          'Render manifest bai nuna ready=true ba. '
          'Worker bai gama shirya aikin ba.',
        );
      }

      if (manifest.unassignedSegments.isNotEmpty) {
        throw Exception(
          'Har yanzu akwai transcript segments da ba a sanya musu speaker ba.',
        );
      }

      if (manifest.characters.isEmpty) {
        throw Exception('Ba a samu characters a render manifest ba.');
      }

      _requireUniqueCharacterIds(
        manifest.characters.map((item) => item.id),
        'render-manifest',
      );

      final renderCharacters = <Map<String, dynamic>>[];

      for (final character in manifest.characters) {
        if (character.id.isEmpty) {
          throw Exception('Render manifest ya ƙunshi character mara ID.');
        }

        final animationCharacter = _findAnimationCharacter(
          animation.characters,
          character.id,
        );

        final speakerId = character.speakerId.isNotEmpty
            ? character.speakerId
            : (animationCharacter?.speakerId ?? '');

        final speakerRole = character.speakerRole.isNotEmpty
            ? character.speakerRole
            : (animationCharacter?.speakerRole ?? '');

        final still = _findStill(stills.stills, character.id);

        final imagePath = await _resolveImagePath(
          api: api,
          character: character,
          still: still,
          directory: tempDirectory.path,
        );

        if (imagePath.isEmpty) {
          throw Exception(
            'Ba a iya sauke still image na character ${character.id} ba.',
          );
        }

        renderCharacters.add({
          'characterId': character.id,
          'speakerId': speakerId,
          if (speakerRole.isNotEmpty) 'speakerRole': speakerRole,
          'imagePath': imagePath,
          'mouthCurve': animationCharacter?.mouthCurve
                  .map((point) => point.toJson())
                  .toList() ??
              <Map<String, dynamic>>[],
        });
      }

      if (renderCharacters.isEmpty) {
        throw Exception('Ba a samu characters da za a iya render ba.');
      }

      _updateStatus('Ana ƙirƙirar MP4 a wayarka...', 0.50);

      CartoonRenderer.setProgressListener((value) {
        if (!mounted) return;

        setState(() {
          _progress = 0.50 + (value * 0.50);
        });
      });

      final output = await CartoonRenderer.render(
        arguments: {
          'audioPath': stagedAudio.path,
          'audioMode': 'original',
          'durationSeconds': animation.durationSeconds,
          'characters': renderCharacters,
        },
      );

      final outputFile = File(output);

      if (!await outputFile.exists() || await outputFile.length() <= 0) {
        throw Exception('Ba a sami MP4 mai inganci bayan render ba.');
      }

      if (!mounted) return;

      setState(() {
        _jobId = jobId;
        _videoPath = output;
        _progress = 1;
        _status = 'An kammala ƙirƙirar MP4.';
      });

      _showMessage('An ƙirƙiri MP4 a wayarka.');
    } catch (error) {
      _showError(error.toString());
    } finally {
      CartoonRenderer.setProgressListener(null);
      api?.close();

      if (stagedAudioPath != null) {
        try {
          await File(stagedAudioPath).delete();
        } catch (_) {
          // Temporary-file cleanup is best effort.
        }
      }

      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<Map<String, String>?> _chooseSpeakerTags(
    List<String> speakerIds,
  ) async {
    final selections = <String, String>{};

    for (var i = 0; i < speakerIds.length; i++) {
      final id = speakerIds[i].toLowerCase();

      if (_speakerLabels.containsKey(id)) {
        selections[speakerIds[i]] = id;
      } else {
        final available = _speakerLabels.keys.toList();
        selections[speakerIds[i]] = available[i];
      }
    }

    String? validationError;

    return showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Choose speaker roles'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Zaɓi role da ya dace da kowane speaker.',
                ),
                const SizedBox(height: 12),
                for (final speakerId in speakerIds)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: DropdownButtonFormField<String>(
                      value: selections[speakerId],
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Worker speaker: $speakerId',
                        border: const OutlineInputBorder(),
                      ),
                      items: _speakerLabels.entries.map((entry) {
                        return DropdownMenuItem<String>(
                          value: entry.key,
                          child: Text(entry.value),
                        );
                      }).toList(),
                      onChanged: (value) {
                        if (value == null) return;

                        setDialogState(() {
                          selections[speakerId] = value;
                          validationError = null;
                        });
                      },
                    ),
                  ),
                if (validationError != null)
                  Text(
                    validationError!,
                    style: const TextStyle(color: Colors.red),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (selections.values.toSet().length != selections.length) {
                  setDialogState(() {
                    validationError =
                        'Ka zaɓi role daban ga kowane speaker.';
                  });
                  return;
                }

                Navigator.of(dialogContext).pop(
                  Map<String, String>.from(selections),
                );
              },
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }

  Future<String> _resolveImagePath({
    required CartoonApi api,
    required CartoonCharacter character,
    required SavedStill? still,
    required String directory,
  }) async {
    final localCandidates = [
      character.imagePath,
      still?.localPath ?? '',
    ];

    for (final candidate in localCandidates) {
      if (candidate.isNotEmpty && await File(candidate).exists()) {
        return candidate;
      }
    }

    final urls = [
      character.imageUrl,
      still?.imageUrl ?? '',
    ];

    for (final url in urls) {
      if (url.isEmpty) continue;

      final downloaded = await _downloadImage(
        api: api,
        url: url,
        directory: directory,
        characterId: character.id,
      );

      if (downloaded.isNotEmpty) return downloaded;
    }

    return '';
  }

  Future<String> _downloadImage({
    required CartoonApi api,
    required String url,
    required String directory,
    required String characterId,
  }) async {
    final uri = Uri.tryParse(url);

    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      return '';
    }

    // Protected Worker images require the MAFIX authentication header.
    final bytes = await api.downloadImageBytes(url);

    if (bytes.isEmpty) return '';

    final safeId = characterId.replaceAll(
      RegExp(r'[^a-zA-Z0-9_-]'),
      '_',
    );

    final file = File('$directory/mafix_character_$safeId.png');

    await file.writeAsBytes(bytes, flush: true);

    return file.path;
  }

  AnimationCharacter? _findAnimationCharacter(
    List<AnimationCharacter> characters,
    String characterId,
  ) {
    for (final character in characters) {
      if (character.characterId == characterId) return character;
    }

    return null;
  }

  SavedStill? _findStill(
    List<SavedStill> stills,
    String characterId,
  ) {
    for (final still in stills) {
      if (still.characterId == characterId) return still;
    }

    return null;
  }

  String? _responseJobId(Map<String, dynamic> response) {
    final value = response['job_id'] ?? response['jobId'] ?? response['id'];
    return value?.toString();
  }

  void _requireMatchingJobId(
    String expected,
    String? actual,
    String endpoint,
  ) {
    if (actual != null && actual.isNotEmpty && actual != expected) {
      throw Exception(
        'job_id bai dace ba a $endpoint.',
      );
    }
  }

  void _requireUniqueCharacterIds(
    Iterable<String> ids,
    String endpoint,
  ) {
    final values = ids.toList();

    if (values.any((id) => id.isEmpty)) {
      throw Exception('$endpoint ya ƙunshi character mara ID.');
    }

    if (values.toSet().length != values.length) {
      throw Exception('$endpoint ya ƙunshi character ID da aka maimaita.');
    }
  }

  void _updateStatus(String status, double progress) {
    if (!mounted) return;

    setState(() {
      _status = status;
      _progress = progress.clamp(0.0, 1.0).toDouble();
    });
  }

  Future<void> _saveVideo() async {
    final path = _videoPath;

    if (path == null || _busy) return;

    try {
      final saved = await CartoonRenderer.saveToDownloads(
        videoPath: path,
      );

      if (!mounted) return;

      setState(() => _savedPath = saved);

      _showMessage('An ajiye video a Downloads.');
    } catch (error) {
      _showError('An kasa ajiye video: $error');
    }
  }

  Future<void> _openVideo() async {
    final path = _savedPath ?? _videoPath;

    if (path == null) return;

    try {
      await CartoonRenderer.openInPlayer(videoPath: path);
    } catch (error) {
      _showError('An kasa buɗe video: $error');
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
            'Rubuta prompt ka ƙara original AAC audio domin ƙirƙirar cartoon.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Lura: mouth movement yana bin curve da Worker ya bayar. '
            'Wannan ba cikakken phoneme-level lip-sync ba ne.',
            style: TextStyle(fontSize: 12),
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
              hintText: 'Describe the characters and cartoon scene...',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.audio_file, size: 32),
              title: Text(
                _audioFile?.name ?? 'Add AAC audio',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _audioFile == null
                    ? 'Original AAC audio ake buƙata.'
                    : '${(_audioFile!.size / (1024 * 1024)).toStringAsFixed(2)} MB',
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
          if (_audioFile != null)
            TextButton.icon(
              onPressed: _busy ? null : _pickAudio,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Change audio'),
            ),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _busy ? null : _generate,
              icon: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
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
            Text('${(_progress * 100).toStringAsFixed(0)}%'),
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
