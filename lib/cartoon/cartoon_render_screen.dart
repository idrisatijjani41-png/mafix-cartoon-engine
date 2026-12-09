import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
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
  static const int _maxAudioBytes = 30 * 1024 * 1024;
  static const List<String> _speakerTags = [
    'speaker_1',
    'speaker_2',
    'speaker_3',
    'speaker_4',
  ];
  static const List<String> _speakerLabels = [
    'Husband',
    'Wife',
    'Speaker 3',
    'Speaker 4',
  ];

  final TextEditingController _promptController = TextEditingController();

  PlatformFile? _audioFile;
  CartoonApi? _api;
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
      // .m4a is accepted as a container; the native renderer still verifies
      // that its audio track is AAC (audio/mp4a-latm).
      if (extension != 'aac' && extension != 'm4a') {
        _showError('A saka AAC audio (.aac ko .m4a) kawai.');
        return;
      }
      if (file.path == null || file.path!.trim().isEmpty) {
        _showError('Ba a iya karanta audio file ɗin ba.');
        return;
      }
      if (file.size <= 0 || file.size > _maxAudioBytes) {
        _showError('Audio dole ya kasance tsakanin 1 byte da 30 MB.');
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
      _status = 'Ana shirya original audio...';
      _error = null;
      _videoPath = null;
      _savedPath = null;
      _jobId = null;
    });

    CartoonApi? api;
    String? stagedAudioPath;
    try {
      api = await _createApi();
      if (!mounted) {
        api.close();
        return;
      }
      _api = api;

      final selectedFile = File(selectedAudio.path!);
      if (!await selectedFile.exists() || await selectedFile.length() <= 0) {
        throw Exception('Audio file ɗin bai wanzu ba ko babu komai.');
      }

      // Copy the picked document into app-owned cache. This gives Android's
      // MediaExtractor a stable filesystem path and keeps the original bytes.
      final tempDirectory = await getTemporaryDirectory();
      final extension = (selectedAudio.extension ?? 'aac').toLowerCase();
      final stagedAudio = File(
        '${tempDirectory.path}/mafix_original_${DateTime.now().microsecondsSinceEpoch}.$extension',
      );
      await selectedFile.copy(stagedAudio.path);
      stagedAudioPath = stagedAudio.path;

      _updateStatus('Ana aika prompt da original audio zuwa Worker...', 0.04);
      final created = await api.createJob(
        audioFile: stagedAudio,
        prompt: prompt,
        targetSeconds: 60,
        style: '2D cartoon',
        audioMode: 'original',
      );
      final jobId = api.extractJobId(created);

      _updateStatus('Ana karɓar animation da speaker IDs...', 0.14);
      final animation = await api.getAnimation(jobId);
      _requireMatchingJobId(jobId, animation.jobId, 'animation');
      if (animation.characters.isEmpty) {
        throw Exception('Worker bai dawo da character animation data ba.');
      }
      _requireUniqueCharacterIds(
        animation.characters.map((item) => item.characterId),
        'animation',
      );

      final timelineResponse = await api.getTimeline(jobId);
      _requireMatchingJobId(
        jobId,
        _responseJobId(timelineResponse),
        'timeline',
      );
      final segments = CartoonOutput.fromJson(timelineResponse).segments;
      if (segments.isEmpty) {
        throw Exception('Worker bai dawo da transcript segments a /timeline ba.');
      }
      final speakerIds = segments
          .map((segment) => segment.speakerId)
          .where((speakerId) => speakerId.isNotEmpty)
          .toSet()
          .toList();
      if (speakerIds.length > _speakerTags.length) {
        throw Exception(
          'An samu speakers ${speakerIds.length}; a halin yanzu ana iya tag ɗin speakers huɗu kawai.',
        );
      }
      if (speakerIds.length != segments.length &&
          segments.any((segment) => segment.speakerId.isEmpty)) {
        throw Exception('Akwai transcript segment ba tare da speaker ID ba.');
      }

      final speakerTags = await _chooseSpeakerTags(speakerIds);
      if (speakerTags == null) {
        throw Exception('An soke zaɓin speaker tags.');
      }

      // Keep the Worker timeline's exact segment IDs. The existing API helper
      // expands these speaker-to-tag choices into {segment_id, speaker}; the
      // Worker recognizes canonical speaker_1..speaker_4 values.
      final assignments = speakerTags.entries
          .map((entry) => <String, dynamic>{
                'speaker_id': entry.key,
                'character_id': entry.value,
              })
          .toList();
      _updateStatus('Ana sanya speaker tags ga transcript...', 0.20);
      final speakerResult = await api.assignSpeakers(
        jobId: jobId,
        assignments: assignments,
      );
      _requireMatchingJobId(jobId, _responseJobId(speakerResult), 'speakers');

      _updateStatus('Ana samar da still images...', 0.27);
      final stillsResponse = await api.generateStills(jobId);
      _requireMatchingJobId(
        jobId,
        _responseJobId(stillsResponse),
        'stills',
      );

      _updateStatus('Ana karɓar render manifest...', 0.42);
      final manifest = await api.getRenderManifest(jobId);
      _requireMatchingJobId(jobId, manifest.jobId, 'render-manifest');
      if (!manifest.ready) {
        throw Exception(
          'Render manifest bai nuna ready=true ba. Worker bai gama shirya aikin ba.',
        );
      }
      if (manifest.characters.isEmpty) {
        throw Exception('Ba a samu characters a render manifest ba.');
      }
      _requireUniqueCharacterIds(
        manifest.characters.map((item) => item.id),
        'render-manifest',
      );

      final stills = StillsResult.fromJson(stillsResponse);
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
        if (character.speakerId.isNotEmpty &&
            animationCharacter != null &&
            animationCharacter.speakerId.isNotEmpty &&
            character.speakerId != animationCharacter.speakerId) {
          throw Exception(
            'speaker_id bai dace ba ga character ${character.id} tsakanin /animation da /render-manifest.',
          );
        }

        final speakerRole = character.speakerRole.isNotEmpty
            ? character.speakerRole
            : (animationCharacter?.speakerRole ?? '');
        if (character.speakerRole.isNotEmpty &&
            animationCharacter != null &&
            animationCharacter.speakerRole.isNotEmpty &&
            character.speakerRole != animationCharacter.speakerRole) {
          throw Exception(
            'speaker_role bai dace ba ga character ${character.id} tsakanin /animation da /render-manifest.',
          );
        }

        final still = _findStill(stills.stills, character.id);
        final imagePath = await _resolveImagePath(
          character: character,
          still: still,
          directory: tempDirectory.path,
        );
        if (imagePath.isEmpty) {
          throw Exception(
            'Ba a samu still image mai inganci ga character ${character.id} ba.',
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

      // Use the original local audio for the MP4; no generated speech replaces it.
      _updateStatus('Ana ƙirƙirar MP4 da original audio a Android...', 0.50);
      CartoonRenderer.setProgressListener((value) {
        if (!mounted) return;
        setState(() {
          _progress = 0.50 + (value * 0.50);
        });
      });
      final output = await CartoonRenderer.render(arguments: {
        'audioPath': stagedAudio.path,
        'audioMode': 'original',
        'durationSeconds': animation.durationSeconds,
        'characters': renderCharacters,
      });
      if (!await File(output).exists() || await File(output).length() <= 0) {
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
      if (identical(_api, api)) _api = null;
      if (stagedAudioPath != null) {
        try {
          await File(stagedAudioPath).delete();
        } catch (_) {
          // Cache cleanup is best effort; never hide the render result/error.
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
    for (var index = 0; index < speakerIds.length; index++) {
      final speakerId = speakerIds[index];
      final normalized = speakerId.toLowerCase();
      final existingIndex = _speakerTags.indexOf(normalized);
      selections[speakerId] = _speakerTags[
        existingIndex >= 0 ? existingIndex : index
      ];
    }

    String? validationError;
    return showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Tag transcript speakers'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Choose a role for each Worker speaker. Each role can be used once.',
                ),
                const SizedBox(height: 12),
                for (final speakerId in speakerIds)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: DropdownButtonFormField<String>(
                      value: selections[speakerId],
                      decoration: InputDecoration(
                        labelText: 'Worker speaker: $speakerId',
                        border: const OutlineInputBorder(),
                      ),
                      items: List.generate(
                        _speakerTags.length,
                        (index) => DropdownMenuItem(
                          value: _speakerTags[index],
                          child: Text(_speakerLabels[index]),
                        ),
                      ),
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
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      validationError!,
                      style: const TextStyle(color: Colors.red),
                    ),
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
                    validationError = 'Select a different role for each speaker.';
                  });
                  return;
                }
                Navigator.of(dialogContext).pop(Map<String, String>.from(selections));
              },
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }

  String? _responseJobId(Map<String, dynamic> response) {
    final value = response['job_id'] ?? response['jobId'];
    return value?.toString();
  }

  void _requireMatchingJobId(String expected, String? actual, String endpoint) {
    if (actual != null && actual.isNotEmpty && actual != expected) {
      throw Exception(
        'job_id bai dace ba a /$endpoint: ana sa ran $expected amma aka samu $actual.',
      );
    }
  }

  void _requireUniqueCharacterIds(Iterable<String> ids, String endpoint) {
    final values = ids.toList();
    if (values.any((id) => id.isEmpty)) {
      throw Exception('/$endpoint ya ƙunshi character mara ID.');
    }
    if (values.toSet().length != values.length) {
      throw Exception('/$endpoint ya ƙunshi character_id da aka maimaita.');
    }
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

  SavedStill? _findStill(List<SavedStill> stills, String characterId) {
    for (final still in stills) {
      if (still.characterId == characterId) return still;
    }
    return null;
  }

  Future<String> _resolveImagePath({
    required CartoonCharacter character,
    required SavedStill? still,
    required String directory,
  }) async {
    final localCandidates = <String>[
      character.imagePath,
      still?.localPath ?? '',
    ];
    for (final candidate in localCandidates) {
      if (candidate.isNotEmpty && await File(candidate).exists()) {
        return candidate;
      }
    }

    final urls = <String>[
      character.imageUrl,
      still?.imageUrl ?? '',
    ];
    for (final url in urls) {
      if (url.isEmpty) continue;
      final downloaded = await _downloadImage(url, directory, character.id);
      if (downloaded.isNotEmpty) return downloaded;
    }
    return '';
  }

  Future<String> _downloadImage(
    String url,
    String directory,
    String characterId,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return '';
    }

    final response = await http.get(uri).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) return '';

    final safeId = characterId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    // Worker still responses are PNG image data; keep the local extension true
    // to the returned bytes rather than naming a PNG file as JPEG.
    final file = File('$directory/mafix_character_$safeId.png');
    await file.writeAsBytes(response.bodyBytes, flush: true);
    return file.path;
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
      final saved = await CartoonRenderer.saveToDownloads(videoPath: path);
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
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('MAFIX Cartoon Creator')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Create 2D Cartoon Video',
            style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'Rubuta prompt ka ƙara original AAC audio domin ƙirƙirar cartoon.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Lura: mouth movement yana bin curve da Worker ya bayar kawai. '
            'Wannan ba cikakken speaker diarization ko phoneme lip-sync ba ne.',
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
                    ? 'Original AAC audio ake buƙata a yanzu.'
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
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.movie_creation),
              label: Text(_busy ? 'PROCESSING...' : 'GENERATE CARTOON'),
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
            Text(_error!, style: const TextStyle(color: Colors.red)),
          ],
          if (_videoPath != null) ...[
            const SizedBox(height: 22),
            const Text(
              'MP4 video is ready',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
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
                _savedPath == null ? 'SAVE TO DOWNLOADS' : 'SAVED TO DOWNLOADS',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
