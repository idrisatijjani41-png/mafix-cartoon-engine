
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'prompt_parser.dart';
import 'stickman_models.dart';
import 'stickman_renderer.dart';
import 'stickman_generation_service.dart';
import 'stickman_worker_api.dart';
import 'stickman_frame_generator.dart';
import 'stickman_video_export.dart';
import 'stickman_dialogue_engine.dart';
import 'stickman_subtitle_engine.dart';
import 'stickman_voice_service.dart';
import 'stickman_ai_scene_engine.dart';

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
  final TextEditingController controller = TextEditingController();

  late final StickmanGenerationService _service;

  final StickmanVideoExport _videoExport = StickmanVideoExport();
  final StickmanVoiceService _voiceService = StickmanVoiceService();

  final StickmanDialogueEngine _dialogueEngine =
      StickmanDialogueEngine();

  final StickmanSubtitleEngine _subtitleEngine =
      StickmanSubtitleEngine();

  final StickmanAiSceneEngine _aiSceneEngine =
      StickmanAiSceneEngine();

  StickmanScene? scene;
  Map<String, dynamic>? aiPlan;

  final List<Uint8List> backgrounds = [];
  final Map<int, Uint8List> sceneBackgrounds = {};

  String? _aiPlanPrompt;
  int? _aiPlanDuration;
  int? _aiPlanCharacterCount;

  bool loading = false;
  bool exporting = false;

  double exportProgress = 0;
  String status = '';
  String? exportedVideoPath;
  String? generatedAudioPath;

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

  void _message(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  bool get _hasCurrentAiPlan {
    return aiPlan != null &&
        _aiPlanPrompt == controller.text.trim() &&
        _aiPlanDuration == duration &&
        _aiPlanCharacterCount == characterCount;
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
      _aiPlanPrompt = null;
      _aiPlanDuration = null;
      _aiPlanCharacterCount = null;

      backgrounds.clear();
      sceneBackgrounds.clear();

      exportedVideoPath = null;
      generatedAudioPath = null;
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
        _aiPlanPrompt = prompt;
        _aiPlanDuration = duration;
        _aiPlanCharacterCount = characterCount;
        scene = StickmanPromptParser.parse(prompt);
        status = 'AI plan ya samu nasara.';
      });

      final rawScenes = plan['scenes'];

      if (rawScenes is List) {
        final scenes = rawScenes.take(8).toList();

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
              sceneBackgrounds[i] = image;
              backgrounds.add(image);
            });
          } catch (e) {
            debugPrint('Background scene $i error: $e');
          }
        }
      }

      if (mounted) {
        setState(() {
          status =
              'AI ya kammala. '
              '${sceneBackgrounds.length} scene backgrounds aka samu.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          status = 'Generation bai yi nasara ba.';
        });

        _message('Generation error: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  Future<String?> _generateDialogueAudio(
    String prompt,
    List<StickmanAiSceneCue> aiSceneCues,
  ) async {
    final aiDialogue = aiSceneCues
        .expand((scene) => scene.dialogue)
        .toList();

    String spokenText;

    if (aiDialogue.isNotEmpty) {
      spokenText = aiDialogue
          .map((line) => line.text)
          .join('. ');
    } else {
      final dialogue = _dialogueEngine.extract(
        prompt,
        characterCount: characterCount,
      );

      if (dialogue.isEmpty) {
        generatedAudioPath = null;
        return null;
      }

      spokenText = dialogue
          .map((line) => line.text)
          .join('. ');
    }

    if (spokenText.trim().isEmpty) {
      return null;
    }

    if (!mounted) return null;

    setState(() {
      status = 'Ana samar da muryar Stickman...';
    });

    final audioPath = await _voiceService.synthesizeToFile(
      spokenText,
      language: 'en-US',
      speechRate: 0.9,
      pitch: 1.0,
    );

    if (audioPath == null) {
      throw StateError(
        'An kasa samar da WAV audio. '
        'Duba ko Android Text-to-Speech da English voice suna aiki.',
      );
    }

    generatedAudioPath = audioPath;

    return audioPath;
  }

  Future<void> exportVideo() async {
    final prompt = controller.text.trim();

    if (prompt.isEmpty) {
      _message('Rubuta prompt da farko.');
      return;
    }

    if (aiPlan != null && !_hasCurrentAiPlan) {
      _message(
        'Prompt, duration ko character count ya canza. '
        'Ka sake danna Generate with AI kafin export.',
      );
      return;
    }

    setState(() {
      exporting = true;
      exportProgress = 0;
      exportedVideoPath = null;
      generatedAudioPath = null;
      status = 'Ana shirya Full HD 1080p video...';
    });

    List<String> framePaths = [];

    try {
      final parsedScene = StickmanPromptParser.parse(prompt);

      final exportScene = StickmanScene(
        prompt: prompt,
        durationSeconds: duration,
        characters: parsedScene.characters
            .take(characterCount)
            .toList(),
        subtitle: parsedScene.subtitle,
      );

      setState(() {
        scene = exportScene;
      });

      List<StickmanAiSceneCue> aiSceneCues = [];

      if (_hasCurrentAiPlan) {
        aiSceneCues = _aiSceneEngine.parsePlan(
          aiPlan!,
          totalDurationSeconds: duration,
          characterCount: characterCount,
        );
      }

      final dialogue = _dialogueEngine.extract(
        prompt,
        characterCount: characterCount,
      );

      final dialogueCues = aiSceneCues.isEmpty
          ? _subtitleEngine.createCues(
              dialogue,
              totalDurationSeconds: duration,
            )
          : <StickmanSubtitleCue>[];

      final audioPath = await _generateDialogueAudio(
        prompt,
        aiSceneCues,
      );

      if (!mounted) return;

      setState(() {
        status = 'Ana zana Full HD animation frames...';
      });

      framePaths = await StickmanFrameGenerator.generateFrames(
        scene: exportScene,
        durationSeconds: duration,
        backgroundImages: List<Uint8List>.from(backgrounds),
        aiSceneBackgrounds:
            Map<int, Uint8List>.from(sceneBackgrounds),
        aiSceneCues: aiSceneCues,
        dialogueCues: dialogueCues,
        onProgress: (progress) {
          if (!mounted) return;

          setState(() {
            exportProgress = progress * 0.5;
            status =
                'Ana zana frames... '
                '${(progress * 100).toStringAsFixed(0)}%';
          });
        },
      );

      if (!mounted) return;

      setState(() {
        status = audioPath == null
            ? 'Ana haɗa Full HD MP4...'
            : 'Ana haɗa video da muryar TTS...';
      });

      final videoPath = await _videoExport.exportMp4(
        framePaths: framePaths,
        durationSeconds: duration,
        audioPath: audioPath,
        onProgress: (progress) {
          if (!mounted) return;

          setState(() {
            exportProgress = 0.5 + progress * 0.5;
            status =
                'Ana encode MP4... '
                '${(progress * 100).toStringAsFixed(0)}%';
          });
        },
      );

      if (!mounted) return;

      setState(() {
        exportedVideoPath = videoPath;
        exportProgress = 1;
        status = audioPath == null
            ? 'An gama samar da MP4 ba tare da dialogue audio ba.'
            : 'An gama samar da MP4 tare da muryar TTS.';
      });

      _message('An samar da Full HD MP4.');
    } catch (e) {
      if (mounted) {
        setState(() {
          status = 'Video export ya gaza.';
        });

        _message('Export error: $e');
      }
    } finally {
      if (framePaths.isNotEmpty) {
        try {
          await StickmanFrameGenerator.deleteFrames(framePaths);
        } catch (e) {
          debugPrint('Frame cleanup error: $e');
        }
      }

      if (mounted) {
        setState(() {
          exporting = false;
        });
      }
    }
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
            'Create a Stickman Story',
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
            onChanged: (_) {
              if (mounted) {
                setState(() {});
              }
            },
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Your story prompt',
              hintText:
                  'Character 1: "Hello everyone!" '
                  'Character 2: "Welcome to our school!"',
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
            onChanged: loading || exporting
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
            onChanged: loading || exporting
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => characterCount = value);
                    }
                  },
          ),

          const SizedBox(height: 16),

          FilledButton.icon(
            onPressed: loading || exporting ? null : generateWithAI,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Generate with AI'),
          ),

          const SizedBox(height: 8),

          OutlinedButton.icon(
            onPressed: loading || exporting ? null : createPreview,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Create local preview'),
          ),

          const SizedBox(height: 12),

          FilledButton.icon(
            onPressed: loading || exporting ? null : exportVideo,
            icon: const Icon(Icons.movie_creation),
            label: const Text('Create Full HD 1080p MP4'),
          ),

          if (loading || exporting) ...[
            const SizedBox(height: 18),
            LinearProgressIndicator(
              value: exporting ? exportProgress : null,
            ),
          ],

          if (status.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(status),
          ],

          if (generatedAudioPath != null) ...[
            const SizedBox(height: 12),
            const Text(
              'Generated dialogue audio:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SelectableText(generatedAudioPath!),
          ],

          if (exportedVideoPath != null) ...[
            const SizedBox(height: 12),
            const Text(
              'MP4 output path:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            SelectableText(exportedVideoPath!),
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
              aiPlan!['title']?.toString() ?? 'Stickman Story',
            ),

            const SizedBox(height: 12),

            const Text(
              'Generated backgrounds',
              style: TextStyle(fontWeight: FontWeight.bold),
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
              const Text('Ba a samu background ba tukuna.'),
          ],

          if (scene != null) ...[
            const SizedBox(height: 20),

            Text(
              '${scene!.characters.length} characters • $duration seconds',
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
