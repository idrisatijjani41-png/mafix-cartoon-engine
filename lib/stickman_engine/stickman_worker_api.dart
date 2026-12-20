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
      data = <String, dynamic>{
        'message': response.body,
      };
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

  /// Generates the complete story plan from the prompt.
  ///
  /// Duration and character count are intentionally not sent
  /// to the Worker. The AI must infer them from the prompt.
  Future<Map<String, dynamic>> createPlan({
    required String prompt,

    // Retained for compatibility with existing callers.
    // These values are deliberately not sent to the Worker.
    int? durationSeconds,
    int? characterCount,

    String style =
        'classic 2D black-line stick figures; prompt-only control of character count, clothing, held objects, actions, body movement, facing direction, camera, dialogue, subtitles and scene changes; no clothing or props unless explicitly requested; plain white background unless the prompt explicitly requests a setting; preserve every requested character in every applicable scene',
  }) async {
    final cleanPrompt = prompt.trim();

    if (cleanPrompt.length < 8) {
      throw ArgumentError(
        'Rubuta cikakken prompt na Stickman.',
      );
    }

    final response = await _postJson(
      '/v1/stickman/plan',
      {
        'prompt': cleanPrompt,
        'style': style,
        'rendering_rules': {
          'character_count_source': 'prompt_only',
          'default_character_style': 'plain black stick figure line art',
          'clothing_default': 'none',
          'props_default': 'none',
          'background_default': 'plain white',
          'clothing_and_props': 'only when explicitly requested by prompt',
          'movement': 'use timed action beats including walking, turning, looking sideways and looking away from camera when requested',
          'dialogue': 'assign every line to the correct character and avoid overlapping speakers',
        },
      },
    );

    final plan = response['plan'];

    if (plan is! Map<String, dynamic>) {
      throw const FormatException(
        'Worker bai dawo da AI plan ba.',
      );
    }

    final characters = plan['characters'];
    final scenes = plan['scenes'];

    if (characters is! List ||
        scenes is! List ||
        characters.isEmpty ||
        scenes.isEmpty) {
      throw const FormatException(
        'Worker bai dawo da characters da scenes cikakku ba.',
      );
    }

    if (characters.length > 6) {
      throw const FormatException(
        'AI plan ya dawo da characters fiye da iyakar 6.',
      );
    }

    if (scenes.length > 8) {
      throw const FormatException(
        'AI plan ya dawo da scenes fiye da iyakar 8.',
      );
    }

    // The Worker AI director owns duration when the prompt does not specify
    // one. Never substitute a fixed local default (such as 30 seconds) when
    // the Worker omits or corrupts duration_seconds.
    final rawDuration = plan['duration_seconds'];
    final duration = rawDuration is num
        ? rawDuration.toInt()
        : int.tryParse(rawDuration?.toString() ?? '');

    if (duration == null || duration < 5 || duration > 300) {
      throw const FormatException(
        'Worker bai dawo da ingantaccen AI duration_seconds (5 zuwa 300) ba.',
      );
    }

    for (var i = 0; i < characters.length; i++) {
      if (characters[i] is! Map) {
        throw FormatException(
          'Character ${i + 1} bai cika ba.',
        );
      }
    }

    for (var i = 0; i < scenes.length; i++) {
      final scene = scenes[i];

      if (scene is! Map) {
        throw FormatException(
          'Scene ${i + 1} bai cika ba.',
        );
      }

      final backgroundPrompt =
          scene['background_prompt']?.toString() ??
          scene['location']?.toString() ??
          scene['description']?.toString() ??
          '';

      // An empty background prompt is valid: the renderer then uses white.
    }

    return <String, dynamic>{...plan, 'duration_seconds': duration};
  }

  /// Generates a background image for a scene.
  Future<Uint8List> generateBackground(
    String prompt,
  ) async {
    final cleanPrompt = prompt.trim();

    if (cleanPrompt.isEmpty) {
      throw ArgumentError(
        'Background prompt ba zai zama babu komai ba.',
      );
    }

    final response = await _postJson(
      '/v1/stickman/background',
      {
        'prompt': cleanPrompt,
      },
    );

    final encoded = response['image_base64'];

    if (encoded is! String || encoded.isEmpty) {
      throw const FormatException(
        'Worker bai dawo da hoton background ba.',
      );
    }

    try {
      final bytes = base64Decode(encoded);

      if (bytes.isEmpty) {
        throw const FormatException(
          'Background image babu bayanai.',
        );
      }

      return bytes;
    } on FormatException {
      rethrow;
    } catch (error) {
      throw FormatException(
        'Ba a iya karanta background image ba: $error',
      );
    }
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
