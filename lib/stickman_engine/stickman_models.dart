import 'package:flutter/material.dart';

enum StickmanAction {
  idle, walk, run, jump, sleep, work, talk, fight, dance, wave, sit, fall,
  point, clap, shrug, think, turn, spin, crouch, kick, punch, crawl, climb,
  push, pull, hug, kneel, salute, laugh, cry, eat, drink, read, phone,
}

class StickmanCharacter {
  const StickmanCharacter({required this.index, required this.color, required this.action, required this.name});
  final int index;
  final Color color;
  final StickmanAction action;
  final String name;
}

class StickmanScene {
  const StickmanScene({required this.prompt, required this.durationSeconds, required this.characters, required this.subtitle});
  final String prompt;
  final int durationSeconds;
  final List<StickmanCharacter> characters;
  final String subtitle;
}
