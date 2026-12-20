
import 'package:flutter/material.dart';
import 'stickman_models.dart';

class StickmanStoryBeat {
  const StickmanStoryBeat({
    required this.description,
    required this.action,
    required this.characterIndex,
    required this.durationWeight,
  });

  final String description;
  final StickmanAction action;
  final int characterIndex;
  final int durationWeight;
}

class StickmanStoryPlan {
  const StickmanStoryPlan({
    required this.originalPrompt,
    required this.characterCount,
    required this.durationSeconds,
    required this.characters,
    required this.beats,
  });

  final String originalPrompt;
  final int characterCount;
  final int durationSeconds;
  final List<StickmanCharacter> characters;
  final List<StickmanStoryBeat> beats;
}

class StickmanStoryEngine {
  static const List<Color> _colors = [
    Color(0xFFEF5350),
    Color(0xFF42A5F5),
    Color(0xFFFFCA28),
    Color(0xFF66BB6A),
    Color(0xFFAB47BC),
    Color(0xFFFF7043),
    Color(0xFF26A69A),
    Color(0xFF8D6E63),
  ];

  StickmanStoryPlan createPlan(String prompt) {
    final text = prompt.trim();
    final count = _readCharacterCount(text);
    final duration = _readDuration(text);
    final sentences = _splitIntoBeats(text);

    final beats = <StickmanStoryBeat>[];

    for (var i = 0; i < sentences.length; i++) {
      beats.add(StickmanStoryBeat(
        description: sentences[i],
        action: _detectAction(sentences[i]),
        characterIndex: _detectCharacter(sentences[i], count, i),
        durationWeight: 1,
      ));
    }

    final characters = List.generate(
      count,
      (i) => StickmanCharacter(
        index: i,
        color: _colors[i % _colors.length],
        action: StickmanAction.idle,
        name: 'Character ${i + 1}',
      ),
    );

    return StickmanStoryPlan(
      originalPrompt: text,
      characterCount: count,
      durationSeconds: duration,
      characters: characters,
      beats: beats.isEmpty
          ? [
              const StickmanStoryBeat(
                description: 'Characters stand in the scene.',
                action: StickmanAction.idle,
                characterIndex: 0,
                durationWeight: 1,
              )
            ]
          : beats,
    );
  }

  int _readCharacterCount(String text) {
    final match = RegExp(
      r'(\d+)\s*(?:stickmen|stickman|characters|character|people)',
      caseSensitive: false,
    ).firstMatch(text);

    final count = int.tryParse(match?.group(1) ?? '') ?? 2;
    return count.clamp(1, 8);
  }

  int _readDuration(String text) {
    final match = RegExp(
      r'(\d+)\s*(seconds?|secs?|minutes?|mins?)',
      caseSensitive: false,
    ).firstMatch(text);

    if (match == null) return 30;

    final amount = int.tryParse(match.group(1)!) ?? 30;
    final unit = match.group(2)!.toLowerCase();
    final seconds = unit.startsWith('min') ? amount * 60 : amount;

    return seconds.clamp(5, 180);
  }

  List<String> _splitIntoBeats(String text) {
    final cleaned = text
        .replaceAll(
          RegExp(r'\b\d+\s*(seconds?|secs?|minutes?|mins?)\b',
              caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(r'\b\d+\s*(stickmen?|characters?|people)\b',
              caseSensitive: false),
          ' ',
        );

    return cleaned
        .split(RegExp(
          r'[.!?;\n]+|\bthen\b|\bafter that\b|\bnext\b',
          caseSensitive: false,
        ))
        .map((e) => e.trim())
        .where((e) => e.length > 2)
        .take(20)
        .toList();
  }

  StickmanAction _detectAction(String text) {
    final value = text.toLowerCase();

    if (value.contains('sleep')) return StickmanAction.sleep;
    if (value.contains('run')) return StickmanAction.run;
    if (value.contains('walk')) return StickmanAction.walk;
    if (value.contains('jump')) return StickmanAction.jump;
    if (value.contains('fight') || value.contains('argue')) {
      return StickmanAction.fight;
    }
    if (value.contains('dance')) return StickmanAction.dance;
    if (value.contains('work') || value.contains('study')) {
      return StickmanAction.work;
    }
    if (value.contains('talk') || value.contains('speak')) {
      return StickmanAction.talk;
    }
    if (value.contains('fall')) return StickmanAction.fall;
    if (value.contains('sit')) return StickmanAction.sit;
    if (value.contains('wave')) return StickmanAction.wave;

    return StickmanAction.idle;
  }

  int _detectCharacter(String text, int count, int fallback) {
    final match = RegExp(
      r'(?:character|stickman|person)\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(text);

    if (match != null) {
      final number = int.tryParse(match.group(1) ?? '');
      if (number != null) return (number - 1).clamp(0, count - 1);
    }

    if (text.toLowerCase().contains('everyone')) return -1;

    return fallback % count;
  }
}
