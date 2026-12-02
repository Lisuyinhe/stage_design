import '../domain/actor.dart';
import '../domain/pose_presets.dart';
import '../domain/pose_rig.dart';
import '../domain/vector3.dart';

export '../domain/pose_rig.dart' show ActorBone, PoseRig;

/// 角色骨骼与球形头部；用于机位视图渲染。
class ActorSkeleton {
  const ActorSkeleton({
    required this.bones,
    required this.headCenter,
    required this.headRadiusM,
  });

  final List<ActorBone> bones;
  final Vector3 headCenter;
  final double headRadiusM;
}

/// 按身高档、姿态和朝向生成参数化骨骼。
ActorSkeleton buildActorSkeleton(Actor actor) {
  final rig = buildPoseRig(
    actor,
    PosePresets.parametersFor(actor.pose, actor.heightTier),
  );
  return ActorSkeleton(
    bones: rig.bones,
    headCenter: rig.headCenter,
    headRadiusM: rig.headRadiusM,
  );
}
