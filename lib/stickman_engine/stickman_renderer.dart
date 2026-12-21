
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
    Map<int, String> characterTargets = const {},
    Map<int, String> characterDetails = const {},
    Map<int, double> characterBeatSeconds = const {},
    Set<int> speakingCharacters = const {},
    double timeSeconds = 0,
    bool rawRgba = false,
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
        characterTargets: characterTargets,
        characterDetails: characterDetails,
        characterBeatSeconds: characterBeatSeconds,
        speakingCharacters: speakingCharacters,
        timeSeconds: timeSeconds,
      );

      painter.paint(canvas, size);
      picture = recorder.endRecording();
      outputImage = await picture.toImage(width, height);

      // rawRgba skips PNG compression: the native encoder takes the pixels
      // directly, so nothing is written to disk or decoded again.
      final data = await outputImage.toByteData(
        format: rawRgba
            ? ui.ImageByteFormat.rawRgba
            : ui.ImageByteFormat.png,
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
    final activeProps = <int, String>{};
    final activeActions = <int, StickmanAction>{};
    final previousActions = <int, StickmanAction>{};
    final targets = <int, String>{};
    final details = <int, String>{};
    final beatSeconds = <int, double>{};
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
    }).toList();

    for (final cue in active.actions) {
      positions[cue.characterIndex] = cue.position;
      emotions[cue.characterIndex] = cue.emotion;
      if (cue.hasTimeline) {
        final resolved = cue.resolve(sceneElapsed, sceneSeconds);
        activeActions[cue.characterIndex] = resolved.action;
        previousActions[cue.characterIndex] = resolved.previousAction;
        x[cue.characterIndex] = resolved.x;
        facing[cue.characterIndex] = resolved.facing;
        emotions[cue.characterIndex] = resolved.emotion;
        if (resolved.object.isNotEmpty) {
          activeProps[cue.characterIndex] = resolved.object;
        }
        if (resolved.target.isNotEmpty) {
          targets[cue.characterIndex] = resolved.target;
        }
        if (resolved.detail.isNotEmpty) {
          details[cue.characterIndex] = resolved.detail;
        }
        beatSeconds[cue.characterIndex] = resolved.secondsInBeat;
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

    for (var i = 0; i < previewCharacters.length; i++) {
      final character = previewCharacters[i];
      var action = activeActions[character.index] ?? character.action;
      var previous = previousActions[character.index] ?? action;

      if (action == StickmanAction.talk) {
        action = StickmanAction.idle;
      }
      if (previous == StickmanAction.talk) {
        previous = StickmanAction.idle;
      }
      final standing = action == StickmanAction.idle ||
          action == StickmanAction.shrug ||
          action == StickmanAction.think;
      if (speaking.contains(character.index) && standing) {
        action = StickmanAction.talk;
      }

      if (activeActions.containsKey(character.index)) {
        poses[character.index] = StickmanAnimation.blended(
          previous,
          action,
          timeSeconds + character.index * 0.31,
          beatSeconds[character.index] ?? 99,
        );
      }

      previewCharacters[i] = StickmanCharacter(
        index: character.index,
        color: character.color,
        action: action,
        name: character.name,
        outfit: character.outfit,
        props: activeProps[character.index] ?? character.props,
      );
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
      characterTargets: targets,
      characterDetails: details,
      characterBeatSeconds: beatSeconds,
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
    this.characterTargets = const {},
    this.characterDetails = const {},
    this.characterBeatSeconds = const {},
    this.speakingCharacters = const {},
    this.timeSeconds = 0,
  });

  final Map<int, StickmanPose> characterPoses;
  final Map<int, double> characterX;
  final Map<int, double> characterFacing;
  final Map<int, String> characterTargets;
  final Map<int, String> characterDetails;
  final Map<int, double> characterBeatSeconds;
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
        target: characterTargets[character.index] ?? '',
        detail: characterDetails[character.index] ?? '',
        beatSeconds: characterBeatSeconds[character.index] ?? timeSeconds,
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
    String target = '',
    String detail = '',
    double beatSeconds = 0,
  }) {
    pose ??= StickmanAnimation.pose(character.action, t);
    const ink = Color(0xff111111);
    final props = StickmanProps.detectAll(character.props);
    final hasOutfit = character.outfit.trim().isNotEmpty;
    final feeling = emotion.toLowerCase();

    // pose.rotation turns the body around its vertical axis: front view,
    // side view, back view. Width shrinks in profile and mirrors when the
    // character faces away, so the body never flips upside down.
    final yaw = pose.rotation;
    final yawCos = math.cos(yaw);
    final yawSin = math.sin(yaw);
    final showBack = yawCos < -0.15;
    var side = yawCos;
    if (side.abs() < 0.25) side = side < 0 ? -0.25 : 0.25;

    final fallen = character.action == StickmanAction.fall ||
        character.action == StickmanAction.crawl;
    final bodyTilt = fallen ? pose.tilt : 0.0;
    final spine = fallen
        ? 0.0
        : pose.tilt +
            (speaking ? math.sin(t * math.pi * 2 * 1.3) * 0.03 : 0.0);

    canvas.save();
    canvas.translate(origin.dx, origin.dy + pose.bob * scale);
    canvas.scale(scale * (facing < 0 ? -1.0 : 1.0), scale);
    canvas.rotate(bodyTilt);

    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    const hip = Offset(0, -39);

    // Bends everything above the hips forward or backward.
    Offset up(Offset p) {
      final dx = p.dx - hip.dx;
      final dy = p.dy - hip.dy;
      return Offset(
        hip.dx + dx * math.cos(spine) - dy * math.sin(spine),
        hip.dy + dx * math.sin(spine) + dy * math.cos(spine),
      );
    }

    Offset bendShin(Offset knee, Offset foot, double bend) {
      final dx = foot.dx - knee.dx;
      final dy = foot.dy - knee.dy;
      return Offset(
        knee.dx + dx * math.cos(bend) - dy * math.sin(bend),
        knee.dy + dx * math.sin(bend) + dy * math.cos(bend),
      );
    }

    // Legs: hip, knee, foot, with real knee bending.
    final leftHip = Offset(-10 * side, -39);
    final rightHip = Offset(10 * side, -39);
    final leftKnee = Offset(-10 * side + 8 * math.sin(pose.leftLeg),
        5 + 20 * math.cos(pose.leftLeg));
    final rightKnee = Offset(10 * side + 8 * math.sin(pose.rightLeg),
        5 + 20 * math.cos(pose.rightLeg));
    final leftFoot = bendShin(
      leftKnee,
      Offset(leftKnee.dx - 5 * math.sin(pose.leftLeg),
          48 + 8 * math.cos(pose.leftLeg)),
      pose.leftKnee,
    );
    final rightFoot = bendShin(
      rightKnee,
      Offset(rightKnee.dx - 5 * math.sin(pose.rightLeg),
          48 + 8 * math.cos(pose.rightLeg)),
      pose.rightKnee,
    );

    canvas.drawLine(leftHip, rightHip, line);
    _drawLimb(canvas, leftHip, leftKnee, leftFoot, line);
    _drawLimb(canvas, rightHip, rightKnee, rightFoot, line);
    canvas.drawLine(leftFoot, leftFoot + const Offset(6, 0), line);
    canvas.drawLine(rightFoot, rightFoot + const Offset(6, 0), line);

    // Spine, neck and head position.
    final neck = up(const Offset(0, -105));
    canvas.drawLine(neck, hip, line);

    final headAngle = pose.nod;
    final headCenter = Offset(
      neck.dx + 22 * math.sin(headAngle),
      neck.dy - 22 * math.cos(headAngle),
    );

    if (hasOutfit) {
      final points = <Offset>[
        up(Offset(-13 * side, -101)),
        up(Offset(-23 * side, -91)),
        up(Offset(-20 * side, -48)),
        up(Offset(20 * side, -48)),
        up(Offset(23 * side, -91)),
        up(Offset(13 * side, -101)),
      ];
      final garment = Path()..moveTo(points[0].dx, points[0].dy);
      for (var i = 1; i < points.length; i++) {
        garment.lineTo(points[i].dx, points[i].dy);
      }
      garment.close();
      canvas.drawPath(
        garment,
        Paint()..color = _outfitColor(character.outfit, character.color),
      );
      canvas.drawPath(garment, line);
    }

    // Shoulders, elbows, wrists and hands.
    final leftShoulder = up(Offset(-13 * side, -91));
    final rightShoulder = up(Offset(13 * side, -91));
    canvas.drawLine(leftShoulder, rightShoulder, line);

    var leftElbow = Offset(leftShoulder.dx - 22 * math.cos(pose.leftArm),
        leftShoulder.dy + 22 * math.sin(pose.leftArm));
    var rightElbow = Offset(rightShoulder.dx + 22 * math.cos(pose.rightArm),
        rightShoulder.dy + 22 * math.sin(pose.rightArm));
    var leftHand = Offset(
        leftElbow.dx - 22 * math.cos(pose.leftArm + pose.leftBend),
        leftElbow.dy + 22 * math.sin(pose.leftArm + pose.leftBend));
    var rightHand = Offset(
        rightElbow.dx + 22 * math.cos(pose.rightArm + pose.rightBend),
        rightElbow.dy + 22 * math.sin(pose.rightArm + pose.rightBend));

    final primary = props.isNotEmpty ? props.first : null;
    final secondary = props.length > 1 ? props[1] : null;
    final phoneAtEar = primary == StickmanPropKind.phone &&
        (speaking || character.action == StickmanAction.phone);

    // A phone is lifted to the ear while its owner talks.
    if (phoneAtEar) {
      rightHand = headCenter + Offset(25 * math.max(0.5, side.abs()), 7);
      rightElbow = Offset(
        rightShoulder.dx + (rightHand.dx - rightShoulder.dx) * 0.55 + 7,
        rightShoulder.dy + (rightHand.dy - rightShoulder.dy) * 0.55 + 12,
      );
    }

    // Physical interaction cues are rendered at the hand, not merely
    // described in the AI plan. The object remains in the same local space
    // while the hand reaches, grasps, lifts, pushes or turns it.
    final action = character.action;
    final interaction = action == StickmanAction.pickUp ||
        action == StickmanAction.putDown ||
        action == StickmanAction.open ||
        action == StickmanAction.close ||
        action == StickmanAction.push ||
        action == StickmanAction.pull ||
        action == StickmanAction.build ||
        action == StickmanAction.wash ||
        action == StickmanAction.cook ||
        action == StickmanAction.throwObject ||
        action == StickmanAction.catchObject;
    final targetText = '$target $detail ${character.props}'.toLowerCase();
    final isDoor = targetText.contains('door') ||
        targetText.contains('gate') || targetText.contains('ƙofa') ||
        targetText.contains('kofa');
    final isTable = targetText.contains('table') ||
        targetText.contains('desk') || targetText.contains('counter');
    final isBox = targetText.contains('box') ||
        targetText.contains('package') || targetText.contains('crate');
    final isSink = targetText.contains('sink') ||
        targetText.contains('basin') || targetText.contains('wash tub');
    final isCookware = targetText.contains('pan') ||
        targetText.contains('pot') || targetText.contains('stove');
    final phase = (beatSeconds / 1.3).clamp(0.0, 1.0).toDouble();
    final interactionPoint = Offset(
      isDoor ? 58.0 : ((isTable || isSink || isCookware) ? 38.0 : 43.0),
      isDoor ? -77.0 : ((isTable || isSink) ? -22.0 :
          (isCookware ? -37.0 : -8.0)),
    );
    if (interaction) {
      final reach = action == StickmanAction.pickUp ||
              action == StickmanAction.putDown
          ? (0.25 + 0.75 * math.sin(phase * math.pi / 2))
          : 0.82;
      rightHand = Offset.lerp(rightHand, interactionPoint, reach)!;
      rightElbow = Offset.lerp(
        rightElbow,
        Offset(interactionPoint.dx - 19, interactionPoint.dy + 20),
        reach * 0.72,
      )!;
    }

    // Draw a recognisable target so the action has something visible to
    // contact. Door rotation and box lift are tied to the current beat.
    if (interaction && (isDoor || isBox || isTable || isSink || isCookware)) {
      if (isDoor) {
        final doorOpen = action == StickmanAction.open
            ? phase
            : (action == StickmanAction.close ? 1.0 - phase : 0.0);
        canvas.save();
        canvas.translate(55, -116);
        canvas.rotate(-doorOpen * 0.95);
        final doorRect = Rect.fromLTWH(0, 0, 15, 112);
        canvas.drawRect(doorRect, Paint()..color = const Color(0xff9b6a3e));
        canvas.drawRect(doorRect, line);
        canvas.drawCircle(const Offset(11, 58), 2.5, Paint()..color = Colors.black);
        canvas.restore();
      } else if (isTable) {
        final table = Rect.fromLTWH(18, -31, 74, 7);
        canvas.drawRect(table, Paint()..color = const Color(0xff8d6e63));
        canvas.drawRect(table, line);
        canvas.drawLine(const Offset(25, -24), const Offset(25, 14), line);
        canvas.drawLine(const Offset(84, -24), const Offset(84, 14), line);
      } else if (isSink) {
        final basin = RRect.fromRectAndRadius(
          Rect.fromLTWH(22, -34, 67, 18),
          const Radius.circular(5),
        );
        canvas.drawRRect(basin, Paint()..color = const Color(0xffb0bec5));
        canvas.drawRRect(basin, line);
        canvas.drawLine(const Offset(54, -34), const Offset(54, -48), line);
        canvas.drawArc(
          Rect.fromLTWH(47, -55, 14, 14),
          math.pi,
          math.pi,
          false,
          line,
        );
      } else if (isCookware) {
        final pan = Rect.fromLTWH(27, -49, 40, 13);
        canvas.drawOval(pan, Paint()..color = const Color(0xff607d8b));
        canvas.drawOval(pan, line);
        canvas.drawLine(const Offset(65, -43), const Offset(83, -43), line);
        if (action == StickmanAction.cook) {
          final steam = Paint()
            ..color = const Color(0xff90a4ae)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8;
          for (var i = 0; i < 3; i++) {
            final sway = math.sin(beatSeconds * 3 + i) * 3;
            canvas.drawLine(
              Offset(37 + i * 10, -53),
              Offset(34 + i * 10 + sway, -64),
              steam,
            );
          }
        }
      } else {
        final horizontalShift = action == StickmanAction.push
            ? phase * 18.0
            : action == StickmanAction.pull
                ? -phase * 18.0
                : action == StickmanAction.throwObject
                    ? phase * 44.0
                    : action == StickmanAction.catchObject
                        ? (1.0 - phase) * 25.0
                        : 0.0;
        final lift = action == StickmanAction.pickUp
            ? -phase * 23.0
            : action == StickmanAction.putDown
                ? -(1.0 - phase) * 23.0
                : action == StickmanAction.throwObject
                    ? -phase * 38.0
                    : action == StickmanAction.catchObject
                        ? -(1.0 - phase) * 15.0
                        : 0.0;
        final box = Rect.fromLTWH(31 + horizontalShift, -23 + lift, 25, 22);
        canvas.drawRect(box, Paint()..color = const Color(0xffc58b45));
        canvas.drawRect(box, line);
        canvas.drawLine(box.topLeft, box.bottomRight, line);
      }
    }

    _drawArm(canvas, leftShoulder, leftElbow, leftHand, line);
    _drawArm(canvas, rightShoulder, rightElbow, rightHand, line);

    final handPaint = Paint()..color = ink;
    canvas.drawCircle(leftHand, 3.4, handPaint);
    canvas.drawCircle(rightHand, 3.4, handPaint);

    // Pointing shows an extended finger.
    if (character.action == StickmanAction.point) {
      final dx = rightHand.dx - rightElbow.dx;
      final dy = rightHand.dy - rightElbow.dy;
      final length = math.sqrt(dx * dx + dy * dy);
      if (length > 0.001) {
        canvas.drawLine(
          rightHand,
          rightHand + Offset(dx / length * 9, dy / length * 9),
          line,
        );
      }
    }

    // Head.
    canvas.drawCircle(headCenter, 28, Paint()..color = Colors.white);
    canvas.drawCircle(headCenter, 28, line);

    if (showBack) {
      // Facing away: hair line instead of a face.
      canvas.drawArc(
        Rect.fromCircle(center: headCenter, radius: 25),
        math.pi * 1.05,
        math.pi * 0.9,
        false,
        line..strokeWidth = 5.5,
      );
      line.strokeWidth = 3.8;
    } else {
      final faceWidth = yawCos.abs().clamp(0.35, 1.0).toDouble();
      final gaze = yawSin * 12;
      final eyeY = headCenter.dy - 5;

      canvas.drawCircle(
        Offset(headCenter.dx + gaze - 10 * faceWidth, eyeY), 2.8, handPaint);
      canvas.drawCircle(
        Offset(headCenter.dx + gaze + 10 * faceWidth, eyeY), 2.8, handPaint);

      final brow = Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      final browY = eyeY - 7;
      final leftBrowX = headCenter.dx + gaze - 10 * faceWidth;
      final rightBrowX = headCenter.dx + gaze + 10 * faceWidth;

      if (feeling.contains('angry')) {
        canvas.drawLine(Offset(leftBrowX - 6, browY - 3),
            Offset(leftBrowX + 5, browY + 3), brow);
        canvas.drawLine(Offset(rightBrowX + 6, browY - 3),
            Offset(rightBrowX - 5, browY + 3), brow);
      } else if (feeling.contains('sad') ||
          feeling.contains('scared') ||
          feeling.contains('tired')) {
        canvas.drawLine(Offset(leftBrowX - 6, browY + 3),
            Offset(leftBrowX + 5, browY - 2), brow);
        canvas.drawLine(Offset(rightBrowX + 6, browY + 3),
            Offset(rightBrowX - 5, browY - 2), brow);
      } else if (feeling.contains('surprised') ||
          feeling.contains('excited')) {
        canvas.drawLine(Offset(leftBrowX - 5, browY - 4),
            Offset(leftBrowX + 5, browY - 4), brow);
        canvas.drawLine(Offset(rightBrowX - 5, browY - 4),
            Offset(rightBrowX + 5, browY - 4), brow);
      }

      final mouthPaint = Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      final mouthX = headCenter.dx + gaze * 1.1;

      if (speaking || character.action == StickmanAction.talk) {
        final movement = math.sin(t * math.pi * 3.2).abs();
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(mouthX, headCenter.dy + 11),
            width: 5 + movement * 3 * faceWidth,
            height: 3 + movement * 5,
          ),
          handPaint,
        );
      } else if (feeling.contains('sad') ||
          feeling.contains('angry') ||
          feeling.contains('scared')) {
        canvas.drawArc(
          Rect.fromLTWH(mouthX - 6, headCenter.dy + 11, 12, 8),
          math.pi + 0.2, math.pi - 0.4, false, mouthPaint);
      } else if (feeling.contains('surprised')) {
        canvas.drawCircle(
          Offset(mouthX, headCenter.dy + 12), 4, mouthPaint);
      } else {
        canvas.drawArc(
          Rect.fromLTWH(mouthX - 6, headCenter.dy + 6, 12, 8),
          0.2, math.pi - 0.4, false, mouthPaint);
      }
    }

    // Props are drawn last, on the hand that holds them.
    if (primary != null) {
      _drawProp(canvas, primary, rightHand, rightElbow, line, character,
          atEar: phoneAtEar);
    }
    if (secondary != null) {
      _drawProp(canvas, secondary, leftHand, leftElbow, line, character);
    }

    canvas.restore();
  }

  static Color _outfitColor(String outfit, Color fallback) {
    final text = outfit.toLowerCase();
    const named = <String, int>{
      'blue': 0xff2878d0,
      'green': 0xff24a36b,
      'red': 0xffe64a4a,
      'yellow': 0xffffd23f,
      'orange': 0xffffa629,
      'purple': 0xff8755c7,
      'pink': 0xffd94f9b,
      'black': 0xff222222,
      'white': 0xfff2f2f2,
      'brown': 0xff8d6e63,
      'gray': 0xff9e9e9e,
      'grey': 0xff9e9e9e,
    };

    for (final entry in named.entries) {
      if (text.contains(entry.key)) return Color(entry.value);
    }
    return fallback;
  }

  static List<Color> _flagBands(String text, Color fallback) {
    final lower = text.toLowerCase();
    if (lower.contains('iran')) {
      return const [Color(0xff239f40), Colors.white, Color(0xffda0000)];
    }
    if (lower.contains('nigeria')) {
      return const [Color(0xff008751), Colors.white, Color(0xff008751)];
    }
    if (lower.contains('america') ||
        lower.contains('usa') ||
        lower.contains('united states')) {
      return const [
        Color(0xffb22234),
        Colors.white,
        Color(0xffb22234),
        Colors.white,
      ];
    }
    return [fallback, Colors.white];
  }

  void _drawProp(
    Canvas canvas,
    StickmanPropKind kind,
    Offset hand,
    Offset elbow,
    Paint line,
    StickmanCharacter character, {
    bool atEar = false,
  }) {
    final white = Paint()..color = Colors.white;

    switch (kind) {
      case StickmanPropKind.phone:
        final center = atEar ? hand + const Offset(2, -2) : hand + const Offset(2, -9);
        final body = RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: 12, height: 23),
          const Radius.circular(2.5),
        );
        canvas.drawRRect(body, white);
        canvas.drawRRect(body, line);
        canvas.drawCircle(center + const Offset(0, 8),
            1, Paint()..color = const Color(0xff111111));
        break;

      case StickmanPropKind.book:
        final rect = Rect.fromCenter(
            center: hand + const Offset(4, -6), width: 26, height: 19);
        canvas.drawRect(rect, Paint()..color = const Color(0xff8d6e63));
        canvas.drawRect(rect, line);
        canvas.drawLine(rect.topCenter, rect.bottomCenter, line);
        break;

      case StickmanPropKind.cup:
        final cup = Path()
          ..moveTo(hand.dx - 7, hand.dy - 16)
          ..lineTo(hand.dx + 7, hand.dy - 16)
          ..lineTo(hand.dx + 5, hand.dy - 2)
          ..lineTo(hand.dx - 5, hand.dy - 2)
          ..close();
        canvas.drawPath(cup, white);
        canvas.drawPath(cup, line);
        canvas.drawArc(
          Rect.fromLTWH(hand.dx + 4, hand.dy - 14, 9, 9),
          -math.pi / 2, math.pi, false, line);
        break;

      case StickmanPropKind.bottle:
        final bottle = RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: hand + const Offset(0, -12), width: 9, height: 24),
          const Radius.circular(3),
        );
        canvas.drawRRect(bottle, Paint()..color = const Color(0xffbfe3ff));
        canvas.drawRRect(bottle, line);
        canvas.drawLine(hand + const Offset(0, -24),
            hand + const Offset(0, -29), line);
        break;

      case StickmanPropKind.ball:
        final center = hand + const Offset(0, -9);
        canvas.drawCircle(center, 10, Paint()..color = const Color(0xffff8a3d));
        canvas.drawCircle(center, 10, line);
        canvas.drawLine(center + const Offset(-10, 0),
            center + const Offset(10, 0), line);
        break;

      case StickmanPropKind.flag:
        final top = hand + const Offset(0, -56);
        canvas.drawLine(hand + const Offset(0, 8), top, line);
        final bands = _flagBands(character.props, character.color);
        const flagWidth = 36.0;
        final bandHeight = 22.0 / bands.length;
        for (var i = 0; i < bands.length; i++) {
          canvas.drawRect(
            Rect.fromLTWH(top.dx, top.dy + i * bandHeight, flagWidth, bandHeight),
            Paint()..color = bands[i],
          );
        }
        if (bands.length == 4) {
          canvas.drawRect(
            Rect.fromLTWH(top.dx, top.dy, 15, 11),
            Paint()..color = const Color(0xff3c3b6e),
          );
        }
        canvas.drawRect(
          Rect.fromLTWH(top.dx, top.dy, flagWidth, 22), line);
        break;

      case StickmanPropKind.microphone:
        canvas.drawLine(hand, hand + const Offset(0, -9), line);
        canvas.drawCircle(hand + const Offset(0, -14), 5.5,
            Paint()..color = const Color(0xff9e9e9e));
        canvas.drawCircle(hand + const Offset(0, -14), 5.5, line);
        break;

      case StickmanPropKind.bag:
        final rect = Rect.fromCenter(
            center: hand + const Offset(0, 14), width: 22, height: 24);
        canvas.drawRect(rect, Paint()..color = const Color(0xff6d4c41));
        canvas.drawRect(rect, line);
        canvas.drawArc(
          Rect.fromCenter(center: hand + const Offset(0, 2), width: 12, height: 12),
          math.pi, math.pi, false, line);
        break;

      case StickmanPropKind.laptop:
        final base = Rect.fromCenter(
            center: hand + const Offset(0, -2), width: 32, height: 4);
        canvas.drawRect(base, Paint()..color = const Color(0xff9e9e9e));
        canvas.drawRect(base, line);
        final screen = Path()
          ..moveTo(hand.dx - 13, hand.dy - 4)
          ..lineTo(hand.dx - 11, hand.dy - 22)
          ..lineTo(hand.dx + 11, hand.dy - 22)
          ..lineTo(hand.dx + 13, hand.dy - 4)
          ..close();
        canvas.drawPath(screen, Paint()..color = const Color(0xffdcecff));
        canvas.drawPath(screen, line);
        break;
    }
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
