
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
        outfit: character.outfit,
        props: character.props,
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

  void _drawDefaultBackground(Canvas canvas, Size size, Rect rect) {
    // A clean white canvas is the neutral default. The AI supplies a scene
    // image only when the prompt explicitly requests a setting/background.
    canvas.drawRect(rect, Paint()..color = Colors.white);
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
    const ink = Color(0xff111111);
    final hasOutfit = character.outfit.trim().isNotEmpty;
    final hasPhone = RegExp(r'phone|smartphone|mobile|waya', caseSensitive: false)
        .hasMatch(character.props);

    canvas.save();
    canvas.translate(origin.dx, origin.dy + pose.bob * scale);
    canvas.rotate(pose.rotation);
    canvas.scale(scale * (facing < 0 ? -1.0 : 1.0), scale);

    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Classic stickman silhouette: no skin palette, hair, shoes or clothing
    // unless the prompt's character description explicitly requests clothing.
    final leftHip = const Offset(-10, -39);
    final rightHip = const Offset(10, -39);
    final leftKnee = Offset(-10 + 8 * math.sin(pose.leftLeg),
        5 + 20 * math.cos(pose.leftLeg));
    final rightKnee = Offset(10 + 8 * math.sin(pose.rightLeg),
        5 + 20 * math.cos(pose.rightLeg));
    final leftFoot = Offset(leftKnee.dx - 5 * math.sin(pose.leftLeg),
        48 + 8 * math.cos(pose.leftLeg));
    final rightFoot = Offset(rightKnee.dx - 5 * math.sin(pose.rightLeg),
        48 + 8 * math.cos(pose.rightLeg));

    _drawLimb(canvas, leftHip, leftKnee, leftFoot, line);
    _drawLimb(canvas, rightHip, rightKnee, rightFoot, line);
    canvas.drawLine(const Offset(0, -105), const Offset(0, -39), line);

    // Outfit is drawn only when the AI plan includes an explicit outfit.
    if (hasOutfit) {
      final garment = Path()
        ..moveTo(-13, -101)
        ..lineTo(-23, -91)
        ..lineTo(-20, -48)
        ..lineTo(20, -48)
        ..lineTo(23, -91)
        ..lineTo(13, -101)
        ..close();
      canvas.drawPath(garment, Paint()..color = character.color);
      canvas.drawPath(garment, line);
    }

    final leftShoulder = const Offset(-13, -91);
    final rightShoulder = const Offset(13, -91);
    final leftElbow = Offset(leftShoulder.dx - 22 * math.cos(pose.leftArm),
        leftShoulder.dy + 22 * math.sin(pose.leftArm));
    final rightElbow = Offset(rightShoulder.dx + 22 * math.cos(pose.rightArm),
        rightShoulder.dy + 22 * math.sin(pose.rightArm));
    var leftHand = Offset(leftElbow.dx - 22 * math.cos(pose.leftArm + pose.leftBend),
        leftElbow.dy + 22 * math.sin(pose.leftArm + pose.leftBend));
    var rightHand = Offset(rightElbow.dx + 22 * math.cos(pose.rightArm + pose.rightBend),
        rightElbow.dy + 22 * math.sin(pose.rightArm + pose.rightBend));

    // A requested phone is visibly held beside the ear; it is not decorative
    // background art and is not added when the prompt does not ask for it.
    if (hasPhone) {
      rightHand = const Offset(29, -119);
      final phoneArmElbow = const Offset(28, -105);
      _drawArm(canvas, rightShoulder, phoneArmElbow, rightHand, line);
      _drawArm(canvas, leftShoulder, leftElbow, leftHand, line);
    } else {
      _drawArm(canvas, leftShoulder, leftElbow, leftHand, line);
      _drawArm(canvas, rightShoulder, rightElbow, rightHand, line);
    }

    // Head and face remain monochrome line art.
    canvas.drawCircle(const Offset(0, -127), 28, Paint()..color = Colors.white);
    canvas.drawCircle(const Offset(0, -127), 28, line);
    canvas.drawCircle(const Offset(-10, -132), 2.8, Paint()..color = ink);
    canvas.drawCircle(const Offset(10, -132), 2.8, Paint()..color = ink);

    final mouthPaint = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    if (speaking || character.action == StickmanAction.talk) {
      final movement = math.sin(t * math.pi * 3.2).abs();
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, -116),
            width: 5 + movement * 3, height: 3 + movement * 5),
        Paint()..color = ink,
      );
    } else {
      canvas.drawArc(const Rect.fromLTWH(-6, -121, 12, 8), 0.2,
          math.pi - 0.4, false, mouthPaint);
    }

    // Keep the phone in the foreground. Drawing it before the white head
    // circle hides most of the handset and makes requested props disappear.
    if (hasPhone) {
      final phone = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: const Offset(34, -133),
          width: 12,
          height: 23,
        ),
        const Radius.circular(2.5),
      );
      canvas.drawRRect(phone, Paint()..color = Colors.white);
      canvas.drawRRect(phone, line);
      canvas.drawCircle(const Offset(34, -124), 1, Paint()..color = ink);
    }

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
