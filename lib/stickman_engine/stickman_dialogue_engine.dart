
class StickmanDialogueLine {
  const StickmanDialogueLine({
    required this.speakerIndex,
    required this.text,
    required this.sequence,
  });

  final int speakerIndex;
  final String text;
  final int sequence;
}

class StickmanDialogueEngine {
  List<StickmanDialogueLine> extract(
    String prompt, {
    int characterCount = 2,
  }) {
    if (characterCount < 1) characterCount = 1;

    final lines = <StickmanDialogueLine>[];
    final pattern = RegExp(r'''["“]([^"”]+)["”]''');

    var sequence = 0;

    for (final match in pattern.allMatches(prompt)) {
      final spokenText = (match.group(1) ?? '').trim();
      if (spokenText.isEmpty) continue;

      final before = prompt.substring(0, match.start);

      final label = RegExp(
        r'(?:character|stickman|person)\s*(\d+)\s*:\s*$',
        caseSensitive: false,
      ).firstMatch(before);

      var speaker = sequence % characterCount;

      if (label != null) {
        final number = int.tryParse(label.group(1) ?? '');
        if (number != null) {
          speaker = (number - 1).clamp(0, characterCount - 1);
        }
      }

      lines.add(StickmanDialogueLine(
        speakerIndex: speaker,
        text: spokenText,
        sequence: sequence,
      ));

      sequence++;
    }

    return lines;
  }
}
