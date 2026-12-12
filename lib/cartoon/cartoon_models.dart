
import 'dart:convert';

/// Shared JSON helpers.
String _string(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  return value.toString();
}

double _double(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? fallback;
}

int _int(dynamic value, [int fallback = 0]) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

bool _bool(dynamic value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
      return true;
    }
    if (normalized == 'false' || normalized == '0' || normalized == 'no') {
      return false;
    }
  }
  return fallback;
}

Map<String, dynamic> _map(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((key, value) => MapEntry(key.toString(), value));
  }
  return <String, dynamic>{};
}

List<dynamic> _list(dynamic value) => value is List ? value : <dynamic>[];

List<dynamic> _timelineSegments(Map<String, dynamic> value) {
  final data = _map(value['data']);
  final timeline = value['timeline'] ?? data['timeline'];
  if (timeline is List) return timeline;
  final timelineMap = _map(timeline);
  return _list(
    value['segments'] ??
        value['dialogue_segments'] ??
        data['segments'] ??
        data['dialogue_segments'] ??
        timelineMap['segments'] ??
        timelineMap['dialogue_segments'],
  );
}

/// Lip-sync point for one character.
class MouthPoint {
  final double t;
  final String state;

  const MouthPoint({required this.t, required this.state});

  factory MouthPoint.fromJson(Map<String, dynamic> json) => MouthPoint(
        t: _double(json['t'] ?? json['time'] ?? json['timestamp']),
        state: _string(json['state'] ?? json['mouth'] ?? json['shape'], 'closed').toLowerCase(),
      );

  Map<String, dynamic> toJson() => {'t': t, 'state': state};
}

/// One dialogue/audio segment.
class CartoonSegment {
  final String id;
  final String speakerId;
  final String speakerName;
  final String text;
  final double start;
  final double end;
  final Map<String, dynamic> raw;

  const CartoonSegment({
    required this.id,
    required this.speakerId,
    required this.speakerName,
    required this.text,
    required this.start,
    required this.end,
    this.raw = const {},
  });

  factory CartoonSegment.fromJson(Map<String, dynamic> json) {
    final start = _double(json['start'] ?? json['start_seconds'] ?? json['start_time']);
    final end = _double(json['end'] ?? json['end_seconds'] ?? json['end_time']);
    final id = _string(json['id'] ?? json['segment_id']);
    if (id.isEmpty || !start.isFinite || !end.isFinite || start < 0 || end <= start) {
      throw const FormatException(
        'Timeline segment must have an ID and valid start/end times.',
      );
    }
    return CartoonSegment(
      id: id,
      speakerId: _string(json['speaker_id'] ?? json['speakerId'] ?? json['speaker']),
      speakerName: _string(json['speaker_name'] ?? json['speakerName'] ?? json['speaker']),
      text: _string(json['text'] ?? json['transcript'] ?? json['dialogue']),
      start: start,
      end: end,
      raw: Map<String, dynamic>.from(json),
    );
  }

  double get duration => (end - start).clamp(0, double.infinity).toDouble();

  Map<String, dynamic> toJson() => {
        ...raw,
        'id': id,
        'speaker_id': speakerId,
        'speaker_name': speakerName,
        'text': text,
        'start': start,
        'end': end,
      };
}

/// Character information returned by the Worker.
class CartoonCharacter {
  final String id;
  final String name;
  final String description;
  final String speakerId;
  final String speakerRole;
  final String imageUrl;
  final String imagePath;
  final String imageBase64;
  final Map<String, dynamic> raw;

  const CartoonCharacter({
    required this.id,
    required this.name,
    this.description = '',
    this.speakerId = '',
    this.speakerRole = '',
    this.imageUrl = '',
    this.imagePath = '',
    this.imageBase64 = '',
    this.raw = const {},
  });

  factory CartoonCharacter.fromJson(Map<String, dynamic> json) => CartoonCharacter(
        id: _string(json['id'] ?? json['character_id']),
        name: _string(json['name'] ?? json['character_name'], 'Character'),
        description: _string(json['description'] ?? json['visual_description']),
        speakerId: _string(json['speaker_id'] ?? json['speakerId']),
        speakerRole: _string(json['speaker_role'] ?? json['speakerRole'] ?? json['role']),
        imageUrl: _string(json['image_url'] ?? json['image'] ?? json['url']),
        imagePath: _string(json['image_path'] ?? json['local_path'] ?? json['path']),
        imageBase64: _string(json['image_base64'] ?? json['base64']),
        raw: Map<String, dynamic>.from(json),
      );

  CartoonCharacter copyWith({String? imagePath, String? imageUrl}) => CartoonCharacter(
        id: id,
        name: name,
        description: description,
        speakerId: speakerId,
        speakerRole: speakerRole,
        imageUrl: imageUrl ?? this.imageUrl,
        imagePath: imagePath ?? this.imagePath,
        imageBase64: imageBase64,
        raw: raw,
      );

  Map<String, dynamic> toJson() => {
        ...raw,
        'id': id,
        'name': name,
        'description': description,
        'speaker_id': speakerId,
        'speaker_role': speakerRole,
        'image_url': imageUrl,
        'image_path': imagePath,
        'image_base64': imageBase64,
      };
}

/// Job output information.
class CartoonOutput {
  final String jobId;
  final String status;
  final double durationSeconds;
  final List<CartoonSegment> segments;
  final List<CartoonCharacter> characters;
  final Map<String, dynamic> raw;

  const CartoonOutput({
    required this.jobId,
    this.status = '',
    this.durationSeconds = 0,
    this.segments = const [],
    this.characters = const [],
    this.raw = const {},
  });

  factory CartoonOutput.fromJson(Map<String, dynamic> json) {
    final data = _map(json['data']);
    final segmentItems = _timelineSegments(json);
    final characterItems = _list(
      json['characters'] ?? json['cast'] ?? data['characters'] ?? data['cast'],
    );
    if (segmentItems.any((item) => item is! Map)) {
      throw const FormatException('Timeline contains an invalid segment.');
    }
    return CartoonOutput(
      jobId: _string(json['job_id'] ?? json['id'] ?? data['job_id'] ?? data['id']),
      status: _string(json['status'] ?? data['status']),
      durationSeconds: _double(
        json['duration_seconds'] ??
            json['target_seconds'] ??
            data['duration_seconds'] ??
            data['target_seconds'],
      ),
      segments: segmentItems.whereType<Map>().map((item) => CartoonSegment.fromJson(_map(item))).toList(),
      characters: characterItems.whereType<Map>().map((item) => CartoonCharacter.fromJson(_map(item))).toList(),
      raw: Map<String, dynamic>.from(json),
    );
  }
}

/// A character still image saved on the device.
class SavedStill {
  final String characterId;
  final String characterName;
  final String localPath;
  final String imageUrl;
  final String imageBase64;
  final String role;
  final String sceneUrl;

  const SavedStill({
    required this.characterId,
    required this.characterName,
    required this.localPath,
    this.imageUrl = '',
    this.imageBase64 = '',
    this.role = '',
    this.sceneUrl = '',
  });

  factory SavedStill.fromJson(Map<String, dynamic> json) => SavedStill(
        characterId: _string(json['character_id'] ?? json['id']),
        characterName: _string(json['character_name'] ?? json['name']),
        localPath: _string(json['local_path'] ?? json['image_path'] ?? json['path']),
        imageUrl: _string(json['image_url'] ?? json['url']),
        imageBase64: _string(json['image_base64'] ?? json['base64']),
        role: _string(json['role']),
        sceneUrl: _string(json['scene_url']),
      );

  Map<String, dynamic> toJson() => {
        'character_id': characterId,
        'character_name': characterName,
        'local_path': localPath,
        'image_url': imageUrl,
        'image_base64': imageBase64,
        'role': role,
        'scene_url': sceneUrl,
      };
}

/// Result returned by the still-image generation request.
class StillsResult {
  final bool ok;
  final List<SavedStill> stills;
  final List<String> missingCharacterIds;
  final String message;
  final Map<String, dynamic> raw;

  const StillsResult({required this.ok, this.stills = const [], this.missingCharacterIds = const [], this.message = '', this.raw = const {}});

  factory StillsResult.fromJson(Map<String, dynamic> json) {
    final data = _map(json['data']);
    final rawStills = json['stills'] ??
        json['images'] ??
        json['results'] ??
        data['stills'] ??
        data['images'] ??
        data['results'] ??
        (json.containsKey('character_id') ? json : null) ??
        (data.containsKey('character_id') ? data : null);
    final stillItems = rawStills is Map ? [rawStills] : _list(rawStills);
    final missingItems = _list(
      json['missing'] ??
          json['missing_character_ids'] ??
          data['missing'] ??
          data['missing_character_ids'],
    );
    if (stillItems.any((item) => item is! Map)) {
      throw const FormatException('Worker returned an invalid character still.');
    }
    return StillsResult(
      ok: _bool(json['ok'] ?? data['ok'], true),
      stills: stillItems.whereType<Map>().map((item) => SavedStill.fromJson(_map(item))).toList(),
      missingCharacterIds: missingItems.map((item) => item.toString()).toList(),
      message: _string(
        json['message'] ?? json['error'] ?? json['status'] ?? data['message'],
      ),
      raw: Map<String, dynamic>.from(json),
    );
  }
}

/// Animation data for one character.
class AnimationCharacter {
  final String characterId;
  final String characterName;
  final String speakerId;
  final String speakerRole;
  final List<MouthPoint> mouthCurve;
  final Map<String, dynamic> tracks;
  final Map<String, dynamic> raw;

  const AnimationCharacter({
    required this.characterId,
    required this.characterName,
    this.speakerId = '',
    this.speakerRole = '',
    this.mouthCurve = const [],
    this.tracks = const {},
    this.raw = const {},
  });

  factory AnimationCharacter.fromJson(Map<String, dynamic> json) {
    final rawCurve = json['mouth_curve'] ?? json['mouthCurve'] ?? json['mouth'];
    final curveMap = _map(rawCurve);
    final curveItems = rawCurve is List
        ? rawCurve
        : _list(
            curveMap['keyframes'] ??
                curveMap['points'] ??
                curveMap['frames'],
          );
    if (curveItems.any((item) => item is! Map)) {
      throw const FormatException('Animation contains an invalid mouth curve.');
    }
    final points = curveItems.whereType<Map>().map((item) => MouthPoint.fromJson(_map(item))).toList()
      ..sort((a, b) => a.t.compareTo(b.t));
    return AnimationCharacter(
      characterId: _string(json['character_id'] ?? json['id']),
      characterName: _string(json['character_name'] ?? json['name']),
      speakerId: _string(json['speaker_id'] ?? json['speakerId']),
      speakerRole: _string(json['speaker_role'] ?? json['speakerRole'] ?? json['role']),
      mouthCurve: points,
      tracks: _map(json['tracks'] ?? json['animation']),
      raw: Map<String, dynamic>.from(json),
    );
  }

  /// Returns the mouth state at a given time.
  String stateAt(double seconds) {
    if (mouthCurve.isEmpty || seconds < mouthCurve.first.t) return 'closed';
    MouthPoint selected = mouthCurve.first;
    for (final point in mouthCurve) {
      if (point.t > seconds) break;
      selected = point;
    }
    return selected.state;
  }

  Map<String, dynamic> toJson() => {
        ...raw,
        'character_id': characterId,
        'character_name': characterName,
        'speaker_id': speakerId,
        'speaker_role': speakerRole,
        'mouth_curve': mouthCurve.map((point) => point.toJson()).toList(),
        'tracks': tracks,
      };
}

/// Full animation manifest returned by GET /animation.
class AnimationManifest {
  final String jobId;
  final double durationSeconds;
  final int fps;
  final String bodyAnimationMode;
  final String lipSyncMode;
  final String diarizationMode;
  final String audioMode;
  final String disclaimer;
  final List<AnimationCharacter> characters;
  final Map<String, dynamic> raw;

  const AnimationManifest({
    required this.jobId,
    this.durationSeconds = 0,
    this.fps = 24,
    this.bodyAnimationMode = '',
    this.lipSyncMode = '',
    this.diarizationMode = '',
    this.audioMode = '',
    this.disclaimer = '',
    this.characters = const [],
    this.raw = const {},
  });

  factory AnimationManifest.fromJson(Map<String, dynamic> json) {
    final data = _map(json['data']);
    final characterItems = _list(json['characters'] ?? data['characters']);
    if (characterItems.any((item) => item is! Map)) {
      throw const FormatException('Animation contains an invalid character.');
    }
    final fps = _int(json['fps'] ?? data['fps'], 24);
    return AnimationManifest(
      jobId: _string(json['job_id'] ?? json['id'] ?? data['job_id'] ?? data['id']),
      durationSeconds: _double(
        json['duration_seconds'] ?? json['duration'] ?? data['duration_seconds'] ?? data['duration'],
      ),
      fps: fps > 0 ? fps : 24,
      bodyAnimationMode: _string(json['body_animation_mode']),
      lipSyncMode: _string(json['lip_sync_mode']),
      diarizationMode: _string(json['diarization_mode']),
      audioMode: _string(json['audio_mode']),
      disclaimer: _string(json['disclaimer']),
      characters: characterItems.whereType<Map>().map((item) => AnimationCharacter.fromJson(_map(item))).toList(),
      raw: Map<String, dynamic>.from(json),
    );
  }
}

/// Final render manifest returned by GET /render-manifest.
class RenderManifest {
  final String jobId;
  final bool ready;
  final List<dynamic> unassignedSegments;
  final Map<String, dynamic> output;
  final Map<String, dynamic> audioMetadata;
  final List<CartoonCharacter> characters;
  final Map<String, dynamic> timeline;
  final Map<String, dynamic> raw;

  const RenderManifest({
    required this.jobId,
    required this.ready,
    this.unassignedSegments = const [],
    this.output = const {},
    this.audioMetadata = const {},
    this.characters = const [],
    this.timeline = const {},
    this.raw = const {},
  });

  factory RenderManifest.fromJson(Map<String, dynamic> json) {
    final data = _map(json['data']);
    final characterItems = _list(json['characters'] ?? data['characters']);
    if (characterItems.any((item) => item is! Map)) {
      throw const FormatException('Render manifest contains an invalid character.');
    }
    return RenderManifest(
      jobId: _string(json['job_id'] ?? json['id'] ?? data['job_id'] ?? data['id']),
      ready: _bool(json['ready'] ?? data['ready']),
      unassignedSegments: _list(
        json['unassigned_segments'] ?? data['unassigned_segments'],
      ),
      output: _map(json['output'] ?? data['output']),
      audioMetadata: _map(
        json['audio'] ??
            json['audio_metadata'] ??
            json['audioMetadata'] ??
            data['audio'] ??
            data['audio_metadata'] ??
            data['audioMetadata'],
      ),
      characters: characterItems.whereType<Map>().map((item) => CartoonCharacter.fromJson(_map(item))).toList(),
      timeline: (json['timeline'] ?? data['timeline']) is List
          ? {'segments': json['timeline'] ?? data['timeline']}
          : _map(json['timeline'] ?? data['timeline']),
      raw: Map<String, dynamic>.from(json),
    );
  }
}

/// Utility for safely decoding a JSON response.
Map<String, dynamic> decodeCartoonJson(String source) {
  final decoded = jsonDecode(source);
  if (decoded is Map) return _map(decoded);
  throw const FormatException('Expected a JSON object from MAFIX Worker.');
}
