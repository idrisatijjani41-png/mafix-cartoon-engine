
import 'stickman_models.dart';

class StickmanAiActionCue {
  const StickmanAiActionCue({
    required this.characterIndex,
    required this.action,
    this.position = '',
    this.emotion = '',
  });

  final int characterIndex;
  final StickmanAction action;

  /// AI position instruction, for example left, center, right,
  /// foreground, background, near the door.
  final String position;

  /// AI emotion instruction, for example happy, sad, angry.
  final String emotion;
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
        .take(8)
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

      result.add(
        StickmanAiActionCue(
          characterIndex: characterIndex,
          action: action,
          position: position,
          emotion: emotion,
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
    if (action.contains('fall')) return StickmanAction.fall;
    if (action.contains('work')) return StickmanAction.work;

    if (action.contains('talk') ||
        action.contains('speak')) {
      return StickmanAction.talk;
    }

    return StickmanAction.idle;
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
