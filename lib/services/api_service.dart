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

  static const FlutterSecureStorage _storage =
      FlutterSecureStorage();

  static const Duration _timeout = Duration(seconds: 45);

  Future<void> saveOwnerKey(String key) async {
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

  Future<http.Response> _request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    final key = await getOwnerKey();

    if (key == null || key.isEmpty) {
      throw ApiException(
        'Da farko saka MAFIX Owner Key a Settings.',
        401,
      );
    }

    final uri = Uri.parse('$baseUrl$path').replace(
      queryParameters: query,
    );

    final headers = <String, String>{
      'x-mafix-key': key,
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
    } catch (e) {
      if (e is ApiException) rethrow;

      throw ApiException(
        'An kasa haɗawa da MAFIX backend. Duba internet ɗinka.',
        0,
      );
    }
  }

  Map<String, dynamic> _json(http.Response response) {
    Map<String, dynamic> data;

    try {
      final decoded = jsonDecode(response.body);

      if (decoded is! Map<String, dynamic>) {
        throw const FormatException();
      }

      data = decoded;
    } catch (_) {
      throw ApiException(
        'Backend ya dawo da amsar da ba ta dace ba.',
        response.statusCode,
      );
    }

    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data['ok'] == false) {
      final error = data['error'];

      final message = error is Map
          ? '${error['message'] ?? 'An samu kuskure'}'
          : 'HTTP ${response.statusCode}';

      throw ApiException(message, response.statusCode);
    }

    return data;
  }

  // CREATE NEW VIDEO JOB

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
      },
    );

    final data = _json(response);
    final job = data['job'];

    if (job is! Map<String, dynamic>) {
      throw ApiException(
        'Backend bai dawo da job ba.',
        response.statusCode,
      );
    }

    return MafixJob.fromJson(job);
  }

  // GET ALL JOBS

  Future<List<MafixJob>> getJobs() async {
    final response = await _request(
      'GET',
      '/v1/jobs',
    );

    final data = _json(response);
    final items = data['jobs'];

    if (items is! List) {
      return [];
    }

    return items
        .whereType<Map<String, dynamic>>()
        .map(MafixJob.fromJson)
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
      data['job'] as Map<String, dynamic>,
    );
  }

  // RETRY FAILED OR PAUSED JOB

  Future<MafixJob> retryJob(String id) async {
    final response = await _request(
      'POST',
      '/v1/jobs/${Uri.encodeComponent(id)}/retry',
      body: {},
    );

    final data = _json(response);

    return MafixJob.fromJson(
      data['job'] as Map<String, dynamic>,
    );
  }

  // GET GENERATED MEDIA

  Future<Map<String, dynamic>> getManifest(String id) async {
    final response = await _request(
      'GET',
      '/v1/jobs/${Uri.encodeComponent(id)}/media',
    );

    final data = _json(response);

    return data['manifest'] as Map<String, dynamic>;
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
        'Ba a samu subtitles ba.',
        response.statusCode,
      );
    }

    return response.body;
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

  // CHECK BACKEND STATUS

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
    final response = await _request(
      'POST',
      '/v1/publish/facebook',
      body: {
        'video_url': videoUrl,
        'message': message,
      },
    );

    return _json(response);
  }
}
