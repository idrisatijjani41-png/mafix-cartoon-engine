
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/mafix_job.dart';
import '../services/api_service.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ApiService api = ApiService();
  final TextEditingController prompt = TextEditingController();

  PlatformFile? audioFile;
  VideoPlayerController? player;

  int seconds = 60;

  MafixJob? job;
  List<MafixJob> history = [];

  Map<String, dynamic>? manifest;

  Timer? pollingTimer;
  Timer? clockTimer;

  DateTime? startedAt;
  Duration elapsed = Duration.zero;

  bool busy = false;
  bool loadingHistory = false;
  bool loadingManifest = false;
  bool checkingBackend = false;
  bool polling = false;

  bool backendOnline = false;

  String? error;

  @override
  void initState() {
    super.initState();

    checkBackend();
    loadHistory();

    clockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) {
        if (!mounted || startedAt == null || job == null) return;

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

    prompt.dispose();
    player?.dispose();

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

  Future<void> loadHistory() async {
    if (loadingHistory) return;

    setState(() {
      loadingHistory = true;
    });

    try {
      final result = await api.getJobs();

      if (!mounted) return;

      setState(() {
        history = result;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          loadingHistory = false;
        });
      }
    }
  }

  Future<void> pickAudio() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: false,
        withData: true,
      );

      if (result == null || result.files.isEmpty) return;

      final selected = result.files.single;

      const maxSize = 30 * 1024 * 1024;

      if (selected.size > maxSize) {
        _message('Audio ya yi girma. Matsakaicin girma 30 MB ne.');
        return;
      }

      final extension = selected.extension?.toLowerCase() ?? '';

      const allowed = [
        'mp3',
        'wav',
        'm4a',
        'aac',
        'ogg',
        'flac',
        'opus',
      ];

      if (!allowed.contains(extension)) {
        _message('Wannan audio format ba ya cikin waɗanda ake tallafawa.');
        return;
      }

      setState(() {
        audioFile = selected;
        error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        error = 'Ba a iya zaɓar audio ba: $e';
      });
    }
  }

  void removeAudio() {
    setState(() {
      audioFile = null;
    });
  }

  Future<void> send() async {
    final text = prompt.text.trim();

    if (text.length < 8) {
      setState(() {
        error = 'Ka rubuta prompt mai aƙalla haruffa 8.';
      });
      return;
    }

    if (busy) return;

    setState(() {
      busy = true;
      error = null;
      manifest = null;
    });

    try {
      final MafixJob created;

      if (audioFile != null) {
        created = await api.createJobWithAudio(
          prompt: text,
          seconds: seconds,
          audioFile: audioFile!,
        );
      } else {
        created = await api.createJob(text, seconds);
      }

      if (!mounted) return;

      setState(() {
        job = created;
        startedAt = DateTime.now();
        elapsed = Duration.zero;
      });

      prompt.clear();

      _startPolling();
      await loadHistory();

      _message('An aika aikin zuwa MAFIX AI.');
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

  void _startPolling() {
    pollingTimer?.cancel();

    pollingTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => refreshCurrentJob(),
    );
  }

  Future<void> refreshCurrentJob() async {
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

        await loadHistory();

        if (updated.status == 'completed' ||
            updated.status == 'completed_partial') {
          await loadManifest();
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

  Future<void> openJob(MafixJob selected) async {
    setState(() {
      job = selected;
      manifest = null;
      error = null;
      startedAt = null;
      elapsed = Duration.zero;
    });

    if (selected.isActive) {
      startedAt = DateTime.now();
      _startPolling();
    } else {
      pollingTimer?.cancel();

      if (selected.status == 'completed' ||
          selected.status == 'completed_partial') {
        await loadManifest();
      }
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

      await loadHistory();

      _message('An soke aikin.');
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

  Future<void> retryJob(MafixJob selected) async {
    if (busy) return;

    setState(() {
      busy = true;
      error = null;
      manifest = null;
    });

    try {
      final updated = await api.retryJob(selected.id);

      if (!mounted) return;

      setState(() {
        job = updated;
        startedAt = DateTime.now();
        elapsed = Duration.zero;
      });

      _startPolling();
      await loadHistory();

      _message('An sake fara aikin.');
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

  Future<void> loadManifest() async {
    final current = job;

    if (current == null || loadingManifest) return;

    setState(() {
      loadingManifest = true;
      error = null;
    });

    VideoPlayerController? newPlayer;

    try {
      final result = await api.getManifest(current.id);

      final clips = result['clips'] as List? ?? [];

      if (clips.isNotEmpty && clips.first is Map) {
        final first = clips.first as Map;
        final url = first['url']?.toString();

        if (url != null && url.startsWith('https://')) {
          newPlayer = VideoPlayerController.networkUrl(
            Uri.parse(url),
          );

          await newPlayer.initialize();
        }
      }

      await player?.dispose();

      if (!mounted) {
        await newPlayer?.dispose();
        return;
      }

      setState(() {
        manifest = result;
        player = newPlayer;
      });
    } catch (e) {
      await newPlayer?.dispose();

      if (mounted) {
        setState(() {
          error = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          loadingManifest = false;
        });
      }
    }
  }

  Future<void> showSubtitles() async {
    final current = job;

    if (current == null) return;

    try {
      final subtitles = await api.getSubtitles(
        current.id,
        format: 'srt',
      );

      if (!mounted) return;

      await showDialog<void>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('Subtitles'),
            content: SizedBox(
              width: double.maxFinite,
              height: 350,
              child: SingleChildScrollView(
                child: SelectableText(subtitles),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          );
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
        });
      }
    }
  }

  String formatDuration(Duration duration) {
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');

    return '$minutes:$seconds';
  }

  void _message(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Color statusColor(String status) {
    switch (status) {
      case 'completed':
        return Colors.green;
      case 'completed_partial':
        return Colors.orange;
      case 'failed':
        return Colors.red;
      case 'cancelled':
        return Colors.grey;
      case 'paused':
        return Colors.deepOrange;
      case 'running':
        return Colors.blue;
      default:
        return Colors.blueGrey;
    }
  }

  Widget backendCard() {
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

  Widget audioCard() {
    final selected = audioFile;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.audiotrack, color: Colors.deepPurple),
                SizedBox(width: 8),
                Text(
                  'Your audio',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (selected == null) ...[
              const Text(
                'Zaɓi audio ɗin da kake son cartoon ya bi.',
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: busy ? null : pickAudio,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('SELECT AUDIO'),
                ),
              ),
            ] else ...[
              Row(
                children: [
                  const Icon(Icons.audio_file, size: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          selected.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${(selected.size / (1024 * 1024)).toStringAsFixed(2)} MB',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove audio',
                    onPressed: busy ? null : removeAudio,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : pickAudio,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('CHANGE AUDIO'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget currentJobCard() {
    final current = job;

    if (current == null) return const SizedBox.shrink();

    final progress = (current.progress / 100).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'YOUR VIDEO JOB',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.deepPurple,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              current.title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Status: '),
                Text(
                  current.status.toUpperCase(),
                  style: TextStyle(
                    color: statusColor(current.status),
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text('Stage: ${current.stage}'),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 8),
            Text(
              '${current.progress.toStringAsFixed(1)}%  '
              '• Clips ${current.clipDone}/${current.clipTotal}',
            ),
            if (current.isActive) ...[
              const SizedBox(height: 8),
              Text('Processing time: ${formatDuration(elapsed)}'),
            ],
            if (current.pauseReason != null)
              Text(
                current.pauseReason!,
                style: const TextStyle(color: Colors.orange),
              ),
            if (current.error != null)
              Text(
                current.error!,
                style: const TextStyle(color: Colors.red),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                if (current.isActive)
                  OutlinedButton.icon(
                    onPressed: busy ? null : cancelJob,
                    icon: const Icon(Icons.cancel),
                    label: const Text('Cancel'),
                  ),
                if (!current.isActive &&
                    (current.status == 'failed' ||
                        current.status == 'paused'))
                  FilledButton.icon(
                    onPressed: busy ? null : () => retryJob(current),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                if (current.status == 'completed' ||
                    current.status == 'completed_partial')
                  OutlinedButton.icon(
                    onPressed: loadingManifest ? null : loadManifest,
                    icon: const Icon(Icons.video_library),
                    label: Text(
                      loadingManifest ? 'Loading...' : 'Preview video',
                    ),
                  ),
                if (current.status == 'completed' ||
                    current.status == 'completed_partial')
                  OutlinedButton.icon(
                    onPressed: showSubtitles,
                    icon: const Icon(Icons.subtitles),
                    label: const Text('Subtitles'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget videoReview() {
    if (manifest == null) return const SizedBox.shrink();

    final clips = manifest!['clips'] as List? ?? [];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'VIDEO PREVIEW',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            if (player != null && player!.value.isInitialized)
              AspectRatio(
                aspectRatio: player!.value.aspectRatio,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    VideoPlayer(player!),
                    IconButton.filled(
                      onPressed: () {
                        setState(() {
                          if (player!.value.isPlaying) {
                            player!.pause();
                          } else {
                            player!.play();
                          }
                        });
                      },
                      icon: Icon(
                        player!.value.isPlaying
                            ? Icons.pause
                            : Icons.play_arrow,
                      ),
                    ),
                  ],
                ),
              )
            else
              const Text('Babu clip da za a nuna a yanzu.'),
            const SizedBox(height: 10),
            Text('Generated clips: ${clips.length}'),
            const SizedBox(height: 8),
            const Text(
              'Wannan preview yana nuna clip na farko ne. '
              'Haɗa clips zuwa MP4 guda ɗaya da sauke cikakken '
              'bidiyo za a kammala a matakin backend.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget historySection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'PREVIOUS PROJECTS',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                IconButton(
                  onPressed: loadingHistory ? null : loadHistory,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (loadingHistory) const LinearProgressIndicator(),
            if (!loadingHistory && history.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('No video projects yet.'),
              ),
            ...history.map(
              (item) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.movie,
                  color: statusColor(item.status),
                ),
                title: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${item.status} • ${item.progress.toStringAsFixed(0)}%',
                ),
                trailing: const Icon(Icons.arrow_forward_ios),
                onTap: () => openJob(item),
              ),
            ),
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
            tooltip: 'Refresh',
            onPressed: () {
              checkBackend();
              loadHistory();
              refreshCurrentJob();
            },
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const SettingsScreen(),
                ),
              ).then((_) {
                checkBackend();
                loadHistory();
              });
            },
            icon: const Icon(Icons.settings),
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
            'Add your story prompt and audio. '
            'MAFIX will use them to create your cartoon.',
          ),
          const SizedBox(height: 14),
          backendCard(),
          const SizedBox(height: 16),
          TextField(
            controller: prompt,
            minLines: 4,
            maxLines: 7,
            maxLength: 4000,
            decoration: const InputDecoration(
              labelText: 'Describe your cartoon',
              hintText:
                  'Describe the characters, story, actions and setting...',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 10),
          audioCard(),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: seconds,
            decoration: const InputDecoration(
              labelText: 'Target video length',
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
          const SizedBox(height: 14),
          SizedBox(
            height: 54,
            child: FilledButton.icon(
              onPressed: busy ? null : send,
              icon: busy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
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
          currentJobCard(),
          videoReview(),
          historySection(),
          const SizedBox(height: 30),
        ],
      ),
    );
  }
}
