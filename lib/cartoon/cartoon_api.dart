
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'cartoon_models.dart';

class CartoonApi {
  static const String baseUrl =
      'https://mafix-cartoon-engine.idrisatijjani41.workers.dev';

  final String ownerKey;
  final http.Client _client;

  CartoonApi({
    required this.ownerKey,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Map<String, String> get _headers => {
        'x-mafix-key': ownerKey,
        'accept': 'application/json',
      };

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Map<String, dynamic> _decode(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      throw const FormatException('Invalid Worker response.');
    } catch (_) {
      throw CartoonApiException(
        'Worker ya dawo da amsa da ba JSON ba. '
        'HTTP ${response.statusCode}',
        response.statusCode,
      );
    }
  }

  void _checkResponse(
    http.Response response, {
    List<int> accepted = const [200],
  }) {
    if (accepted.contains(response.statusCode)) return;

    String message = 'An samu matsala wajen tuntubar Worker.';

    try {
      final data = _decode(response);
      message = (data['error'] ??
              data['message'] ??
              data['detail'] ??
              message)
          .toString();
    } catch (_) {
      if (response.body.isNotEmpty) {
        message = response.body;
      }
    }

    throw CartoonApiException(message, response.statusCode);
  }

  /// Checks whether the production Worker is reachable.
  Future<Map<String, dynamic>> checkStatus() async {
    final response = await _client
        .get(
          _uri('/v1/status'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 30));

    _checkResponse(response);
    return _decode(response);
  }

  /// Creates a cartoon job.
  ///
  /// Audio is optional:
  /// - No audio: audio_mode = ai_voice
  /// - Audio supplied: audio_mode = original
  ///
  /// Worker must support prompt-only jobs before that mode
  /// can work in production.
  Future<Map<String, dynamic>> createJob({
    File? audioFile,
    required String prompt,
    int targetSeconds = 60,
    String style = '2D cartoon',
    String audioMode = 'ai_voice',
  }) async {
    final cleanPrompt = prompt.trim();

    if (cleanPrompt.length < 8) {
      throw ArgumentError('Prompt ya yi gajarta.');
    }

    if (cleanPrompt.length > 4000) {
      throw ArgumentError('Prompt ya wuce haruffa 4000.');
    }

    if (targetSeconds < 15 || targetSeconds > 120) {
      throw ArgumentError(
        'Tsawon video ya zama 15 zuwa 120 seconds.',
      );
    }

    if (audioMode != 'ai_voice' && audioMode != 'original') {
      throw ArgumentError('Audio mode bai dace ba.');
    }

    if (audioFile != null && !await audioFile.exists()) {
      throw ArgumentError('Ba a sami audio file ba.');
    }

    if (audioFile == null && audioMode == 'original') {
      throw ArgumentError(
        'Dole ne ka saka original audio.',
      );
    }

    if (audioFile != null && audioMode != 'original') {
      throw ArgumentError(
        'Idan ka saka audio, dole a yi amfani da original audio.',
      );
    }

    final request = http.MultipartRequest(
      'POST',
      _uri('/v1/jobs'),
    );

    request.headers.addAll(_headers);

    request.fields['meta'] = jsonEncode({
      'prompt': cleanPrompt,
      'target_seconds': targetSeconds,
      'style': style,
      'audio_mode': audioMode,
    });

    if (audioFile != null) {
      request.files.add(
        await http.MultipartFile.fromPath(
          'audio',
          audioFile.path,
        ),
      );
    }

    final streamed = await _client.send(request).timeout(
          const Duration(minutes: 3),
        );

    final response = await http.Response.fromStream(streamed);

    _checkResponse(
      response,
      accepted: [200, 201, 202],
    );

    final data = _decode(response);

    if (data['ok'] == false) {
      throw CartoonApiException(
        (data['error'] ?? 'Ba a iya ƙirƙirar aikin ba.')
            .toString(),
        response.statusCode,
      );
    }

    return data;
  }

  /// Extracts the job ID from the Worker response.
  String extractJobId(Map<String, dynamic> response) {
    final job = response['job'];

    if (job is Map) {
      final id = job['id'] ?? job['job_id'];
      if (id != null && id.toString().isNotEmpty) {
        return id.toString();
      }
    }

    final id = response['job_id'] ?? response['id'];

    if (id != null && id.toString().isNotEmpty) {
      return id.toString();
    }

    throw const FormatException(
      'Worker bai dawo da job ID ba.',
    );
  }

  /// Gets the animation tracks for all characters.
  Future<AnimationManifest> getAnimation(String jobId) async {
    final response = await _client
        .get(
          _uri('/v1/jobs/$jobId/animation'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 60));

    _checkResponse(response);

    return AnimationManifest.fromJson(
      _decode(response),
    );
  }

  /// Requests character still images.
  Future<Map<String, dynamic>> generateStills(
    String jobId,
  ) async {
    final response = await _client
        .post(
          _uri('/v1/jobs/$jobId/stills'),
          headers: {
            ..._headers,
            'content-type': 'application/json',
          },
          body: jsonEncode(<String, dynamic>{}),
        )
        .timeout(const Duration(minutes: 3));

    if (response.statusCode == 409) {
      final data = _decode(response);
      throw CartoonApiException(
        (data['error'] ??
                data['message'] ??
                'An kai iyakar samar da hotunan characters.')
            .toString(),
        409,
      );
    }

    _checkResponse(
      response,
      accepted: [200, 201, 202],
    );

    return _decode(response);
  }

  /// Gets the final render manifest.
  Future<RenderManifest> getRenderManifest(
    String jobId,
  ) async {
    final response = await _client
        .get(
          _uri('/v1/jobs/$jobId/render-manifest'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 60));

    _checkResponse(response);

    return RenderManifest.fromJson(
      _decode(response),
    );
  }

  /// Gets the job timeline.
  Future<Map<String, dynamic>> getTimeline(
    String jobId,
  ) async {
    final response = await _client
        .get(
          _uri('/v1/jobs/$jobId/timeline'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 60));

    _checkResponse(response);
    return _decode(response);
  }

  /// Assigns speakers when speaker assignment is needed.
  Future<Map<String, dynamic>> assignSpeakers({
    required String jobId,
    required List<Map<String, dynamic>> assignments,
  }) async {
    final response = await _client
        .post(
          _uri('/v1/jobs/$jobId/speakers'),
          headers: {
            ..._headers,
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'assignments': assignments,
          }),
        )
        .timeout(const Duration(minutes: 2));

    _checkResponse(response);
    return _decode(response);
  }

  void close() {
    _client.close();
  }
}

class CartoonApiException implements Exception {
  final String message;
  final int statusCode;

  const CartoonApiException(
    this.message,
    this.statusCode,
  );

  @override
  String toString() => 'CartoonApiException: $message '
      '(HTTP $statusCode)';
}
