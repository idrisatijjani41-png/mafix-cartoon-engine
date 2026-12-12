import 'package:flutter/services.dart';

/// Connects Flutter to the native Android MP4 renderer.
class CartoonRenderer {
  static const MethodChannel _channel = MethodChannel('mafix/cartoon_renderer');

  static Future<double> getAudioDuration({required String audioPath}) async {
    try {
      final result = await _channel.invokeMethod<dynamic>('getAudioDuration', {
        'path': audioPath,
      });
      if (result is num && result > 0) return result.toDouble();
      if (result is Map) {
        final raw =
            result['durationSeconds'] ??
            result['duration_seconds'] ??
            result['duration'];
        if (raw is num && raw > 0) return raw.toDouble();
      }
      throw const CartoonRendererException(
        'Android could not determine the selected audio duration.',
      );
    } on PlatformException catch (error) {
      throw CartoonRendererException(
        error.message ??
            'Android could not determine the selected audio duration.',
      );
    } on MissingPluginException {
      throw const CartoonRendererException(
        'Android audio duration inspection is unavailable.',
      );
    }
  }

  static void setProgressListener(void Function(double progress)? onProgress) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;

      final value = call.arguments;
      double progress = 0;

      if (value is num) {
        progress = value.toDouble();
      } else if (value is Map) {
        final raw = value['progress'] ?? value['percent'] ?? value['value'];

        if (raw is num) {
          progress = raw.toDouble();
        }
      }

      if (progress > 1) {
        progress /= 100;
      }

      onProgress?.call(progress.clamp(0.0, 1.0).toDouble());
    });
  }

  /// Starts native MP4 rendering.
  static Future<String> render({
    required Map<String, dynamic> arguments,
  }) async {
    try {
      final result = await _channel.invokeMethod<dynamic>('render', arguments);

      if (result is String && result.trim().isNotEmpty) {
        return result;
      }

      if (result is Map) {
        final path = result['path'] ?? result['outputPath'] ?? result['file'];

        if (path != null && path.toString().trim().isNotEmpty) {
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
    } on MissingPluginException {
      throw const CartoonRendererException(
        'Ba a samu haɗin Android renderer ba. '
        'Tabbatar cewa native Android code yana cikin build.',
      );
    }
  }

  /// Cancels the current rendering operation.
  static Future<void> cancel() async {
    try {
      await _channel.invokeMethod<bool>('cancel');
    } on PlatformException catch (error) {
      throw CartoonRendererException(
        error.message ?? 'An kasa dakatar da rendering.',
      );
    } on MissingPluginException {
      throw const CartoonRendererException(
        'Ba a samu haɗin Android renderer ba.',
      );
    }
  }

  /// Saves the rendered MP4 into the phone Downloads folder.
  static Future<String> saveToDownloads({required String videoPath}) async {
    if (videoPath.trim().isEmpty) {
      throw const CartoonRendererException('Hanyar video ba ta nan.');
    }

    try {
      final result = await _channel.invokeMethod<dynamic>('saveToDownloads', {
        'path': videoPath,
      });

      if (result is String && result.isNotEmpty) {
        return result;
      }

      if (result is Map) {
        final savedPath = result['path'] ?? result['uri'];

        if (savedPath != null && savedPath.toString().isNotEmpty) {
          return savedPath.toString();
        }
      }

      throw const CartoonRendererException(
        'Ba a samu sakamakon ajiye video ba.',
      );
    } on PlatformException catch (error) {
      throw CartoonRendererException(error.message ?? 'An kasa ajiye video.');
    } on MissingPluginException {
      throw const CartoonRendererException(
        'Ba a samu aikin ajiye video na Android ba.',
      );
    }
  }

  /// Opens the rendered MP4 in the Android video player.
  static Future<void> openInPlayer({required String videoPath}) async {
    if (videoPath.trim().isEmpty) {
      throw const CartoonRendererException('Hanyar video ba ta nan.');
    }

    try {
      final result = await _channel.invokeMethod<dynamic>('openInPlayer', {
        'path': videoPath,
      });

      if (result == false) {
        throw const CartoonRendererException('Android bai iya buɗe video ba.');
      }
    } on PlatformException catch (error) {
      throw CartoonRendererException(error.message ?? 'An kasa buɗe video.');
    } on MissingPluginException {
      throw const CartoonRendererException(
        'Ba a samu video player connection ba.',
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
