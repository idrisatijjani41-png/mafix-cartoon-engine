
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../cartoon/cartoon_api.dart';
import '../cartoon/cartoon_pipeline_service.dart';
import '../cartoon/cartoon_renderer.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const FlutterSecureStorage _storage =
      FlutterSecureStorage();

  final TextEditingController _promptController =
      TextEditingController();

  PlatformFile? _audioFile;

  bool _audioEnabled = false;
  bool _busy = false;
  bool _backendOnline = false;
  bool _checkingBackend = false;

  int _seconds = 60;

  double _progress = 0;

  String _stage = 'Ready';
  String? _error;
  String? _jobId;
  String? _videoPath;
  String? _savedPath;

  DateTime? _startedAt;
  Duration _elapsed = Duration.zero;

  Timer? _clock;

  @override
  void initState() {
    super.initState();

    _checkBackend();

    _clock = Timer.periodic(
      const Duration(seconds: 1),
      (_) {
        if (!mounted || !_busy || _startedAt == null) {
          return;
        }

        setState(() {
          _elapsed = DateTime.now().difference(_startedAt!);
        });
      },
    );
  }

  @override
  void dispose() {
    _clock?.cancel();
    _promptController.dispose();
    super.dispose();
  }

  Future<void> _checkBackend() async {
    if (_checkingBackend) return;

    setState(() => _checkingBackend = true);

    CartoonApi? api;

    try {
      final key = await _storage.read(
        key: 'mafix_owner_key',
      );

      if (key == null || key.trim().isEmpty) {
        throw Exception('Owner Key bai nan a Settings.');
      }

      api = CartoonApi(ownerKey: key.trim());

      await api.getStatus();

      if (!mounted) return;

      setState(() => _backendOnline = true);
    } catch (_) {
      if (!mounted) return;

      setState(() => _backendOnline = false);
    } finally {
      await api?.close();

      if (mounted) {
        setState(() => _checkingBackend = false);
      }
    }
  }

  Future<void> _pickAudio() async {
    if (_busy || !_audioEnabled) return;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: false,
        withData: false,
      );

      if (!mounted || result == null || result.files.isEmpty) {
        return;
      }

      final selected = result.files.single;
      final extension = (selected.extension ?? '').toLowerCase();

      if (extension != 'aac' && extension != 'm4a') {
        _showMessage('A saka AAC ko M4A audio kawai.');
        return;
      }

      if (selected.path == null || selected.path!.isEmpty) {
        _showMessage('Ba a iya karanta audio file ɗin ba.');
        return;
      }

      if (selected.size <= 0 ||
          selected.size > 12 * 1024 * 1024) {
        _showMessage('Audio dole ya kasance ƙasa da 12 MB.');
        return;
      }

      setState(() {
        _audioFile = selected;
        _error = null;
      });
    } catch (e) {
      setState(() {
        _error = 'An kasa zaɓar audio: $e';
      });
    }
  }

  void _setAudio(bool value) {
    if (_busy) return;

    setState(() {
      _audioEnabled = value;

      if (!value) {
        _audioFile = null;
      }

      _error = null;
    });
  }

  Future<void> _generate() async {
    if (_busy) return;

    final prompt = _promptController.text.trim();

    if (prompt.length < 8) {
      setState(() {
        _error = 'Rubuta prompt mai aƙalla haruffa 8.';
      });
      return;
    }

    if (prompt.length > 4000) {
      setState(() {
        _error = 'Prompt ya wuce haruffa 4000.';
      });
      return;
    }

    if (_audioEnabled && _audioFile == null) {
      setState(() {
        _error = 'Audio yana ON. Ka zaɓi audio file.';
      });
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _stage = 'Ana fara aikin...';
      _error = null;
      _jobId = null;
      _videoPath = null;
      _savedPath = null;
      _elapsed = Duration.zero;
      _startedAt = DateTime.now();
    });

    try {
      final key = await _storage.read(
        key: 'mafix_owner_key',
      );

      if (key == null || key.trim().isEmpty) {
        throw Exception(
          'Da farko saka MAFIX Owner Key a Settings.',
        );
      }

      final service = CartoonPipelineService(
        ownerKey: key.trim(),
      );

      final output = await service.generate(
        prompt: prompt,
        targetSeconds: _seconds,
        originalAudio: _audioEnabled
            ? File(_audioFile!.path!)
            : null,
        onJobCreated: (id) {
          if (!mounted) return;
          setState(() => _jobId = id);
        },
        onProgress: (stage, progress) {
          if (!mounted) return;

          setState(() {
            _stage = stage;
            _progress = progress;
          });
        },
      );

      if (!mounted) return;

      setState(() {
        _videoPath = output;
        _progress = 1;
        _stage = 'An kammala ƙirƙirar MP4.';
        _audioFile = null;
      });

      _promptController.clear();

      _showMessage('An ƙirƙiri MP4 cikin wayarka.');
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = e.toString();
        _stage = 'Aikin bai kammala ba.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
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
      _showMessage('An kasa buɗe MP4: $e');
    }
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

      _showMessage('An ajiye MP4 a Downloads.');
    } catch (e) {
      _showMessage('An kasa ajiye MP4: $e');
    }
  }

  String _formatDuration(Duration duration) {
    final minutes =
        duration.inMinutes.toString().padLeft(2, '0');

    final seconds =
        (duration.inSeconds % 60).toString().padLeft(2, '0');

    return '$minutes:$seconds';
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Widget _backendCard() {
    return Card(
      child: ListTile(
        leading: Icon(
          _backendOnline ? Icons.cloud_done : Icons.cloud_off,
          color: _backendOnline ? Colors.green : Colors.red,
        ),
        title: const Text('MAFIX Cartoon Engine'),
        subtitle: Text(
          _checkingBackend
              ? 'Checking connection...'
              : _backendOnline
                  ? 'Backend connected'
                  : 'Backend unavailable',
        ),
        trailing: IconButton(
          onPressed: _checkingBackend ? null : _checkBackend,
          icon: const Icon(Icons.refresh),
        ),
      ),
    );
  }

  Widget _audioCard() {
    final selected = _audioFile;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.audiotrack),
              title: const Text(
                'Audio',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Text(
                _audioEnabled
                    ? 'ON — amfani da audio ɗinka.'
                    : 'OFF — AI zai samar da murya daga prompt.',
              ),
              value: _audioEnabled,
              onChanged: _busy ? null : _setAudio,
            ),
            if (_audioEnabled) ...[
              const Divider(),
              if (selected == null)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _pickAudio,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('UPLOAD AUDIO'),
                  ),
                )
              else
                Row(
                  children: [
                    const Icon(Icons.audio_file, size: 30),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        selected.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      onPressed: _busy
                          ? null
                          : () {
                              setState(() => _audioFile = null);
                            },
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _progressCard() {
    if (!_busy && _jobId == null && _videoPath == null) {
      return const SizedBox.shrink();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'CARTOON PRODUCTION',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.deepPurple,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _stage,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: _progress.clamp(0.0, 1.0),
            ),
            const SizedBox(height: 8),
            Text(
              '${(_progress * 100).toStringAsFixed(1)}%',
            ),
            if (_busy) ...[
              const SizedBox(height: 8),
              Text(
                'Processing time: ${_formatDuration(_elapsed)}',
              ),
            ],
            if (_jobId != null) ...[
              const SizedBox(height: 8),
              SelectableText('Job ID: $_jobId'),
            ],
            if (_videoPath != null) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _openVideo,
                  icon: const Icon(Icons.play_circle_fill),
                  label: const Text('PREVIEW MP4'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _saveVideo,
                  icon: const Icon(Icons.download),
                  label: Text(
                    _savedPath == null
                        ? 'DOWNLOAD MP4'
                        : 'SAVED TO DOWNLOADS',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MAFIX AI'),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: _busy
                ? null
                : () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SettingsScreen(),
                      ),
                    ).then((_) => _checkBackend());
                  },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Create 2D Cartoon',
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Write your prompt. Audio is optional.',
          ),
          const SizedBox(height: 14),
          _backendCard(),
          const SizedBox(height: 16),
          TextField(
            controller: _promptController,
            minLines: 4,
            maxLines: 7,
            maxLength: 4000,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Cartoon prompt',
              hintText:
                  'Describe the characters, dialogue, actions and setting...',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 10),
          _audioCard(),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: _seconds,
            decoration: const InputDecoration(
              labelText: 'Video duration',
              border: OutlineInputBorder(),
            ),
            items: [30, 60, 90, 120]
                .map(
                  (value) => DropdownMenuItem<int>(
                    value: value,
                    child: Text('$value seconds'),
                  ),
                )
                .toList(),
            onChanged: _busy
                ? null
                : (value) {
                    setState(() => _seconds = value ?? 60);
                  },
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 54,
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
                _busy ? 'GENERATING...' : 'GENERATE CARTOON',
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.red),
              ),
            ),
          ],
          const SizedBox(height: 18),
          _progressCard(),
        ],
      ),
    );
  }
}
