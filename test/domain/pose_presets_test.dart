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

void main() {
  test('姿态参数 JSON 往返并保留关节字段', () {
    final params = PoseParameters({
      PoseJoint.hip: const JointPose(y: -0.42, rx: 12),
      PoseJoint.leftShoulder: const JointPose(rx: -30, rz: 15),
      PoseJoint.leftWrist: const JointPose(x: 0.03, z: 0.08),
    });
    final restored = PoseParameters.fromJson(params.toJson());
    expect(restored, params);
    expect(restored.joint(PoseJoint.hip).y, -0.42);
    expect(restored.joint(PoseJoint.leftShoulder).rz, 15);
  });

  test('姿态预设表按姿态和体型保存，JSON 往返不丢档位', () {
    final table = PosePresetTable({}).withPose(
      ActorPose.sittingCrossLegged,
      HeightTier.man180,
      PoseParameters({
        PoseJoint.hip: const JointPose(y: -0.5),
        PoseJoint.leftKnee: const JointPose(rx: 90),
      }),
    );
    final restored = PosePresetTable.fromJson(table.toJson());
    expect(
      restored
          .forPose(ActorPose.sittingCrossLegged, HeightTier.man180)
          .joint(PoseJoint.leftKnee)
          .rx,
      90,
    );
    expect(
      restored
          .forPose(ActorPose.sittingCrossLegged, HeightTier.girl155)
          .joint(PoseJoint.leftKnee)
          .rx,
      isNot(90),
    );
  });

  test('粘贴到全体型把源体型参数覆盖到该姿态四档', () {
    final source = PoseParameters({
      PoseJoint.hip: const JointPose(rx: 18),
      PoseJoint.leftKnee: const JointPose(rx: 72),
    });
    final table = PosePresetTable({}).withAllTiers(ActorPose.standing, source);
    for (final tier in HeightTier.values) {
      expect(table.forPose(ActorPose.standing, tier), source);
    }
    expect(
      table.forPose(ActorPose.sittingCrossLegged, HeightTier.man180),
      PoseParameters.zero,
    );
  });

  test('零参数为零姿态：手臂垂直、最低踝关节落地', () {
    final actor = _actor();
    final rig = buildPoseRig(actor, PoseParameters.zero);
    final headTop = rig.headCenter.y + rig.headRadiusM;
    expect(headTop, closeTo(rig.actualHeightM, 1e-9));
    expect(rig.actualHeightM, closeTo(actor.heightTier.totalHeightM, 1e-9));
    final ankleMin = [
      rig.joints[PoseJoint.leftAnkle]!.y,
      rig.joints[PoseJoint.rightAnkle]!.y,
    ].reduce((a, b) => a < b ? a : b);
    expect(ankleMin, closeTo(0, 1e-9));
    final shoulder = rig.joints[PoseJoint.leftShoulder]!;
    final elbow = rig.joints[PoseJoint.leftElbow]!;
    final wrist = rig.joints[PoseJoint.leftWrist]!;
    expect(elbow.x, closeTo(shoulder.x, 1e-9));
    expect(wrist.x, closeTo(shoulder.x, 1e-9));
    expect(elbow.y, lessThan(shoulder.y));
    expect(wrist.y, lessThan(elbow.y));
  });

  test('肩旋转会改变骨骼端点', () {
    final actor = _actor();
    final base = buildPoseRig(actor, PoseParameters.zero);
    final bent = buildPoseRig(
      actor,
      PoseParameters({
        PoseJoint.leftShoulder: const JointPose(rx: -30),
      }),
    );
    expect(
      bent.joints[PoseJoint.leftElbow]!.z,
      isNot(closeTo(base.joints[PoseJoint.leftElbow]!.z, 1e-6)),
    );
  });

  test('胯旋转只改变上半身，不带动腿根', () {
    final actor = _actor();
    final zero = buildPoseRig(actor, PoseParameters.zero);
    final rotated = buildPoseRig(
      actor,
      PoseParameters({
        PoseJoint.hip: const JointPose(rx: 30),
      }),
    );
    expect(
      rotated.joints[PoseJoint.leftThigh]!.x,
      closeTo(zero.joints[PoseJoint.leftThigh]!.x, 1e-9),
    );
    expect(
      rotated.joints[PoseJoint.leftThigh]!.y,
      closeTo(zero.joints[PoseJoint.leftThigh]!.y, 1e-9),
    );
    expect(
      rotated.joints[PoseJoint.leftShoulder]!.z,
      isNot(closeTo(zero.joints[PoseJoint.leftShoulder]!.z, 1e-6)),
    );
  });

  test('手腕、脚踝旋转改变末端骨骼端点', () {
    final actor = _actor();
    final zero = buildPoseRig(actor, PoseParameters.zero);
    final wristBent = buildPoseRig(
      actor,
      PoseParameters({
        PoseJoint.leftWrist: const JointPose(rx: 45),
      }),
    );
    expect(
      wristBent.bones.map((bone) => bone.end.z).toList(),
      isNot(equals(zero.bones.map((bone) => bone.end.z).toList())),
    );

    final ankleBent = buildPoseRig(
      actor,
      PoseParameters({
        PoseJoint.leftAnkle: const JointPose(rx: 45),
      }),
    );
    expect(
      ankleBent.bones.map((bone) => bone.end.z).toList(),
      isNot(equals(zero.bones.map((bone) => bone.end.z).toList())),
    );
  });

  test('左右镜像按关节轴翻转 Y/Z，保留 X 弯曲', () {
    const shoulder = JointPose(rx: -30, ry: 20, rz: 60);
    final mirroredShoulder = shoulder.mirroredFor(PoseJoint.leftShoulder);
    expect(mirroredShoulder.rx, -30);
    expect(mirroredShoulder.ry, -20);
    expect(mirroredShoulder.rz, -60);

    const elbow = JointPose(rx: 90, ry: 25, rz: 35);
    final mirroredElbow = elbow.mirroredFor(PoseJoint.leftElbow);
    expect(mirroredElbow.rx, 90);
    expect(mirroredElbow.ry, -25);
    expect(mirroredElbow.rz, 35);

    const knee = JointPose(rx: 80, ry: 15, rz: 10);
    final mirroredKnee = knee.mirroredFor(PoseJoint.leftKnee);
    expect(mirroredKnee.rx, 80);
    expect(mirroredKnee.ry, -15);
    expect(mirroredKnee.rz, 10);

    const ankle = JointPose(rx: 10, ry: 20, rz: 30);
    final mirroredAnkle = ankle.mirroredFor(PoseJoint.leftAnkle);
    expect(mirroredAnkle.rx, 10);
    expect(mirroredAnkle.ry, -20);
    expect(mirroredAnkle.rz, -30);
  });

  test('自定义姿态可注册、排序并随预设 JSON 保存', () {
    addTearDown(ActorPose.resetCustom);
    final custom = ActorPose.registerCustom(
      id: 'CUSTOM_TEST',
      label: '坐姿2',
    );
    expect(custom.builtIn, isFalse);
    expect(ActorPose.find('CUSTOM_TEST'), same(custom));

    var table = PosePresetTable(
      {},
      order: ActorPose.values.where((pose) => pose != custom).toList(),
    ).addPose(custom);
    table = table.reorder([custom, ...table.poseOrder.where((p) => p != custom)]);
    final restored = PosePresetTable.fromJson(table.toJson());
    final loaded = ActorPose.find('CUSTOM_TEST');
    expect(loaded, isNotNull);
    expect(loaded!.label, '坐姿2');
    expect(restored.poseOrder.first.wireValue, 'CUSTOM_TEST');
    expect(
      restored.forPose(loaded, HeightTier.woman175),
      equals(PoseParameters.zero),
    );
  });

  test('默认预设覆盖三姿态和四档体型', () {
    for (final pose in ActorPose.values) {
      for (final tier in HeightTier.values) {
        final params = PosePresets.parametersFor(pose, tier);
        expect(params, isNotNull);
      }
    }
  });
}
