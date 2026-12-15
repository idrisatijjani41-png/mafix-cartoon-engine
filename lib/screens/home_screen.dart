import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../cartoon/audio_format_policy.dart';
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
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  final TextEditingController _promptController = TextEditingController();

  PlatformFile? _audioFile;
  Uint8List? _audioBytes;
  final List<PlatformFile> _characterImages = <PlatformFile>[];

  bool _audioEnabled = false;
  bool _busy = false;
  bool _backendOnline = false;
  bool _checkingBackend = false;

  int _seconds = 60;

  String _stage = 'Ready';
  String? _error;
  String? _jobId;
  String? _backendStatus;
  String? _statusError;
  String? _videoPath;
  String? _savedPath;

  DateTime? _startedAt;
  Duration _elapsed = Duration.zero;

  Timer? _clock;

  String? get _inputError => AudioFormatPolicy.validateRequest(
        audioEnabled: _audioEnabled,
        prompt: _promptController.text,
        audioFileName: _audioFile?.name,
        audioBytes: _audioBytes?.length,
      );

  bool get _canGenerate => !_busy && _inputError == null;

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
      final key = await _storage.read(key: 'mafix_owner_key');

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
        type: FileType.custom,
        allowedExtensions: const ['mp3', 'm4a', 'aac'],
        allowMultiple: false,
        withData: true,
        withReadStream: true,
      );

      if (!mounted || result == null || result.files.isEmpty) {
        return;
      }

      final selected = result.files.single;

      if (!AudioFormatPolicy.isSupported(selected.name)) {
        _showMessage('A saka MP3, M4A ko AAC audio kawai.');
        return;
      }

      if (selected.size > AudioFormatPolicy.maxAudioBytes) {
        _showMessage('Audio ya wuce 12 MB.');
        return;
      }

      final bytes = await _readAudioBytes(selected);

      final validationError = AudioFormatPolicy.validateRequest(
        audioEnabled: true,
        prompt: _promptController.text,
        audioFileName: selected.name,
        audioBytes: bytes.length,
      );

      if (validationError != null) {
        _showMessage(validationError);
        return;
      }

      if (!mounted) return;

      setState(() {
        _audioFile = selected;
        _audioBytes = bytes;
        _error = null;
      });
    } catch (e) {
      _showMessage(
        'An kasa karanta audio file ɗin. Sake zaɓar file: $e',
      );
    }
  }

  Future<void> _pickCharacterImages() async {
    if (_busy) return;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
        withData: true,
      );

      if (!mounted || result == null || result.files.isEmpty) return;

      final existingNames = _characterImages.map((file) => file.name).toSet();
      final incoming = result.files
          .where((file) => !existingNames.contains(file.name))
          .toList();

      if (_characterImages.length + incoming.length > 8) {
        _showMessage('Za ka iya zaɓar hotuna har guda 8 kawai.');
        return;
      }

      for (final file in incoming) {
        if (file.size > 8 * 1024 * 1024) {
          _showMessage('Hoton ${file.name} ya wuce 8 MB.');
          return;
        }
        if (file.bytes == null && (file.path == null || file.path!.isEmpty)) {
          _showMessage('Ba a iya karanta ${file.name}. Sake zaɓarsa.');
          return;
        }
      }

      setState(() {
        _characterImages.addAll(incoming);
        _error = null;
      });
    } catch (e) {
      _showMessage('An kasa zaɓar hotunan: $e');
    }
  }

  void _removeCharacterImage(int index) {
    if (_busy) return;
    setState(() => _characterImages.removeAt(index));
  }

   Future<Uint8List> _readAudioBytes(PlatformFile selected) async {
    final bytes = selected.bytes;
    if (bytes != null && bytes.isNotEmpty) return bytes;

    final stream = selected.readStream;

    if (stream != null) {
      final builder = BytesBuilder(copy: false);

      await for (final chunk in stream) {
        builder.add(chunk);
      }

      final streamedBytes = builder.takeBytes();

      if (streamedBytes.isNotEmpty) {
        return streamedBytes;
      }
    }

    final path = selected.path;

    if (path == null || path.trim().isEmpty) {
      throw const FormatException(
        'Android bai bayar da bytes ko hanyar file ba.',
      );
    }

    final uri = Uri.tryParse(path);

    if (uri?.scheme == 'content') {
      throw const FormatException(
        'Ba a iya karanta audio daga Android content URI.',
      );
    }

    final localPath = uri?.scheme == 'file'
        ? uri!.toFilePath()
        : path;

    return File(localPath).readAsBytes();
   }
    final bytes = selected.bytes;
    if (bytes != null) return bytes;

    final path = selected.path;
    if (path == null || path.trim().isEmpty) {
      throw const FormatException(
        'Android bai bayar da bytes ko hanyar file ba.',
      );
    }

    final uri = Uri.tryParse(path);
    if (uri?.scheme == 'content') {
      throw const FormatException(
        'Ba a iya karanta content URI. Sake zaɓar file ɗin.',
      );
    }

    final localPath = uri?.scheme == 'file' ? uri!.toFilePath() : path;

    return File(localPath).readAsBytes();
  }

  void _setAudio(bool value) {
    if (_busy) return;

    setState(() {
      _audioEnabled = value;
      _error = null;
    });
  }

  Future<File> _stageAudioForGeneration() async {
    final selected = _audioFile;
    final bytes = _audioBytes;

    if (selected == null || bytes == null || bytes.isEmpty) {
      throw Exception(
        'Zaɓi audio file mai inganci kafin ka ci gaba.',
      );
    }

    final directory = await getTemporaryDirectory();

    final safeName = selected.name.replaceAll(
      RegExp(r'[^a-zA-Z0-9._-]'),
      '_',
    );

    final stagedFile = File(
      '${directory.path}/mafix_upload_'
      '${DateTime.now().microsecondsSinceEpoch}_$safeName',
    );

    await stagedFile.writeAsBytes(bytes, flush: true);

    if (await stagedFile.length() != bytes.length) {
      await stagedFile.delete();
      throw Exception(
        'Ba a iya shirya cikakken audio file ɗin ba.',
      );
    }

    return stagedFile;
  }

  Future<List<File>> _stageCharacterImagesForGeneration() async {
    if (_characterImages.isEmpty) return <File>[];

    final directory = await getTemporaryDirectory();
    final staged = <File>[];

    try {
      for (final selected in _characterImages) {
        Uint8List? bytes = selected.bytes;

        if (bytes == null || bytes.isEmpty) {
          final path = selected.path;
          if (path == null || path.trim().isEmpty) {
            throw FormatException(
              'Ba a iya karanta hoton ${selected.name}.',
            );
          }

          final uri = Uri.tryParse(path);
          if (uri?.scheme == 'content') {
            throw FormatException(
              'Ba a iya karanta content URI na ${selected.name}. '
              'Sake zaɓar hoton.',
            );
          }

          final localPath =
              uri?.scheme == 'file' ? uri!.toFilePath() : path;
          bytes = await File(localPath).readAsBytes();
        }

        if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) {
          throw FormatException(
            'Hoton ${selected.name} ba shi da inganci ko ya wuce 8 MB.',
          );
        }

        final safeName = selected.name.replaceAll(
          RegExp(r'[^a-zA-Z0-9._-]'),
          '_',
        );
        final stagedFile = File(
          '${directory.path}/mafix_character_'
          '${DateTime.now().microsecondsSinceEpoch}_${staged.length}_$safeName',
        );

        await stagedFile.writeAsBytes(bytes, flush: true);
        staged.add(stagedFile);
      }

      return staged;
    } catch (_) {
      for (final file in staged) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<Map<String, String>?> _chooseSpeakerRoles(
    Map<String, String> suggestions,
  ) async {
    const roleLabels = {
      'husband': 'Miji / Teacher',
      'wife': 'Mata / Smart Boy',
      'char_husband': 'Character 3',
    };
    final selected = Map<String, String>.from(suggestions);
    String? validationError;

    return showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Assign detected voices'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Choose one character for each detected speaking voice. '
                  'Characters without an assigned voice remain silent.',
                ),
                const SizedBox(height: 12),
                for (final speakerId in suggestions.keys)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: DropdownButtonFormField<String>(
                      value: selected[speakerId],
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Detected voice: $speakerId',
                        border: const OutlineInputBorder(),
                      ),
                      items: roleLabels.entries
                          .map(
                            (entry) => DropdownMenuItem<String>(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                          )
                          .toList(),
                      onChanged: (role) {
                        if (role == null) return;
                        setDialogState(() {
                          selected[speakerId] = role;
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
                if (selected.values.toSet().length != selected.length) {
                  setDialogState(() {
                    validationError =
                        'Assign a different character to each voice.';
                  });
                  return;
                }
                Navigator.of(dialogContext).pop(
                  Map<String, String>.from(selected),
                );
              },
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _generate() async {
    if (_busy) return;

    final prompt = _promptController.text.trim();
    final validationError = _inputError;

    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }

    setState(() {
      _busy = true;
      _stage = 'Waiting';
      _error = null;
      _jobId = null;
      _backendStatus = null;
      _statusError = null;
      _videoPath = null;
      _savedPath = null;
      _elapsed = Duration.zero;
      _startedAt = DateTime.now();
    });

    File? stagedAudio;
    final stagedCharacterImages = <File>[];

    try {
      final key = await _storage.read(key: 'mafix_owner_key');

      if (key == null || key.trim().isEmpty) {
        throw Exception(
          'Da farko saka MAFIX Owner Key a Settings.',
        );
      }

      final service = CartoonPipelineService(ownerKey: key.trim());

      if (_audioEnabled) {
        stagedAudio = await _stageAudioForGeneration();
      }
      stagedCharacterImages.addAll(
        await _stageCharacterImagesForGeneration(),
      );

      final output = await service.generate(
        prompt: _audioEnabled
            ? [
                if (prompt.isNotEmpty) prompt,
                'Create a 2D cartoon using the uploaded original audio. '
                    'Preserve original voices and dialogue. Match character '
                    'lip movements to the assigned speakers. Do not generate '
                    'replacement speech.',
              ].join('\n\n')
            : prompt,
        targetSeconds: _seconds,
        originalAudio: stagedAudio,
        originalAudioFileName: _audioEnabled ? _audioFile!.name : null,
        originalAudioMimeType: _audioEnabled
            ? AudioFormatPolicy.mimeTypeFor(_audioFile!.name)
            : null,
        characterImages: stagedCharacterImages,
        onSpeakerAssignments: _audioEnabled ? _chooseSpeakerRoles : null,
        onJobCreated: (id) {
          if (!mounted) return;

          setState(() {
            _jobId = id;
            _stage = 'Request accepted';
          });
        },
        onJobStatus: (job) {
          if (!mounted) return;

          setState(() {
            _backendStatus = job['status']?.toString();
            _statusError = null;

            final status = _backendStatus?.toLowerCase();

            if (status == 'failed' ||
                status == 'cancelled' ||
                status == 'canceled') {
              _stage = 'Failed';
              _error = job['error']?.toString() ??
                  job['message']?.toString() ??
                  _backendStatus;
            }
          });
        },
        onStatusError: (error) {
          if (!mounted) return;

          setState(() => _statusError = error);
        },
        onProgress: (stage, _) {
          if (!mounted) return;

          setState(() {
            if (_jobId == null) {
              _stage = 'Waiting';
            } else if (stage.toLowerCase().contains('render')) {
              _stage = 'Rendering';
            } else if (_stage != 'Failed') {
              _stage = 'Processing';
            }
          });
        },
      );

      if (!mounted) return;

      setState(() {
        _videoPath = output;
        _stage = 'Completed';
        _error = null;

        if (_audioEnabled) {
          _audioFile = null;
          _audioBytes = null;
        }
      });

      _promptController.clear();

      _showMessage('An ƙirƙiri MP4 cikin wayarka.');
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _error = e.toString();
        _stage = 'Failed';
      });
    } finally {
      if (stagedAudio != null) {
        try {
          if (await stagedAudio.exists()) {
            await stagedAudio.delete();
          }
        } catch (cleanupError) {
          if (mounted) {
            _showMessage(
              'Could not remove temporary audio file: $cleanupError',
            );
          }
        }
      }

      for (final image in stagedCharacterImages) {
        try {
          if (await image.exists()) {
            await image.delete();
          }
        } catch (_) {
          // Temporary image cleanup is best effort.
        }
      }

      if (mounted) {
        setState(() {
          if (_startedAt != null) {
            _elapsed = DateTime.now().difference(_startedAt!);
          }

          _busy = false;
        });
      }
    }
  }

  Future<void> _openVideo() async {
    final path = _savedPath ?? _videoPath;

    if (path == null) return;

    try {
      await CartoonRenderer.openInPlayer(videoPath: path);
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
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');

    return '$minutes:$seconds';
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';

    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }

    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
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

  Widget _characterImagesCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.people_alt_outlined),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Cartoon character photos',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Zaɓi hotunan characters daban-daban a jere. Za a danganta '
              'hoto na farko da character na farko da aka gano, na biyu da '
              'na biyu, da sauransu. Hoton rukuni ba ya rabuwa zuwa mutane '
              'daban-daban ta atomatik. Har hotuna 8, ƙasa da 8 MB kowanne.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            if (_characterImages.isNotEmpty)
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < _characterImages.length; i++)
                    SizedBox(
                      width: 104,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AspectRatio(
                            aspectRatio: 1,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: _characterImages[i].bytes != null
                                      ? Image.memory(
                                          _characterImages[i].bytes!,
                                          fit: BoxFit.cover,
                                        )
                                      : Container(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .surfaceContainerHighest,
                                          child: const Icon(
                                            Icons.image,
                                            size: 36,
                                          ),
                                        ),
                                ),
                                Positioned(
                                  top: 2,
                                  right: 2,
                                  child: IconButton.filledTonal(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Remove photo',
                                    onPressed: _busy
                                        ? null
                                        : () => _removeCharacterImage(i),
                                    icon: const Icon(Icons.close, size: 16),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _characterImages[i].name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _pickCharacterImages,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(
                  _characterImages.isEmpty
                      ? 'UPLOAD CHARACTER PHOTO(S)'
                      : 'ADD / REPLACE PHOTOS',
                ),
              ),
            ),
            if (_characterImages.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => setState(_characterImages.clear),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Clear all'),
                ),
              ),
          ],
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
                style: TextStyle(fontWeight: FontWeight.bold),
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
                Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.audio_file, size: 30),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                selected.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                _formatSize(
                                  _audioBytes?.length ?? selected.size,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove audio',
                          onPressed: _busy
                              ? null
                              : () {
                                  setState(() {
                                    _audioFile = null;
                                    _audioBytes = null;
                                    _error = null;
                                  });
                                },
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _pickAudio,
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('REPLACE AUDIO'),
                      ),
                    ),
                  ],
                ),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'MP3, M4A, AAC · maximum 12 MB',
                  style: TextStyle(fontSize: 12),
                ),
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
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (_backendStatus != null &&
                _backendStatus!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Backend status: $_backendStatus'),
            ],
            if (_statusError != null) ...[
              const SizedBox(height: 8),
              Text(
                'Job status unavailable: $_statusError',
                style: const TextStyle(color: Colors.red),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(color: Colors.red),
              ),
            ],
            if (_startedAt != null) ...[
              const SizedBox(height: 8),
              Text('Processing time: ${_formatDuration(_elapsed)}'),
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
            'Audio OFF: create from a prompt. Audio ON: combine your audio '
            'with an optional prompt, or use the audio alone.',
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
            onChanged: (_) {
              setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: 'Cartoon prompt (optional when Audio is ON)',
              hintText: _audioEnabled
                  ? 'Add instructions for the cartoon, characters, scenes '
                      'or actions. Leave empty to follow the audio alone...'
                  : 'Describe the characters, dialogue, actions and setting...',
              border: const OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          if (_inputError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _inputError!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 10),
          _characterImagesCard(),
          const SizedBox(height: 12),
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
              onPressed: _canGenerate ? _generate : null,
              icon: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.movie_creation),
              label: Text(
                _busy ? 'GENERATING...' : 'GENERATE CARTOON',
              ),
            ),
          ),
          if (_error != null && _jobId == null) ...[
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
