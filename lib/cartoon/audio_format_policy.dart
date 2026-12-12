import 'package:path/path.dart' as path;

/// Audio formats supported by the audio upload and Android conversion path.
class AudioFormatPolicy {
  static const Set<String> supportedExtensions = {'mp3', 'aac', 'm4a'};
  static const int maxAudioBytes = 12 * 1024 * 1024;

  static bool isSupported(String filePath) {
    final extension = path
        .extension(filePath)
        .replaceFirst('.', '')
        .toLowerCase();
    return supportedExtensions.contains(extension);
  }

  static String mimeTypeFor(String fileName) {
    final extension = path
        .extension(fileName)
        .replaceFirst('.', '')
        .toLowerCase();

    return switch (extension) {
      'mp3' => 'audio/mpeg',
      'aac' => 'audio/aac',
      'm4a' => 'audio/mp4',
      _ => throw ArgumentError.value(
        fileName,
        'fileName',
        'Unsupported audio format.',
      ),
    };
  }

  static const int outputWidth = 720;
  static const int outputHeight = 1280;
  static const int outputFps = 24;

  static int frameCountForDuration(double seconds) {
    if (seconds <= 0) {
      throw ArgumentError.value(
        seconds,
        'seconds',
        'Duration must be positive.',
      );
    }
    return (seconds * outputFps).ceil();
  }

  static String? validateRequest({
    required bool audioEnabled,
    required String prompt,
    String? audioFileName,
    int? audioBytes,
  }) {
    if (audioEnabled) {
      if (audioFileName == null || audioFileName.trim().isEmpty) {
        return 'Zaɓi audio file kafin ka ci gaba.';
      }

      if (!isSupported(audioFileName)) {
        return 'A saka MP3, M4A ko AAC audio kawai.';
      }

      if (audioBytes == null || audioBytes <= 0) {
        return 'Audio file ɗin babu komai ko ba a iya karanta shi ba.';
      }

      if (audioBytes > maxAudioBytes) {
        return 'Audio ya wuce 12 MB.';
      }

      return null;
    }

    final text = prompt.trim();

    if (text.length < 8) {
      return 'Rubuta prompt mai aƙalla haruffa 8.';
    }

    if (text.length > 4000) {
      return 'Prompt ya wuce haruffa 4000.';
    }

    return null;
  }
}
