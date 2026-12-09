
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// Offline speaker detection for MAFIX Cartoon Engine.
///
/// Input must be a mono 16 kHz PCM WAV file.
/// The two ONNX model paths must already exist on the device.
class SpeakerDiarizationService {
  SpeakerDiarizationService({
    required this.segmentationModelPath,
    required this.embeddingModelPath,
  });

  final String segmentationModelPath;
  final String embeddingModelPath;

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;

    await sherpa.initBindingsAsync();
    _initialized = true;
  }

  Future<List<Map<String, dynamic>>> detectSpeakers({
    required String wavFilePath,
  }) async {
    await initialize();

    final segmentationConfig =
        sherpa.OfflineSpeakerSegmentationModelConfig(
      pyannote:
          sherpa.OfflineSpeakerSegmentationPyannoteModelConfig(
        model: segmentationModelPath,
        windowShiftRatio: 0.1,
      ),
    );

    final embeddingConfig =
        sherpa.SpeakerEmbeddingExtractorConfig(
      model: embeddingModelPath,
    );

    final clusteringConfig = sherpa.FastClusteringConfig(
      numClusters: -1,
      threshold: 0.5,
    );

    final config = sherpa.OfflineSpeakerDiarizationConfig(
      segmentation: segmentationConfig,
      embedding: embeddingConfig,
      clustering: clusteringConfig,
      minDurationOn: 0.2,
      minDurationOff: 0.5,
    );

    final diarizer =
        sherpa.OfflineSpeakerDiarization(config);

    try {
      final wave = sherpa.readWave(wavFilePath);

      final segments = diarizer.processWithCallback(
        samples: wave.samples,
        callback: (int processed, int total) => 0,
      );

      return segments.map((segment) {
        return <String, dynamic>{
          'start': segment.start,
          'end': segment.end,
          'speaker_id': 'speaker_${segment.speaker}',
        };
      }).toList();
    } finally {
      diarizer.free();
    }
  }
}
