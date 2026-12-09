import 'package:path/path.dart' as path;

/// Audio formats supported by the audio upload and Android conversion path.
class AudioFormatPolicy {
  static const Set<String> supportedExtensions = {'mp3', 'aac', 'm4a'};

  static bool isSupported(String filePath) {
    final extension = path.extension(filePath).replaceFirst('.', '').toLowerCase();
    return supportedExtensions.contains(extension);
  }
}
