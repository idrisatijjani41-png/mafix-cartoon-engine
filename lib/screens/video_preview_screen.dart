
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../services/video_download_service.dart';

class VideoPreviewScreen extends StatefulWidget {
  final String videoUrl;

  const VideoPreviewScreen({
    super.key,
    required this.videoUrl,
  });

  @override
  State<VideoPreviewScreen> createState() =>
      _VideoPreviewScreenState();
}

class _VideoPreviewScreenState extends State<VideoPreviewScreen> {
  VideoPlayerController? controller;

  final VideoDownloadService downloadService =
      VideoDownloadService();

  bool loading = true;
  bool downloading = false;
  double downloadProgress = 0;
  String? error;
  String? savedPath;

  @override
  void initState() {
    super.initState();
    initializeVideo();
  }

  Future<void> initializeVideo({File? file}) async {
    setState(() {
      loading = true;
      error = null;
    });

    final oldController = controller;
    controller = null;
    await oldController?.dispose();

    try {
      final nextController = file != null
          ? VideoPlayerController.file(file)
          : VideoPlayerController.networkUrl(
              Uri.parse(widget.videoUrl),
            );

      await nextController.initialize();

      if (!mounted) {
        await nextController.dispose();
        return;
      }

      setState(() {
        controller = nextController;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        loading = false;
        error = 'An kasa buɗe bidiyon: $e';
      });
    }
  }

  Future<void> downloadVideo() async {
    if (downloading) return;

    setState(() {
      downloading = true;
      downloadProgress = 0;
      error = null;
    });

    try {
      final file = await downloadService.downloadVideo(
        widget.videoUrl,
        onProgress: (value) {
          if (!mounted) return;
          setState(() {
            downloadProgress = value;
          });
        },
      );

      if (!mounted) return;

      savedPath = file.path;

      await initializeVideo(file: file);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('An ajiye MP4 a cikin ajiyar MAFIX.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        error = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          downloading = false;
        });
      }
    }
  }

  Future<void> togglePlayback() async {
    final current = controller;
    if (current == null || !current.value.isInitialized) return;

    if (current.value.isPlaying) {
      await current.pause();
    } else {
      await current.play();
    }

    if (mounted) setState(() {});
  }

  String formatTime(Duration duration) {
    final minutes =
        duration.inMinutes.toString().padLeft(2, '0');
    final seconds =
        (duration.inSeconds % 60).toString().padLeft(2, '0');

    return '$minutes:$seconds';
  }

  @override
  void dispose() {
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = controller;

    return Scaffold(
      appBar: AppBar(
        title: const Text('MAFIX Video Preview'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              color: Colors.black,
              alignment: Alignment.center,
              child: loading
                  ? const CircularProgressIndicator()
                  : error != null && current == null
                      ? const Icon(
                          Icons.error_outline,
                          color: Colors.white,
                          size: 48,
                        )
                      : current == null
                          ? const Icon(
                              Icons.video_library,
                              color: Colors.white,
                              size: 48,
                            )
                          : GestureDetector(
                              onTap: togglePlayback,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  VideoPlayer(current),
                                  if (!current.value.isPlaying)
                                    const Icon(
                                      Icons.play_circle_fill,
                                      color: Colors.white,
                                      size: 64,
                                    ),
                                ],
                              ),
                            ),
            ),
          ),
          if (current != null &&
              current.value.isInitialized) ...[
            const SizedBox(height: 12),
            VideoProgressIndicator(
              current,
              allowScrubbing: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatTime(current.value.position),
                ),
                Text(
                  formatTime(current.value.duration),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Center(
              child: IconButton.filled(
                onPressed: togglePlayback,
                iconSize: 32,
                icon: Icon(
                  current.value.isPlaying
                      ? Icons.pause
                      : Icons.play_arrow,
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: downloading || loading
                  ? null
                  : downloadVideo,
              icon: downloading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.download),
              label: Text(
                downloading
                    ? 'Downloading ${(downloadProgress * 100).toStringAsFixed(0)}%'
                    : savedPath == null
                        ? 'DOWNLOAD MP4'
                        : 'DOWNLOAD AGAIN',
              ),
            ),
          ),
          if (downloading) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: downloadProgress),
          ],
          if (savedPath != null) ...[
            const SizedBox(height: 12),
            const Text(
              'An ajiye bidiyon a cikin ajiyar app na MAFIX:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SelectableText(savedPath!),
          ],
          if (error != null) ...[
            const SizedBox(height: 12),
            Text(
              error!,
              style: const TextStyle(color: Colors.red),
            ),
          ],
        ],
      ),
    );
  }
}
