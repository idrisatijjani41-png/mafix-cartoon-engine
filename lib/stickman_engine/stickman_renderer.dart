
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'stickman_animation.dart';
import 'stickman_models.dart';

class StickmanRenderer extends StatefulWidget {
  const StickmanRenderer({
    super.key,
    required this.scene,
    this.animate = true,
    this.progress = 0,
  });

  final StickmanScene scene;
  final bool animate;
  final double progress;

  static Future<Uint8List> renderFrame({
    required StickmanScene scene,
    required double progress,
    Uint8List? backgroundBytes,
    ui.Image? backgroundImage,
    int width = 1080,
    int height = 1920,
    Map<int, String> characterPositions = const {},
    Map<int, String> characterEmotions = const {},
    String camera = 'Static cinematic camera',
    String lighting = 'Soft cinematic lighting',
  }) async {
    if (width < 1 || height < 1) {
      throw ArgumentError('Frame size bai dace ba.');
    }

    ui.Codec? codec;
    ui.Image? decodedImage;

    if (backgroundImage == null &&
        backgroundBytes != null &&
        backgroundBytes.isNotEmpty) {
      codec = await ui.instantiateImageCodec(backgroundBytes);
      final frame = await codec.getNextFrame();
      decodedImage = frame.image;
    }

    final activeBackground = backgroundImage ?? decodedImage;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final size = Size(width.toDouble(), height.toDouble());

    ui.Picture? picture;
    ui.Image? outputImage;

    try {
      final painter = _ScenePainter(
        progress: progress.clamp(0.0, 1.0).toDouble(),
        scene: scene,
        backgroundImage: activeBackground,
        characterPositions: characterPositions,
        characterEmotions: characterEmotions,
        camera: camera,
        lighting: lighting,
      );

      painter.paint(canvas, size);

      picture = recorder.endRecording();
      outputImage = await picture.toImage(width, height);

      final data = await outputImage.toByteData(
        format: ui.ImageByteFormat.png,
      );

      if (data == null) {
        throw StateError('An kasa samar da PNG frame.');
      }

      return data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
    } finally {
      outputImage?.dispose();
      picture?.dispose();
      decodedImage?.dispose();
      codec?.dispose();
    }
  }

  @override
  State<StickmanRenderer> createState() =>
      _StickmanRendererState();
}

class _StickmanRendererState extends State<StickmanRenderer>
    with SingleTickerProviderStateMixin {
  late final AnimationController clock;

  @override
  void initState() {
    super.initState();

    clock = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );

    if (widget.animate) {
      clock.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant StickmanRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.animate && !clock.isAnimating) {
      clock.repeat();
    } else if (!widget.animate && clock.isAnimating) {
      clock.stop();
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate) {
      return CustomPaint(
        painter: _ScenePainter(
          progress: widget.progress.clamp(0.0, 1.0).toDouble(),
          scene: widget.scene,
        ),
        child: const SizedBox.expand(),
      );
    }

    return AnimatedBuilder(
      animation: clock,
      builder: (context, child) {
        return CustomPaint(
          painter: _ScenePainter(
            progress: clock.value,
            scene: widget.scene,
          ),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

class _ScenePainter extends CustomPainter {
  const _ScenePainter({
    required this.progress,
    required this.scene,
    this.backgroundImage,
    this.characterPositions = const {},
    this.characterEmotions = const {},
    this.camera = 'Static cinematic camera',
    this.lighting = 'Soft cinematic lighting',
  });

  final double progress;
  final StickmanScene scene;
  final ui.Image? backgroundImage;
  final Map<int, String> characterPositions;
  final Map<int, String> characterEmotions;
  final String camera;
  final String lighting;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;

    canvas.save();

    _applyCamera(canvas, size);

    if (backgroundImage != null) {
      paintImage(
        canvas: canvas,
        rect: rect,
        image: backgroundImage!,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
      );
    } else {
      _drawDefaultBackground(canvas, size, rect);
    }

    _drawCharacters(canvas, size);
    _applyLighting(canvas, size);

    canvas.restore();

    _drawSubtitle(canvas, size);
  }

  void _applyCamera(Canvas canvas, Size size) {
    final value = camera.toLowerCase();

    var zoom = 1.0;

    if (value.contains('close-up') ||
        value.contains('close up') ||
        value.contains('zoom in')) {
      zoom = 1.16;
    } else if (value.contains('wide') ||
        value.contains('zoom out')) {
      zoom = 0.92;
    }

    var panX = 0.0;
    var panY = 0.0;

    if (value.contains('pan left')) {
      panX = size.width * 0.025;
    } else if (value.contains('pan right')) {
      panX = -size.width * 0.025;
    }

    if (value.contains('pan up')) {
      panY = size.height * 0.02;
    } else if (value.contains('pan down')) {
      panY = -size.height * 0.02;
    }

    if (value.contains('handheld') ||
        value.contains('camera shake')) {
      panX += math.sin(progress * math.pi * 16) * size.width * 0.003;
      panY += math.cos(progress * math.pi * 13) * size.height * 0.002;
    }

    canvas.translate(
      size.width / 2 + panX,
      size.height / 2 + panY,
    );

    canvas.scale(zoom);

    canvas.translate(
      -size.width / 2,
      -size.height / 2,
    );
  }

  void _drawDefaultBackground(
    Canvas canvas,
    Size size,
    Rect rect,
  ) {
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Color(0xff9bd5ff),
            Color(0xffeaf5ff),
            Color(0xfff4dfbd),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(rect),
    );

    final groundY = size.height * 0.78;

    canvas.drawRect(
      Rect.fromLTWH(
        0,
        groundY,
        size.width,
        size.height - groundY,
      ),
      Paint()..color = const Color(0xff80ad68),
    );

    canvas.drawCircle(
      Offset(size.width * 0.82, size.height * 0.16),
      size.width * 0.075,
      Paint()..color = const Color(0xffffd66b),
    );
  }

  void _drawCharacters(Canvas canvas, Size size) {
    final groundY = size.height * 0.78;
    final count = scene.characters.length;

    if (count == 0) return;

    final scale = math.min(
      size.width / (count * 150.0),
      size.height / 300,
    ).clamp(0.48, 1.0).toDouble();

    final usedPositions = <int, double>{};

    for (var i = 0; i < count; i++) {
      final character = scene.characters[i];

      final positionText =
          characterPositions[character.index] ?? '';

      final x = _resolvePosition(
        positionText,
        i,
        count,
        size,
        usedPositions,
      );

      usedPositions[character.index] = x;

      final phase = (progress + i * 0.13) % 1;

      final emotion =
          characterEmotions[character.index] ?? '';

      _drawCharacter(
        canvas,
        Offset(x, groundY - 3),
        character,
        phase,
        scale,
        emotion,
      );
    }
  }

  double _resolvePosition(
    String instruction,
    int index,
    int count,
    Size size,
    Map<int, double> usedPositions,
  ) {
    final value = instruction.toLowerCase();

    final left = size.width * 0.18;
    final center = size.width * 0.50;
    final right = size.width * 0.82;

    double? target;

    if (value.contains('far left') ||
        value.contains('extreme left')) {
      target = size.width * 0.10;
    } else if (value.contains('far right') ||
        value.contains('extreme right')) {
      target = size.width * 0.90;
    } else if (value.contains('left')) {
      target = left;
    } else if (value.contains('right')) {
      target = right;
    } else if (value.contains('center') ||
        value.contains('middle')) {
      target = center;
    }

    if (target == null) {
      target = size.width * (index + 1) / (count + 1);
    }

    final occupied = usedPositions.values.toList();

    if (occupied.any(
      (x) => (x - target!).abs() < size.width * 0.13,
    )) {
      final alternatives = [
        left,
        center,
        right,
      ];

      alternatives.sort(
        (a, b) => occupied
            .fold<double>(
              0,
              (sum, x) => sum + (x - a).abs(),
            )
            .compareTo(
              occupied.fold<double>(
                0,
                (sum, x) => sum + (x - b).abs(),
              ),
            ),
      );

      for (final alternative in alternatives) {
        if (occupied.every(
          (x) => (x - alternative).abs() >= size.width * 0.13,
        )) {
          target = alternative;
          break;
        }
      }
    }

    // Fallback yana tabbatar da cewa ba za a kira clamp a kan null ba.
    final resolvedTarget = target ?? center;

    return resolvedTarget
        .clamp(
          size.width * 0.08,
          size.width * 0.92,
        )
        .toDouble();
  }

  void _drawCharacter(
    Canvas canvas,
    Offset origin,
    StickmanCharacter character,
    double t,
    double scale,
    String emotion,
  ) {
    final pose = StickmanAnimation.pose(character.action, t);

    canvas.save();

    canvas.translate(
      origin.dx,
      origin.dy + pose.bob * scale,
    );

    canvas.scale(scale);

    final stroke = Paint()
      ..color = character.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;

    final fill = Paint()..color = character.color;

    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(0, 5),
        width: 45,
        height: 9,
      ),
      Paint()..color = Colors.black.withOpacity(0.14),
    );

    canvas.drawCircle(
      const Offset(0, -112),
      23,
      fill,
    );

    _drawEyes(canvas, emotion);

    _drawMouth(
      canvas,
      character.action,
      emotion,
      t,
    );

    canvas.save();

    canvas.translate(0, -84);
    canvas.rotate(pose.tilt);

    canvas.drawLine(
      Offset.zero,
      const Offset(0, 57),
      stroke,
    );

    canvas.drawLine(
      Offset.zero,
      Offset(
        -36 * math.cos(pose.leftArm),
        36 * math.sin(pose.leftArm),
      ),
      stroke,
    );

    canvas.drawLine(
      Offset.zero,
      Offset(
        36 * math.cos(pose.rightArm),
        36 * math.sin(pose.rightArm),
      ),
      stroke,
    );

    canvas.restore();

    canvas.drawLine(
      const Offset(0, -27),
      Offset(
        -27 * math.sin(pose.leftLeg),
        51 * math.cos(pose.leftLeg),
      ),
      stroke,
    );

    canvas.drawLine(
      const Offset(0, -27),
      Offset(
        27 * math.sin(pose.rightLeg),
        51 * math.cos(pose.rightLeg),
      ),
      stroke,
    );

    canvas.restore();
  }

  void _drawEyes(Canvas canvas, String emotion) {
    final value = emotion.toLowerCase();

    final eyePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    if (value.contains('sleep') ||
        value.contains('tired') ||
        value.contains('closed eyes')) {
      final closedEye = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;

      canvas.drawLine(
        const Offset(-11, -117),
        const Offset(-4, -117),
        closedEye,
      );

      canvas.drawLine(
        const Offset(4, -117),
        const Offset(11, -117),
        closedEye,
      );

      return;
    }

    canvas.drawCircle(
      const Offset(-7, -117),
      3,
      eyePaint,
    );

    canvas.drawCircle(
      const Offset(7, -117),
      3,
      eyePaint,
    );
  }

  void _drawMouth(
    Canvas canvas,
    StickmanAction action,
    String emotion,
    double t,
  ) {
    final value = emotion.toLowerCase();

    if (action == StickmanAction.talk) {
      final movement = math.sin(t * math.pi * 8).abs();

      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(0, -105),
          width: 5 + movement * 4,
          height: 2.5 + movement * 7,
        ),
        Paint()..color = Colors.black87,
      );

      return;
    }

    if (value.contains('angry') ||
        value.contains('serious')) {
      canvas.drawArc(
        Rect.fromCircle(
          center: const Offset(0, -100),
          radius: 7,
        ),
        math.pi + 0.2,
        math.pi - 0.4,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );

      return;
    }

    if (value.contains('sad') ||
        value.contains('cry') ||
        value.contains('afraid')) {
      canvas.drawArc(
        Rect.fromCircle(
          center: const Offset(0, -99),
          radius: 7,
        ),
        0.2,
        math.pi - 0.4,
        false,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );

      return;
    }

    canvas.drawArc(
      Rect.fromCircle(
        center: const Offset(0, -106),
        radius: 7,
      ),
      0.2,
      math.pi - 0.4,
      false,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  void _applyLighting(Canvas canvas, Size size) {
    final value = lighting.toLowerCase();
    final rect = Offset.zero & size;

    if (value.contains('dark') ||
        value.contains('night') ||
        value.contains('dim')) {
      canvas.drawRect(
        rect,
        Paint()..color = Colors.black.withOpacity(0.28),
      );
    } else if (value.contains('warm') ||
        value.contains('sunset') ||
        value.contains('golden')) {
      canvas.drawRect(
        rect,
        Paint()..color = const Color(0xffffb347).withOpacity(0.12),
      );
    } else if (value.contains('cold') ||
        value.contains('blue')) {
      canvas.drawRect(
        rect,
        Paint()..color = const Color(0xff4d8cff).withOpacity(0.10),
      );
    } else if (value.contains('dramatic')) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.transparent,
              Colors.black.withOpacity(0.32),
            ],
            stops: const [0.45, 1],
          ).createShader(rect),
      );
    }
  }

  void _drawSubtitle(Canvas canvas, Size size) {
    if (scene.subtitle.isEmpty) return;

    final painter = TextPainter(
      text: TextSpan(
        text: scene.subtitle,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.bold,
          shadows: [
            Shadow(
              color: Colors.black,
              blurRadius: 4,
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 2,
    );

    painter.layout(maxWidth: size.width - 24);

    painter.paint(
      canvas,
      Offset(
        (size.width - painter.width) / 2,
        size.height - painter.height - 12,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _ScenePainter old) {
    return old.progress != progress ||
        old.scene != scene ||
        old.backgroundImage != backgroundImage ||
        old.camera != camera ||
        old.lighting != lighting ||
        old.characterPositions != characterPositions ||
        old.characterEmotions != characterEmotions;
  }
}
