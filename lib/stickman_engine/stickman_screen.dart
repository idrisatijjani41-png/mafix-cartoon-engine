import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'prompt_parser.dart';
import 'stickman_models.dart';
import 'stickman_renderer.dart';
import 'stickman_generation_service.dart';
import 'stickman_worker_api.dart';

class StickmanScreen extends StatefulWidget {
  const StickmanScreen({
    super.key,
    required this.ownerKey,
  });

  final String ownerKey;

  @override
  State<StickmanScreen> createState() => _StickmanScreenState();
}

class _StickmanScreenState extends State<StickmanScreen> {
  final controller = TextEditingController();

  late final StickmanGenerationService _service;

  StickmanScene? scene;
  Map<String, dynamic>? aiPlan;

  final List<Uint8List> backgrounds = [];

  bool loading = false;
  String status = '';

  int duration = 30;
  int characterCount = 2;

  @override
  void initState() {
    super.initState();

    _service = StickmanGenerationService(
      workerApi: StickmanWorkerApi(
        ownerKey: widget.ownerKey,
      ),
    );
  }

  @override
  void dispose() {
    controller.dispose();
    _service.dispose();
    super.dispose();
  }

  void createPreview() {
    final prompt = controller.text.trim();

    if (prompt.isEmpty) {
      _message('Rubuta prompt na labarin Stickman.');
      return;
    }

    setState(() {
      scene = StickmanPromptParser.parse(prompt);
    });
  }

  Future<void> generateWithAI() async {
    final prompt = controller.text.trim();

    if (prompt.length < 8) {
      _message('Rubuta cikakken labari.');
      return;
    }

    setState(() {
      loading = true;
      status = 'AI yana tsara labarin Stickman...';
      aiPlan = null;
      backgrounds.clear();
    });

    try {
      final plan = await _service.generateWithAI(
        prompt: prompt,
        durationSeconds: duration,
        characterCount: characterCount,
      );

      if (!mounted) return;

      setState(() {
        aiPlan = plan;
        status = 'AI plan ya samu nasara.';
      });

      final rawScenes = plan['scenes'];

      if (rawScenes is List) {
        final scenes = rawScenes.take(6).toList();

        for (var i = 0; i < scenes.length; i++) {
          if (!mounted) return;

          final item = scenes[i];

          if (item is! Map) continue;

          final backgroundPrompt =
              item['background_prompt']?.toString() ??
              item['location']?.toString() ??
              item['description']?.toString() ??
              '';

          if (backgroundPrompt.trim().isEmpty) continue;

          setState(() {
            status =
                'Ana samar da background ${i + 1}/${scenes.length}...';
          });

          try {
            final image = await _service.generateBackground(
              prompt: backgroundPrompt,
            );

            if (!mounted) return;

            setState(() {
              backgrounds.add(image);
            });
          } catch (e) {
            debugPrint('Background ${i + 1} error: $e');
          }
        }
      }

      if (mounted) {
        setState(() {
          status = 'AI plan ya kammala. Background ${backgrounds.length} aka samu.';
        });
      }
    } catch (e) {
      if (mounted) {
        _message('Generation error: $e');
        setState(() {
          status = 'Generation bai yi nasara ba.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MAFIX Stickman Engine'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Create a Stickman story',
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 12),

          TextField(
            controller: controller,
            minLines: 4,
            maxLines: 8,
            maxLength: 3000,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Your story prompt',
              hintText:
                  'Create 3 stickmen in a school. One is teaching while the others are talking. 30 seconds.',
            ),
          ),

          const SizedBox(height: 12),

          const Text('Video duration'),

          DropdownButton<int>(
            value: duration,
            isExpanded: true,
            items: [10, 15, 30, 45, 60, 90, 120, 180, 240, 300]
                .map(
                  (value) => DropdownMenuItem(
                    value: value,
                    child: Text('$value seconds'),
                  ),
                )
                .toList(),
            onChanged: loading
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => duration = value);
                    }
                  },
          ),

          const SizedBox(height: 8),

          const Text('Number of characters'),

          DropdownButton<int>(
            value: characterCount,
            isExpanded: true,
            items: List.generate(
              6,
              (i) => DropdownMenuItem(
                value: i + 1,
                child: Text('${i + 1} characters'),
              ),
            ),
            onChanged: loading
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => characterCount = value);
                    }
                  },
          ),

          const SizedBox(height: 16),

          FilledButton.icon(
            onPressed: loading ? null : generateWithAI,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Generate with AI'),
          ),

          const SizedBox(height: 8),

          OutlinedButton.icon(
            onPressed: loading ? null : createPreview,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Create local preview'),
          ),

          if (loading) ...[
            const SizedBox(height: 18),
            const LinearProgressIndicator(),
          ],

          if (status.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(status),
          ],

          if (aiPlan != null) ...[
            const SizedBox(height: 20),

            const Text(
              'AI Story Plan',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),

            Text(
              aiPlan!['title']?.toString() ??
                  'Stickman Story',
            ),

            const SizedBox(height: 12),

            const Text(
              'Generated 3D-style backgrounds',
              style: TextStyle(
                fontWeight: FontWeight.bold,
              ),
            ),

            ...backgrounds.map(
              (image) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    image,
                    fit: BoxFit.cover,
                    width: double.infinity,
                  ),
                ),
              ),
            ),

            if (backgrounds.isEmpty)
              const Text(
                'Ba a samu background ba tukuna.',
              ),
          ],

          if (scene != null) ...[
            const SizedBox(height: 20),

            Text(
              '${scene!.characters.length} characters • '
              '${scene!.durationSeconds} seconds',
            ),

            const SizedBox(height: 8),

            AspectRatio(
              aspectRatio: 9 / 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: StickmanRenderer(
                  scene: scene!,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
