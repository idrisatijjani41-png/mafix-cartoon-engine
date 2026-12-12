import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// On-device Sherpa-ONNX speaker diarization model locations.
class SpeakerModels {
  const SpeakerModels({required this.segmentation, required this.embedding});

  final String segmentation;
  final String embedding;
}

/// Downloads and caches the official Sherpa-ONNX speaker diarization models.
class SpeakerModelManager {
  static final Uri _segmentationUri = Uri.parse(
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/'
    'speaker-segmentation-models/'
    'sherpa-onnx-pyannote-segmentation-3-0.tar.bz2',
  );
  static final Uri _embeddingUri = Uri.parse(
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/'
    'speaker-recongition-models/'
    '3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx',
  );

  Future<SpeakerModels>? _pending;

  Future<SpeakerModels> ensureModels() {
    return _pending ??= _ensureModels().whenComplete(() => _pending = null);
  }

  Future<SpeakerModels> _ensureModels() async {
    final supportDirectory = await getApplicationSupportDirectory();
    final directory = Directory('${supportDirectory.path}/sherpa_onnx_models');
    await directory.create(recursive: true);

    final segmentation = File('${directory.path}/segmentation.onnx');
    final embedding = File('${directory.path}/embedding.onnx');

    if (!await _isUsable(segmentation)) {
      await _downloadSegmentation(segmentation);
    }
    if (!await _isUsable(embedding)) {
      await _download(_embeddingUri, embedding);
    }

    return SpeakerModels(
      segmentation: segmentation.path,
      embedding: embedding.path,
    );
  }

  Future<bool> _isUsable(File file) async {
    return await file.exists() && await file.length() > 1024 * 1024;
  }

  Future<void> _downloadSegmentation(File destination) async {
    final response = await http
        .get(_segmentationUri)
        .timeout(const Duration(minutes: 3));
    if (response.statusCode != 200) {
      throw HttpException(
        'Could not download Sherpa-ONNX segmentation model '
        '(HTTP ${response.statusCode}).',
        uri: _segmentationUri,
      );
    }

    final tarBytes = BZip2Decoder().decodeBytes(response.bodyBytes);
    final archive = TarDecoder().decodeBytes(tarBytes);
    ArchiveFile? model;
    for (final file in archive.files) {
      if (file.isFile &&
          (file.name == 'model.onnx' ||
              file.name.endsWith('/model.onnx') ||
              file.name.endsWith('.onnx'))) {
        model = file;
        break;
      }
    }
    if (model == null) {
      throw const FormatException(
        'The Sherpa-ONNX segmentation archive does not contain model.onnx.',
      );
    }

    final temporary = File('${destination.path}.download');
    try {
      await temporary.writeAsBytes(model.content as List<int>, flush: true);
      if (await temporary.length() <= 1024 * 1024) {
        throw const FormatException(
          'The downloaded segmentation model is incomplete.',
        );
      }
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<void> _download(Uri uri, File destination) async {
    final response = await http.get(uri).timeout(const Duration(minutes: 3));
    if (response.statusCode != 200) {
      throw HttpException(
        'Could not download Sherpa-ONNX embedding model '
        '(HTTP ${response.statusCode}).',
        uri: uri,
      );
    }

    final temporary = File('${destination.path}.download');
    try {
      await temporary.writeAsBytes(response.bodyBytes, flush: true);
      if (await temporary.length() <= 1024 * 1024) {
        throw const FormatException(
          'The downloaded embedding model is incomplete.',
        );
      }
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
