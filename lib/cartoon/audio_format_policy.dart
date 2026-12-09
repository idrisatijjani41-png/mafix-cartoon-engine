/// Extension policy used before handing audio to Android MediaExtractor.
class AudioFormatPolicy {
  static const supportedExtensions = <String>{'mp3', 'aac', 'm4a'};

  static bool isSupported(String path) {
    final filename = path.trim().toLowerCase();
    final dot = filename.lastIndexOf('.');
    return dot >= 0 && supportedExtensions.contains(filename.substring(dot + 1));
  }
}
