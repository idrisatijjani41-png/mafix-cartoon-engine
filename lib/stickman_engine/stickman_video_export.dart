
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Connects Flutter Stickman Engine to native Android MP4 encoder.
class StickmanVideoExport {
  StickmanVideoExport();

  static const MethodChannel _channel = MethodChannel(
    'mafix/stickman_video',
  );

  static const MethodChannel _mediaChannel = MethodChannel(
    'mafix/media',
  );

  Future<String> exportMp4({
    required List<String> framePaths,
    required int durationSeconds,
    String? audioPath,
    List<Map<String, Object?>> audioSegments = const [],
    void Function(double progress)? onProgress,
  }) async {
    if (framePaths.isEmpty) {
      throw ArgumentError('Ba a samar da frame ba.');
    }

    if (durationSeconds < 1 || durationSeconds > 300) {
      throw ArgumentError(
        'Duration dole ya kasance tsakanin 1 zuwa 300 seconds.',
      );
    }

    // Verify every frame before sending work to native Android.
    for (var i = 0; i < framePaths.length; i++) {
      final path = framePaths[i].trim();

      if (path.isEmpty) {
        throw StateError('Frame ${i + 1} ba shi da file path.');
      }

      final file = File(path);

      if (!await file.exists()) {
        throw StateError('Ba a samu frame ${i + 1} ba: $path');
      }

      if (await file.length() < 100) {
        throw StateError('Frame ${i + 1} bai cika ba.');
      }
    }

    if (audioPath != null && audioPath.trim().isEmpty) {
      audioPath = null;
    }

    if (audioPath != null) {
      final audioFile = File(audioPath);

      if (!await audioFile.exists()) {
        throw StateError('Ba a samu audio file ba: $audioPath');
      }

      if (await audioFile.length() <= 44) {
        throw StateError('Audio file bai cika ba.');
      }
    }

    final validAudioSegments = <Map<String, Object?>>[];

    for (final segment in audioSegments) {
      final rawPath = segment['path'];
      final rawStart = segment['startMilliseconds'];

      if (rawPath is! String ||
          rawPath.trim().isEmpty ||
          rawStart is! num ||
          rawStart < 0) {
        continue;
      }

      final path = rawPath.trim();
      final file = File(path);

      if (!await file.exists()) {
        throw StateError('Ba a samu dialogue audio ba: $path');
      }

      if (await file.length() <= 44) {
        throw StateError('Dialogue audio bai cika ba: $path');
      }

      validAudioSegments.add({
        'path': path,
        'startMilliseconds': rawStart.toInt(),
      });
    }

    // Audio is optional: a prompt without dialogue exports a silent MP4.

    if (onProgress != null) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'progress') {
          final value = call.arguments;

          if (value is num) {
            onProgress(
              value.toDouble().clamp(0.0, 1.0).toDouble(),
            );
          }
        }
      });
    }

    try {
      final arguments = <String, dynamic>{
        'framePaths': framePaths,
        'durationSeconds': durationSeconds,
      };

      if (validAudioSegments.isNotEmpty) {
        arguments['audioSegments'] = validAudioSegments;
      } else if (audioPath != null) {
        arguments['audioPath'] = audioPath;
      }

      final result = await _channel.invokeMethod<String>(
        'renderFrames',
        arguments,
      );

      if (result == null || result.trim().isEmpty) {
        throw StateError(
          'Android bai dawo da MP4 path ba.',
        );
      }

      final outputPath = result.trim();
      final outputFile = File(outputPath);

      if (!await outputFile.exists()) {
        throw StateError(
          'Android ya dawo da path amma MP4 file bai wanzu ba.',
        );
      }

      final outputLength = await outputFile.length();

      if (outputLength < 1024) {
        throw StateError(
          'MP4 file bai cika ba. Size: $outputLength bytes.',
        );
      }

      if (onProgress != null) {
        onProgress(1.0);
      }

      return outputPath;
    } on PlatformException catch (error) {
      throw StateError(
        'Stickman MP4 export ya gaza: '
        '${error.message ?? error.code}',
      );
    } finally {
      if (onProgress != null) {
        _channel.setMethodCallHandler(null);
      }
    }
  }

  /// Fast export: frames are streamed to the Android encoder one at a time as
  /// raw pixels. No PNG files, no disk, no decoding. [produceFrames] receives
  /// a `pushFrame` function and must call it for frames 0 .. duration x 30 - 1
  /// in order.
  Future<String> exportStreaming({
    required int durationSeconds,
    required Future<void> Function(
      Future<void> Function(Uint8List rgba, int frameIndex) pushFrame,
    ) produceFrames,
    List<Map<String, Object?>> audioSegments = const [],
    void Function(double progress)? onFinishProgress,
  }) async {
    if (durationSeconds < 1 || durationSeconds > 300) {
      throw ArgumentError(
        'Duration dole ya kasance tsakanin 1 zuwa 300 seconds.',
      );
    }

    final validAudioSegments = <Map<String, Object?>>[];

    for (final segment in audioSegments) {
      final rawPath = segment['path'];
      final rawStart = segment['startMilliseconds'];

      if (rawPath is! String ||
          rawPath.trim().isEmpty ||
          rawStart is! num ||
          rawStart < 0) {
        continue;
      }

      final path = rawPath.trim();
      final file = File(path);

      if (!await file.exists()) {
        throw StateError('Ba a samu dialogue audio ba: $path');
      }

      if (await file.length() <= 44) {
        throw StateError('Dialogue audio bai cika ba: $path');
      }

      validAudioSegments.add({
        'path': path,
        'startMilliseconds': rawStart.toInt(),
      });
    }

    if (onFinishProgress != null) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'progress') {
          final value = call.arguments;
          if (value is num) {
            onFinishProgress(value.toDouble().clamp(0.0, 1.0).toDouble());
          }
        }
      });
    }

    var finished = false;

    try {
      await _channel.invokeMethod<int>(
        'beginStream',
        {'durationSeconds': durationSeconds},
      );

      await produceFrames((rgba, frameIndex) async {
        await _channel.invokeMethod<void>(
          'pushFrame',
          {'index': frameIndex, 'rgba': rgba},
        );
      });

      final result = await _channel.invokeMethod<String>(
        'finishStream',
        {'audioSegments': validAudioSegments},
      );

      if (result == null || result.trim().isEmpty) {
        throw StateError('Android bai dawo da MP4 path ba.');
      }

      final outputPath = result.trim();
      final outputFile = File(outputPath);

      if (!await outputFile.exists()) {
        throw StateError(
          'Android ya dawo da path amma MP4 file bai wanzu ba.',
        );
      }

      final outputLength = await outputFile.length();

      if (outputLength < 1024) {
        throw StateError('MP4 file bai cika ba. Size: $outputLength bytes.');
      }

      finished = true;
      return outputPath;
    } on PlatformException catch (error) {
      throw StateError(
        'Stickman MP4 export ya gaza: ${error.message ?? error.code}',
      );
    } finally {
      if (!finished) {
        try {
          await _channel.invokeMethod<void>('cancelStream');
        } catch (_) {}
      }

      if (onFinishProgress != null) {
        _channel.setMethodCallHandler(null);
      }
    }
  }

  /// Opens the generated Stickman MP4 using Android's video player.
  Future<bool> openInPlayer(String videoPath) async {
    final path = videoPath.trim();

    if (path.isEmpty) {
      throw ArgumentError('Ba a samu hanyar bidiyon ba.');
    }

    final file = File(path);

    if (!await file.exists() || await file.length() < 1024) {
      throw StateError('MP4 file bai wanzu ba ko bai cika ba.');
    }

    try {
      final result = await _mediaChannel.invokeMethod<bool>(
        'openInPlayer',
        {'path': path},
      );

      return result ?? false;
    } on PlatformException catch (error) {
      throw StateError(
        'An kasa buɗe bidiyon: ${error.message ?? error.code}',
      );
    }
  }

  /// Saves the generated Stickman MP4 into Downloads.
  Future<String> saveToDownloads(String videoPath) async {
    final path = videoPath.trim();

    if (path.isEmpty) {
      throw ArgumentError('Ba a samu hanyar bidiyon ba.');
    }

    final file = File(path);

    if (!await file.exists() || await file.length() < 1024) {
      throw StateError('MP4 file bai wanzu ba ko bai cika ba.');
    }

    try {
      final result = await _mediaChannel.invokeMethod<String>(
        'saveToDownloads',
        {'path': path},
      );

      if (result == null || result.isEmpty) {
        throw StateError(
          'Android bai dawo da hanyar Downloads ba.',
        );
      }

      return result;
    } on PlatformException catch (error) {
      throw StateError(
        'An kasa ajiye bidiyon: ${error.message ?? error.code}',
      );
    }
  }
}
