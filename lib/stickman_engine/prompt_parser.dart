import 'package:flutter/material.dart';
import 'stickman_models.dart';

/// Local prompt fallback used when the Worker omits a duration or character list.
/// The AI plan remains authoritative whenever it returns valid values.
class StickmanPromptParser {
  static StickmanScene parse(String prompt) {
    final text = prompt.trim();
    final lower = text.toLowerCase();
    final countMatch = RegExp(
      r'\b([1-8])\s*(?:stick\s?man|stick\s?men|characters?|people|mutane)\b',
      caseSensitive: false,
    ).firstMatch(lower);
    final count = (int.tryParse(countMatch?.group(1) ?? '') ?? 2)
        .clamp(1, 6)
        .toInt();

    final duration = readDuration(text) ?? 30;
    final actions = _actionsForCharacters(lower, count);
    final quote = RegExp(r'["“]([^"”]{2,160})["”]').firstMatch(text);
    final subtitle = quote?.group(1) ?? '';
    const colors = [
      0xffe64a4a, 0xff2878d0, 0xff24a36b, 0xffffa629,
      0xff8755c7, 0xffd94f9b, 0xff398b91, 0xff665b4d,
    ];

    return StickmanScene(
      prompt: text,
      durationSeconds: duration,
      subtitle: subtitle,
      characters: List.generate(count, (i) => StickmanCharacter(
        index: i,
        color: Color(colors[i % colors.length]),
        action: actions[i],
        name: 'Stickman ${i + 1}',
      )),
    );
  }

  static int? readDuration(String prompt) {
    final match = RegExp(
      r'\b(\d{1,3})[\s-]*(seconds?|secs?|s|minutes?|mins?|m|dakiku|dakika|minti|mintuna)\b',
      caseSensitive: false,
    ).firstMatch(prompt.toLowerCase());
    if (match == null) return null;

    final amount = int.tryParse(match.group(1) ?? '');
    if (amount == null) return null;
    final unit = (match.group(2) ?? '').toLowerCase();
    final isMinutes = unit.startsWith('m') ||
        unit == 'dakika' || unit == 'minti' || unit == 'mintuna';
    return (isMinutes ? amount * 60 : amount).clamp(5, 300).toInt();
  }

  static List<StickmanAction> _actionsForCharacters(String prompt, int count) {
    final segments = prompt.split(RegExp(r'[,.;]|\band\b|\bthen\b'));
    final found = <StickmanAction>[];
    for (final segment in segments) {
      final s = segment.toLowerCase();
      StickmanAction? action;
      if (_has(s, ['sleep', 'sleeping', 'asleep', 'barci'])) action = StickmanAction.sleep;
      else if (_has(s, ['fight', 'fighting', 'argue', 'arguing', 'punch', 'yaki'])) action = StickmanAction.fight;
      else if (_has(s, ['work', 'working', 'build', 'building', 'clean'])) action = StickmanAction.work;
      else if (_has(s, ['talk', 'talking', 'speak', 'speaking', 'say', 'says', 'magana'])) action = StickmanAction.talk;
      else if (_has(s, ['run', 'running', 'gudu'])) action = StickmanAction.run;
      else if (_has(s, ['walk', 'walking', 'tafiya'])) action = StickmanAction.walk;
      else if (_has(s, ['jump', 'jumping', 'tsalle'])) action = StickmanAction.jump;
      else if (_has(s, ['dance', 'dancing', 'rawa'])) action = StickmanAction.dance;
      else if (_has(s, ['wave', 'waving'])) action = StickmanAction.wave;
      else if (_has(s, ['sit', 'sitting', 'zauna'])) action = StickmanAction.sit;
      else if (_has(s, ['fall', 'falling', 'fadi'])) action = StickmanAction.fall;
      if (action != null && !found.contains(action)) found.add(action);
    }
    if (found.isEmpty) found.add(StickmanAction.idle);
    return List.generate(count, (i) => found[i % found.length]);
  }

  static bool _has(String value, List<String> words) => words.any(value.contains);
}
