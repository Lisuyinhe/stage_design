import 'dart:math' as math;

import 'actor.dart';
import 'pose_preset.dart';
import 'vector3.dart';
/// 一段骨骼：世界坐标起止点与两端宽度（米）。
class ActorBone {
  const ActorBone({
    required this.start,
    required this.end,
    required this.startWidthM,
    required this.endWidthM,
    this.isCylinder = false,
  });

  final Vector3 start;
  final Vector3 end;
  final double startWidthM;
  final double endWidthM;
  final bool isCylinder;
}

/// 参数化骨架的完整输出。
class PoseRig {
  const PoseRig({
    required this.bones,
    required this.headCenter,
    required this.headRadiusM,
    required this.joints,
    required this.actualHeightM,
  });

  final List<ActorBone> bones;
  final Vector3 headCenter;
  final double headRadiusM;

  /// 可点击关节：肩、肘、腕、胯、大腿根、膝、踝、脖子。
  final Map<PoseJoint, Vector3> joints;

  /// 以最低踝关节落地后的实际头顶高度（不含平台）。
  final double actualHeightM;
}

/// 旋转顺序：先 X，再 Y，最后 Z（Rz * Ry * Rx）。
class _Mat3 {
  const _Mat3(this.a00, this.a01, this.a02, this.a10, this.a11, this.a12,
      this.a20, this.a21, this.a22);

  final double a00;
  final double a01;
  final double a02;
  final double a10;
  final double a11;
  final double a12;
  final double a20;
  final double a21;
  final double a22;

  factory _Mat3.fromDegrees(double rx, double ry, double rz) {
    final x = rx * math.pi / 180;
    final y = ry * math.pi / 180;
    final z = rz * math.pi / 180;
    final cx = math.cos(x);
    final sx = math.sin(x);
    final cy = math.cos(y);
    final sy = math.sin(y);
    final cz = math.cos(z);
    final sz = math.sin(z);
    // Rz * Ry * Rx
    return _Mat3(
      cz * cy,
      cz * sy * sx - sz * cx,
      cz * sy * cx + sz * sx,
      sz * cy,
      sz * sy * sx + cz * cx,
      sz * sy * cx - cz * sx,
      -sy,
      cy * sx,
      cy * cx,
    );
  }

  Vector3 apply(Vector3 v) {
    return Vector3(
      x: a00 * v.x + a01 * v.y + a02 * v.z,
      y: a10 * v.x + a11 * v.y + a12 * v.z,
      z: a20 * v.x + a21 * v.y + a22 * v.z,
    );
  }

  _Mat3 multiply(_Mat3 other) {
    return _Mat3(
      a00 * other.a00 + a01 * other.a10 + a02 * other.a20,
      a00 * other.a01 + a01 * other.a11 + a02 * other.a21,
      a00 * other.a02 + a01 * other.a12 + a02 * other.a22,
      a10 * other.a00 + a11 * other.a10 + a12 * other.a20,
      a10 * other.a01 + a11 * other.a11 + a12 * other.a21,
      a10 * other.a02 + a11 * other.a12 + a12 * other.a22,
      a20 * other.a00 + a21 * other.a10 + a22 * other.a20,
      a20 * other.a01 + a21 * other.a11 + a22 * other.a21,
      a20 * other.a02 + a21 * other.a12 + a22 * other.a22,
    );
  }
}

Vector3 _v(double x, double y, double z) => Vector3(x: x, y: y, z: z);
Vector3 _add(Vector3 a, Vector3 b) => _v(a.x + b.x, a.y + b.y, a.z + b.z);

/// 从零姿态和关节参数生成骨架；世界坐标包含角色位置、朝向与平台高度。
PoseRig buildPoseRig(
  Actor actor,
  PoseParameters parameters,
) {
  final tier = actor.heightTier;
  // 骨骼尺寸按完整身高档计算；姿态高度由根节点位移和关节旋转得到。
  final total = tier.totalHeightM;
  final headRadius = tier.headWidthM / 2;
  final neck = math.max(0.012, total * 0.012);
  final headBottom = total - headRadius * 2;
  final shoulderRestUp = headBottom - neck;
  final hipBase = tier.upperBodyM;
  final torsoLength = math.max(0.1, shoulderRestUp - hipBase);
  // 胯的位移不再作为可编辑参数；根高度由姿态目标高度反推，
  // 保证头顶仍落在 poseHeightM。
  final hipUp =
      actor.poseHeightM - (headRadius * 2 + neck + torsoLength);
  final hipLocal = _v(0, hipUp, 0);

  final hipPose = parameters.joint(PoseJoint.hip);
  final hipRotation = _Mat3.fromDegrees(
    hipPose.rx,
    hipPose.ry,
    hipPose.rz,
  );
  final shoulderLocal = _add(
    hipLocal,
    hipRotation.apply(_v(0, torsoLength, 0)),
  );

  final neckPose = parameters.joint(PoseJoint.neck);
  final neckRotation = hipRotation.multiply(
    _Mat3.fromDegrees(neckPose.rx, neckPose.ry, neckPose.rz),
  );
  final neckEnd = _add(
    shoulderLocal,
    neckRotation.apply(_v(0, neck, 0)),
  );
  final headCenter = _add(
    neckEnd,
    neckRotation.apply(_v(0, headRadius, 0)),
  );

  final shoulderWidth = tier.shoulderWidthM;
  final hipWidth = shoulderWidth * 0.42;
  final shoulderJoint = shoulderWidth * 0.42;
  final hipJoint = hipWidth * 0.38;
  final armTotal = math.max(
    0.25,
    shoulderRestUp - (hipBase - tier.lowerBodyM * 0.18),
  );
  final upperArmLength = armTotal * 0.52;
  final forearmLength = armTotal * 0.48;
  final legTotal = math.max(0.2, hipBase);
  final thighLength = legTotal * 0.52;
  final shinLength = legTotal * 0.48;
  final armWidth = shoulderWidth * 0.13;
  final handWidth = shoulderWidth * 0.10;
  final handLength = math.max(0.05, forearmLength * 0.32);
  final legWidth = shoulderWidth * 0.15;
  final ankleWidth = shoulderWidth * 0.11;
  final footLength = math.max(0.05, total * 0.055);

  final bones = <ActorBone>[];
  final joints = <PoseJoint, Vector3>{
    PoseJoint.hip: hipLocal,
    PoseJoint.neck: shoulderLocal,
  };

  bones.add(
    ActorBone(
      start: hipLocal,
      end: shoulderLocal,
      startWidthM: shoulderWidth * 0.72,
      endWidthM: shoulderWidth * 0.72,
      isCylinder: true,
    ),
  );
  bones.add(
    ActorBone(
      start: shoulderLocal,
      end: neckEnd,
      startWidthM: 0.01,
      endWidthM: 0.01,
    ),
  );

  for (final side in const [-1.0, 1.0]) {
    final left = side < 0;
    final shoulderJointId =
        left ? PoseJoint.leftShoulder : PoseJoint.rightShoulder;
    final elbowJointId = left ? PoseJoint.leftElbow : PoseJoint.rightElbow;
    final wristJointId = left ? PoseJoint.leftWrist : PoseJoint.rightWrist;
    final thighJointId =
        left ? PoseJoint.leftThigh : PoseJoint.rightThigh;
    final kneeJointId = left ? PoseJoint.leftKnee : PoseJoint.rightKnee;
    final ankleJointId = left ? PoseJoint.leftAnkle : PoseJoint.rightAnkle;

    final shoulderPivot = _add(
      shoulderLocal,
      hipRotation.apply(_v(side * shoulderJoint, 0, 0)),
    );
    final shoulderPose = parameters.joint(shoulderJointId);
    final shoulderFrame = hipRotation.multiply(
      _Mat3.fromDegrees(
        shoulderPose.rx,
        shoulderPose.ry,
        shoulderPose.rz,
      ),
    );
    final elbow = _add(
      shoulderPivot,
      shoulderFrame.apply(_v(0, -upperArmLength, 0)),
    );
    final elbowPose = parameters.joint(elbowJointId);
    final elbowFrame = shoulderFrame.multiply(
      _Mat3.fromDegrees(elbowPose.rx, elbowPose.ry, elbowPose.rz),
    );
    final wrist = _add(
      elbow,
      elbowFrame.apply(_v(0, -forearmLength, 0)),
    );
    final wristPose = parameters.joint(wristJointId);
    final wristFrame = elbowFrame.multiply(
      _Mat3.fromDegrees(wristPose.rx, wristPose.ry, wristPose.rz),
    );
    final hand = _add(
      wrist,
      wristFrame.apply(_v(0, -handLength, 0)),
    );

    joints[shoulderJointId] = shoulderPivot;
    joints[elbowJointId] = elbow;
    joints[wristJointId] = wrist;
    bones.add(
      ActorBone(
        start: shoulderPivot,
        end: elbow,
        startWidthM: armWidth,
        endWidthM: armWidth * 0.9,
      ),
    );
    bones.add(
      ActorBone(
        start: elbow,
        end: wrist,
        startWidthM: armWidth * 0.9,
        endWidthM: handWidth,
      ),
    );
    bones.add(
      ActorBone(
        start: wrist,
        end: hand,
        startWidthM: handWidth,
        endWidthM: handWidth * 0.85,
      ),
    );

    final thighPivot = _add(
      hipLocal,
      _v(side * hipJoint, 0, 0),
    );
    final thighPose = parameters.joint(thighJointId);
    final thighFrame = _Mat3.fromDegrees(
      thighPose.rx,
      thighPose.ry,
      thighPose.rz,
    );
    final knee = _add(
      thighPivot,
      thighFrame.apply(_v(0, -thighLength, 0)),
    );
    final kneePose = parameters.joint(kneeJointId);
    final kneeFrame = thighFrame.multiply(
      _Mat3.fromDegrees(kneePose.rx, kneePose.ry, kneePose.rz),
    );
    final ankle = _add(
      knee,
      kneeFrame.apply(_v(0, -shinLength, 0)),
    );
    final anklePose = parameters.joint(ankleJointId);
    final ankleFrame = kneeFrame.multiply(
      _Mat3.fromDegrees(anklePose.rx, anklePose.ry, anklePose.rz),
    );
    final foot = _add(
      ankle,
      ankleFrame.apply(_v(0, 0, footLength)),
    );

    joints[thighJointId] = thighPivot;
    joints[kneeJointId] = knee;
    joints[ankleJointId] = ankle;
    bones.add(
      ActorBone(
        start: thighPivot,
        end: knee,
        startWidthM: legWidth,
        endWidthM: legWidth * 0.88,
      ),
    );
    bones.add(
      ActorBone(
        start: knee,
        end: ankle,
        startWidthM: legWidth * 0.88,
        endWidthM: ankleWidth,
      ),
    );
    bones.add(
      ActorBone(
        start: ankle,
        end: foot,
        startWidthM: ankleWidth,
        endWidthM: ankleWidth * 0.9,
      ),
    );
  }

  // 将局部坐标旋转到角色朝向并平移到世界位置。
  final yaw = _Mat3.fromDegrees(0, actor.facingDeg, 0);
  Vector3 world(Vector3 local) {
    final turned = yaw.apply(local);
    return _v(
      actor.position.x + turned.x,
      actor.platformHeightM + turned.y,
      actor.position.z + turned.z,
    );
  }

  final worldBones = [
    for (final bone in bones)
      ActorBone(
        start: world(bone.start),
        end: world(bone.end),
        startWidthM: bone.startWidthM,
        endWidthM: bone.endWidthM,
        isCylinder: bone.isCylinder,
      ),
  ];
  final worldHead = world(headCenter);
  final worldJoints = {
    for (final entry in joints.entries) entry.key: world(entry.value),
  };
  final ankleYs = [
    worldJoints[PoseJoint.leftAnkle]?.y,
    worldJoints[PoseJoint.rightAnkle]?.y,
  ].whereType<double>();
  final minAnkleY = ankleYs.isEmpty
      ? actor.platformHeightM
      : ankleYs.reduce(math.min);
  final groundShift = actor.platformHeightM - minAnkleY;
  Vector3 shifted(Vector3 value) =>
      _v(value.x, value.y + groundShift, value.z);

  return PoseRig(
    bones: [
      for (final bone in worldBones)
        ActorBone(
          start: shifted(bone.start),
          end: shifted(bone.end),
          startWidthM: bone.startWidthM,
          endWidthM: bone.endWidthM,
          isCylinder: bone.isCylinder,
        ),
    ],
    headCenter: shifted(worldHead),
    headRadiusM: headRadius,
    joints: {
      for (final entry in worldJoints.entries)
        entry.key: shifted(entry.value),
    },
    actualHeightM:
        worldHead.y + headRadius + groundShift - actor.platformHeightM,
  );
}
