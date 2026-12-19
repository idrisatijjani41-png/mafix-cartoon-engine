import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// API client for MAFIX Stickman Cloudflare Worker.
class StickmanWorkerApi {
  StickmanWorkerApi({
    required this.ownerKey,
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const String baseUrl =
      'https://mafix-cartoon-engine.idrisatijjani41.workers.dev';

  final String ownerKey;
  final http.Client _client;

  Map<String, String> get _headers => {
        'x-mafix-key': ownerKey,
        'Authorization': 'Bearer $ownerKey',
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final response = await _client
        .post(
          _uri(path),
          headers: _headers,
          body: jsonEncode(body),
        )
        .timeout(const Duration(minutes: 3));

    Map<String, dynamic> data;

    try {
      final decoded = jsonDecode(response.body);
      data = decoded is Map<String, dynamic>
          ? decoded
          : <String, dynamic>{'data': decoded};
    } catch (_) {
      data = <String, dynamic>{'message': response.body};
    }

    if (response.statusCode < 200 ||
        response.statusCode >= 300) {
      final error = data['error'];
      final message = error is Map
          ? error['message']?.toString()
          : error?.toString();

      throw StickmanWorkerException(
        response.statusCode,
        message ??
            data['message']?.toString() ??
            'Stickman Worker request failed.',
      );
    }

    return data;
  }

  /// Generates a complete Stickman story and animation plan.
  Future<Map<String, dynamic>> createPlan({
    required String prompt,
    required int durationSeconds,
    required int characterCount,
    String style =
        'expressive 2D stickman characters with cinematic 3D environment',
  }) async {
    if (prompt.trim().length < 8) {
      throw ArgumentError(
        'Rubuta cikakken prompt na Stickman.',
      );
    }

    if (durationSeconds < 10 ||
        durationSeconds > 300) {
      throw ArgumentError.value(
        durationSeconds,
        'durationSeconds',
      );
    }

    if (characterCount < 1 ||
        characterCount > 6) {
      throw ArgumentError.value(
        characterCount,
        'characterCount',
      );
    }

    final response = await _postJson(
      '/v1/stickman/plan',
      {
        'prompt': prompt.trim(),
        'duration_seconds': durationSeconds,
        'character_count': characterCount,
        'style': style,
      },
    );

    final plan = response['plan'];

    if (plan is! Map<String, dynamic> ||
        plan['scenes'] is! List ||
        plan['characters'] is! List) {
      throw const FormatException(
        'Worker bai dawo da cikakken Stickman plan ba.',
      );
    }

    return plan;
  }

  /// Generates a 3D-style background image from a prompt.
  Future<Uint8List> generateBackground(
    String prompt,
  ) async {
    final response = await _postJson(
      '/v1/stickman/background',
      {'prompt': prompt},
    );

    final encoded = response['image_base64'];

    if (encoded is! String || encoded.isEmpty) {
      throw const FormatException(
        'Worker bai dawo da hoton background ba.',
      );
    }

    return base64Decode(encoded);
  }

  void close() {
    _client.close();
  }
}

class StickmanWorkerException implements Exception {
  const StickmanWorkerException(
    this.statusCode,
    this.message,
  );

  final int statusCode;
  final String message;

  @override
  String toString() {
    return 'StickmanWorkerException($statusCode): $message';
  }
}
