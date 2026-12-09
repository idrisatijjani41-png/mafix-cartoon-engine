import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Fetches Sherpa-ONNX's publicly available models into app support storage.
/// Files are reused for subsequent offline diarization runs.
class SpeakerModelManager {
  static const segmentationUrl =
      'https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0/resolve/main/model.onnx';
  static const embeddingUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx';

  Future<Directory> modelDirectory() async {
    final base = await getApplicationSupportDirectory();
    final directory = Directory('${base.path}/mafix/models/sherpa');
    await directory.create(recursive: true);
    return directory;
  }

  Future<({String segmentation, String embedding})> ensureModels() async {
    final directory = await modelDirectory();
    final segmentation = File('${directory.path}/pyannote-segmentation-3-0.onnx');
    final embedding = File('${directory.path}/eres2net-16k.onnx');
    await _downloadIfMissing(Uri.parse(segmentationUrl), segmentation);
    await _downloadIfMissing(Uri.parse(embeddingUrl), embedding);
    if (!await segmentation.exists() || await segmentation.length() == 0) {
      throw Exception('The Sherpa-ONNX segmentation model is unavailable.');
    }
    if (!await embedding.exists() || await embedding.length() == 0) {
      throw Exception('The Sherpa-ONNX embedding model is unavailable.');
    }
    return (segmentation: segmentation.path, embedding: embedding.path);
  }

  Future<void> _downloadIfMissing(Uri uri, File destination) async {
    if (await destination.exists() && await destination.length() > 0) return;
    final client = http.Client();
    final partial = File('${destination.path}.partial');
    try {
      final request = http.Request('GET', uri);
      final response = await client.send(request).timeout(const Duration(minutes: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Model download failed (HTTP ${response.statusCode}): ${uri.host}');
      }
      final sink = partial.openWrite();
      try {
        await response.stream.listen(sink.add).asFuture<void>().timeout(const Duration(minutes: 15));
        await sink.flush();
        await sink.close();
      } catch (_) {
        await sink.close();
        rethrow;
      }
      if (!await partial.exists() || await partial.length() == 0) {
        throw Exception('Downloaded model is empty.');
      }
      await partial.rename(destination.path);
    } catch (_) {
      if (await partial.exists()) await partial.delete();
      rethrow;
    } finally {
      client.close();
    }
  }
}
