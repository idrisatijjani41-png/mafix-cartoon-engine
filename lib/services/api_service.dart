import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../models/mafix_job.dart';

class ApiException implements Exception {
  final String message;
  final int statusCode;
  ApiException(this.message, this.statusCode);
  @override
  String toString() => message;
}

class ApiService {
  static const baseUrl = 'https://mafix-cartoon-engine.idrisatijjani41.workers.dev';
  static const _storage = FlutterSecureStorage();
  Future<void> saveOwnerKey(String key) async => _storage.write(key: 'mafix_owner_key', value: key.trim());
  Future<String?> getOwnerKey() => _storage.read(key: 'mafix_owner_key');

  Future<http.Response> _request(String method, String path, {Object? body}) async {
    final key = await getOwnerKey();
    if (key == null || key.isEmpty) throw ApiException('Da farko saka MAFIX Owner Key a Settings.', 401);
    final uri = Uri.parse('$baseUrl$path');
    final headers = {'x-mafix-key': key, 'accept': 'application/json'};
    if (body != null) headers['content-type'] = 'application/json';
    final req = http.Request(method, uri)..headers.addAll(headers);
    if (body != null) req.body = jsonEncode(body);
    final streamed = await req.send().timeout(const Duration(seconds: 45));
    return http.Response.fromStream(streamed);
  }

  Map<String, dynamic> _json(http.Response r) {
    final data = jsonDecode(r.body);
    if (data is! Map<String, dynamic>) throw ApiException('Amsa daga backend ba ta dace ba.', r.statusCode);
    if (r.statusCode < 200 || r.statusCode >= 300 || data['ok'] == false) {
      final e = data['error'];
      throw ApiException(e is Map ? '${e['message'] ?? 'An samu kuskure'}' : 'HTTP ${r.statusCode}', r.statusCode);
    }
    return data;
  }

  Future<MafixJob> createJob(String prompt, int seconds) async {
    final r = await _request('POST', '/v1/jobs', body: {
      'prompt': prompt.trim(), 'target_seconds': seconds, 'style': 'cartoon'
    });
    return MafixJob.fromJson(_json(r)['job'] as Map<String, dynamic>);
  }

  Future<MafixJob> getJob(String id) async {
    final r = await _request('GET', '/v1/jobs/${Uri.encodeComponent(id)}');
    return MafixJob.fromJson(_json(r)['job'] as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getManifest(String id) async {
    final r = await _request('GET', '/v1/jobs/${Uri.encodeComponent(id)}/media');
    return _json(r)['manifest'] as Map<String, dynamic>;
  }

  Future<String> getSubtitles(String id, {String format = 'srt'}) async {
    final r = await _request('GET', '/v1/jobs/${Uri.encodeComponent(id)}/subtitles?format=$format');
    if (r.statusCode < 200 || r.statusCode >= 300) throw ApiException('Ba a samu subtitles ba.', r.statusCode);
    return r.body;
  }

  Future<void> cancel(String id) async {
    final r = await _request('POST', '/v1/jobs/${Uri.encodeComponent(id)}/cancel', body: {});
    _json(r);
  }

  Future<Map<String, dynamic>> publish(String videoUrl, String message) async {
    final r = await _request('POST', '/v1/publish/facebook', body: {
      'video_url': videoUrl, 'message': message,
    });
    return _json(r);
  }

  Future<Map<String, dynamic>> status() async {
    final r = await _request('GET', '/v1/status');
    return _json(r);
  }
}
