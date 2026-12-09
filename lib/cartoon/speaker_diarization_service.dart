
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// Offline speaker detection for MAFIX Cartoon Engine.
///
/// Input must be a mono 16 kHz PCM WAV file. The two ONNX model paths must
/// already exist on the device.
class SpeakerDiarizationService {
  SpeakerDiarizationService({
    required this.segmentationModelPath,
    required this.embeddingModelPath,
  });

  final String segmentationModelPath;
  final String embeddingModelPath;

  bool _initialized = false;
  sherpa.OfflineSpeakerDiarization? _diarizer;

  Future<void> initialize() async {
    if (_initialized) return;

    await sherpa.initBindingsAsync();
    _initialized = true;
  }

  Future<List<Map<String, dynamic>>> detectSpeakers({
    required String wavFilePath,
  }) async {
    await initialize();
    final diarizer = _diarizer ??= sherpa.OfflineSpeakerDiarization(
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
          numClusters: -1,
          threshold: 0.5,
        ),
        minDurationOn: 0.2,
        minDurationOff: 0.5,
      ),
    );

    final wave = sherpa.readWave(wavFilePath);
    final segments = diarizer.processWithCallback(
      samples: wave.samples,
      callback: (int processed, int total) => 0,
    );

    return segments.map((segment) => <String, dynamic>{
      'start': segment.start,
      'end': segment.end,
      'speaker_id': 'speaker_${segment.speaker}',
    }).toList();
  }

  /// Releases the native Sherpa-ONNX handle. Safe to call more than once.
  void release() {
    _diarizer?.free();
    _diarizer = null;
    _initialized = false;
  }
}
