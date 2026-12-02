import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/mafix_job.dart';
import '../services/api_service.dart';
import 'settings_screen.dart';
import '../widgets/character_reference_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ApiService api = ApiService();

  final TextEditingController prompt = TextEditingController();
  final TextEditingController publishCaption =
      TextEditingController(text: 'New cartoon from MAFIX AI!');

  int seconds = 90;

  MafixJob? job;
  List<MafixJob> history = [];

  Map<String, dynamic>? manifest;
  Map<String, dynamic>? backendStatus;

  VideoPlayerController? player;

  Timer? pollingTimer;
  Timer? clockTimer;

  DateTime? startedAt;
  Duration elapsed = Duration.zero;

  bool busy = false;
  bool loadingHistory = false;
  bool loadingManifest = false;
  bool checkingBackend = false;
  bool polling = false;

  String? error;

  @override
  void initState() {
    super.initState();

    checkBackend();
    loadHistory();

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

    prompt.dispose();
    publishCaption.dispose();

    player?.dispose();

    super.dispose();
  }

  // BACKEND CONNECTION

  Future<void> checkBackend() async {
    if (checkingBackend) return;

    setState(() {
      checkingBackend = true;
    });

    try {
      final result = await api.status();

      if (!mounted) return;

      setState(() {
        backendStatus = result;
        error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        backendStatus = null;
        error = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          checkingBackend = false;
        });
      }
    }
  }

  // JOB HISTORY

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

  // CREATE JOB

  Future<void> send() async {
    final text = prompt.text.trim();

    if (text.length < 8) {
      setState(() {
        error = 'Prompt ya zama aƙalla haruffa 8.';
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
      final created = await api.createJob(text, seconds);

      if (!mounted) return;

      setState(() {
        job = created;
        startedAt = DateTime.now();
        elapsed = Duration.zero;
      });

      prompt.clear();

      _startPolling();

      await loadHistory();

      _message('An aika aikin zuwa MAFIX Cartoon Engine.');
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

  // JOB POLLING

  void _startPolling() {
    pollingTimer?.cancel();

    pollingTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) async {
        await refreshCurrentJob();
      },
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

  // OPEN A JOB FROM HISTORY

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

  // CANCEL JOB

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

  // RETRY JOB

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

  // MEDIA MANIFEST

  Future<void> loadManifest() async {
    final current = job;

    if (current == null || loadingManifest) return;

    setState(() {
      loadingManifest = true;
      error = null;
    });

    try {
      final result = await api.getManifest(current.id);

      final clips = result['clips'] as List? ?? [];

      VideoPlayerController? newPlayer;

      if (clips.isNotEmpty) {
        final first = clips.first;

        if (first is Map) {
          final url = first['url']?.toString();

          if (url != null && url.isNotEmpty) {
            newPlayer = VideoPlayerController.networkUrl(
              Uri.parse(url),
            );

            await newPlayer.initialize();
          }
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

  // SUBTITLES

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
            title: const Text('Video Subtitles'),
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

  // FACEBOOK PUBLISH

  Future<void> publish() async {
    final url = await askPublicUrl();

    if (url == null || url.trim().isEmpty) return;

    setState(() {
      busy = true;
      error = null;
    });

    try {
      final result = await api.publish(
        url.trim(),
        publishCaption.text.trim(),
      );

      if (!mounted) return;

      _message(
        'An aika wallafa! Facebook ID: '
        '${result['facebook_video_id'] ?? 'Submitted'}',
      );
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

  Future<String?> askPublicUrl() async {
    final controller = TextEditingController();

    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Public MP4 URL'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              hintText: 'https://example.com/video.mp4',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(context, controller.text);
              },
              child: const Text('Continue'),
            ),
          ],
        );
      },
    );

    controller.dispose();

    return result;
  }

  // HELPERS

  String formatDuration(Duration duration) {
    final minutes = duration.inMinutes
        .toString()
        .padLeft(2, '0');

    final seconds = (duration.inSeconds % 60)
        .toString()
        .padLeft(2, '0');

    return '$minutes:$seconds';
  }

  void _message(String message) {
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

  Widget errorBox(String message) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        message,
        style: TextStyle(color: Colors.red.shade900),
      ),
    );
  }

  // BACKEND STATUS CARD

  Widget backendCard() {
    final online = backendStatus != null;

    return Card(
      child: ListTile(
        leading: Icon(
          online ? Icons.cloud_done : Icons.cloud_off,
          color: online ? Colors.green : Colors.red,
        ),
        title: const Text('MAFIX Cartoon Engine'),
        subtitle: Text(
          checkingBackend
              ? 'Checking connection...'
              : online
                  ? 'Backend connection successful'
                  : 'Backend connection unavailable',
        ),
        trailing: IconButton(
          onPressed: checkingBackend ? null : checkBackend,
          icon: const Icon(Icons.refresh),
        ),
      ),
    );
  }

  // JOB CARD

  Widget currentJobCard() {
    final current = job;

    if (current == null) {
      return const SizedBox.shrink();
    }

    final progress = (current.progress / 100).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'CURRENT VIDEO JOB',
              style: TextStyle(
                fontSize: 13,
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

            const SizedBox(height: 10),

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

            const SizedBox(height: 6),

            Text('Stage: ${current.stage}'),

            const SizedBox(height: 12),

            LinearProgressIndicator(value: progress),

            const SizedBox(height: 8),

            Text(
              '${current.progress.toStringAsFixed(1)}% '
              '• Clips ${current.clipDone}/${current.clipTotal}',
            ),

            if (current.isActive) ...[
              const SizedBox(height: 8),
              Text('Processing time: ${formatDuration(elapsed)}'),
            ],

            if (current.pauseReason != null) ...[
              const SizedBox(height: 8),
              Text(
                current.pauseReason!,
                style: const TextStyle(color: Colors.orange),
              ),
            ],

            if (current.error != null) ...[
              const SizedBox(height: 8),
              Text(
                current.error!,
                style: const TextStyle(color: Colors.red),
              ),
            ],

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
                    onPressed: busy
                        ? null
                        : () => retryJob(current),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),

                if (current.status == 'completed' ||
                    current.status == 'completed_partial')
                  OutlinedButton.icon(
                    onPressed:
                        loadingManifest ? null : loadManifest,
                    icon: const Icon(Icons.video_library),
                    label: Text(
                      loadingManifest
                          ? 'Loading...'
                          : 'Load video',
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

  // JOB HISTORY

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
                  'VIDEO JOB HISTORY',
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

            if (loadingHistory)
              const LinearProgressIndicator(),

            if (!loadingHistory && history.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('No video jobs found.'),
              ),

            ...history.map((item) {
              return ListTile(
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
                  '${item.status} • '
                  '${item.progress.toStringAsFixed(0)}%',
                ),
                trailing: const Icon(Icons.arrow_forward_ios),
                onTap: () => openJob(item),
              );
            }),
          ],
        ),
      ),
    );
  }

  // VIDEO REVIEW

  Widget videoReview() {
    if (manifest == null) {
      return const SizedBox.shrink();
    }

    final clips = manifest!['clips'] as List? ?? [];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'VIDEO REVIEW',
              style: TextStyle(
                fontSize: 20,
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
              ),

            const SizedBox(height: 12),

            Text('Generated clips: ${clips.length}'),

            if (clips.isEmpty)
              const Text('No clips available yet.'),

            const SizedBox(height: 12),

            TextField(
              controller: publishCaption,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Facebook caption',
                border: OutlineInputBorder(),
              ),
            ),

            const SizedBox(height: 10),

            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: busy ? null : publish,
                icon: const Icon(Icons.facebook),
                label: const Text('PUBLISH TO FACEBOOK'),
              ),
            ),

            const SizedBox(height: 8),

            const Text(
              'Facebook publishing yana buƙatar cikakken MP4 '
              'mai public HTTPS URL. Clips ba a haɗa su zuwa '
              'bidiyo guda ɗaya ta wannan screen ba tukuna.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  // MAIN SCREEN

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MAFIX AI'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              checkBackend();
              loadHistory();
              refreshCurrentJob();
            },
          ),

          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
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
          ),
        ],
      ),

      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Create your cartoon',
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 8),

          const Text(
            'Describe your cartoon story. '
            'MAFIX AI will send your request to the video engine.',
          ),

          const SizedBox(height: 12),

          backendCard(),

const SizedBox(height: 16),

const CharacterReferenceCard(),

const SizedBox(height: 16),

          TextField(
            controller: prompt,
            minLines: 4,
            maxLines: 7,
            maxLength: 4000,
            decoration: const InputDecoration(
              labelText: 'Video prompt',
              hintText:
                  'Describe the story, characters, actions and setting...',
              border: OutlineInputBorder(),
            ),
          ),

          const SizedBox(height: 10),

          DropdownButtonFormField<int>(
            value: seconds,
            decoration: const InputDecoration(
              labelText: 'Target video length',
              border: OutlineInputBorder(),
            ),
            items: [30, 60, 90, 120]
                .map(
                  (value) => DropdownMenuItem(
                    value: value,
                    child: Text('$value seconds'),
                  ),
                )
                .toList(),
            onChanged: busy
                ? null
                : (value) {
                    setState(() {
                      seconds = value ?? 90;
                    });
                  },
          ),

          const SizedBox(height: 12),

          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.blue),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Audio upload is not yet supported by the '
                      'current backend. Audio files are not sent.',
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: busy ? null : send,
              icon: const Icon(Icons.send),
              label: Text(
                busy ? 'Please wait...' : 'GENERATE VIDEO',
              ),
            ),
          ),

          if (error != null) errorBox(error!),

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
