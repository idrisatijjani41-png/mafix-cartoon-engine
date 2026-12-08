
import 'package:flutter/services.dart';

/// Connects Flutter to the native Android MP4 renderer.
class CartoonRenderer {
  static const MethodChannel _channel =
      MethodChannel('mafix/cartoon_renderer');

  static void setProgressListener(
    void Function(double progress)? onProgress,
  ) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') {
        final value = call.arguments;

        double progress = 0;

        if (value is num) {
          progress = value.toDouble();
        } else if (value is Map) {
          final raw = value['progress'] ??
              value['percent'] ??
              value['value'];

          if (raw is num) {
            progress = raw.toDouble();
          }
        }

        // Accept either 0–1 or 0–100 progress values.
        if (progress > 1) {
          progress /= 100;
        }

        progress = progress.clamp(0.0, 1.0);
        onProgress?.call(progress);
      }
    });
  }

  /// Starts native MP4 rendering.
  ///
  /// The arguments must match the Android CartoonRenderer
  /// implementation in MainActivity.
  static Future<String> render({
    required Map<String, dynamic> arguments,
  }) async {
    try {
      final result = await _channel.invokeMethod<dynamic>(
        'render',
        arguments,
      );

      if (result is String && result.isNotEmpty) {
        return result;
      }

      if (result is Map) {
        final path = result['path'] ??
            result['outputPath'] ??
            result['file'];

        if (path != null && path.toString().isNotEmpty) {
          return path.toString();
        }
      }

      throw const CartoonRendererException(
        'Android renderer bai dawo da hanyar MP4 ba.',
      );
    } on PlatformException catch (error) {
      throw CartoonRendererException(
        error.message ?? 'An samu matsala wajen ƙirƙirar MP4.',
      );
    }
  }

  /// Saves the rendered MP4 into the phone Downloads folder.
  static Future<String> saveToDownloads({
    required String videoPath,
  }) async {
    try {
      final result = await _channel.invokeMethod<dynamic>(
        'saveToDownloads',
        {'path': videoPath},
      );

      if (result is String) return result;

      if (result is Map) {
        return (result['path'] ??
                result['uri'] ??
                videoPath)
            .toString();
      }

      return videoPath;
    } on PlatformException catch (error) {
      throw CartoonRendererException(
        error.message ?? 'An kasa ajiye video.',
      );
    }
  }

  /// Opens the rendered MP4 in the Android video player.
  static Future<void> openInPlayer({
    required String videoPath,
  }) async {
    try {
      await _channel.invokeMethod<void>(
        'openInPlayer',
        {'path': videoPath},
      );
    } on PlatformException catch (error) {
      throw CartoonRendererException(
        error.message ?? 'An kasa buɗe video.',
      );
    }
  }
}

class CartoonRendererException implements Exception {
  final String message;

  const CartoonRendererException(this.message);

  @override
  String toString() => message;
}
