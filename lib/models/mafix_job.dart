
class MafixJob {
  final String id;
  final String title;
  final String status;
  final String stage;

  final double progress;

  final int clipDone;
  final int clipTotal;
  final int targetSeconds;

  final String? error;
  final String? pauseReason;
  final String? createdAt;

  final String? videoUrl;
  final String? downloadUrl;

  MafixJob({
    required this.id,
    required this.title,
    required this.status,
    required this.stage,
    required this.progress,
    required this.clipDone,
    required this.clipTotal,
    required this.targetSeconds,
    this.error,
    this.pauseReason,
    this.createdAt,
    this.videoUrl,
    this.downloadUrl,
  });

  factory MafixJob.fromJson(Map<String, dynamic> json) {
    final media = json['media'] is Map
        ? Map<String, dynamic>.from(json['media'])
        : <String, dynamic>{};

    final output = json['output'] is Map
        ? Map<String, dynamic>.from(json['output'])
        : <String, dynamic>{};

    final progressValue = json['progress'];

    return MafixJob(
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? 'MAFIX video'}',
      status: '${json['status'] ?? 'queued'}',
      stage: '${json['stage'] ?? ''}',
      progress: progressValue is num
          ? progressValue.toDouble()
          : double.tryParse('$progressValue') ?? 0,
      clipDone: (json['clip_done'] as num?)?.toInt() ?? 0,
      clipTotal: (json['clip_total'] as num?)?.toInt() ?? 0,
      targetSeconds:
          (json['target_seconds'] as num?)?.toInt() ?? 90,
      error: json['error']?.toString(),
      pauseReason: json['pause_reason']?.toString(),
      createdAt: json['created_at']?.toString(),
      videoUrl: _firstUrl([
        json['video_url'],
        json['final_video_url'],
        output['video_url'],
        output['url'],
        media['video_url'],
      ]),
      downloadUrl: _firstUrl([
        json['download_url'],
        json['mp4_url'],
        output['download_url'],
        output['mp4_url'],
        media['download_url'],
      ]),
    );
  }

  static String? _firstUrl(List<dynamic> values) {
    for (final value in values) {
      if (value == null) continue;

      final url = value.toString().trim();

      if (url.startsWith('https://')) {
        return url;
      }
    }

    return null;
  }

  bool get isActive =>
      status == 'queued' || status == 'running';

  bool get isFinished => const [
        'completed',
        'completed_partial',
        'failed',
        'cancelled',
        'paused',
      ].contains(status);

  bool get hasFinalVideo =>
      videoUrl != null || downloadUrl != null;
}
