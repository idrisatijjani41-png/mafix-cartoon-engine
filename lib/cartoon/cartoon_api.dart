import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'audio_format_policy.dart';

String? _nonEmptyString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

class CartoonApiException implements Exception {
  final int statusCode;
  final String message;
  final String? code;

  const CartoonApiException({
    required this.statusCode,
    required this.message,
    this.code,
  });

  @override
  String toString() {
    final normalizedCode = code?.trim();
    final status = normalizedCode == null || normalizedCode.isEmpty
        ? '$statusCode'
        : '$statusCode $normalizedCode';
    return 'CartoonApiException($status): $message';
  }
}

class CartoonApi {
  static const String baseUrl =
      'https://mafix-cartoon-engine.idrisatijjani41.workers.dev';

  static const int maxAudioBytes = AudioFormatPolicy.maxAudioBytes;
  static const int maxCharacterImageBytes = 8 * 1024 * 1024;

  final String ownerKey;
  final http.Client _client;

  CartoonApi({
    required this.ownerKey,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Map<String, String> get _headers => {
        'x-mafix-key': ownerKey,
        'Authorization': 'Bearer $ownerKey',
        'Accept': 'application/json',
      };

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  String extractJobId(Map<String, dynamic> response) {
    final nestedJob = response['job'];
    final value = response['job_id'] ??
        response['jobId'] ??
        response['id'] ??
        (nestedJob is Map
            ? nestedJob['id'] ?? nestedJob['job_id']
            : null);

    if (value == null || value.toString().trim().isEmpty) {
      throw Exception('Worker bai dawo da Job ID ba.');
    }
    return value.toString();
  }

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    final body = response.body.trim();
    if (body.isEmpty) return <String, dynamic>{};

    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      return <String, dynamic>{'data': decoded};
    } catch (_) {
      return <String, dynamic>{'message': body};
    }
  }

  Future<Map<String, dynamic>> _checkResponse(
    http.Response response,
  ) async {
    final data = await _decode(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = data['error'];
      String? code;
      String? message;

      if (error is Map) {
        code = _nonEmptyString(error['code']);
        message = _nonEmptyString(error['message']);
      } else {
        message = _nonEmptyString(error);
      }

      message ??= _nonEmptyString(data['message']);
      code ??= _nonEmptyString(data['code']);
      message ??= 'Request failed: ${response.statusCode}';

      throw CartoonApiException(
        statusCode: response.statusCode,
        message: message,
        code: code,
      );
    }
    return data;
  }

  Future<Map<String, dynamic>> getStatus() async {
    final response = await _client
        .get(_uri('/v1/status'), headers: _headers)
        .timeout(const Duration(seconds: 30));
    return _checkResponse(response);
  }

  /// Creates a job using the Worker v2 multipart contract.
  ///
  /// [characters] is optional for backward compatibility. When supplied,
  /// each entry should contain a stable `name` and an `appearance`.
  /// The Worker uses this metadata to preserve prompt-defined character
  /// identities instead of inventing generic speaker labels.
  Future<Map<String, dynamic>> createJob({
    required String prompt,
    required int targetSeconds,
    File? audioFile,
    String? audioFileName,
    String? audioMimeType,
    String style = 'flat 2D cartoon',
    String audioMode = 'generated_tts',
    List<Map<String, dynamic>> characters = const [],
  }) async {
    if (targetSeconds <= 0) {
      throw Exception('Invalid target video duration.');
    }
    if (audioFile == null && audioMode == 'original') {
      throw Exception('Original-audio mode requires an audio file.');
    }
    if (audioFile != null && audioMode != 'original') {
      throw Exception('Uploaded audio must use original-audio mode.');
    }

    var fileSize = 0;
    var fileName = audioFileName;

    if (audioFile != null) {
      if (!await audioFile.exists()) {
        throw Exception('Audio file was not found.');
      }
      fileSize = await audioFile.length();
      fileName ??= audioFile.uri.pathSegments.last;
    }

    final validationError = AudioFormatPolicy.validateRequest(
      audioEnabled: audioFile != null,
      prompt: prompt,
      audioFileName: fileName,
      audioBytes: fileSize,
    );
    if (validationError != null) throw Exception(validationError);

    if (audioFile != null &&
        audioMimeType != null &&
        audioMimeType != AudioFormatPolicy.mimeTypeFor(fileName!)) {
      throw ArgumentError.value(
        audioMimeType,
        'audioMimeType',
        'MIME type does not match the selected audio extension.',
      );
    }

    final normalizedCharacters = characters
        .map((character) => <String, dynamic>{
              if (_nonEmptyString(character['name']) != null)
                'name': _nonEmptyString(character['name'])!,
              if (_nonEmptyString(character['appearance']) != null)
                'appearance': _nonEmptyString(character['appearance'])!,
              if (_nonEmptyString(character['role']) != null)
                'role': _nonEmptyString(character['role'])!,
              if (character['silent'] is bool)
                'silent': character['silent'] as bool,
            })
        .where((character) => character.containsKey('name'))
        .toList(growable: false);

    final meta = <String, dynamic>{
      'prompt': prompt.trim(),
      'target_seconds': targetSeconds,
      'style': style,
      'visual_style': '2D',
      if (normalizedCharacters.isNotEmpty)
        'characters': normalizedCharacters,
    };

    final request = http.MultipartRequest('POST', _uri('/v1/jobs'));
    request.headers.addAll(_headers);
    request.fields['meta'] = jsonEncode(meta);

    if (audioFile != null) {
      request.files.add(
        await http.MultipartFile.fromPath(
          'audio',
          audioFile.path,
          filename: fileName,
          contentType: MediaType.parse(
            AudioFormatPolicy.mimeTypeFor(fileName!),
          ),
        ),
      );
    }

    final streamedResponse = await _client
        .send(request)
        .timeout(const Duration(minutes: 5));
    final response = await http.Response.fromStream(streamedResponse)
        .timeout(const Duration(minutes: 5));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> getJob(String jobId) async {
    final response = await _client
        .get(_uri('/v1/jobs/$jobId'), headers: _headers)
        .timeout(const Duration(seconds: 60));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> buildJob(String jobId) async {
    final response = await _client
        .post(
          _uri('/v1/jobs/$jobId/build'),
          headers: {
            ..._headers,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(<String, dynamic>{}),
        )
        .timeout(const Duration(minutes: 5));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> assignSpeakers({
    required String jobId,
    required List<Map<String, String>> assignments,
  }) async {
    final workerAssignments = assignments.map((item) {
      return {
        'segment_id': item['segment_id'],
        'speaker': item['speaker'],
      };
    }).toList();

    final response = await _client
        .post(
          _uri('/v1/jobs/$jobId/speakers'),
          headers: {
            ..._headers,
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'assignments': workerAssignments}),
        )
        .timeout(const Duration(minutes: 2));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> generateStills({
    required String jobId,
    List<String> have = const [],
  }) async {
    final response = await _client
        .post(
          _uri('/v1/jobs/$jobId/stills'),
          headers: {
            ..._headers,
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'have': have}),
        )
        .timeout(const Duration(minutes: 5));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> uploadCharacterImage({
    required String jobId,
    required String characterId,
    required File imageFile,
  }) async {
    if (!await imageFile.exists()) {
      throw Exception('Character image was not found.');
    }

    final size = await imageFile.length();
    if (size <= 0 || size > maxCharacterImageBytes) {
      throw Exception('Kowane hoton cartoon dole ya kasance ƙasa da 8 MB.');
    }

    final extension =
        imageFile.uri.pathSegments.last.split('.').last.toLowerCase();
    final mimeType = switch (extension) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => throw Exception('A saka hoton JPG, PNG ko WebP kawai.'),
    };

    final request = http.MultipartRequest(
      'POST',
      _uri('/v1/jobs/$jobId/images'),
    );
    request.headers.addAll(_headers);
    request.fields['character_id'] = characterId;
    request.files.add(
      await http.MultipartFile.fromPath(
        'image',
        imageFile.path,
        filename: imageFile.uri.pathSegments.last,
        contentType: MediaType.parse(mimeType),
      ),
    );

    final streamedResponse = await _client
        .send(request)
        .timeout(const Duration(minutes: 3));
    final response = await http.Response.fromStream(streamedResponse)
        .timeout(const Duration(minutes: 3));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> getAnimation(String jobId) async {
    final response = await _client
        .get(_uri('/v1/jobs/$jobId/animation'), headers: _headers)
        .timeout(const Duration(minutes: 2));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> getRenderManifest(String jobId) async {
    final response = await _client
        .get(_uri('/v1/jobs/$jobId/render-manifest'), headers: _headers)
        .timeout(const Duration(seconds: 90));
    return _checkResponse(response);
  }

  Future<Map<String, dynamic>> getTimeline(String jobId) async {
    final response = await _client
        .get(_uri('/v1/jobs/$jobId/timeline'), headers: _headers)
        .timeout(const Duration(seconds: 90));
    return _checkResponse(response);
  }

  Future<Uint8List> downloadImageBytes(String imageUrl) async {
    final uri = Uri.tryParse(imageUrl);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw Exception('Invalid image URL.');
    }

    final response = await _client
        .get(
          uri,
          headers: uri.host == Uri.parse(baseUrl).host
              ? _headers
              : const {'Accept': 'image/*'},
        )
        .timeout(const Duration(minutes: 2));

    if (response.statusCode != 200) {
      throw Exception(
        'Image download failed: HTTP ${response.statusCode}',
      );
    }
    if (response.bodyBytes.isEmpty) {
      throw Exception('Downloaded image is empty.');
    }
    return response.bodyBytes;
  }

  Future<Uint8List> downloadAudio(String jobId) async {
    final response = await _client
        .get(_uri('/v1/jobs/$jobId/audio'), headers: _headers)
        .timeout(const Duration(minutes: 3));

    if (response.statusCode != 200) {
      throw Exception(
        'Audio download failed: HTTP ${response.statusCode}',
      );
    }
    return response.bodyBytes;
  }

  Future<void> close() async {
    _client.close();
  }
}
