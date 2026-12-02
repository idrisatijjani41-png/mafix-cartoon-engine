class MafixJob {
  final String id, title, status, stage;
  final double progress;
  final int clipDone, clipTotal, targetSeconds;
  final String? error, pauseReason, createdAt;
  MafixJob({
    required this.id, required this.title, required this.status,
    required this.stage, required this.progress, required this.clipDone,
    required this.clipTotal, required this.targetSeconds,
    this.error, this.pauseReason, this.createdAt,
  });
  factory MafixJob.fromJson(Map<String, dynamic> j) => MafixJob(
    id: '${j['id'] ?? ''}', title: '${j['title'] ?? 'MAFIX video'}',
    status: '${j['status'] ?? 'queued'}', stage: '${j['stage'] ?? ''}',
    progress: (j['progress'] as num?)?.toDouble() ?? 0,
    clipDone: (j['clip_done'] as num?)?.toInt() ?? 0,
    clipTotal: (j['clip_total'] as num?)?.toInt() ?? 0,
    targetSeconds: (j['target_seconds'] as num?)?.toInt() ?? 90,
    error: j['error']?.toString(), pauseReason: j['pause_reason']?.toString(),
    createdAt: j['created_at']?.toString(),
  );
  bool get isActive => status == 'queued' || status == 'running';
  bool get isFinished => const ['completed','completed_partial','failed','cancelled','paused'].contains(status);
}
