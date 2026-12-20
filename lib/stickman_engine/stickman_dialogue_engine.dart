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
  static final RegExp _quoted = RegExp(r'''["“]([^"”]+)["”]''');

  static final RegExp _label = RegExp(
    r'(?:character|stickman|person|speaker)\s*(\d+)\s*(?:says|said)?\s*:?\s*$',
    caseSensitive: false,
  );

  List<StickmanDialogueLine> extract(
    String prompt, {
    int characterCount = 2,
  }) {
    if (characterCount < 1) characterCount = 1;

    final lines = <StickmanDialogueLine>[];
    var sequence = 0;

    for (final match in _quoted.allMatches(prompt)) {
      final spokenText = (match.group(1) ?? '').trim();
      if (spokenText.isEmpty) continue;

      final before = prompt.substring(0, match.start);
      final label = _label.firstMatch(before);

      var speaker = sequence % characterCount;

      if (label != null) {
        final number = int.tryParse(label.group(1) ?? '');
        if (number != null) {
          speaker = number - 1;
        }
      }

      lines.add(StickmanDialogueLine(
        speakerIndex: _validSpeaker(speaker, characterCount),
        text: spokenText,
        sequence: sequence,
      ));

      sequence++;
    }

    return lines;
  }

  /// Makes sure no line points to a Stickman that does not exist.
  List<StickmanDialogueLine> validate(
    List<StickmanDialogueLine> lines,
    int characterCount,
  ) {
    if (characterCount < 1) characterCount = 1;

    return [
      for (final line in lines)
        StickmanDialogueLine(
          speakerIndex: _validSpeaker(line.speakerIndex, characterCount),
          text: line.text,
          sequence: line.sequence,
        ),
    ];
  }

  int _validSpeaker(int speaker, int count) {
    if (speaker < 0) return 0;
    if (speaker >= count) return count - 1;
    return speaker;
  }
}
