import 'dart:math' as math;
import 'stickman_models.dart';

/// Joint angles for one stickman at one instant.
///
/// Arm/leg angles are in radians (same convention as the renderer).
/// `leftBend`/`rightBend` bend the elbow; `leftKnee`/`rightKnee` bend the
/// knee (0 = straight, 1 = fully lifted back). `nod` tilts the head.
class StickmanPose {
  const StickmanPose(
    this.leftArm,
    this.rightArm,
    this.leftLeg,
    this.rightLeg,
    this.bob,
    this.tilt, {
    this.leftBend = 0,
    this.rightBend = 0,
    this.leftKnee = 0,
    this.rightKnee = 0,
    this.nod = 0,
  });

  final double leftArm, rightArm, leftLeg, rightLeg, bob, tilt;
  final double leftBend, rightBend, leftKnee, rightKnee, nod;

  static StickmanPose lerp(StickmanPose a, StickmanPose b, double w) {
    double m(double x, double y) => x + (y - x) * w;
    return StickmanPose(
      m(a.leftArm, b.leftArm),
      m(a.rightArm, b.rightArm),
      m(a.leftLeg, b.leftLeg),
      m(a.rightLeg, b.rightLeg),
      m(a.bob, b.bob),
      m(a.tilt, b.tilt),
      leftBend: m(a.leftBend, b.leftBend),
      rightBend: m(a.rightBend, b.rightBend),
      leftKnee: m(a.leftKnee, b.leftKnee),
      rightKnee: m(a.rightKnee, b.rightKnee),
      nod: m(a.nod, b.nod),
    );
  }
}

class StickmanAnimation {
  /// Seconds for one full cycle of each action. A walking step cycle takes
  /// about one second; the old engine used one cycle per 8 seconds, which
  /// is why characters looked frozen.
  static double period(StickmanAction action) {
    switch (action) {
      case StickmanAction.walk: return 0.95;
      case StickmanAction.run: return 0.55;
      case StickmanAction.jump: return 0.95;
      case StickmanAction.sleep: return 4.0;
      case StickmanAction.work: return 0.9;
      case StickmanAction.talk: return 1.4;
      case StickmanAction.fight: return 0.7;
      case StickmanAction.dance: return 0.8;
      case StickmanAction.wave: return 0.75;
      case StickmanAction.sit: return 4.0;
      case StickmanAction.fall: return 1.6;
      case StickmanAction.point: return 2.2;
      case StickmanAction.clap: return 0.5;
      case StickmanAction.shrug: return 1.8;
      case StickmanAction.think: return 3.0;
      case StickmanAction.idle: return 3.6;
    }
  }

  /// Pose at an absolute time in seconds (phase derived from the action).
  static StickmanPose poseAt(StickmanAction action, double seconds) {
    final p = period(action);
    var t = (seconds % p) / p;
    if (t < 0) t += 1;
    return pose(action, t);
  }

  /// Pose while changing from [from] to [to]; [sinceChange] is the seconds
  /// since the change started. Blends over 0.3 s so limbs glide.
  static StickmanPose blended(
    StickmanAction from,
    StickmanAction to,
    double seconds,
    double sinceChange,
  ) {
    final target = poseAt(to, seconds);
    if (from == to || sinceChange >= 0.3) return target;
    final w = (sinceChange / 0.3).clamp(0.0, 1.0);
    final eased = w * w * (3 - 2 * w);
    return StickmanPose.lerp(poseAt(from, seconds), target, eased);
  }

  /// Pose for a phase t in 0..1 of the action's own cycle.
  static StickmanPose pose(StickmanAction action, double t) {
    final s = math.sin(t * math.pi * 2);
    final c = math.cos(t * math.pi * 2);
    switch (action) {
      case StickmanAction.walk:
        return StickmanPose(
          s * .7, -s * .7, -s * .55, s * .55, s.abs() * 3, 0,
          leftBend: .25 + math.max(0, -s) * .3,
          rightBend: .25 + math.max(0, s) * .3,
          leftKnee: math.max(0, c) * .9,
          rightKnee: math.max(0, -c) * .9,
        );
      case StickmanAction.run:
        return StickmanPose(
          s * 1.2, -s * 1.2, -s * 1.05, s * 1.05,
          math.sin(t * math.pi * 4).abs() * 9, -.14,
          leftBend: .9, rightBend: .9,
          leftKnee: math.max(0, c) * 1.6,
          rightKnee: math.max(0, -c) * 1.6,
        );
      case StickmanAction.jump:
        return StickmanPose(
          -2.4, 2.4, -.8, .8, -math.sin(t * math.pi) * 46, 0,
          leftKnee: math.sin(t * math.pi) * .8,
          rightKnee: math.sin(t * math.pi) * .8,
        );
      case StickmanAction.sleep:
        return StickmanPose(.25, -.25, .1, -.1, s * 1.2, .12);
      case StickmanAction.work:
        return StickmanPose(
          .8 + s * .35, -.8 - s * .35, -.08, .08, 0, .08,
          leftBend: .5, rightBend: .5,
        );
      case StickmanAction.talk:
        return StickmanPose(
          .45 + s * .3, -.5 - c * .3, 0, 0, math.sin(t * math.pi * 4) * 2, 0,
          leftBend: .5 + s * .3, rightBend: .5 + c * .3,
          nod: math.sin(t * math.pi * 4) * .05,
        );
      case StickmanAction.fight:
        return StickmanPose(
          -1.8 + s * .5, 1.8 - s * .5, -.45, .45,
          math.sin(t * math.pi * 4).abs() * 4, -.08,
          leftBend: .8, rightBend: .8,
        );
      case StickmanAction.dance:
        return StickmanPose(
          s * 2.5, -s * 2.5, s, -s,
          math.sin(t * math.pi * 4).abs() * 8, s * .2,
          leftBend: .4, rightBend: .4,
          leftKnee: math.max(0, s) * .6, rightKnee: math.max(0, -s) * .6,
        );
      case StickmanAction.wave:
        return StickmanPose(
          .1, -2.6 + s * .3, 0, 0, 0, 0,
          rightBend: .6 + s * .5,
        );
      case StickmanAction.sit:
        return StickmanPose(.65, -.65, -1.1, 1.1, 12, .05);
      case StickmanAction.fall:
        final kf = math.min(1.0, t * 2.2);
        return StickmanPose(-1.5 * kf, 1.5 * kf, -.9 * kf, .9 * kf, 32 * kf, 1.1 * kf);
      case StickmanAction.point:
        return StickmanPose(
          .1, -1.55, 0, 0, 0, 0,
          rightBend: .05, nod: s * .03,
        );
      case StickmanAction.clap:
        final kc = (s + 1) / 2;
        return StickmanPose(
          .9 + kc * .5, -.9 - kc * .5, 0, 0, kc * 1.2, 0,
          leftBend: 1.1, rightBend: 1.1,
        );
      case StickmanAction.shrug:
        final ks = math.sin(t * math.pi).abs();
        return StickmanPose(
          -.5 - ks * .6, .5 + ks * .6, 0, 0, -ks * 2, 0,
          leftBend: 1.0, rightBend: 1.0, nod: ks * .06,
        );
      case StickmanAction.think:
        return StickmanPose(
          .1, -1.9, 0, 0, s * 1.0, 0,
          rightBend: 1.5, nod: .06 + s * .02,
        );
      case StickmanAction.idle:
        return StickmanPose(
          .08, -.08, 0, 0, s * 1.5, 0,
          leftBend: .15, rightBend: .15,
        );
    }
  }
}
