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
    this.rotation = 0,
  });

  final double leftArm, rightArm, leftLeg, rightLeg, bob, tilt;
  final double leftBend, rightBend, leftKnee, rightKnee, nod, rotation;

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
      rotation: m(a.rotation, b.rotation),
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
      case StickmanAction.turn: return 1.2;
      case StickmanAction.spin: return 0.9;
      case StickmanAction.crouch: return 2.0;
      case StickmanAction.kick: return 1.1;
      case StickmanAction.punch: return 0.65;
      case StickmanAction.crawl: return 1.1;
      case StickmanAction.climb: return 1.0;
      case StickmanAction.push: return 1.6;
      case StickmanAction.pull: return 1.6;
      case StickmanAction.hug: return 2.0;
      case StickmanAction.kneel: return 3.0;
      case StickmanAction.salute: return 1.4;
      case StickmanAction.laugh: return 0.8;
      case StickmanAction.cry: return 1.8;
      case StickmanAction.eat: return 1.0;
      case StickmanAction.drink: return 1.8;
      case StickmanAction.read: return 3.0;
      case StickmanAction.phone: return 2.2;
      case StickmanAction.pickUp: return 1.3;
      case StickmanAction.putDown: return 1.3;
      case StickmanAction.open: return 1.4;
      case StickmanAction.close: return 1.2;
      case StickmanAction.carry: return 1.0;
      case StickmanAction.cook: return 1.0;
      case StickmanAction.wash: return 0.9;
      case StickmanAction.build: return 1.0;
      case StickmanAction.throwObject: return 0.8;
      case StickmanAction.catchObject: return 0.8;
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
      case StickmanAction.turn:
        return StickmanPose(.2, -.2, 0, 0, 0, 0,
          rotation: math.sin(t * math.pi * 2) * math.pi);
      case StickmanAction.spin:
        return StickmanPose(s * .5, -s * .5, s * .3, -s * .3, 0, 0,
          rotation: t * math.pi * 2);
      case StickmanAction.crouch:
        return StickmanPose(.65, -.65, -.8, .8, -12, .16,
          leftKnee: 1.0, rightKnee: 1.0, leftBend: .5, rightBend: .5);
      case StickmanAction.kick:
        return StickmanPose(.7, -1.0, -1.8 + s * .25, .2, 0, -.12,
          rightKnee: .15, leftKnee: .9, leftBend: .4, rightBend: .5);
      case StickmanAction.punch:
        return StickmanPose(.8, -2.7 + s * .12, -.1, .1, 0, -.18,
          rightBend: .05, leftBend: .6);
      case StickmanAction.crawl:
        return StickmanPose(s * .9, -s * .9, -s * .7, s * .7, 0, 1.0,
          leftBend: .8, rightBend: .8, leftKnee: .8, rightKnee: .8);
      case StickmanAction.climb:
        return StickmanPose(-2.2 + s * .35, 2.2 - s * .35, s * .8, -s * .8, -4, 0,
          leftBend: .7, rightBend: .7, leftKnee: .7, rightKnee: .7);
      case StickmanAction.push:
        return StickmanPose(-1.2, 1.2, -.2, .2, 0, .2,
          leftBend: .05, rightBend: .05);
      case StickmanAction.pull:
        return StickmanPose(1.5, -1.5, -.25, .25, 0, -.16,
          leftBend: .9, rightBend: .9);
      case StickmanAction.hug:
        return StickmanPose(1.25, -1.25, 0, 0, 0, 0,
          leftBend: 1.2, rightBend: 1.2);
      case StickmanAction.kneel:
        return StickmanPose(.5, -.5, -.9, .9, 8, .1,
          leftKnee: 1.0, rightKnee: .4);
      case StickmanAction.salute:
        return StickmanPose(.1, -2.45, 0, 0, 0, 0,
          rightBend: .45, nod: .05);
      case StickmanAction.laugh:
        return StickmanPose(-.8 + s * .2, .8 - s * .2, 0, 0,
          math.sin(t * math.pi * 4).abs() * 6, -.12,
          leftBend: .8, rightBend: .8, nod: s * .08);
      case StickmanAction.cry:
        return StickmanPose(.9, -.9, 0, 0, s * 1.5, .12,
          leftBend: .8, rightBend: .8, nod: .12 + s * .04);
      case StickmanAction.eat:
        return StickmanPose(.2, -1.8 + s * .12, 0, 0, 0, 0,
          rightBend: 1.2, nod: s * .03);
      case StickmanAction.drink:
        return StickmanPose(.2, -2.0, 0, 0, 0, -.08,
          rightBend: .9, nod: -.08);
      case StickmanAction.read:
        return StickmanPose(.8, -.8, 0, 0, 0, .08,
          leftBend: 1.0, rightBend: 1.0, nod: .06);
      case StickmanAction.phone:
        return StickmanPose(.1, -2.1, 0, 0, s * .6, 0,
          rightBend: .9, nod: s * .03);
      case StickmanAction.pickUp:
        return StickmanPose(.55, -1.0, -.65, .65, -7, .18,
          leftBend: .65, rightBend: .85, leftKnee: .75, rightKnee: .75);
      case StickmanAction.putDown:
        return StickmanPose(.8, -1.25, -.55, .55, -5, .14,
          leftBend: .8, rightBend: 1.0, leftKnee: .55, rightKnee: .55);
      case StickmanAction.open:
        return StickmanPose(.1, -1.8, -.1, .1, 0, -.08,
          leftBend: .55, rightBend: .35);
      case StickmanAction.close:
        return StickmanPose(-1.0, 1.0, -.1, .1, 0, .12,
          leftBend: .2, rightBend: .2);
      case StickmanAction.carry:
        return StickmanPose(.45, -.45, 0, 0, s.abs() * 2, .04,
          leftBend: 1.0, rightBend: 1.0);
      case StickmanAction.cook:
      case StickmanAction.wash:
      case StickmanAction.build:
        return StickmanPose(.85 + s * .18, -.85 - s * .18, 0, 0, 0, .08,
          leftBend: .75, rightBend: .75);
      case StickmanAction.throwObject:
        return StickmanPose(.25, -2.8 + s * .25, -.2, .2, 0, -.1,
          leftBend: .4, rightBend: .05);
      case StickmanAction.catchObject:
        return StickmanPose(-1.4, 1.4, -.1, .1, 0, -.05,
          leftBend: .25, rightBend: .25);
      case StickmanAction.idle:
        return StickmanPose(
          .08, -.08, 0, 0, s * 1.5, 0,
          leftBend: .15, rightBend: .15,
        );
    }
  }
}
