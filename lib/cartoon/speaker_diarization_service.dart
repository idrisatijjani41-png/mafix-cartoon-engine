import 'dart:isolate';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// Offline speaker detection. Input must be a mono 16 kHz PCM WAV file.
/// Both ONNX model paths must already exist on the device.
class SpeakerDiarizationService {
  SpeakerDiarizationService({
    required this.segmentationModelPath,
    required this.embeddingModelPath,
  });

  final String segmentationModelPath;
  final String embeddingModelPath;

  Future<List<Map<String, dynamic>>> detectSpeakers({
    required String wavFilePath,
  }) {
    // Native inference runs away from Flutter's UI isolate.
    return Isolate.run(
      () => _detectSpeakersInBackground(
        wavFilePath,
        segmentationModelPath,
        embeddingModelPath,
      ),
    );
  }

  static Map<String, String> mapDetectedRanges({
    required List<Map<String, dynamic>> ranges,
  }) {
    final ordered = ranges
        .map((item) {
          final start = _number(item['start']);
          final end = _number(item['end']);
          return <String, dynamic>{
            'start': start,
            'end': end,
            'speaker_id':
                item['speaker_id']?.toString() ??
                item['speakerId']?.toString() ??
                '',
          };
        })
        .where(
          (item) =>
              (item['speaker_id'] as String).isNotEmpty &&
              (item['end'] as double) > (item['start'] as double),
        )
        .toList()
      ..sort(
        (a, b) => (a['start'] as double).compareTo(b['start'] as double),
      );

    final ids = <String>{};
    for (final range in ordered) {
      ids.add(range['speaker_id'] as String);
    }
    if (ids.isEmpty) return const {};
    if (ids.length > 3) {
      throw StateError(
        'Diarization found ${ids.length} speakers; only 1-3 are supported.',
      );
    }

    const roles = ['husband', 'wife', 'char_husband'];
    final stable = ids.toList();
    return {for (var i = 0; i < stable.length; i++) stable[i]: roles[i]};
  }

  static Map<String, String> validateRoleAssignments({
    required Map<String, String> detectedSpeakers,
    required Map<String, String> assignments,
  }) {
    const supportedRoles = {'husband', 'wife', 'char_husband'};
    if (assignments.length != detectedSpeakers.length ||
        !assignments.keys.toSet().containsAll(detectedSpeakers.keys)) {
      throw ArgumentError(
        'Every detected speaker must be assigned to exactly one character.',
      );
    }
    if (assignments.values.any((role) => !supportedRoles.contains(role))) {
      throw ArgumentError('Speaker assignments contain an unsupported role.');
    }
    if (assignments.values.toSet().length != assignments.length) {
      throw ArgumentError(
        'Each detected speaker must use a different character.',
      );
    }
    return Map.unmodifiable(assignments);
  }

  static String? speakerForInterval({
    required double start,
    required double end,
    required List<Map<String, dynamic>> ranges,
    double minimumOverlapSeconds = 0.05,
  }) {
    if (!start.isFinite || !end.isFinite || start < 0 || end <= start) {
      return null;
    }

    final overlapBySpeaker = <String, double>{};
    for (final range in ranges) {
      final rangeStart = _number(range['start']);
      final rangeEnd = _number(range['end']);
      final id =
          (range['speaker_id'] ?? range['speakerId'])?.toString() ?? '';
      if (id.isEmpty ||
          !rangeStart.isFinite ||
          !rangeEnd.isFinite ||
          rangeStart < 0 ||
          rangeEnd <= rangeStart) {
        continue;
      }

      final overlap =
          (end < rangeEnd ? end : rangeEnd) -
          (start > rangeStart ? start : rangeStart);
      if (overlap > 0) {
        overlapBySpeaker.update(
          id,
          (current) => current + overlap,
          ifAbsent: () => overlap,
        );
      }
    }

    if (overlapBySpeaker.isEmpty) return null;
    final ranked = overlapBySpeaker.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (ranked.first.value < minimumOverlapSeconds) return null;
    if (ranked.length > 1 &&
        (ranked.first.value - ranked[1].value).abs() < 0.001) {
      return null;
    }
    return ranked.first.key;
  }

  static double _number(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? double.nan;
  }

  /// No native handle is held by this service; the isolate owns and frees it.
  void release() {}
}

Future<List<Map<String, dynamic>>> _detectSpeakersInBackground(
  String wavFilePath,
  String segmentationModelPath,
  String embeddingModelPath,
) async {
  await sherpa.initBindingsAsync();
  sherpa.OfflineSpeakerDiarization? diarizer;

  try {
    diarizer = sherpa.OfflineSpeakerDiarization(
      sherpa.OfflineSpeakerDiarizationConfig(
        segmentation: sherpa.OfflineSpeakerSegmentationModelConfig(
          pyannote: sherpa.OfflineSpeakerSegmentationPyannoteModelConfig(
            model: segmentationModelPath,
            windowShiftRatio: 0.1,
          ),
        ),
        embedding: sherpa.SpeakerEmbeddingExtractorConfig(
          model: embeddingModelPath,
        ),
        clustering: sherpa.FastClusteringConfig(
          numClusters: -2,
          threshold: 0.5,
        ),
        minDurationOn: 0.2,
        minDurationOff: 0.5,
      ),
    );

    final wave = sherpa.readWave(wavFilePath);
    if (wave.samples.isEmpty) {
      throw const FormatException('The WAV file contains no audio samples.');
    }
    if (wave.sampleRate != 16000 || diarizer.sampleRate != wave.sampleRate) {
      throw FormatException(
        'Speaker diarization requires 16 kHz audio; '
        'the WAV file is ${wave.sampleRate} Hz.',
      );
    }

    final segments = diarizer.processWithCallback(
      samples: wave.samples,
      callback: (int processed, int total) => 0,
    );

    return segments
        .map(
          (segment) => <String, dynamic>{
            'start': segment.start,
            'end': segment.end,
            'speaker_id': 'speaker_${segment.speaker}',
          },
        )
        .toList();
  } finally {
    diarizer?.free();
  }
}
