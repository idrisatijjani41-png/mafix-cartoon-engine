import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:video_player/video_player.dart';
import '../models/mafix_job.dart';
import '../services/api_service.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final api = ApiService();
  final prompt = TextEditingController();
  final publishCaption = TextEditingController(text: 'New cartoon from MAFIX AI!');
  int seconds = 90;
  PlatformFile? audio;
  MafixJob? job;
  Map<String, dynamic>? manifest;
  Timer? timer;
  DateTime? startedAt;
  Duration elapsed = Duration.zero;
  bool busy = false, loadingManifest = false;
  String? error;
  VideoPlayerController? player;

  @override void dispose() {
    timer?.cancel(); prompt.dispose(); publishCaption.dispose(); player?.dispose();
    super.dispose();
  }

  Future<void> chooseAudio() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.audio, withData: false);
    if (result != null && result.files.isNotEmpty) setState(() => audio = result.files.first);
  }

  Future<void> send() async {
    if (prompt.text.trim().length < 8) {
      setState(() => error = 'Prompt ya zama aƙalla haruffa 8.'); return;
    }
    setState(() { busy = true; error = null; manifest = null; });
    try {
      final created = await api.createJob(prompt.text, seconds);
      setState(() { job = created; startedAt = DateTime.now(); elapsed = Duration.zero; });
      _startPolling();
    } catch (e) { setState(() => error = e.toString()); }
    finally { if (mounted) setState(() => busy = false); }
  }

  void _startPolling() {
    timer?.cancel();
    timer = Timer.periodic(const Duration(seconds: 8), (_) async {
      final current = job;
      if (current == null || !current.isActive) { timer?.cancel(); return; }
      if (startedAt != null) setState(() => elapsed = DateTime.now().difference(startedAt!));
      try {
        final updated = await api.getJob(current.id);
        if (!mounted) return;
        setState(() => job = updated);
        if (updated.isFinished) {
          timer?.cancel();
          if (updated.status == 'completed' || updated.status == 'completed_partial') await loadManifest();
        }
      } catch (e) { if (mounted) setState(() => error = e.toString()); }
    });
  }

  Future<void> loadManifest() async {
    final current = job; if (current == null) return;
    setState(() { loadingManifest = true; error = null; });
    try {
      final m = await api.getManifest(current.id);
      final clips = (m['clips'] as List?) ?? [];
      if (clips.isNotEmpty) {
        final first = clips.first as Map;
        final url = first['url']?.toString();
        if (url != null && url.isNotEmpty) {
          await player?.dispose();
          player = VideoPlayerController.networkUrl(Uri.parse(url));
          await player!.initialize();
        }
      }
      if (mounted) setState(() => manifest = m);
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    finally { if (mounted) setState(() => loadingManifest = false); }
  }

  String duration(Duration d) => '${d.inMinutes.toString().padLeft(2,'0')}:${(d.inSeconds%60).toString().padLeft(2,'0')}';

  Future<void> publish() async {
    final url = await _askPublicUrl();
    if (url == null || url.trim().isEmpty) return;
    setState(() { busy = true; error = null; });
    try {
      final result = await api.publish(url.trim(), publishCaption.text.trim());
      if (mounted) _message('An aika wallafa! Facebook video ID: ${result['facebook_video_id']}');
    } catch (e) { if (mounted) setState(() => error = e.toString()); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<String?> _askPublicUrl() async {
    final c = TextEditingController();
    return showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Public MP4 URL'),
      content: TextField(controller: c, decoration: const InputDecoration(hintText: 'https://.../final.mp4'), keyboardType: TextInputType.url),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Continue'))],
    ));
  }

  void _message(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  @override Widget build(BuildContext context) {
    final j = job;
    return Scaffold(
      appBar: AppBar(title: const Text('MAFIX AI'), actions: [
        IconButton(tooltip: 'Settings', icon: const Icon(Icons.settings), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()))),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Create your cartoon', style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text('Rubuta abin da kake son AI ya ƙirƙira. Sakamakon bidiyo zai zo a sassa (clips).'),
        const SizedBox(height: 16),
        TextField(controller: prompt, minLines: 4, maxLines: 7, maxLength: 4000, decoration: const InputDecoration(labelText: 'Video prompt', hintText: 'Describe the story, characters, actions and setting...', border: OutlineInputBorder())),
        DropdownButtonFormField<int>(value: seconds, decoration: const InputDecoration(labelText: 'Target video length'), items: [30,60,90,120].map((v) => DropdownMenuItem(value: v, child: Text('$v seconds'))).toList(), onChanged: (v) => setState(() => seconds = v ?? 90)),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: chooseAudio, icon: const Icon(Icons.audio_file), label: Text(audio == null ? 'Choose optional audio' : audio!.name)),
        if (audio != null) const Text('An zaɓi audio a wayar. Backend na yanzu bai karɓar audio ba; ba a tura shi ko amfani da shi wajen generation tukuna.'),
        const SizedBox(height: 12),
        SizedBox(height: 52, child: FilledButton.icon(onPressed: busy ? null : send, icon: const Icon(Icons.send), label: Text(busy ? 'Please wait...' : 'SEND'))),
        if (error != null) _errorBox(error!),
        if (j != null) ...[
          const SizedBox(height: 22),
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(j.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            const SizedBox(height: 8),
            Text('Status: ${j.status}  •  Stage: ${j.stage}'),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: (j.progress / 100).clamp(0,1)),
            const SizedBox(height: 8),
            Text('${j.progress.toStringAsFixed(1)}%  •  Clips ${j.clipDone}/${j.clipTotal}'),
            if (startedAt != null) Text('Time: ${duration(elapsed)}'),
            if (j.pauseReason != null) Text(j.pauseReason!, style: const TextStyle(color: Colors.orange)),
            if (j.error != null) Text(j.error!, style: const TextStyle(color: Colors.red)),
            if (j.isActive) TextButton.icon(onPressed: () async { try { await api.cancel(j.id); timer?.cancel(); final updated = await api.getJob(j.id); if (mounted) setState(() => job = updated); } catch(e) { if (mounted) setState(() => error = e.toString()); } }, icon: const Icon(Icons.cancel), label: const Text('Cancel job')),
            if (j.status == 'completed' || j.status == 'completed_partial') OutlinedButton.icon(onPressed: loadingManifest ? null : loadManifest, icon: const Icon(Icons.refresh), label: Text(loadingManifest ? 'Loading...' : 'Load video review')),
          ]))),
        ],
        if (manifest != null) ...[
          const SizedBox(height: 12),
          const Text('Video review', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          if (player != null && player!.value.isInitialized) AspectRatio(aspectRatio: player!.value.aspectRatio, child: Stack(alignment: Alignment.center, children: [
            VideoPlayer(player!),
            IconButton.filled(onPressed: () => setState(() => player!.value.isPlaying ? player!.pause() : player!.play()), icon: Icon(player!.value.isPlaying ? Icons.pause : Icons.play_arrow)),
          ])),
          Text('Completed clips: ${(manifest!['clips'] as List? ?? []).length}. Ana buƙatar sauke su da haɗa su a waya kafin samun MP4 guda ɗaya.'),
          const SizedBox(height: 8),
          TextField(controller: publishCaption, decoration: const InputDecoration(labelText: 'Facebook caption', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: busy ? null : publish, icon: const Icon(Icons.publish), label: const Text('AUTOMATIC PUBLISH')),
          const Text('Lura: Publishing yana buƙatar public HTTPS URL na MP4 da aka gama haɗawa. Backend bai samar da hosting ko haɗa clips ba tukuna.'),
        ],
        const SizedBox(height: 30),
      ]),
    );
  }

  Widget _errorBox(String text) => Container(margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10)), child: Text(text, style: TextStyle(color: Colors.red.shade900)));
}
