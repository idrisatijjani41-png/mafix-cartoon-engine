import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/mafix_job.dart';

class ApiException implements Exception {
  final String message;
  final int statusCode;

  ApiException(this.message, this.statusCode);

  @override
  String toString() => message;
}

class ApiService {
  static const String baseUrl =
      'https://mafix-cartoon-engine.idrisatijjani41.workers.dev';

  static const String _smartBoyReferenceImageUrl =
      'https://raw.githubusercontent.com/idrisatijjani41-png/mafix-cartoon-engine/main/assets/characters/smart_boy_reference.png';

  static const FlutterSecureStorage _storage =
      FlutterSecureStorage();

  static const Duration _timeout = Duration(seconds: 45);

  // OWNER KEY

  Future<void> saveOwnerKey(String key) async {
    if (key.trim().isEmpty) {
      throw ApiException('Owner Key ba zai zama babu komai ba.', 400);
    }

    await _storage.write(
      key: 'mafix_owner_key',
      value: key.trim(),
    );
  }

  Future<String?> getOwnerKey() async {
    return _storage.read(key: 'mafix_owner_key');
  }

  Future<void> clearOwnerKey() async {
    await _storage.delete(key: 'mafix_owner_key');
  }

  // HTTP REQUEST

  Future<http.Response> _request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    final key = await getOwnerKey();

    if (key == null || key.trim().isEmpty) {
      throw ApiException(
        'Da farko saka MAFIX Owner Key a Settings.',
        401,
      );
    }

    final uri = Uri.parse('$baseUrl$path').replace(
      queryParameters: query,
    );

    final headers = <String, String>{
      'x-mafix-key': key.trim(),
      'accept': 'application/json',
    };

    if (body != null) {
      headers['content-type'] = 'application/json';
    }

    final request = http.Request(method, uri)
      ..headers.addAll(headers);

    if (body != null) {
      request.body = jsonEncode(body);
    }

    try {
      final streamed = await request.send().timeout(_timeout);

      return await http.Response.fromStream(streamed)
          .timeout(_timeout);
    } on TimeoutException {
      throw ApiException(
        'Lokacin haɗin backend ya ƙare. Sake gwadawa.',
        408,
      );
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(
        'An kasa haɗawa da MAFIX backend. Duba internet ɗinka.',
        0,
      );
    }
  }

  // RESPONSE DECODER

  Map<String, dynamic> _json(http.Response response) {
    dynamic decoded;

    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw ApiException(
        'Backend ya dawo da amsar da ba JSON ba ce.',
        response.statusCode,
      );
    }

    if (decoded is! Map) {
      throw ApiException(
        'Backend ya dawo da amsar da ba ta dace ba.',
        response.statusCode,
      );
    }

    final data = Map<String, dynamic>.from(decoded);

    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data['ok'] == false) {
      final error = data['error'];

      final message = error is Map
          ? '${error['message'] ?? error['error'] ?? 'An samu kuskure'}'
          : error?.toString() ?? 'HTTP ${response.statusCode}';

      throw ApiException(message, response.statusCode);
    }

    return data;
  }

  Map<String, dynamic> _extractJob(
    Map<String, dynamic> data,
    int statusCode,
  ) {
    dynamic value = data['job'] ?? data['data'];

    if (value is Map && value['job'] is Map) {
      value = value['job'];
    }

    if (value is! Map) {
      throw ApiException(
        'Backend bai dawo da bayanan aikin bidiyo ba.',
        statusCode,
      );
    }

    return Map<String, dynamic>.from(value);
  }

  // CREATE VIDEO JOB

  Future<MafixJob> createJob(
    String prompt,
    int seconds,
  ) async {
    final text = prompt.trim();

    if (text.length < 8 || text.length > 4000) {
      throw ApiException(
        'Prompt ya zama tsakanin haruffa 8 zuwa 4000.',
        400,
      );
    }

    if (seconds < 15 || seconds > 120) {
      throw ApiException(
        'Tsawon bidiyo dole ya kasance 15 zuwa 120 seconds.',
        400,
      );
    }

    final response = await _request(
      'POST',
      '/v1/jobs',
      body: {
        'prompt': text,
        'target_seconds': seconds,
        'style': 'cartoon',
        'source_image': _smartBoyReferenceImageUrl,
      },
    );

    final data = _json(response);
    final jobData = _extractJob(data, response.statusCode);

    return MafixJob.fromJson(jobData);
  }

  // GET JOB HISTORY

  Future<List<MafixJob>> getJobs() async {
    final response = await _request(
      'GET',
      '/v1/jobs',
    );

    final data = _json(response);

    dynamic items = data['jobs'] ?? data['items'];

    if (items == null && data['data'] is List) {
      items = data['data'];
    }

    if (items is Map) {
      items = items['jobs'] ?? items['items'];
    }

    if (items is! List) {
      return [];
    }

    return items
        .whereType<Map>()
        .map(
          (item) => MafixJob.fromJson(
            Map<String, dynamic>.from(item),
          ),
        )
        .toList();
  }

  // GET ONE JOB

  Future<MafixJob> getJob(String id) async {
    final response = await _request(
      'GET',
      '/v1/jobs/${Uri.encodeComponent(id)}',
    );

    final data = _json(response);

    return MafixJob.fromJson(
      _extractJob(data, response.statusCode),
    );
  }

  // RETRY JOB

  Future<MafixJob> retryJob(String id) async {
    final response = await _request(
      'POST',
      '/v1/jobs/${Uri.encodeComponent(id)}/retry',
      body: {},
    );

    final data = _json(response);

    return MafixJob.fromJson(
      _extractJob(data, response.statusCode),
    );
  }

  // CANCEL JOB

  Future<void> cancel(String id) async {
    final response = await _request(
      'POST',
      '/v1/jobs/${Uri.encodeComponent(id)}/cancel',
      body: {},
    );

    _json(response);
  }

  // GET VIDEO MANIFEST

  Future<Map<String, dynamic>> getManifest(String id) async {
    final encodedId = Uri.encodeComponent(id);

    http.Response response = await _request(
      'GET',
      '/v1/jobs/$encodedId/manifest',
    );

    // Use the media route if the manifest route is unavailable.
    if (response.statusCode == 404 ||
        response.statusCode == 405) {
      response = await _request(
        'GET',
        '/v1/jobs/$encodedId/media',
      );
    }

    final data = _json(response);

    dynamic manifest = data['manifest'] ?? data['data'];

    if (manifest is Map && manifest['manifest'] is Map) {
      manifest = manifest['manifest'];
    }

    if (manifest is! Map) {
      // Some responses may return the manifest fields directly.
      manifest = data;
    }

    return Map<String, dynamic>.from(manifest);
  }

  // GET SUBTITLES

  Future<String> getSubtitles(
    String id, {
    String format = 'srt',
  }) async {
    if (!['srt', 'vtt'].contains(format)) {
      throw ApiException(
        'Subtitle format ba daidai ba.',
        400,
      );
    }

    final response = await _request(
      'GET',
      '/v1/jobs/${Uri.encodeComponent(id)}/subtitles',
      query: {'format': format},
    );

    if (response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw ApiException(
        'Ba a samu subtitles ba. HTTP ${response.statusCode}',
        response.statusCode,
      );
    }

    final contentType =
        response.headers['content-type'] ?? '';

    if (contentType.contains('application/json')) {
      final data = _json(response);

      final subtitles =
          data['subtitles'] ?? data['content'] ?? data['text'];

      if (subtitles != null) {
        return subtitles.toString();
      }
    }

    return response.body;
  }

  // BACKEND STATUS

  Future<Map<String, dynamic>> status() async {
    final response = await _request(
      'GET',
      '/v1/status',
    );

    return _json(response);
  }

  // FACEBOOK PUBLISH

  Future<Map<String, dynamic>> publish(
    String videoUrl,
    String message,
  ) async {
    final url = videoUrl.trim();

    final uri = Uri.tryParse(url);

    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty) {
      throw ApiException(
        'Dole ne a saka cikakken public HTTPS video URL.',
        400,
      );
    }

    final response = await _request(
      'POST',
      '/v1/publish/facebook',
      body: {
        'video_url': url,
        'message': message.trim(),
      },
    );

    return _json(response);
  }
}
