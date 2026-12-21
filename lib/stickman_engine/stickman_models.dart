import 'package:flutter/material.dart';

enum StickmanAction {
  idle, walk, run, jump, sleep, work, talk, fight, dance, wave, sit, fall,
  point, clap, shrug, think, turn, spin, crouch, kick, punch, crawl, climb,
  push, pull, hug, kneel, salute, laugh, cry, eat, drink, read, phone,
  pickUp, putDown, open, close, carry, cook, wash, build, throwObject, catchObject,
}

class StickmanCharacter {
  const StickmanCharacter({
    required this.index,
    required this.color,
    required this.action,
    required this.name,
    this.outfit = '',
    this.props = '',
  });
  final int index;
  final Color color;
  final StickmanAction action;
  final String name;
  /// Clothing is opt-in: empty means the default plain black stick figure.
  final String outfit;
  /// Objects explicitly requested by the prompt, e.g. phone, book or bag.
  final String props;
}

class StickmanScene {
  const StickmanScene({required this.prompt, required this.durationSeconds, required this.characters, required this.subtitle});
  final String prompt;
  final int durationSeconds;
  final List<StickmanCharacter> characters;
  final String subtitle;
}

/// Objects a Stickman can hold. They are drawn on the character's real hand
/// position, so a requested phone, book or flag always moves with the arm.
enum StickmanPropKind {
  phone,
  laptop,
  book,
  cup,
  bottle,
  ball,
  flag,
  microphone,
  bag,
}

class StickmanProps {
  static const Map<StickmanPropKind, List<String>> _words = {
    StickmanPropKind.phone: ['phone', 'smartphone', 'mobile', 'waya'],
    StickmanPropKind.laptop: ['laptop', 'computer', 'kwamfuta'],
    StickmanPropKind.book: ['book', 'littafi', 'notebook'],
    StickmanPropKind.cup: ['cup', 'mug', 'coffee', 'tea', 'kofi'],
    StickmanPropKind.bottle: ['bottle', 'kwalba'],
    StickmanPropKind.ball: ['ball', 'ƙwallo', 'kwallo'],
    StickmanPropKind.flag: ['flag', 'tuta'],
    StickmanPropKind.microphone: ['microphone', 'mic'],
    StickmanPropKind.bag: ['bag', 'backpack', 'jaka'],
  };

  /// Every prop named in [text]. A phone always comes first so it is the one
  /// raised to the ear while the character speaks.
  static List<StickmanPropKind> detectAll(String text) {
    final lower = text.toLowerCase();
    final found = <StickmanPropKind>[];

    for (final entry in _words.entries) {
      if (entry.value.any(lower.contains)) found.add(entry.key);
    }

    found.sort((a, b) {
      if (a == StickmanPropKind.phone) return -1;
      if (b == StickmanPropKind.phone) return 1;
      return 0;
    });

    return found;
  }

  /// Fallback used only when the AI plan names no props: objects that the
  /// prompt says somebody is holding or carrying.
  static String fromPrompt(String prompt) {
    final matches = RegExp(
      r'(?:holding|holds|hold|carrying|carries|riƙe|rike)\s+([^.,;]{1,40})',
      caseSensitive: false,
    ).allMatches(prompt);

    return matches.map((m) => m.group(1) ?? '').join(' ');
  }
}
