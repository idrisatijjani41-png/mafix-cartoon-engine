import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../models/mafix_job.dart';
import '../services/api_service.dart';
import 'settings_screen.dart';
import 'video_preview_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ApiService api = ApiService();
  final TextEditingController promptController =
      TextEditingController();

  PlatformFile? audioFile;
  MafixJob? job;

  Timer? pollingTimer;
  Timer? clockTimer;

  DateTime? startedAt;
  Duration elapsed = Duration.zero;

  int seconds = 60;

  bool busy = false;
  bool backendOnline = false;
  bool checkingBackend = false;
  bool polling = false;

  // Audio is OFF by default.
  bool audioEnabled = false;

  String? error;

  @override
  void initState() {
    super.initState();
    checkBackend();

    clockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) {
        if (!mounted || startedAt == null || job == null) {
          return;
        }

        if (job!.isActive) {
          setState(() {
            elapsed = DateTime.now().difference(startedAt!);
          });
        }
      },
    );
  }

  @override
  void dispose() {
    pollingTimer?.cancel();
    clockTimer?.cancel();
    promptController.dispose();
    super.dispose();
  }

  Future<void> checkBackend() async {
    if (checkingBackend) return;

    setState(() {
      checkingBackend = true;
    });

    try {
      await api.status();

      if (!mounted) return;

      setState(() {
        backendOnline = true;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        backendOnline = false;
      });
    } finally {
      if (mounted) {
        setState(() {
          checkingBackend = false;
        });
      }
    }
  }

  Future<void> pickAudio() async {
    if (busy || !audioEnabled) return;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: false,
        withData: true,
      );

      if (!mounted || result == null || result.files.isEmpty) {
        return;
      }

      final selected = result.files.single;

      if (selected.size <= 0 ||
          selected.size > 30 * 1024 * 1024) {
        showMessage('Audio dole ya kasance ƙasa da 30 MB.');
        return;
      }

      const allowed = [
        'mp3',
        'wav',
        'm4a',
        'aac',
        'ogg',
        'flac',
        'opus',
      ];

      final extension =
          selected.extension?.toLowerCase() ?? '';

      if (!allowed.contains(extension)) {
        showMessage('Ba a tallafa wa wannan audio format.');
        return;
      }

      if (selected.bytes == null && selected.path == null) {
        showMessage('Ba a iya karanta audio file ɗin ba.');
        return;
      }

      setState(() {
        audioFile = selected;
        error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        error = 'An kasa zaɓar audio: $e';
      });
    }
  }

  void removeAudio() {
    if (busy) return;

    setState(() {
      audioFile = null;
      error = null;
    });
  }

  void setAudioEnabled(bool value) {
    if (busy) return;

    setState(() {
      audioEnabled = value;

      // When audio is switched OFF, remove the selected file.
      if (!value) {
        audioFile = null;
      }

      error = null;
    });
  }

  Future<void> generate() async {
    if (busy) return;

    final text = promptController.text.trim();

    if (text.length < 8) {
      setState(() {
        error = 'Rubuta prompt mai aƙalla haruffa 8.';
      });
      return;
    }

    if (text.length > 4000) {
      setState(() {
        error = 'Prompt ya wuce haruffa 4000.';
      });
      return;
    }

    if (audioEnabled && audioFile == null) {
      setState(() {
        error =
            'Audio yana ON. Ka zaɓi audio ko ka kashe Audio.';
      });
      return;
    }

    setState(() {
      busy = true;
      error = null;
      job = null;
      elapsed = Duration.zero;
    });

    try {
      final MafixJob created;

      if (audioEnabled && audioFile != null) {
        // Audio ON: send prompt and audio together.
        created = await api.createJobWithAudio(
          prompt: text,
          seconds: seconds,
          audioFile: audioFile!,
        );
      } else {
        // Audio OFF: send prompt only.
        created = await api.createJob(text, seconds);
      }

      if (!mounted) return;

      setState(() {
        job = created;
        startedAt = DateTime.now();
        audioFile = null;
      });

      promptController.clear();
      startPolling();

      showMessage('An karɓi aikin daga backend.');
    } catch (e) {
      if (!mounted) return;

      setState(() {
        error = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  void startPolling() {
    pollingTimer?.cancel();

    pollingTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => refreshJob(),
    );
  }

  Future<void> refreshJob() async {
    final current = job;

    if (current == null || polling || !current.isActive) {
      if (current != null && !current.isActive) {
        pollingTimer?.cancel();
      }
      return;
    }

    polling = true;

    try {
      final updated = await api.getJob(current.id);

      if (!mounted) return;

      setState(() {
        job = updated;
      });

      if (!updated.isActive) {
        pollingTimer?.cancel();

        if (updated.status == 'completed' ||
            updated.status == 'completed_partial') {
          showMessage('Backend ya kammala aikin.');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
        });
      }
    } finally {
      polling = false;
    }
  }

  Future<void> cancelJob() async {
    final current = job;

    if (current == null || busy) return;

    setState(() {
      busy = true;
      error = null;
    });

    try {
      await api.cancel(current.id);

      final updated = await api.getJob(current.id);

      if (!mounted) return;

      setState(() {
        job = updated;
      });

      pollingTimer?.cancel();
      showMessage('An soke aikin.');
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<void> openVideoPreview() async {
    final current = job;
    if (current == null) return;

    final url = current.downloadUrl ?? current.videoUrl;

    if (url == null || url.isEmpty) {
      showMessage('Ba a samu MP4 URL ba tukuna.');
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoPreviewScreen(videoUrl: url),
      ),
    );
  }

  String formatDuration(Duration duration) {
    final minutes =
        duration.inMinutes.toString().padLeft(2, '0');

    final secs =
        (duration.inSeconds % 60).toString().padLeft(2, '0');

    return '$minutes:$secs';
  }

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Color get statusColor {
    switch (job?.status) {
      case 'completed':
        return Colors.green;
      case 'completed_partial':
        return Colors.orange;
      case 'failed':
        return Colors.red;
      case 'cancelled':
        return Colors.grey;
      case 'running':
        return Colors.blue;
      default:
        return Colors.deepPurple;
    }
  }

  Widget buildBackendStatus() {
    return Card(
      child: ListTile(
        leading: Icon(
          backendOnline ? Icons.cloud_done : Icons.cloud_off,
          color: backendOnline ? Colors.green : Colors.red,
        ),
        title: const Text('MAFIX Cartoon Engine'),
        subtitle: Text(
          checkingBackend
              ? 'Checking connection...'
              : backendOnline
                  ? 'Backend connected'
                  : 'Backend unavailable',
        ),
        trailing: IconButton(
          onPressed: checkingBackend ? null : checkBackend,
          icon: const Icon(Icons.refresh),
        ),
      ),
    );
  }

  Widget buildAudioPicker() {
    final selected = audioFile;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(
                Icons.audiotrack,
                color: Colors.deepPurple,
              ),
              title: const Text(
                'Audio',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
              subtitle: Text(
                audioEnabled
                    ? 'ON — za a haɗa audio da prompt.'
                    : 'OFF — prompt kaɗai zai yi aiki.',
              ),
              value: audioEnabled,
              onChanged: busy ? null : setAudioEnabled,
            ),
            if (audioEnabled) ...[
              const Divider(),
              if (selected == null)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : pickAudio,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('UPLOAD AUDIO'),
                  ),
                )
              else
                Row(
                  children: [
                    const Icon(Icons.audio_file, size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Text(
                            selected.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${(selected.size / (1024 * 1024)).toStringAsFixed(2)} MB',
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: busy ? null : removeAudio,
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

  Widget buildJobStatus() {
    final current = job;

    if (current == null) return const SizedBox.shrink();

    final progress =
        (current.progress / 100).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'CARTOON PRODUCTION',
              style: TextStyle(
                color: Colors.deepPurple,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    current.title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Text(
                  current.status.toUpperCase(),
                  style: TextStyle(
                    color: statusColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 8),
            Text(
              '${current.progress.toStringAsFixed(1)}%',
            ),
            if (current.isActive) ...[
              const SizedBox(height: 12),
              Text(
                'Processing time: ${formatDuration(elapsed)}',
              ),
            ],
            if (current.stage.isNotEmpty)
              Text('Stage: ${current.stage}'),
            if (current.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  current.error!,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            if (current.isActive) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: busy ? null : cancelJob,
                icon: const Icon(Icons.cancel),
                label: const Text('CANCEL'),
              ),
            ],
            if (current.hasFinalVideo) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: openVideoPreview,
                  icon: const Icon(Icons.play_circle_fill),
                  label: const Text('PREVIEW & DOWNLOAD MP4'),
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
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const SettingsScreen(),
                ),
              ).then((_) => checkBackend());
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
            'Write your cartoon prompt. Audio is optional.',
          ),
          const SizedBox(height: 14),
          buildBackendStatus(),
          const SizedBox(height: 16),
          TextField(
            controller: promptController,
            minLines: 4,
            maxLines: 7,
            maxLength: 4000,
            decoration: const InputDecoration(
              labelText: 'Cartoon prompt',
              hintText:
                  'Describe characters, dialogue, actions and setting...',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 10),
          buildAudioPicker(),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: seconds,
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
            onChanged: busy
                ? null
                : (value) {
                    setState(() {
                      seconds = value ?? 60;
                    });
                  },
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              onPressed: busy ? null : generate,
              icon: busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.movie_creation),
              label: Text(
                busy ? 'SENDING...' : 'GENERATE CARTOON',
              ),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                error!,
                style: const TextStyle(color: Colors.red),
              ),
            ),
          ],
          const SizedBox(height: 20),
          buildJobStatus(),
        ],
      ),
    );
  }
}
