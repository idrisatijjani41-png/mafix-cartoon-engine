import 'dart:async';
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

  Uri _jobUri(String jobId, String endpoint) {
    final safeId = Uri.encodeComponent(jobId);
    return _uri('/v1/jobs/$safeId/$endpoint');
  }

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
      message = (
        data['error'] ??
        data['message'] ??
        data['detail'] ??
        message
      ).toString();
    } catch (_) {
      // Kada a nuna raw response wanda zai iya ƙunsar bayanan da ba a so.
    }

    throw CartoonApiException(message, response.statusCode);
  }

  void _validateOwnerKey() {
    if (ownerKey.trim().isEmpty) {
      throw const CartoonApiException(
        'MAFIX owner key bai samu ba. Duba app settings.',
        401,
      );
    }
  }

  /// Checks whether the production Worker is reachable.
  Future<Map<String, dynamic>> checkStatus() async {
    _validateOwnerKey();

    try {
      final response = await _client
          .get(
            _uri('/v1/status'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 30));

      _checkResponse(response);
      return _decode(response);
    } on TimeoutException {
      throw const CartoonApiException(
        'Worker bai amsa cikin lokaci ba.',
        408,
      );
    } on SocketException {
      throw const CartoonApiException(
        'Babu internet connection.',
        0,
      );
    }
  }

  /// Creates a cartoon job using supplied original audio.
  ///
  /// AI voice generation is not enabled in the current backend.
  /// Therefore an audio file is required.
  Future<Map<String, dynamic>> createJob({
    File? audioFile,
    required String prompt,
    int targetSeconds = 60,
    String style = '2D cartoon',
    String audioMode = 'original',
  }) async {
    _validateOwnerKey();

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

    if (audioMode != 'original') {
      throw ArgumentError(
        'AI Voice bai samu ba tukuna. '
        'Zaɓi original audio ka saka audio file.',
      );
    }

    if (audioFile == null) {
      throw ArgumentError(
        'Dole ne ka saka audio file kafin ƙirƙirar cartoon.',
      );
    }

    if (!await audioFile.exists()) {
      throw ArgumentError('Ba a sami audio file ba.');
    }

    if (await audioFile.length() <= 0) {
      throw ArgumentError('Audio file ɗin babu komai.');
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
      'audio_mode': 'original',
    });

    request.files.add(
      await http.MultipartFile.fromPath(
        'audio',
        audioFile.path,
      ),
    );

    try {
      final streamed = await _client.send(request).timeout(
        const Duration(minutes: 3),
      );

      final response = await http.Response.fromStream(
        streamed,
      ).timeout(
        const Duration(minutes: 3),
      );

      _checkResponse(
        response,
        accepted: [200, 201, 202],
      );

      final data = _decode(response);

      if (data['ok'] == false) {
        throw CartoonApiException(
          (
            data['error'] ??
            'Ba a iya ƙirƙirar aikin ba.'
          ).toString(),
          response.statusCode,
        );
      }

      return data;
    } on TimeoutException {
      throw const CartoonApiException(
        'Aikin ya ɗauki lokaci fiye da yadda ake tsammani. '
        'Duba job status kafin sake aikawa.',
        408,
      );
    } on SocketException {
      throw const CartoonApiException(
        'Internet connection ya katse yayin aika audio.',
        0,
      );
    }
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
          _jobUri(jobId, 'animation'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 60));

    _checkResponse(response);

    return AnimationManifest.fromJson(_decode(response));
  }

  /// Requests character still images.
  Future<Map<String, dynamic>> generateStills(String jobId) async {
    final response = await _client
        .post(
          _jobUri(jobId, 'stills'),
          headers: {
            ..._headers,
            'content-type': 'application/json',
          },
          body: jsonEncode(<String, dynamic>{}),
        )
        .timeout(const Duration(minutes: 3));

    _checkResponse(
      response,
      accepted: [200, 201, 202],
    );

    return _decode(response);
  }

  /// Gets the final render manifest.
  Future<RenderManifest> getRenderManifest(String jobId) async {
    final response = await _client
        .get(
          _jobUri(jobId, 'render-manifest'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 60));

    _checkResponse(response);

    return RenderManifest.fromJson(_decode(response));
  }

  /// Gets the job timeline.
  Future<Map<String, dynamic>> getTimeline(String jobId) async {
    final response = await _client
        .get(
          _jobUri(jobId, 'timeline'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 60));

    _checkResponse(response);
    return _decode(response);
  }

  /// Assigns a Worker-recognized character/role to every transcript segment.
  ///
  /// The screen sends speaker-level mappings:
  /// {
  ///   'speaker_id': 'speaker_1',
  ///   'character_id': 'character_id'
  /// }
  ///
  /// This method converts them into the Worker-required format:
  /// {
  ///   'segment_id': 'timeline_segment_id',
  ///   'speaker': 'character_id'
  /// }
  ///
  /// Every timeline segment must receive exactly one assignment.
  Future<Map<String, dynamic>> assignSpeakers({
    required String jobId,
    required List<Map<String, dynamic>> assignments,
  }) async {
    _validateOwnerKey();

    if (assignments.isEmpty) {
      throw ArgumentError('Babu speaker assignment da aka aika.');
    }

    final timeline = await getTimeline(jobId);
    final segments = CartoonOutput.fromJson(timeline).segments;

    if (segments.isEmpty) {
      throw const FormatException(
        'Worker bai dawo da transcript segments a /timeline ba.',
      );
    }

    final roleBySpeakerId = <String, String>{};

    for (final assignment in assignments) {
      final speakerId =
          assignment['speaker_id']?.toString().trim() ?? '';

      final role = (
        assignment['speaker'] ??
        assignment['character_id']
      )?.toString().trim() ?? '';

      if (speakerId.isEmpty || role.isEmpty) {
        throw ArgumentError(
          'Kowane assignment dole ya ƙunshi speaker_id '
          'da character_id ko speaker.',
        );
      }

      if (roleBySpeakerId.containsKey(speakerId)) {
        throw ArgumentError(
          'An maimaita assignment na speaker $speakerId.',
        );
      }

      roleBySpeakerId[speakerId] = role;
    }

    final segmentIds = <String>{};
    final segmentAssignments = <Map<String, dynamic>>[];

    for (final segment in segments) {
      if (segment.id.isEmpty) {
        throw const FormatException(
          'Akwai transcript segment mara ID a Worker timeline.',
        );
      }

      if (!segmentIds.add(segment.id)) {
        throw FormatException(
          'Worker timeline ya maimaita segment ID ${segment.id}.',
        );
      }

      if (segment.speakerId.isEmpty) {
        throw FormatException(
          'Transcript segment ${segment.id} ba shi da speaker ID.',
        );
      }

      final role = roleBySpeakerId[segment.speakerId];

      if (role == null || role.isEmpty) {
        throw FormatException(
          'Ba a zaɓi character/role ga speaker '
          '${segment.speakerId} ba.',
        );
      }

      segmentAssignments.add({
        'segment_id': segment.id,
        'speaker': role,
      });
    }

    final request = {
      'assignments': segmentAssignments,
    };

    final response = await _client
        .post(
          _jobUri(jobId, 'speakers'),
          headers: {
            ..._headers,
            'content-type': 'application/json',
          },
          body: jsonEncode(request),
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
  String toString() {
    return 'CartoonApiException: $message (HTTP $statusCode)';
  }
}
