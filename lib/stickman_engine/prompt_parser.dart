import 'package:flutter/material.dart';
import 'stickman_models.dart';

/// A local, rule-based starter parser. It does not call a paid or remote AI API.
/// It extracts simple intent from English prompts; complex story understanding
/// requires a future free/local language model or a user-provided scene script.
class StickmanPromptParser {
  static StickmanScene parse(String prompt) {
    final p = prompt.toLowerCase();
    final countMatch = RegExp(r'\b([1-8])\s*(?:stick ?man|stick ?men|characters?)\b').firstMatch(p);
    final count = countMatch == null ? 2 : int.parse(countMatch.group(1)!);
    final durationMatch = RegExp(r'\b(\d{1,3})\s*(?:seconds?|secs?)\b').firstMatch(p);
    final duration = (durationMatch == null ? 30 : int.parse(durationMatch.group(1)!)).clamp(5, 120).toInt();
    final actions = _actionsForCharacters(p, count);
    final quote = RegExp(r'["“]([^"”]{2,160})["”]').firstMatch(prompt);
    final subtitle = quote?.group(1) ?? '';
    const colors = [
      0xffe64a4a, 0xff2878d0, 0xff24a36b, 0xffffa629,
      0xff8755c7, 0xffd94f9b, 0xff398b91, 0xff665b4d,
    ];
    return StickmanScene(
      prompt: prompt,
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

  static List<StickmanAction> _actionsForCharacters(String prompt, int count) {
    final segments = prompt.split(RegExp(r'[,.;]|\band\b|\bthen\b'));
    final found = <StickmanAction>[];
    for (final segment in segments) {
      final s = segment.toLowerCase();
      StickmanAction? action;
      if (_has(s, ['sleep', 'sleeping', 'asleep'])) action = StickmanAction.sleep;
      else if (_has(s, ['fight', 'fighting', 'argue', 'arguing', 'punch'])) action = StickmanAction.fight;
      else if (_has(s, ['work', 'working', 'build', 'building', 'clean'])) action = StickmanAction.work;
      else if (_has(s, ['talk', 'talking', 'speak', 'speaking', 'say', 'says'])) action = StickmanAction.talk;
      else if (_has(s, ['run', 'running'])) action = StickmanAction.run;
      else if (_has(s, ['walk', 'walking'])) action = StickmanAction.walk;
      else if (_has(s, ['jump', 'jumping'])) action = StickmanAction.jump;
      else if (_has(s, ['dance', 'dancing'])) action = StickmanAction.dance;
      else if (_has(s, ['wave', 'waving'])) action = StickmanAction.wave;
      else if (_has(s, ['sit', 'sitting'])) action = StickmanAction.sit;
      else if (_has(s, ['fall', 'falling'])) action = StickmanAction.fall;
      if (action != null && !found.contains(action)) found.add(action);
    }
    if (found.isEmpty) found.add(StickmanAction.idle);
    return List.generate(count, (i) => found[i % found.length]);
  }

  static bool _has(String value, List<String> words) => words.any(value.contains);
}
