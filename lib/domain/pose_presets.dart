import 'actor_pose.dart';
import 'height_tier.dart';
import 'pose_preset.dart';

/// 运行时姿态预设表。内置预设为近似值，可由外置工具覆盖。
abstract final class PosePresets {
  static PosePresetTable _table = PosePresetTable(_defaults());

  static PosePresetTable get table => _table;

  static PoseParameters parametersFor(ActorPose pose, HeightTier tier) {
    return _table.forPose(pose, tier);
  }

  static void setTable(PosePresetTable table) {
    _table = table;
  }

  static void reset() {
    _table = PosePresetTable(_defaults());
  }

  static Map<ActorPose, Map<HeightTier, PoseParameters>> _defaults() {
    final result = <ActorPose, Map<HeightTier, PoseParameters>>{};
    for (final pose in ActorPose.values) {
      result[pose] = {
        for (final tier in HeightTier.values)
          tier: _defaultParameters(pose, tier),
      };
    }
    return result;
  }

  static PoseParameters _defaultParameters(ActorPose pose, HeightTier tier) {
    if (pose == ActorPose.standing || !pose.builtIn) {
      return PoseParameters.zero;
    }
    final joints = <PoseJoint, JointPose>{};

    if (pose == ActorPose.sittingCrossLegged) {
      for (final joint in [
        PoseJoint.leftThigh,
        PoseJoint.rightThigh,
      ]) {
        final side = joint == PoseJoint.leftThigh ? -1.0 : 1.0;
        joints[joint] = JointPose(
          rx: -100,
          rz: side * 22,
        );
      }
      for (final joint in [
        PoseJoint.leftKnee,
        PoseJoint.rightKnee,
      ]) {
        final side = joint == PoseJoint.leftKnee ? -1.0 : 1.0;
        joints[joint] = JointPose(
          rx: 178,
          ry: side * 8,
        );
      }
      for (final joint in [
        PoseJoint.leftShoulder,
        PoseJoint.rightShoulder,
      ]) {
        final side = joint == PoseJoint.leftShoulder ? -1.0 : 1.0;
        joints[joint] = JointPose(rx: -40, rz: side * 12);
      }
      for (final joint in [
        PoseJoint.leftElbow,
        PoseJoint.rightElbow,
      ]) {
        joints[joint] = const JointPose(rx: -60);
      }
    } else {
      // 单膝跪地：左腿后跪、右腿前脚掌着地。
      joints[PoseJoint.leftThigh] = const JointPose(rx: 48, rz: -10);
      joints[PoseJoint.rightThigh] = const JointPose(rx: -78, rz: 10);
      joints[PoseJoint.leftKnee] = const JointPose(rx: 45);
      joints[PoseJoint.rightKnee] = const JointPose(rx: 22);
      joints[PoseJoint.leftShoulder] = const JointPose(rx: -16, rz: -16);
      joints[PoseJoint.rightShoulder] = const JointPose(rx: -22, rz: 12);
      joints[PoseJoint.leftElbow] = const JointPose(rx: -35);
      joints[PoseJoint.rightElbow] = const JointPose(rx: -48);
    }
    return PoseParameters(joints);
  }
}
