
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'stickman_animation.dart';
import 'stickman_ai_scene_engine.dart';
import 'stickman_models.dart';

class StickmanRenderer extends StatefulWidget {
  const StickmanRenderer({
    super.key,
    required this.scene,
    this.animate = true,
    this.progress = 0,
    this.transparentBackground = false,
    this.aiSceneCues = const [],
  });

  final StickmanScene scene;
  final bool animate;
  final double progress;
  final List<StickmanAiSceneCue> aiSceneCues;

  /// Allows the characters to be drawn over a background
  /// supplied by a parent Stack.
  final bool transparentBackground;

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
    Map<int, StickmanPose> characterPoses = const {},
    Map<int, double> characterX = const {},
    Map<int, double> characterFacing = const {},
    Set<int> speakingCharacters = const {},
    double timeSeconds = 0,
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
      decodedImage = (await codec.getNextFrame()).image;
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
        characterPoses: characterPoses,
        characterX: characterX,
        characterFacing: characterFacing,
        speakingCharacters: speakingCharacters,
        timeSeconds: timeSeconds,
      );

      painter.paint(canvas, size);
      picture = recorder.endRecording();
      outputImage = await picture.toImage(width, height);

      final data = await outputImage.toByteData(
        format: ui.ImageByteFormat.png,
      );

      if (data == null) {
        throw StateError('An kasa samar da image frame.');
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
      duration: Duration(seconds: math.max(1, widget.scene.durationSeconds).toInt()),
    );
    if (widget.animate) clock.repeat();
  }

  @override
  void didUpdateWidget(covariant StickmanRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextDuration = Duration(
      seconds: math.max(1, widget.scene.durationSeconds).toInt(),
    );
    if (clock.duration != nextDuration) {
      clock.duration = nextDuration;
      if (widget.animate) clock.repeat();
    }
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

  _ScenePainter _painterAt(double timeSeconds) {
    if (widget.aiSceneCues.isEmpty) {
      return _ScenePainter(
        progress: (timeSeconds / math.max(1, widget.scene.durationSeconds))
            .clamp(0.0, 1.0).toDouble(),
        scene: widget.scene,
        transparentBackground: widget.transparentBackground,
        timeSeconds: timeSeconds,
      );
    }

    final elapsedMs = (timeSeconds * 1000).round();
    StickmanAiSceneCue? active;
    for (final cue in widget.aiSceneCues) {
      if (elapsedMs >= cue.startMilliseconds &&
          elapsedMs < cue.endMilliseconds) {
        active = cue;
        break;
      }
    }
    active ??= widget.aiSceneCues.last;

    final sceneSeconds =
        (active.endMilliseconds - active.startMilliseconds) / 1000.0;
    final sceneElapsed =
        (elapsedMs - active.startMilliseconds).clamp(0, active.endMilliseconds - active.startMilliseconds) / 1000.0;
    final positions = <int, String>{};
    final emotions = <int, String>{};
    final poses = <int, StickmanPose>{};
    final x = <int, double>{};
    final facing = <int, double>{};
    final speaking = <int>{};
    final previewCharacters = widget.scene.characters.map((character) {
      final actionCue = active!.actions.where(
        (cue) => cue.characterIndex == character.index,
      ).firstOrNull;
      return StickmanCharacter(
        index: character.index,
        color: character.color,
        action: actionCue?.action ?? character.action,
        name: character.name,
      );
    }).toList(growable: false);

    for (final cue in active.actions) {
      positions[cue.characterIndex] = cue.position;
      emotions[cue.characterIndex] = cue.emotion;
      if (cue.hasTimeline) {
        final resolved = cue.resolve(sceneElapsed, sceneSeconds);
        x[cue.characterIndex] = resolved.x;
        facing[cue.characterIndex] = resolved.facing;
        emotions[cue.characterIndex] = resolved.emotion;
        poses[cue.characterIndex] = StickmanAnimation.blended(
          resolved.previousAction,
          resolved.action,
          timeSeconds + cue.characterIndex * 0.31,
          resolved.secondsInBeat,
        );
      }
    }

    var subtitle = '';
    for (final line in active.dialogue) {
      if (elapsedMs >= line.startMilliseconds &&
          elapsedMs < line.endMilliseconds) {
        subtitle = line.text;
        speaking.add(line.speakerIndex);
        break;
      }
    }

    final previewScene = StickmanScene(
      prompt: widget.scene.prompt,
      durationSeconds: widget.scene.durationSeconds,
      characters: previewCharacters,
      subtitle: subtitle.isEmpty ? widget.scene.subtitle : subtitle,
    );

    return _ScenePainter(
      progress: (sceneElapsed / math.max(0.001, sceneSeconds))
          .clamp(0.0, 1.0).toDouble(),
      scene: previewScene,
      transparentBackground: widget.transparentBackground,
      characterPositions: positions,
      characterEmotions: emotions,
      characterPoses: poses,
      characterX: x,
      characterFacing: facing,
      speakingCharacters: speaking,
      timeSeconds: timeSeconds,
      camera: active.camera,
      lighting: active.lighting,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate) {
      return CustomPaint(
        painter: _painterAt(widget.progress * widget.scene.durationSeconds),
        child: const SizedBox.expand(),
      );
    }

    return AnimatedBuilder(
      animation: clock,
      builder: (context, child) {
        return CustomPaint(
          painter: _painterAt(clock.value * widget.scene.durationSeconds),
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
    this.transparentBackground = false,
    this.characterPositions = const {},
    this.characterEmotions = const {},
    this.camera = 'Static cinematic camera',
    this.lighting = 'Soft cinematic lighting',
    this.characterPoses = const {},
    this.characterX = const {},
    this.characterFacing = const {},
    this.speakingCharacters = const {},
    this.timeSeconds = 0,
  });

  final Map<int, StickmanPose> characterPoses;
  final Map<int, double> characterX;
  final Map<int, double> characterFacing;
  final Set<int> speakingCharacters;
  final double timeSeconds;

  final double progress;
  final StickmanScene scene;
  final ui.Image? backgroundImage;
  final bool transparentBackground;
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
    } else if (!transparentBackground) {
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
      panX += math.sin(progress * math.pi * 16) *
          size.width * 0.003;

      panY += math.cos(progress * math.pi * 13) *
          size.height * 0.002;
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
    final count = scene.characters.length;
    if (count == 0) return;

    // Keep every figure large enough to read in a portrait video. The minimum
    // scale prevents six-person scenes collapsing into tiny distant figures;
    // their centers remain distributed across the full frame width.
    final scale = math.min(
      size.width / (count * 185.0),
      size.height / 500.0,
    ).clamp(1.8, 3.25).toDouble();
    final groundY = size.height * 0.80;
    final usedPositions = <int, double>{};

    for (var i = 0; i < count; i++) {
      final character = scene.characters[i];

      final explicitX = characterX[character.index];

      final x = explicitX != null
          ? (explicitX * size.width)
              .clamp(size.width * 0.06, size.width * 0.94)
              .toDouble()
          : _resolvePosition(
              characterPositions[character.index] ?? '',
              i,
              count,
              size,
              usedPositions,
            );

      usedPositions[character.index] = x;

      _drawCharacter(
        canvas,
        Offset(x, groundY - 3),
        character,
        (timeSeconds * 1.3 + i * 0.37) % 1,
        scale,
        characterEmotions[character.index] ?? '',
        pose: characterPoses[character.index],
        facing: characterFacing[character.index] ?? 1.0,
        speaking: speakingCharacters.contains(character.index),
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

    target ??= size.width * (index + 1) / (count + 1);

    final occupied = usedPositions.values.toList();

    if (occupied.any(
      (x) => (x - target!).abs() < size.width * 0.13,
    )) {
      final alternatives = [left, center, right];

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

    return (target ?? center)
        .clamp(size.width * 0.08, size.width * 0.92)
        .toDouble();
  }

  void _drawCharacter(
    Canvas canvas,
    Offset origin,
    StickmanCharacter character,
    double t,
    double scale,
    String emotion, {
    StickmanPose? pose,
    double facing = 1.0,
    bool speaking = false,
  }) {
    pose ??= StickmanAnimation.pose(character.action, t);
    final skin = _skinTone(character.index);
    final dark = _darken(character.color, 0.28);
    final hair = _hairColor(character.name);

    canvas.save();

    canvas.translate(
      origin.dx,
      origin.dy + pose.bob * scale,
    );

    canvas.rotate(pose.rotation);
    canvas.scale(scale * (facing < 0 ? -1.0 : 1.0), scale);

    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(0, 5),
        width: 66,
        height: 12,
      ),
      Paint()..color = Colors.black.withOpacity(0.17),
    );

    final leftHip = const Offset(-12, -39);
    final rightHip = const Offset(12, -39);

    final leftKnee = Offset(
      -12 + 8 * math.sin(pose.leftLeg),
      5 + 20 * math.cos(pose.leftLeg),
    );

    final rightKnee = Offset(
      12 + 8 * math.sin(pose.rightLeg),
      5 + 20 * math.cos(pose.rightLeg),
    );

    final leftFoot = Offset(
      leftKnee.dx - 5 * math.sin(pose.leftLeg) - 9 * pose.leftKnee,
      48 + 8 * math.cos(pose.leftLeg) - 14 * pose.leftKnee,
    );

    final rightFoot = Offset(
      rightKnee.dx - 5 * math.sin(pose.rightLeg) - 9 * pose.rightKnee,
      48 + 8 * math.cos(pose.rightLeg) - 14 * pose.rightKnee,
    );

    final legPaint = Paint()
      ..color = dark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    _drawLimb(canvas, leftHip, leftKnee, leftFoot, legPaint);
    _drawLimb(canvas, rightHip, rightKnee, rightFoot, legPaint);

    _drawShoe(canvas, leftFoot, dark, false);
    _drawShoe(canvas, rightFoot, dark, true);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-7, -107, 14, 19),
        const Radius.circular(4),
      ),
      Paint()..color = skin,
    );

    canvas.save();
    canvas.translate(0, -85);
    canvas.rotate(pose.tilt);

    final body = Path()
      ..moveTo(-19, 0)
      ..quadraticBezierTo(-24, 2, -24, 12)
      ..lineTo(-21, 67)
      ..quadraticBezierTo(0, 73, 21, 67)
      ..lineTo(24, 12)
      ..quadraticBezierTo(24, 2, 19, 0)
      ..close();

    canvas.drawShadow(body, Colors.black26, 3, true);

    canvas.drawPath(
      body,
      Paint()
        ..color = character.color
        ..style = PaintingStyle.fill,
    );

    canvas.drawPath(
      body,
      Paint()
        ..color = dark
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8,
    );

    final collar = Path()
      ..moveTo(-10, 1)
      ..lineTo(0, 10)
      ..lineTo(10, 1);

    canvas.drawPath(
      collar,
      Paint()
        ..color = skin
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    final shoulderLeft = const Offset(-21, 13);
    final shoulderRight = const Offset(21, 13);

    final leftAngle = pose.leftArm;
    final rightAngle = pose.rightArm;

    final leftElbow = Offset(
      shoulderLeft.dx - 24 * math.cos(leftAngle),
      shoulderLeft.dy + 24 * math.sin(leftAngle),
    );

    final rightElbow = Offset(
      shoulderRight.dx + 24 * math.cos(rightAngle),
      shoulderRight.dy + 24 * math.sin(rightAngle),
    );

    final leftHand = Offset(
      leftElbow.dx - 23 * math.cos(leftAngle + 0.12 + pose.leftBend),
      leftElbow.dy + 23 * math.sin(leftAngle + 0.12 + pose.leftBend),
    );

    final rightHand = Offset(
      rightElbow.dx + 23 * math.cos(rightAngle + 0.12 + pose.rightBend),
      rightElbow.dy + 23 * math.sin(rightAngle + 0.12 + pose.rightBend),
    );

    final armPaint = Paint()
      ..color = skin
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    _drawArm(canvas, shoulderLeft, leftElbow, leftHand, armPaint);
    _drawArm(canvas, shoulderRight, rightElbow, rightHand, armPaint);

    _drawHand(canvas, leftHand, skin);
    _drawHand(canvas, rightHand, skin);

    canvas.restore();

    canvas.save();
    canvas.translate(0, -127);
    canvas.rotate(pose.nod);

    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(0, 0),
        width: 57,
        height: 65,
      ),
      Paint()..color = skin,
    );

    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(0, 0),
        width: 57,
        height: 65,
      ),
      Paint()
        ..color = const Color(0xff292929)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    _drawHair(canvas, hair, character.name);
    _drawFace(
      canvas,
      emotion,
      speaking ? StickmanAction.talk : character.action,
      t,
    );

    canvas.restore();
    canvas.restore();
  }

  void _drawLimb(
    Canvas canvas,
    Offset start,
    Offset knee,
    Offset end,
    Paint paint,
  ) {
    canvas.drawLine(start, knee, paint);
    canvas.drawCircle(knee, 3.2, Paint()..color = paint.color);
    canvas.drawLine(knee, end, paint);
  }

  void _drawArm(
    Canvas canvas,
    Offset shoulder,
    Offset elbow,
    Offset hand,
    Paint paint,
  ) {
    canvas.drawLine(shoulder, elbow, paint);
    canvas.drawCircle(elbow, 3, Paint()..color = paint.color);
    canvas.drawLine(elbow, hand, paint);
  }

  void _drawHand(Canvas canvas, Offset position, Color skin) {
    canvas.drawCircle(
      position,
      5.5,
      Paint()..color = skin,
    );

    final fingerPaint = Paint()
      ..color = skin
      ..strokeWidth = 2.3
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      position,
      position + const Offset(5, 3),
      fingerPaint,
    );
  }

  void _drawShoe(
    Canvas canvas,
    Offset foot,
    Color color,
    bool right,
  ) {
    final shoeRect = Rect.fromCenter(
      center: foot + Offset(right ? 8 : -8, 3),
      width: 25,
      height: 10,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        shoeRect,
        const Radius.circular(5),
      ),
      Paint()..color = color,
    );
  }

  void _drawHair(Canvas canvas, Color color, String name) {
    final value = name.toLowerCase();

    final longHair = value.contains('mother') ||
        value.contains('woman') ||
        value.contains('female') ||
        value.contains('girl') ||
        value.contains('wife');

    final hairPath = Path();

    if (longHair) {
      hairPath
        ..moveTo(-27, -3)
        ..quadraticBezierTo(-34, -43, 0, -35)
        ..quadraticBezierTo(35, -42, 27, -2)
        ..lineTo(26, 24)
        ..lineTo(20, 25)
        ..lineTo(19, 0)
        ..quadraticBezierTo(0, -13, -19, 0)
        ..lineTo(-20, 25)
        ..lineTo(-26, 24)
        ..close();
    } else {
      hairPath
        ..moveTo(-27, -5)
        ..quadraticBezierTo(-36, -40, -8, -35)
        ..quadraticBezierTo(8, -46, 18, -31)
        ..quadraticBezierTo(35, -30, 28, -8)
        ..quadraticBezierTo(12, -18, -4, -15)
        ..quadraticBezierTo(-15, -9, -27, -5)
        ..close();
    }

    canvas.drawPath(hairPath, Paint()..color = color);
  }

  void _drawFace(
    Canvas canvas,
    String emotion,
    StickmanAction action,
    double t,
  ) {
    final value = emotion.toLowerCase();

    final eyeWhite = Paint()..color = Colors.white;
    final pupil = Paint()..color = const Color(0xff171717);

    final sleepy = value.contains('sleep') ||
        value.contains('tired') ||
        value.contains('closed eyes');

    if (sleepy) {
      final closed = Paint()
        ..color = const Color(0xff292929)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(
        const Offset(-15, -5),
        const Offset(-5, -5),
        closed,
      );

      canvas.drawLine(
        const Offset(5, -5),
        const Offset(15, -5),
        closed,
      );
    } else {
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(-10, -5),
          width: 12,
          height: 16,
        ),
        eyeWhite,
      );

      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(10, -5),
          width: 12,
          height: 16,
        ),
        eyeWhite,
      );

      canvas.drawCircle(const Offset(-9, -5), 3.5, pupil);
      canvas.drawCircle(const Offset(11, -5), 3.5, pupil);
    }

    final brow = Paint()
      ..color = const Color(0xff292929)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    if (value.contains('angry') || value.contains('serious')) {
      canvas.drawLine(
        const Offset(-17, -16),
        const Offset(-5, -12),
        brow,
      );

      canvas.drawLine(
        const Offset(5, -12),
        const Offset(17, -16),
        brow,
      );
    } else if (value.contains('surprise') ||
        value.contains('shocked')) {
      canvas.drawLine(
        const Offset(-16, -17),
        const Offset(-5, -18),
        brow,
      );

      canvas.drawLine(
        const Offset(5, -18),
        const Offset(16, -17),
        brow,
      );
    }

    canvas.drawCircle(
      const Offset(0, 7),
      1.4,
      Paint()..color = const Color(0xff9b6c57),
    );

    final mouth = Paint()..color = const Color(0xff241817);

    if (action == StickmanAction.talk) {
      final movement = math.sin(t * math.pi * 8).abs();

      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(0, 19),
          width: 8 + movement * 5,
          height: 5 + movement * 8,
        ),
        mouth,
      );
    } else if (value.contains('surprise') ||
        value.contains('shocked') ||
        value.contains('afraid')) {
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(0, 19),
          width: 10,
          height: 13,
        ),
        mouth,
      );
    } else if (value.contains('sad') ||
        value.contains('cry')) {
      canvas.drawArc(
        const Rect.fromLTWH(-10, 14, 20, 12),
        math.pi,
        math.pi,
        false,
        Paint()
          ..color = const Color(0xff292929)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    } else if (value.contains('angry')) {
      canvas.drawLine(
        const Offset(-8, 20),
        const Offset(8, 20),
        Paint()
          ..color = const Color(0xff292929)
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    } else {
      canvas.drawArc(
        const Rect.fromLTWH(-11, 10, 22, 17),
        0.15,
        math.pi - 0.3,
        false,
        Paint()
          ..color = const Color(0xff292929)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
    }

    final cheek =
        Paint()..color = const Color(0xffed8d82).withOpacity(0.35);

    canvas.drawCircle(const Offset(-20, 12), 4, cheek);
    canvas.drawCircle(const Offset(20, 12), 4, cheek);
  }

  Color _skinTone(int index) {
    const tones = [
      Color(0xffe9b995),
      Color(0xffd99a73),
      Color(0xfff0c8a5),
      Color(0xffbd805e),
      Color(0xffe5ad87),
      Color(0xffa96f50),
    ];

    return tones[index.abs() % tones.length];
  }

  Color _hairColor(String name) {
    final value = name.toLowerCase();

    if (value.contains('blonde') ||
        value.contains('golden hair')) {
      return const Color(0xffb88a42);
    }

    if (value.contains('brown hair')) {
      return const Color(0xff553323);
    }

    return const Color(0xff171717);
  }

  Color _darken(Color color, double amount) {
    return Color.lerp(color, Colors.black, amount) ?? color;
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

    final fontSize = (size.width * 0.056).clamp(34.0, 68.0).toDouble();
    final painter = TextPainter(
      text: TextSpan(
        text: scene.subtitle,
        style: TextStyle(
          color: Colors.white,
          fontSize: fontSize,
          height: 1.12,
          fontWeight: FontWeight.w800,
          shadows: const [
            Shadow(color: Colors.black, blurRadius: 5, offset: Offset(1, 2)),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 3,
      ellipsis: '…',
    );

    final horizontalPadding =
        (size.width * 0.045).clamp(12.0, 48.0).toDouble();
    painter.layout(maxWidth: size.width - horizontalPadding * 2);

    final verticalPadding = fontSize * 0.30;
    final box = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        (size.width - painter.width) / 2 - horizontalPadding * 0.35,
        size.height -
            painter.height -
            verticalPadding * 2 -
            size.height * 0.035,
        painter.width + horizontalPadding * 0.70,
        painter.height + verticalPadding * 2,
      ),
      Radius.circular(fontSize * 0.28),
    );
    canvas.drawRRect(
      box,
      Paint()..color = const Color(0xdd080808),
    );
    painter.paint(
      canvas,
      Offset(
        (size.width - painter.width) / 2,
        box.top + verticalPadding,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _ScenePainter old) {
    return old.progress != progress ||
        old.scene != scene ||
        old.backgroundImage != backgroundImage ||
        old.transparentBackground != transparentBackground ||
        old.camera != camera ||
        old.lighting != lighting ||
        old.characterPositions != characterPositions ||
        old.characterEmotions != characterEmotions ||
        old.characterPoses != characterPoses ||
        old.characterX != characterX ||
        old.characterFacing != characterFacing ||
        old.speakingCharacters != speakingCharacters ||
        old.timeSeconds != timeSeconds;
  }
}
