import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'cartoon_api.dart';
import 'cartoon_renderer.dart';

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

      if (!mounted || result == null || result.files.isEmpty) {
        return;
      }

      final file = result.files.single;
      final extension = file.extension?.toLowerCase() ?? '';

      if (extension != 'aac') {
        _showError(
          'A yanzu renderer yana karɓar AAC audio kawai. '
          'M4A ba a tabbatar yana aiki ba.',
        );
        return;
      }

      if (file.path == null) {
        _showError('Ba a iya karanta audio file ɗin ba.');
        return;
      }

      if (file.size > 30 * 1024 * 1024) {
        _showError('Audio ya wuce 30 MB.');
        return;
      }

      setState(() {
        _audioFile = file;
        _error = null;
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
    final key = await _storage.read(key: 'mafix_owner_key');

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

    if (selectedAudio == null) {
      _showError(
        'AI voice bai samu aiwatarwa a backend ba tukuna. '
        'Saka AAC audio domin kada a ƙirƙiri MP4 mara sauti.',
      );
      return;
    }

    if (selectedAudio.path == null) {
      _showError('Ba a iya karanta hanyar audio file ɗin ba.');
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Ana haɗawa da backend...';
      _error = null;
      _videoPath = null;
      _savedPath = null;
      _jobId = null;
    });

    CartoonApi? api;

    try {
      api = await _createApi();

      if (!mounted) {
        api.close();
        return;
      }

      _api = api;

      final audio = File(selectedAudio.path!);

      if (!await audio.exists()) {
        throw Exception('Audio file ɗin bai wanzu ba.');
      }

      _updateStatus(
        'Ana aika prompt da original audio...',
        0.05,
      );

      final created = await api.createJob(
        audioFile: audio,
        prompt: prompt,
        targetSeconds: 60,
        style: '2D cartoon',
        audioMode: 'original',
      );

      final jobId = api.extractJobId(created);

      _updateStatus(
        'An karɓi aikin. Ana samar da characters...',
        0.10,
      );

      final animation = await api.getAnimation(jobId);

      if (animation.characters.isEmpty) {
        throw Exception(
          'Worker bai dawo da character animation data ba.',
        );
      }

      _updateStatus(
        'Ana samar da hotunan characters...',
        0.25,
      );

      final stills = await api.generateStills(jobId);

      _updateStatus(
        'Ana karɓar render manifest...',
        0.45,
      );

      final manifest = await api.getRenderManifest(jobId);

      if (manifest.characters.isEmpty) {
        throw Exception(
          'Ba a samu characters a render manifest ba.',
        );
      }

      final directory = await getTemporaryDirectory();
      final renderCharacters = <Map<String, dynamic>>[];

      for (final character in manifest.characters) {
        String imagePath = character.imagePath;

        if (imagePath.isEmpty && character.imageUrl.isNotEmpty) {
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

        final matchingAnimation = animation.characters
            .where(
              (item) => item.characterId == character.id,
            )
            .toList();

        final mouthCurve = matchingAnimation.isEmpty
            ? <Map<String, dynamic>>[]
            : matchingAnimation.first.mouthCurve
                .map((point) => point.toJson())
                .toList();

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

      _updateStatus(
        'Ana ƙirƙirar MP4 a wayarka...',
        0.50,
      );

      CartoonRenderer.setProgressListener((value) {
        if (!mounted) return;

        setState(() {
          _progress = 0.50 + (value * 0.50);
        });
      });

      final duration = animation.durationSeconds > 0
          ? animation.durationSeconds
          : 60.0;

      final output = await CartoonRenderer.render(
        arguments: {
          'audioPath': audio.path,
          'audioMode': 'original',
          'durationSeconds': duration,
          'characters': renderCharacters,
        },
      );

      if (!await File(output).exists()) {
        throw Exception('Ba a sami MP4 file bayan render ba.');
      }

      if (!mounted) return;

      setState(() {
        _jobId = jobId;
        _videoPath = output;
        _progress = 1;
        _status = 'An kammala ƙirƙirar MP4.';
      });

      _showMessage('An ƙirƙiri MP4 a wayarka.');
    } catch (e) {
      _showError(e.toString());
    } finally {
      CartoonRenderer.setProgressListener(null);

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

  void _updateStatus(String status, double progress) {
    if (!mounted) return;

    setState(() {
      _status = status;
      _progress = progress.clamp(0.0, 1.0);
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

      if (path != null && path.isNotEmpty) return path;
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

      if (url != null && url.startsWith('http')) return url;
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
      await CartoonRenderer.openInPlayer(videoPath: path);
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
              hintText: 'Describe the characters and cartoon scene...',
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
                _audioFile?.name ?? 'Add AAC audio',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _audioFile == null
                    ? 'Original audio ake buƙata a yanzu.'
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
