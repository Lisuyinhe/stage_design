import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/pose_preset.dart';
import 'package:stage_design/domain/pose_presets.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/pose_rig.dart';

Actor _actor({ActorPose pose = ActorPose.standing}) {
  return Actor(
    id: 'a',
    label: 'A',
    color: '#E4572E',
    heightTier: HeightTier.woman175,
    pose: pose,
    position: const Position2D(x: 0, z: 0),
    facingDeg: 0,
  );
}

PoseRig _rig(Actor actor) => buildPoseRig(
      actor,
      PosePresets.parametersFor(actor.pose, actor.heightTier),
    );

void main() {
  test('站立模型包含躯干、颈、四肢，最低踝关节落地', () {
    final actor = _actor();
    final rig = _rig(actor);
    expect(rig.bones.length, greaterThanOrEqualTo(12));
    expect(rig.bones.first.isCylinder, isTrue);
    expect(
      rig.bones.skip(1).every((bone) => !bone.isCylinder),
      isTrue,
    );
    expect(rig.headRadiusM, closeTo(0.125, 1e-9));
    final ankleMin = [
      rig.joints[PoseJoint.leftAnkle]!.y,
      rig.joints[PoseJoint.rightAnkle]!.y,
    ].reduce((a, b) => a < b ? a : b);
    expect(ankleMin, closeTo(0, 1e-9));
    expect(
      rig.headCenter.y + rig.headRadiusM,
      closeTo(rig.actualHeightM, 1e-9),
    );
  });

  test('盘腿坐与单膝跪地保持最低踝关节落地，并计算实际高度', () {
    final standing = _actor();
    final standingEnds = _rig(standing)
        .bones
        .map((bone) => '${bone.end.x},${bone.end.y},${bone.end.z}')
        .toList();
    for (final pose in [
      ActorPose.sittingCrossLegged,
      ActorPose.kneelingOneKnee,
    ]) {
      final actor = _actor(pose: pose);
      final rig = _rig(actor);
      expect(rig.bones.length, greaterThanOrEqualTo(12));
      final ankleMin = [
        rig.joints[PoseJoint.leftAnkle]!.y,
        rig.joints[PoseJoint.rightAnkle]!.y,
      ].reduce((a, b) => a < b ? a : b);
      expect(ankleMin, closeTo(0, 1e-9));
      expect(rig.actualHeightM, greaterThan(0));
      final ends = rig.bones
          .map((bone) => '${bone.end.x},${bone.end.y},${bone.end.z}')
          .toList();
      expect(ends, isNot(equals(standingEnds)));
    }
  });
}
