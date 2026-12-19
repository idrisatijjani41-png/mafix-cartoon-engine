
import 'stickman_dialogue_engine.dart';

class StickmanSubtitleCue {
  const StickmanSubtitleCue({
    required this.text,
    required this.startMilliseconds,
    required this.endMilliseconds,
    required this.speakerIndex,
  });

  final String text;
  final int startMilliseconds;
  final int endMilliseconds;
  final int speakerIndex;
}

class StickmanSubtitleEngine {
  List<StickmanSubtitleCue> createCues(
    List<StickmanDialogueLine> dialogue, {
    required int totalDurationSeconds,
  }) {
    if (dialogue.isEmpty || totalDurationSeconds <= 0) {
      return [];
    }

    final totalWeight = dialogue.fold<int>(
      0,
      (sum, line) => sum + _weight(line.text),
    );

    final totalMs = totalDurationSeconds * 1000;
    var elapsed = 0;

    final cues = <StickmanSubtitleCue>[];

    for (var i = 0; i < dialogue.length; i++) {
      final line = dialogue[i];

      final duration = i == dialogue.length - 1
          ? totalMs - elapsed
          : (totalMs * _weight(line.text) / totalWeight).round();

      final end = (elapsed + duration).clamp(elapsed + 1, totalMs);

      cues.add(StickmanSubtitleCue(
        text: line.text,
        startMilliseconds: elapsed,
        endMilliseconds: end,
        speakerIndex: line.speakerIndex,
      ));

      elapsed = end;
    }

    return cues;
  }

  int _weight(String text) {
    return text.trim().split(RegExp(r'\s+')).length.clamp(2, 30);
  }
}
