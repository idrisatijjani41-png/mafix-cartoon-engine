
import 'dart:math' as math;

import 'stickman_models.dart';

/// One timed step of a character's performance inside a scene.
class StickmanAiBeat {
  const StickmanAiBeat({
    required this.startSeconds,
    required this.action,
    this.toX,
    this.emotion = '',
    this.object = '',
    this.target = '',
    this.detail = '',
  });

  /// Seconds after the scene started.
  final double startSeconds;
  final StickmanAction action;

  /// Target horizontal position (0 = far left, 1 = far right) reached by the
  /// end of this beat. Null keeps the character where it is.
  final double? toX;
  final String emotion;
  final String object;
  final String target;
  final String detail;
}

/// Where a character is and what it is doing at one moment.
class StickmanResolvedBeat {
  const StickmanResolvedBeat({
    required this.x,
    required this.facing,
    required this.action,
    required this.previousAction,
    required this.secondsInBeat,
    required this.emotion,
    this.object = '',
    this.target = '',
    this.detail = '',
  });

  final double x;
  final double facing;
  final StickmanAction action;
  final StickmanAction previousAction;
  final double secondsInBeat;
  final String emotion;
  final String object;
  final String target;
  final String detail;
}

class StickmanAiActionCue {
  const StickmanAiActionCue({
    required this.characterIndex,
    required this.action,
    this.position = '',
    this.emotion = '',
    this.startX,
    this.beats = const [],
  });

  final int characterIndex;
  final StickmanAction action;

  /// AI position instruction, for example left, center, right,
  /// foreground, background, near the door.
  final String position;

  /// AI emotion instruction, for example happy, sad, angry.
  final String emotion;

  /// Starting horizontal position 0..1, when the AI supplied one.
  final double? startX;

  /// Timed performance. Empty means one static action for the whole scene.
  final List<StickmanAiBeat> beats;

  bool get hasTimeline => beats.isNotEmpty && startX != null;

  /// Resolves position, facing and action at [seconds] into the scene.
  StickmanResolvedBeat resolve(double seconds, double sceneSeconds) {
    var x = startX ?? 0.5;
    var facing = 1.0;
    var previous = beats.isEmpty ? action : StickmanAction.idle;

    for (var i = 0; i < beats.length; i++) {
      final beat = beats[i];
      final end = i + 1 < beats.length
          ? beats[i + 1].startSeconds
          : sceneSeconds;
      final target = beat.toX ?? x;
      final moves = (target - x).abs() > 0.005;
      final length = math.max(0.001, end - beat.startSeconds);

      if (seconds < end || i == beats.length - 1) {
        final progress =
            ((seconds - beat.startSeconds) / length).clamp(0.0, 1.0);
        final eased = progress * progress * (3 - 2 * progress);
        final current = moves ? x + (target - x) * (0.35 * progress + 0.65 * eased) : x;
        if (moves) facing = target >= x ? 1.0 : -1.0;
        return StickmanResolvedBeat(
          x: current,
          facing: facing,
          action: beat.action,
          previousAction: previous,
          secondsInBeat: math.max(0.0, seconds - beat.startSeconds),
          emotion: beat.emotion,
          object: beat.object,
          target: beat.target,
          detail: beat.detail,
        );
      }

      if (moves) facing = target >= x ? 1.0 : -1.0;
      x = target;
      previous = beat.action;
    }

    return StickmanResolvedBeat(
      x: x,
      facing: facing,
      action: action,
      previousAction: action,
      secondsInBeat: seconds,
      emotion: '',
      object: '',
      target: '',
      detail: '',
    );
  }
}

class StickmanAiDialogueCue {
  const StickmanAiDialogueCue({
    required this.speakerIndex,
    required this.text,
    required this.startMilliseconds,
    required this.endMilliseconds,
  });

  final int speakerIndex;
  final String text;
  final int startMilliseconds;
  final int endMilliseconds;
}

class StickmanAiSceneCue {
  const StickmanAiSceneCue({
    required this.index,
    required this.startMilliseconds,
    required this.endMilliseconds,
    required this.location,
    required this.backgroundPrompt,
    required this.camera,
    required this.lighting,
    required this.actions,
    required this.dialogue,
  });

  final int index;
  final int startMilliseconds;
  final int endMilliseconds;
  final String location;
  final String backgroundPrompt;
  final String camera;
  final String lighting;
  final List<StickmanAiActionCue> actions;
  final List<StickmanAiDialogueCue> dialogue;
}

class StickmanAiSceneEngine {
  List<StickmanAiSceneCue> parsePlan(
    Map<String, dynamic> plan, {
    required int totalDurationSeconds,
    required int characterCount,
  }) {
    if (totalDurationSeconds < 1) {
      throw ArgumentError('Duration bai dace ba.');
    }

    if (characterCount < 1 || characterCount > 6) {
      throw ArgumentError(
        'Character count dole ya kasance 1 zuwa 6.',
      );
    }

    final rawCharacters = plan['characters'];
    final rawScenes = plan['scenes'];

    if (rawCharacters is! List || rawScenes is! List) {
      throw const FormatException(
        'AI plan bai ƙunshi characters da scenes ba.',
      );
    }

    final characterIndexes = <String, int>{};

    for (var i = 0; i < rawCharacters.length; i++) {
      if (i >= characterCount) break;

      final character = rawCharacters[i];
      if (character is! Map) continue;

      final id = _readText(character['id'], '');

      if (id.isNotEmpty) {
        characterIndexes[id] = i;
      }
    }

    final scenes = rawScenes
        .whereType<Map>()
        .take(40)
        .toList();

    if (scenes.isEmpty) {
      throw const FormatException(
        'AI bai samar da scene ba.',
      );
    }

    final result = <StickmanAiSceneCue>[];

    final totalMilliseconds = totalDurationSeconds * 1000;
    var elapsedMilliseconds = 0;

    for (var i = 0; i < scenes.length; i++) {
      final rawScene = scenes[i];

      final remainingScenes = scenes.length - i - 1;
      final remainingMilliseconds =
          totalMilliseconds - elapsedMilliseconds;

      final suggestedSeconds =
          _readInt(rawScene['duration_seconds'], 1);

      final suggestedMilliseconds = suggestedSeconds * 1000;

      final minimumForRemaining = remainingScenes * 1000;

      final maximumCurrentDuration =
          remainingMilliseconds - minimumForRemaining;

      final sceneDuration = i == scenes.length - 1
          ? remainingMilliseconds
          : suggestedMilliseconds
              .clamp(1000, maximumCurrentDuration)
              .toInt();

      final sceneEnd = elapsedMilliseconds + sceneDuration;

      final actions = _parseActions(
        rawScene['characters'],
        characterIndexes,
      );

      final dialogue = _parseDialogue(
        rawScene['dialogue'],
        characterIndexes,
        elapsedMilliseconds,
        sceneEnd,
      );

      result.add(
        StickmanAiSceneCue(
          index: i,
          startMilliseconds: elapsedMilliseconds,
          endMilliseconds: sceneEnd,
          location: _readText(
            rawScene['location'],
            'Story location',
          ),
          backgroundPrompt: _readText(
            rawScene['background_prompt'],
            '',
          ),
          camera: _readText(
            rawScene['camera'],
            'Static cinematic camera',
          ),
          lighting: _readText(
            rawScene['lighting'],
            'Soft cinematic lighting',
          ),
          actions: actions,
          dialogue: dialogue,
        ),
      );

      elapsedMilliseconds = sceneEnd;
    }

    return result;
  }

  List<StickmanAiActionCue> _parseActions(
    dynamic rawActions,
    Map<String, int> characterIndexes,
  ) {
    if (rawActions is! List) return [];

    final result = <StickmanAiActionCue>[];

    for (final item in rawActions) {
      if (item is! Map) continue;

      final characterId =
          _readText(item['character_id'], '');

      final characterIndex = characterIndexes[characterId];

      if (characterIndex == null) continue;

      final action = _mapAction(
        _readText(item['action'], ''),
      );

      final position = _readText(
        item['position'],
        '',
      );

      final emotion = _readText(
        item['emotion'],
        '',
      );

      final startX = _readFraction(item['start_x']) ??
          _fractionFromText(position);

      final beats = <StickmanAiBeat>[];
      final rawBeats = item['beats'];

      if (rawBeats is List) {
        for (final raw in rawBeats.whereType<Map>()) {
          final t = raw['t'] ?? raw['start'] ?? raw['time'];
          final seconds = t is num
              ? t.toDouble()
              : double.tryParse(t?.toString() ?? '');

          if (seconds == null || seconds < 0) continue;

          beats.add(
            StickmanAiBeat(
              startSeconds: seconds,
              action: _mapAction(_readText(raw['action'], '')),
              toX: _readFraction(raw['to_x']),
              emotion: _readText(raw['emotion'], emotion),
              object: _readText(raw['object'], ''),
              target: _readText(raw['target'], ''),
              detail: _readText(raw['detail'], ''),
            ),
          );
        }

        beats.sort(
          (a, b) => a.startSeconds.compareTo(b.startSeconds),
        );
      }

      result.add(
        StickmanAiActionCue(
          characterIndex: characterIndex,
          action: action,
          position: position,
          emotion: emotion,
          startX: beats.isEmpty ? null : (startX ?? 0.5),
          beats: beats,
        ),
      );
    }

    return result;
  }

  List<StickmanAiDialogueCue> _parseDialogue(
    dynamic rawDialogue,
    Map<String, int> characterIndexes,
    int sceneStart,
    int sceneEnd,
  ) {
    if (rawDialogue is! List) return [];

    final validLines = rawDialogue
        .whereType<Map>()
        .where(
          (line) =>
              _readText(line['text'], '').isNotEmpty,
        )
        .toList();

    if (validLines.isEmpty) return [];

    final weights = validLines.map((line) {
      return _wordWeight(
        _readText(line['text'], ''),
      );
    }).toList();

    final totalWeight =
        weights.fold<int>(0, (sum, weight) => sum + weight);

    if (totalWeight == 0) return [];

    final sceneDuration = sceneEnd - sceneStart;
    var elapsed = sceneStart;

    final result = <StickmanAiDialogueCue>[];

    for (var i = 0; i < validLines.length; i++) {
      final line = validLines[i];

      final speakerId =
          _readText(line['speaker_id'], '');

      final speakerIndex = characterIndexes[speakerId];

      if (speakerIndex == null) continue;

      final remaining = sceneEnd - elapsed;

      if (remaining < 1) break;

      final cueDuration = i == validLines.length - 1
          ? remaining
          : (sceneDuration * weights[i] / totalWeight)
              .round()
              .clamp(1, remaining)
              .toInt();

      final end = (elapsed + cueDuration)
          .clamp(elapsed + 1, sceneEnd)
          .toInt();

      result.add(
        StickmanAiDialogueCue(
          speakerIndex: speakerIndex,
          text: _readText(line['text'], ''),
          startMilliseconds: elapsed,
          endMilliseconds: end,
        ),
      );

      elapsed = end;
    }

    return result;
  }

  StickmanAction _mapAction(String value) {
    final action = value.toLowerCase();

    if (action.contains('run')) return StickmanAction.run;
    if (action.contains('walk')) return StickmanAction.walk;
    if (action.contains('jump')) return StickmanAction.jump;
    if (action.contains('sleep')) return StickmanAction.sleep;
    if (action.contains('dance')) return StickmanAction.dance;
    if (action.contains('fight')) return StickmanAction.fight;
    if (action.contains('wave')) return StickmanAction.wave;
    if (action.contains('sit')) return StickmanAction.sit;
    if (action.contains('point')) return StickmanAction.point;
    if (action.contains('clap')) return StickmanAction.clap;
    if (action.contains('shrug')) return StickmanAction.shrug;
    if (action.contains('think') || action.contains('ponder')) {
      return StickmanAction.think;
    }
    if (action.contains('fall')) return StickmanAction.fall;
    if (action.contains('spin')) return StickmanAction.spin;
    if (action.contains('turn') || action.contains('rotate')) return StickmanAction.turn;
    if (action.contains('crouch') || action.contains('duck')) return StickmanAction.crouch;
    if (action.contains('kick')) return StickmanAction.kick;
    if (action.contains('punch')) return StickmanAction.punch;
    if (action.contains('crawl')) return StickmanAction.crawl;
    if (action.contains('climb')) return StickmanAction.climb;
    if (action.contains('push')) return StickmanAction.push;
    if (action.contains('pull')) return StickmanAction.pull;
    if (action.contains('hug')) return StickmanAction.hug;
    if (action.contains('kneel')) return StickmanAction.kneel;
    if (action.contains('salute')) return StickmanAction.salute;
    if (action.contains('laugh')) return StickmanAction.laugh;
    if (action.contains('cry')) return StickmanAction.cry;
    if (action.contains('eat')) return StickmanAction.eat;
    if (action.contains('drink')) return StickmanAction.drink;
    if (action.contains('read')) return StickmanAction.read;
    if (action.contains('phone') || action.contains('call')) return StickmanAction.phone;
    if (action.contains('pick_up') || action.contains('pickup')) {
      return StickmanAction.pickUp;
    }
    if (action.contains('put_down') || action.contains('putdown')) {
      return StickmanAction.putDown;
    }
    if (action.contains('open')) return StickmanAction.open;
    if (action.contains('close')) return StickmanAction.close;
    if (action.contains('carry')) return StickmanAction.carry;
    if (action.contains('cook')) return StickmanAction.cook;
    if (action.contains('wash')) return StickmanAction.wash;
    if (action.contains('build')) return StickmanAction.build;
    if (action.contains('throw')) return StickmanAction.throwObject;
    if (action.contains('catch')) return StickmanAction.catchObject;
    if (action.contains('push')) return StickmanAction.push;
    if (action.contains('pull')) return StickmanAction.pull;
    if (action.contains('work')) return StickmanAction.work;

    if (action.contains('talk') ||
        action.contains('speak')) {
      return StickmanAction.talk;
    }

    return StickmanAction.idle;
  }

  double? _readFraction(dynamic value) {
    final number = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');

    if (number == null) return null;

    return number.clamp(0.06, 0.94).toDouble();
  }

  double? _fractionFromText(String position) {
    final v = position.toLowerCase();

    if (v.contains('far left')) return 0.10;
    if (v.contains('far right')) return 0.90;
    if (v.contains('left')) return 0.22;
    if (v.contains('right')) return 0.78;
    if (v.contains('center') || v.contains('middle')) return 0.50;

    return null;
  }

  int _wordWeight(String value) {
    final words = value.trim().split(RegExp(r'\s+'));
    return words.length.clamp(1, 40).toInt();
  }

  int _readInt(dynamic value, int fallback) {
    if (value is num) return value.toInt();

    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  String _readText(dynamic value, String fallback) {
    final text = value?.toString().trim() ?? '';

    return text.isEmpty ? fallback : text;
  }
}
