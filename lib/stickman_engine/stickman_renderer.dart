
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
    int width = 1080,
    int height = 1920,
  }) async {
    if (width < 1 || height < 1) {
      throw ArgumentError('Frame size bai dace ba.');
    }

    ui.Image? backgroundImage;
    ui.Codec? codec;

    if (backgroundBytes != null && backgroundBytes.isNotEmpty) {
      codec = await ui.instantiateImageCodec(backgroundBytes);
      final frame = await codec.getNextFrame();
      backgroundImage = frame.image;
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final size = Size(width.toDouble(), height.toDouble());

    final painter = _ScenePainter(
      progress: progress.clamp(0.0, 1.0).toDouble(),
      scene: scene,
      backgroundImage: backgroundImage,
    );

    try {
      painter.paint(canvas, size);

      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);

      try {
        final data = await image.toByteData(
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
        image.dispose();
        picture.dispose();
      }
    } finally {
      backgroundImage?.dispose();
      codec?.dispose();
    }
  }

  @override
  State<StickmanRenderer> createState() => _StickmanRendererState();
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
  });

  final double progress;
  final StickmanScene scene;
  final ui.Image? backgroundImage;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final rect = Offset.zero & size;

    if (backgroundImage != null) {
      paintImage(
        canvas: canvas,
        rect: rect,
        image: backgroundImage!,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
      );
    } else {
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

    final groundY = size.height * 0.78;
    final n = scene.characters.length;

    if (n > 0) {
      final scale = math.min(
        size.width / (n * 150.0),
        size.height / 300,
      ).clamp(0.48, 1.0).toDouble();

      for (var i = 0; i < n; i++) {
        final x = size.width * (i + 1) / (n + 1);
        final phase = (progress + i * 0.13) % 1;

        _drawCharacter(
          canvas,
          Offset(x, groundY - 3),
          scene.characters[i],
          phase,
          scale,
        );
      }
    }

    if (scene.subtitle.isNotEmpty) {
      final tp = TextPainter(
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

      tp.layout(maxWidth: size.width - 24);

      tp.paint(
        canvas,
        Offset(
          (size.width - tp.width) / 2,
          size.height - tp.height - 12,
        ),
      );
    }
  }

  void _drawCharacter(
    Canvas canvas,
    Offset origin,
    StickmanCharacter character,
    double t,
    double scale,
  ) {
    final p = StickmanAnimation.pose(character.action, t);

    canvas.save();

    canvas.translate(
      origin.dx,
      origin.dy + p.bob * scale,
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

    final eye = Paint()..color = Colors.white;

    canvas.drawCircle(
      const Offset(-7, -117),
      3,
      eye,
    );

    canvas.drawCircle(
      const Offset(7, -117),
      3,
      eye,
    );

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

    canvas.save();

    canvas.translate(0, -84);
    canvas.rotate(p.tilt);

    canvas.drawLine(
      Offset.zero,
      const Offset(0, 57),
      stroke,
    );

    canvas.drawLine(
      Offset.zero,
      Offset(
        -36 * math.cos(p.leftArm),
        36 * math.sin(p.leftArm),
      ),
      stroke,
    );

    canvas.drawLine(
      Offset.zero,
      Offset(
        36 * math.cos(p.rightArm),
        36 * math.sin(p.rightArm),
      ),
      stroke,
    );

    canvas.restore();

    canvas.drawLine(
      const Offset(0, -27),
      Offset(
        -27 * math.sin(p.leftLeg),
        51 * math.cos(p.leftLeg),
      ),
      stroke,
    );

    canvas.drawLine(
      const Offset(0, -27),
      Offset(
        27 * math.sin(p.rightLeg),
        51 * math.cos(p.rightLeg),
      ),
      stroke,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ScenePainter old) {
    return old.progress != progress ||
        old.scene != scene ||
        old.backgroundImage != backgroundImage;
  }
}
