import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Downloads the free official sherpa-onnx diarization ONNX models.
/// This never succeeds unless both files exist and are non-zero.
class SpeakerModelManager {
  static const _segmentationUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/pyannote-audio-2.1-benchmark-v2.1.1-segmentation-int8.onnx';
  static const _embeddingUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/pyannote-embedding-int8.onnx';

  Future<Directory> modelDirectory() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/mafix/models/sherpa');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<({String segmentation, String embedding})> ensureModels() async {
    final dir = await modelDirectory();
    final segmentation = File('${dir.path}/segmentation.onnx');
    final embedding = File('${dir.path}/embedding.onnx');

    await _downloadIfMissing(Uri.parse(_segmentationUrl), segmentation);
    await _downloadIfMissing(Uri.parse(_embeddingUrl), embedding);

    if (!await segmentation.exists() || await segmentation.length() <= 0) {
      throw Exception('Segmentation model is unavailable or empty.');
    }
    if (!await embedding.exists() || await embedding.length() <= 0) {
      throw Exception('Speaker embedding model is unavailable or empty.');
    }
    return (segmentation: segmentation.path, embedding: embedding.path);
  }

  Future<void> _downloadIfMissing(Uri url, File destination) async {
    if (await destination.exists() && await destination.length() > 0) return;
    final response = await http.get(url).timeout(const Duration(minutes: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Could not download model ${url.pathSegments.last}: HTTP ${response.statusCode}');
    }
    if (response.bodyBytes.isEmpty) {
      throw Exception('Downloaded model ${destination.path} is empty.');
    }
    await destination.writeAsBytes(response.bodyBytes, flush: true);
  }
}
