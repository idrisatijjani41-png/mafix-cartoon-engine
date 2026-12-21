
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

class _StickmanScreenState extends State<StickmanScreen> with SingleTickerProviderStateMixin {
  final TextEditingController controller = TextEditingController();
  late final AnimationController _previewClock;

  late final StickmanGenerationService _service;
  final StickmanVideoExport _videoExport = StickmanVideoExport();
  final StickmanDialogueEngine _dialogueEngine =
      StickmanDialogueEngine();
  final StickmanSubtitleEngine _subtitleEngine =
      StickmanSubtitleEngine();
  final StickmanAiSceneEngine _aiSceneEngine =
      StickmanAiSceneEngine();

  StickmanScene? scene;
  Map<String, dynamic>? aiPlan;
  List<StickmanAiSceneCue> _previewCues = const [];

  final List<Uint8List> backgrounds = [];
  final Map<int, Uint8List> sceneBackgrounds = {};

  String? _aiPlanPrompt;
  int? _aiPlanDuration;
  int? _aiPlanCharacterCount;

  bool loading = false;
  bool exporting = false;
  bool savingVideo = false;

  double exportProgress = 0;
  String status = '';
  String? exportedVideoPath;

  // These values are inferred from the AI plan, not user controls.
  int duration = 0;
  int characterCount = 1;

  @override
  void initState() {
    super.initState();
    _previewClock = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    )..repeat();

    _service = StickmanGenerationService(
      workerApi: StickmanWorkerApi(ownerKey: widget.ownerKey),
    );
  }

  @override
  void dispose() {
    _previewClock.dispose();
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

  StickmanScene _sceneFromPlan(
    String prompt,
    Map<String, dynamic> plan,
  ) {
    final parsed = StickmanPromptParser.parse(prompt);

    final rawCharacters = plan['characters'];
    final aiCharacters =
        rawCharacters is List ? rawCharacters : const [];

    const colors = <Color>[
      Color(0xffe64a4a),
      Color(0xff2878d0),
      Color(0xff24a36b),
      Color(0xffffa629),
      Color(0xff8755c7),
      Color(0xffd94f9b),
    ];

    final count = aiCharacters.isNotEmpty
        ? aiCharacters.length.clamp(1, 6).toInt()
        : parsed.characters.length.clamp(1, 6).toInt();

    final characters =
        List<StickmanCharacter>.generate(count, (index) {
      final item = aiCharacters.isNotEmpty
          ? aiCharacters[index]
          : null;

      final name = item is Map
          ? item['name']?.toString()
          : null;

      final fallback = parsed.characters.isNotEmpty
          ? parsed.characters[
              index % parsed.characters.length
            ]
          : null;

      return StickmanCharacter(
        index: index,
        color: colors[index % colors.length],
        action: fallback?.action ?? StickmanAction.idle,
        name: name?.trim().isNotEmpty == true
            ? name!.trim()
            : 'Stickman ${index + 1}',
        outfit: item is Map
            ? (item['outfit'] ?? item['clothing'] ?? '').toString()
            : '',
        props: _propsFor(item, prompt),
      );
    });

    return StickmanScene(
      prompt: prompt,
      durationSeconds: (plan['duration_seconds'] as num).toInt(),
      characters: characters,
      subtitle: parsed.subtitle,
    );
  }

  Future<void> generateWithAI() async {
    final prompt = controller.text.trim();

    if (prompt.length < 8) {
      _message('Rubuta cikakken prompt na bidiyon.');
      return;
    }

    setState(() {
      loading = true;
      status = 'AI yana fahimtar prompt ɗinka...';

      aiPlan = null;
      _aiPlanPrompt = null;
      _aiPlanDuration = null;
      _aiPlanCharacterCount = null;

      scene = null;
      _previewCues = const [];
      backgrounds.clear();
      sceneBackgrounds.clear();

      exportedVideoPath = null;
    });

    try {
      final plan = await _service.generateWithAI(
        prompt: prompt,
        durationSeconds: duration,
        characterCount: characterCount,
      );

      final rawDuration = plan['duration_seconds'];
      final detectedDuration = rawDuration is num
          ? rawDuration.toInt()
          : int.tryParse(rawDuration?.toString() ?? '');

      if (detectedDuration == null ||
          detectedDuration < 5 ||
          detectedDuration > 300) {
        throw const FormatException(
          'AI bai dawo da ingantaccen tsawon bidiyo ba.',
        );
      }

      final rawCharacters = plan['characters'];

      final detectedCount = rawCharacters is List
          ? rawCharacters.length.clamp(1, 6).toInt()
          : StickmanPromptParser.parse(prompt)
              .characters.length
              .clamp(1, 6)
              .toInt();

      final previewCues = _aiSceneEngine.parsePlan(
        plan,
        totalDurationSeconds: detectedDuration,
        characterCount: detectedCount,
      );

      if (!mounted) return;

      setState(() {
        _previewCues = previewCues;
        duration = detectedDuration.clamp(5, 300).toInt();
        _previewClock.duration = Duration(seconds: duration);
        _previewClock
          ..reset()
          ..repeat();
        characterCount = detectedCount;

        aiPlan = plan;
        _aiPlanPrompt = prompt;
        _aiPlanDuration = duration;
        _aiPlanCharacterCount = characterCount;

        scene = _sceneFromPlan(prompt, plan);

        status =
            'AI ya gano tsawon bidiyo da adadin characters daga prompt.';
      });

      final rawScenes = plan['scenes'];

      final scenes = rawScenes is List
          ? rawScenes.take(40).toList()
          : <dynamic>[];

      if (scenes.isEmpty) {
        throw StateError('AI bai samar da scenes ba.');
      }

      for (var i = 0; i < scenes.length; i++) {
        if (!mounted) return;

        final item = scenes[i];

        if (item is! Map) {
          throw FormatException(
            'Scene ${i + 1} bai da ingantaccen tsari.',
          );
        }

        final backgroundPrompt =
            item['background_prompt']?.toString() ??
            item['location']?.toString() ??
            item['description']?.toString() ??
            '';

        final normalizedBackground = backgroundPrompt.toLowerCase().trim();
        final useWhiteBackground = normalizedBackground.isEmpty ||
            normalizedBackground == 'white' ||
            normalizedBackground.contains('plain white') ||
            normalizedBackground.contains('solid white') ||
            normalizedBackground.contains('no background');

        if (useWhiteBackground) continue;

        setState(() {
          status =
              'Ana samar da background ${i + 1}/${scenes.length}...';
        });

        final image = await _service.generateBackground(
          prompt: backgroundPrompt,
        );

        if (!mounted) return;

        setState(() {
          sceneBackgrounds[i] = image;
          backgrounds.add(image);
        });
      }

      // White-background scenes intentionally have no generated image.


      if (mounted) {
        setState(() {
          status =
              'An samar da backgrounds ${sceneBackgrounds.length}.';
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

  Future<void> generateAndExport() async {
    await generateWithAI();

    if (!mounted || !_hasCurrentAiPlan) return;

    final rawScenes = aiPlan?['scenes'];

    final expectedBackgrounds = rawScenes is List
        ? rawScenes.where((raw) {
            if (raw is! Map) return false;
            final value = (raw['background_prompt'] ??
                    raw['location'] ?? raw['description'] ?? '')
                .toString().toLowerCase().trim();
            return value.isNotEmpty &&
                value != 'white' &&
                !value.contains('plain white') &&
                !value.contains('solid white') &&
                !value.contains('no background');
          }).length.clamp(0, 40).toInt()
        : 0;

    if (sceneBackgrounds.length != expectedBackgrounds) {
      _message(
        'Ba a kammala samar da backgrounds ba. Ka sake gwadawa.',
      );
      return;
    }

    await exportVideo();
  }

  List<StickmanSubtitleCue> _createFallbackDialogue(
    String prompt,
  ) {
    final dialogue = _dialogueEngine.extract(
      prompt,
      characterCount: characterCount,
    );

    return _subtitleEngine.createCues(
      dialogue,
      totalDurationSeconds: duration,
    );
  }

  Future<void> exportVideo() async {
    final prompt = controller.text.trim();

    if (prompt.isEmpty) {
      _message('Rubuta prompt da farko.');
      return;
    }

    if (aiPlan == null || !_hasCurrentAiPlan) {
      _message('Ka sake samar da AI plan daga prompt ɗinka.');
      return;
    }

    setState(() {
      exporting = true;
      exportProgress = 0;
      exportedVideoPath = null;
      status = 'Ana shirya Full HD 1080p video...';
    });

    List<String> framePaths = [];

    try {
      final exportScene = _sceneFromPlan(
        prompt,
        aiPlan!,
      );

      setState(() {
        scene = exportScene;
      });

      final aiSceneCues = _aiSceneEngine.parsePlan(
        aiPlan!,
        totalDurationSeconds: duration,
        characterCount: characterCount,
      );

      // Dialogue text may appear visually when explicitly present in the
      // prompt, but MAFIX never synthesizes or mixes audio.
      final fallbackDialogue = _createFallbackDialogue(prompt);

      if (!mounted) return;

      // MAFIX exports silent MP4 only. Any TTS is produced externally.

      setState(() {
        status = 'Ana zana silent Full HD animation frames...';
      });

      final videoPath = await _videoExport.exportStreaming(
        durationSeconds: duration,
        produceFrames: (pushFrame) async {
          await StickmanFrameGenerator.generateFrames(
            scene: exportScene,
            durationSeconds: duration,
            backgroundImages: List<Uint8List>.from(backgrounds),
            aiSceneBackgrounds:
                Map<int, Uint8List>.from(sceneBackgrounds),
            // Keep scene actions, positions, camera, lighting and
            // backgrounds even when a scene contains no dialogue.
            aiSceneCues: aiSceneCues,
            dialogueCues: fallbackDialogue,
            onFrame: pushFrame,
            onProgress: (progress) {
              if (!mounted) return;

              setState(() {
                exportProgress = progress * 0.9;
                status =
                    'Ana zana da encode frames... '
                    '${(exportProgress * 100).toStringAsFixed(0)}%';
              });
            },
          );
        },
        onFinishProgress: (progress) {
          if (!mounted) return;

          setState(() {
            exportProgress = 0.9 + progress * 0.1;
            status =
                'Ana encode silent MP4... '
                '${(exportProgress * 100).toStringAsFixed(0)}%';
          });
        },
      );

      if (!mounted) return;

      setState(() {
        exportedVideoPath = videoPath;
        exportProgress = 1;
        status =
            'An gama silent Full HD MP4.';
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

  Future<void> _playGeneratedVideo() async {
    final path = exportedVideoPath;

    if (path == null || path.isEmpty || exporting || savingVideo) {
      return;
    }

    try {
      final opened = await _videoExport.openInPlayer(path);

      if (!opened && mounted) {
        _message('Ba a samu video player da zai buɗe MP4 ba.');
      }
    } catch (e) {
      _message('Buɗe bidiyo ya gaza: $e');
    }
  }

  Future<void> _saveGeneratedVideo() async {
    final path = exportedVideoPath;

    if (path == null || path.isEmpty || exporting || savingVideo) {
      return;
    }

    setState(() {
      savingVideo = true;
    });

    try {
      final savedPath = await _videoExport.saveToDownloads(path);

      if (mounted) {
        _message('An ajiye bidiyon a Downloads.');

        setState(() {
          status = 'An ajiye bidiyon: $savedPath';
        });
      }
    } catch (e) {
      _message('Ajiye bidiyo ya gaza: $e');
    } finally {
      if (mounted) {
        setState(() {
          savingVideo = false;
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
                setState(() {
                  aiPlan = null;
                  scene = null;
                  _previewCues = const [];
                  _aiPlanPrompt = null;
                  _aiPlanDuration = null;
                  _aiPlanCharacterCount = null;
                  backgrounds.clear();
                  sceneBackgrounds.clear();
                  exportedVideoPath = null;
                });
              }
            },
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Complete video prompt',
              hintText:
                  'Describe the story, characters, visible actions, objects, duration and locations.',
            ),
          ),

          const SizedBox(height: 12),

           Text(
            'Rubuta labarin da kake so a prompt guda. AI zai tsara tsawon bidiyo, adadin Stickman, scenes, motsi, hulɗar abubuwa da backgrounds. MAFIX yana fitar da bidiyo mara sauti.',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),

          const SizedBox(height: 16),

          FilledButton.icon(
            onPressed: loading || exporting
                ? null
                : generateAndExport,
            icon: const Icon(Icons.movie_creation),
            label: const Text(
              'Generate Full HD Video from Prompt',
            ),
          ),
          const SizedBox(height: 8),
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

          if (exportedVideoPath != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed:
                        savingVideo ? null : _playGeneratedVideo,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play video'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        savingVideo ? null : _saveGeneratedVideo,
                    icon: savingVideo
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          )
                        : const Icon(Icons.download),
                    label: Text(
                      savingVideo ? 'Saving...' : 'Save to Downloads',
                    ),
                  ),
                ),
              ],
            ),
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
          ],

          if (scene != null) ...[
            const SizedBox(height: 20),
            Text(
              '${scene!.characters.length} characters • ${scene!.durationSeconds} seconds',
            ),
            const SizedBox(height: 8),

            AspectRatio(
              aspectRatio: 9 / 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AnimatedBuilder(
                  animation: _previewClock,
                  builder: (context, _) {
                    final elapsedMs =
                        (_previewClock.value * duration * 1000).round();
                    StickmanAiSceneCue? activeCue;
                    for (final cue in _previewCues) {
                      if (elapsedMs >= cue.startMilliseconds &&
                          elapsedMs < cue.endMilliseconds) {
                        activeCue = cue;
                        break;
                      }
                    }
                    final background = activeCue == null
                        ? sceneBackgrounds[0]
                        : sceneBackgrounds[activeCue.index];
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        if (background != null)
                          Image.memory(
                            background,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          )
                        else
                          const ColoredBox(
                            color: Colors.white,
                          ),
                        StickmanRenderer(
                          key: const ValueKey('mafix-live-story-preview'),
                          scene: scene!,
                          aiSceneCues: _previewCues,
                          transparentBackground: true,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Props named by the AI plan; when it names none, objects the prompt says
/// somebody is holding.
String _propsFor(Object? item, String prompt) {
  if (item is Map) {
    final planned =
        (item['props'] ?? item['objects'] ?? '').toString().trim();
    if (planned.isNotEmpty) return planned;
  }
  return StickmanProps.fromPrompt(prompt);
}
