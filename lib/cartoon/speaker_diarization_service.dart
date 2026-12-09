import 'dart:io';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// Local offline diarization. This uses Sherpa-ONNX segmentation + speaker
/// embeddings + clustering, not voice-activity-only turn splitting.
class SpeakerDiarizationService {
  SpeakerDiarizationService({required this.segmentationModelPath, required this.embeddingModelPath});

  final String segmentationModelPath;
  final String embeddingModelPath;
  bool _initialized = false;
  bool _released = false;

  Future<void> initialize() async {
    if (_released) throw StateError('The diarization service has been released.');
    if (_initialized) return;
    await _requireFile(segmentationModelPath, 'segmentation');
    await _requireFile(embeddingModelPath, 'embedding');
    await sherpa.initBindingsAsync();
    _initialized = true;
  }

  Future<List<Map<String, dynamic>>> detectSpeakers({required String wavFilePath}) async {
    await initialize();
    final wave = sherpa.readWave(wavFilePath);
    if (wave.samples.isEmpty) throw FormatException('WAV has no samples.');
    if (wave.sampleRate != 16000) {
      throw FormatException('Diarization needs 16 kHz mono WAV; got ${wave.sampleRate} Hz.');
    }
    final config = sherpa.OfflineSpeakerDiarizationConfig(
      segmentation: sherpa.OfflineSpeakerSegmentationModelConfig(
        pyannote: sherpa.OfflineSpeakerSegmentationPyannoteModelConfig(model: segmentationModelPath, windowShiftRatio: 0.1),
        debug: false,
      ),
      embedding: sherpa.SpeakerEmbeddingExtractorConfig(model: embeddingModelPath, debug: false),
      clustering: const sherpa.FastClusteringConfig(numClusters: -1, threshold: 0.5),
      minDurationOn: 0.2,
      minDurationOff: 0.5,
    );
    final diarizer = sherpa.OfflineSpeakerDiarization(config);
    try {
      if (diarizer.sampleRate != wave.sampleRate) {
        throw FormatException('Sherpa diarizer expects ${diarizer.sampleRate} Hz, WAV is ${wave.sampleRate} Hz.');
      }
      // Models are CPU-bound; samples are Float32List per the 2.0.x API.
      final Float32List samples = wave.samples;
      final segments = diarizer.processWithCallback(
        samples: samples,
        callback: (processed, total) => 0,
      );
      return segments
          .where((segment) => segment.start >= 0 && segment.end > segment.start)
          .map((segment) => <String, dynamic>{
                'start': segment.start,
                'end': segment.end,
                'speaker_id': 'speaker_${segment.speaker}',
              })
          .toList()
        ..sort((a, b) => (a['start'] as double).compareTo(b['start'] as double));
    } finally {
      diarizer.free();
    }
  }

  Future<void> _requireFile(String path, String name) async {
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) {
      throw FileSystemException('Sherpa $name model is missing or empty', path);
    }
  }

  void release() {
    _released = true;
    _initialized = false;
  }
}
