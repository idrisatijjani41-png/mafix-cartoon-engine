import 'dart:math' as math;
import 'stickman_models.dart';

class StickmanPose {
  const StickmanPose(this.leftArm, this.rightArm, this.leftLeg, this.rightLeg, this.bob, this.tilt);
  final double leftArm, rightArm, leftLeg, rightLeg, bob, tilt;
}

class StickmanAnimation {
  static StickmanPose pose(StickmanAction action, double t) {
    final s = math.sin(t * math.pi * 2);
    switch (action) {
      case StickmanAction.walk: return StickmanPose(s * .65, -s * .65, -s * .6, s * .6, s.abs() * 3, 0);
      case StickmanAction.run: return StickmanPose(s * 1.15, -s * 1.15, -s, s, math.sin(t * math.pi * 4).abs() * 9, -.12);
      case StickmanAction.jump: return StickmanPose(-2.4, 2.4, -.8, .8, -math.sin(t * math.pi) * 46, 0);
      case StickmanAction.sleep: return StickmanPose(.25, -.25, .1, -.1, math.sin(t * math.pi * 2) * 1.2, .12);
      case StickmanAction.work: return StickmanPose(.8 + s * .18, -.8 - s * .18, -.08, .08, 0, .08);
      case StickmanAction.talk: return StickmanPose(.45 + s * .25, -.5 - s * .25, 0, 0, math.sin(t * math.pi * 4) * 2, 0);
      case StickmanAction.fight: return StickmanPose(-1.8 + s * .35, 1.8 - s * .35, -.45, .45, math.sin(t * math.pi * 4).abs() * 4, -.08);
      case StickmanAction.dance: return StickmanPose(s * 2.5, -s * 2.5, s, -s, math.sin(t * math.pi * 4).abs() * 8, s * .2);
      case StickmanAction.wave: return StickmanPose(.1, -2.6 + s * .3, 0, 0, 0, 0);
      case StickmanAction.sit: return StickmanPose(.65, -.65, -1.1, 1.1, 12, .05);
      case StickmanAction.fall: return StickmanPose(-1.5, 1.5, -.9, .9, 32, 1.1);
      case StickmanAction.idle: return StickmanPose(.08, -.08, 0, 0, math.sin(t * math.pi * 2) * 1.5, 0);
    }
  }
}
