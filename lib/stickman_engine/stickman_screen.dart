import 'package:flutter/material.dart';
import 'prompt_parser.dart';
import 'stickman_models.dart';
import 'stickman_renderer.dart';

/// Standalone screen. It is not connected to or dependent on the old Cartoon Engine.
class StickmanScreen extends StatefulWidget {
  const StickmanScreen({super.key});
  @override
  State<StickmanScreen> createState() => _StickmanScreenState();
}

class _StickmanScreenState extends State<StickmanScreen> {
  final controller = TextEditingController();
  StickmanScene? scene;
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  void createPreview() {
    final prompt = controller.text.trim();
    if (prompt.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rubuta prompt na labarin Stickman.')));
      return;
    }
    setState(() => scene = StickmanPromptParser.parse(prompt));
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Stickman Engine')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Create a Stickman story', style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('Rubuta duk abin da kake son ya faru da English. Ka saka yawan characters da seconds a cikin prompt.'),
      const SizedBox(height: 14),
      TextField(controller: controller, minLines: 4, maxLines: 8, maxLength: 3000,
        decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Your story prompt', hintText: 'Create 3 stickmen. One is sleeping, one wakes him up, and the third talks about education. 30 seconds.')),
      const SizedBox(height: 10),
      FilledButton.icon(onPressed: createPreview, icon: const Icon(Icons.play_arrow), label: const Text('Create preview')),
      if (scene != null) ...[
        const SizedBox(height: 18),
        Text('${scene!.characters.length} characters • ${scene!.durationSeconds} seconds'),
        const SizedBox(height: 8),
        AspectRatio(aspectRatio: 9 / 16, child: ClipRRect(borderRadius: BorderRadius.circular(16), child: StickmanRenderer(scene: scene!))),
        const SizedBox(height: 8),
        const Text('Preview na motsi ne kawai. Ba a kunna English voice ko MP4 export a wannan prototype ba.'),
      ],
    ]),
  );
}
