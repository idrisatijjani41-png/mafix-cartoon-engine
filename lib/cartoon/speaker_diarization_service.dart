import 'dart:io';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// Offline speaker diarization using the official sherpa-onnx Flutter API.
class SpeakerDiarizationService {
  SpeakerDiarizationService({
    required this.segmentationModelPath,
    required this.embeddingModelPath,
  });

  final String segmentationModelPath;
  final String embeddingModelPath;
  bool _initialized = false;
  bool _closed = false;

  Future<void> initialize() async {
    if (_closed) throw Exception('Speaker diarization service was released.');
    if (_initialized) return;
    if (!await File(segmentationModelPath).exists() || await File(segmentationModelPath).length() <= 0) {
      throw Exception('Segmentation model does not exist: $segmentationModelPath');
    }
    if (!await File(embeddingModelPath).exists() || await File(embeddingModelPath).length() <= 0) {
      throw Exception('Embedding model does not exist: $embeddingModelPath');
    }
    await sherpa.initBindingsAsync();
    _initialized = true;
  }

  Future<List<Map<String, dynamic>>> detectSpeakers({required String wavFilePath}) async {
    await initialize();

    final config = sherpa.OfflineSpeakerDiarizationConfig(
      segmentation: sherpa.OfflineSpeakerSegmentationModelConfig(
        pyannote: sherpa.OfflineSpeakerSegmentationPyannoteModelConfig(
          model: segmentationModelPath,
          windowShiftRatio: 0.1,
        ),
      ),
      embedding: sherpa.SpeakerEmbeddingExtractorConfig(model: embeddingModelPath),
      clustering: sherpa.FastClusteringConfig(numClusters: -1, threshold: 0.5),
      minDurationOn: 0.2,
      minDurationOff: 0.5,
    );

    final wave = sherpa.readWave(wavFilePath);
    if (wave.samples.isEmpty) throw Exception('Decoded WAV contains no audio samples.');

    final diarizer = sherpa.OfflineSpeakerDiarization(config);
    try {
      final segments = diarizer.processWithCallback(
        samples: wave.samples,
        callback: (processed, total) => 0,
      );
      final result = <Map<String, dynamic>>[];
      for (final segment in segments) {
        if (segment.end <= segment.start) continue;
        result.add({
          'start': segment.start,
          'end': segment.end,
          'speaker_id': 'speaker_${segment.speaker}',
        });
      }
      result.sort((a, b) => (a['start'] as double).compareTo(b['start'] as double));
      return result;
    } finally {
      diarizer.free();
    }
  }

  void release() {
    _closed = true;
    _initialized = false;
  }
}
