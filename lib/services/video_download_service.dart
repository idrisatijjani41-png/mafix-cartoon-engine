
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class VideoDownloadService {
  Future<File> downloadVideo(
    String videoUrl, {
    void Function(double progress)? onProgress,
  }) async {
    final uri = Uri.tryParse(videoUrl);

    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty) {
      throw Exception('Video URL ba daidai ba ne.');
    }

    final directory = await getApplicationDocumentsDirectory();
    final videoDirectory = Directory(
      '${directory.path}/mafix_videos',
    );

    if (!await videoDirectory.exists()) {
      await videoDirectory.create(recursive: true);
    }

    final filename =
        'mafix_${DateTime.now().millisecondsSinceEpoch}.mp4';

    final file = File('${videoDirectory.path}/$filename');

    final request = http.Request('GET', uri);
    final response = await http.Client().send(request);

    if (response.statusCode < 200 ||
        response.statusCode >= 300) {
      throw Exception(
        'An kasa sauke video. HTTP ${response.statusCode}',
      );
    }

    final totalBytes = response.contentLength ?? 0;
    var receivedBytes = 0;

    final sink = file.openWrite();

    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;

        if (totalBytes > 0) {
          onProgress?.call(receivedBytes / totalBytes);
        }
      }

      await sink.flush();
      await sink.close();

      if (!await file.exists() || await file.length() == 0) {
        throw Exception('Video ɗin da aka sauke babu komai.');
      }

      onProgress?.call(1);
      return file;
    } catch (_) {
      await sink.close();
      if (await file.exists()) {
        await file.delete();
      }
      rethrow;
    }
  }
}
