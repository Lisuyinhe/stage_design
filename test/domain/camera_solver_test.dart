import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/pose_presets.dart';
import 'package:stage_design/domain/pose_rig.dart';
import 'package:stage_design/domain/position2d.dart';

void main() {
  const solver = CameraSolver();
  const actorA = Actor(
    id: 'actor_a',
    label: 'A',
    color: '#E4572E',
    position: Position2D(x: 0, z: 0),
    facingDeg: 0,
  );
  const actorB = Actor(
    id: 'actor_b',
    label: 'B',
    color: '#17BEBB',
    position: Position2D(x: -1.5, z: 0),
    facingDeg: 0,
  );
  const actorC = Actor(
    id: 'actor_c',
    label: 'C',
    color: '#2E86AB',
    position: Position2D(x: 1.5, z: 0),
    facingDeg: 0,
  );

  test('单目标特写距离符合取景框公式', () {
    final solution = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_a'],
      ),
      actors: const [actorA],
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
    );

    final expectedDistance = (0.9 / 2) / math.tan(_radians(20));
    expect(solution.distanceM, closeTo(expectedDistance, 1e-6));
    expect(solution.distanceM, closeTo(1.24, 0.01));
    expect(solution.pitchDeg, closeTo(5, 1e-9));
    expect(solution.heightM, greaterThanOrEqualTo(0.3));
    expect(solution.position.y, closeTo(solution.heightM, 1e-9));
    expect(solution.position.z, greaterThan(-4.5));
    expect(solution.framing, CameraFraming.closeUp);
  });

  test('宽画幅缩短多人取景距离并保持取景中心', () {
    const target = CameraTarget(
      type: CameraTargetType.actor,
      actorIds: ['actor_b', 'actor_c'],
    );
    final wide = solver.solve(
      target: target,
      actors: const [actorA, actorB, actorC],
      framing: CameraFraming.group,
      angle: CameraAngle.eyeLevel,
      aspectRatio: 21 / 9,
    );
    final square = solver.solve(
      target: target,
      actors: const [actorA, actorB, actorC],
      framing: CameraFraming.group,
      angle: CameraAngle.eyeLevel,
      aspectRatio: 1,
    );

    expect(wide.distanceM, lessThan(square.distanceM));
    expect(wide.lookAt.x, closeTo(square.lookAt.x, 1e-9));
    expect(wide.lookAt.z, closeTo(square.lookAt.z, 1e-9));
  });

  test('双人俯视取景同时满足垂直与水平距离', () {
    const aspect = 16 / 9;
    final solution = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_b', 'actor_c'],
      ),
      actors: const [actorB, actorC],
      framing: CameraFraming.group,
      angle: CameraAngle.high,
      aspectRatio: aspect,
    );

    const margin = 0.2;
    final width = (1.5 - -1.5) + 0.6;
    final height = 1.75 + 0.4;
    final verticalFov = _radians(40);
    final horizontalFov = 2 * math.atan(math.tan(verticalFov / 2) * aspect);
    final requiredVertical = (height / 2) / math.tan(verticalFov / 2);
    final requiredHorizontal =
        (width / 2 + margin) / math.tan(horizontalFov / 2);

    expect(solution.distanceM, greaterThanOrEqualTo(requiredVertical - 1e-9));
    expect(solution.distanceM, greaterThanOrEqualTo(requiredHorizontal - 1e-9));
    expect(solution.pitchDeg, inInclusiveRange(25, 45));
    expect(
      solution.distanceM * math.tan(verticalFov / 2),
      greaterThanOrEqualTo(height / 2),
    );
    expect(
      solution.distanceM * math.tan(horizontalFov / 2),
      greaterThanOrEqualTo(width / 2 + margin - 1e-9),
    );
  });

  test('全员取景包含所有演员，空舞台返回专用错误', () {
    const target = CameraTarget(
      type: CameraTargetType.actor,
      actorIds: ['actor_a', 'actor_b', 'actor_c'],
    );
    final solution = solver.solve(
      target: target,
      actors: const [actorA, actorB, actorC],
      framing: CameraFraming.wide,
      angle: CameraAngle.high,
    );

    expect(solution.lookAt.x, closeTo(0, 1e-9));
    expect(solution.framing, CameraFraming.wide);

    expect(
      () => solver.solve(
        target: const CameraTarget(type: CameraTargetType.actor, actorIds: []),
        actors: const [],
        framing: CameraFraming.wide,
        angle: CameraAngle.high,
      ),
      throwsA(
        isA<CameraSolveException>().having(
          (error) => error.code,
          'code',
          CameraSolveError.emptyStageForWide,
        ),
      ),
    );
  });

  test('求解使用演员移动后的坐标', () {
    const movedActorA = Actor(
      id: 'actor_a',
      label: 'A',
      color: '#E4572E',
      position: Position2D(x: 1.8, z: 1.2),
      facingDeg: 0,
    );
    final before = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_a'],
      ),
      actors: const [actorA],
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
    );
    final after = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_a'],
      ),
      actors: const [movedActorA],
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
    );

    expect(after.lookAt.x, closeTo(1.8, 1e-9));
    expect(after.lookAt.z, closeTo(1.2, 1e-9));
    expect(after.lookAt.x, isNot(before.lookAt.x));
  });

  test('多人特写被拒绝', () {
    expect(
      () => solver.solve(
        target: const CameraTarget(
          type: CameraTargetType.actor,
          actorIds: ['actor_b', 'actor_c'],
        ),
        actors: const [actorB, actorC],
        framing: CameraFraming.closeUp,
        angle: CameraAngle.eyeLevel,
      ),
      throwsA(
        isA<CameraSolveException>().having(
          (error) => error.code,
          'code',
          CameraSolveError.multiTargetCloseUp,
        ),
      ),
    );
  });

  test('显式距离优先并记为自定义取景', () {
    final solution = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_a'],
      ),
      actors: const [actorA],
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
      explicitDistanceM: 2.5,
    );

    expect(solution.distanceM, closeTo(2.5, 1e-9));
    expect(solution.framing, CameraFraming.custom);
  });

  test('距离过小与参数非法被拒绝', () {
    const target = CameraTarget(
      type: CameraTargetType.actor,
      actorIds: ['actor_a'],
    );
    expect(
      () => solver.solve(
        target: target,
        actors: const [actorA],
        framing: CameraFraming.custom,
        angle: CameraAngle.eyeLevel,
        explicitDistanceM: 0.2,
      ),
      throwsA(isA<CameraSolveException>()),
    );
    expect(
      () => solver.solve(
        target: target,
        actors: const [actorA],
        framing: CameraFraming.closeUp,
        angle: CameraAngle.eyeLevel,
        fovDeg: 0,
      ),
      throwsA(isA<CameraSolveException>()),
    );
  });

  test('低角度机位不低于地面', () {
    final solution = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_a'],
      ),
      actors: const [actorA],
      framing: CameraFraming.fullBody,
      angle: CameraAngle.low,
    );

    expect(solution.position.y, greaterThanOrEqualTo(0.3));
  });

  test('目标演员不存在时返回专用错误', () {
    expect(
      () => solver.solve(
        target: const CameraTarget(
          type: CameraTargetType.actor,
          actorIds: ['actor_missing'],
        ),
        actors: const [actorA],
        framing: CameraFraming.closeUp,
        angle: CameraAngle.eyeLevel,
      ),
      throwsA(
        isA<CameraSolveException>().having(
          (error) => error.code,
          'code',
          CameraSolveError.actorNotFound,
        ),
      ),
    );
  });

  test('机位平移字段随 JSON 保存与恢复', () {
    const camera = CameraState(
      target: CameraTarget(type: CameraTargetType.stage),
      framing: CameraFraming.wide,
      angle: CameraAngle.eyeLevel,
      pitchDeg: 5,
      yawDeg: 0,
      distanceM: 10,
      fovDeg: 40,
      heightM: 1.5,
      follow: false,
      panRightM: 1.25,
      panUpM: -0.5,
    );
    final restored = CameraState.fromJson(camera.toJson());
    expect(restored.panRightM, closeTo(1.25, 1e-9));
    expect(restored.panUpM, closeTo(-0.5, 1e-9));
  });

  test('角色平台高度进入机位目标高度', () {
    const raised = Actor(
      id: 'actor_a',
      label: 'A',
      color: '#E4572E',
      position: Position2D(x: 0, z: 0),
      facingDeg: 0,
      platformHeightM: 1.2,
    );
    final solution = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_a'],
      ),
      actors: const [raised],
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
    );
    expect(solution.lookAt.y, greaterThan(1.2));
  });

  test('机位使用落地后的实际高度，不使用姿态目标高度', () {
    final sitting = actorA.copyWith(pose: ActorPose.sittingCrossLegged);
    final actual = buildPoseRig(
      sitting,
      PosePresets.parametersFor(sitting.pose, sitting.heightTier),
    ).actualHeightM;
    expect(actual, isNot(closeTo(sitting.poseHeightM, 1e-6)));

    final solution = solver.solve(
      target: const CameraTarget(
        type: CameraTargetType.actor,
        actorIds: ['actor_a'],
      ),
      actors: [sitting],
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
    );
    expect(solution.lookAt.y, closeTo(actual * 0.85, 1e-9));
  });

  test('中键平移沿机位右方向同步移动位置与目标，不改变朝向', () {
    final target = const CameraTarget(
      type: CameraTargetType.actor,
      actorIds: ['actor_a'],
    );
    final base = solver.solve(
      target: target,
      actors: const [actorA],
      framing: CameraFraming.fullBody,
      angle: CameraAngle.eyeLevel,
    );
    final panned = solver.solve(
      target: target,
      actors: const [actorA],
      framing: CameraFraming.fullBody,
      angle: CameraAngle.eyeLevel,
      panRightM: 2,
    );

    expect(panned.position.x - base.position.x, closeTo(2, 1e-9));
    expect(panned.lookAt.x - base.lookAt.x, closeTo(2, 1e-9));
    expect(panned.yawDeg, closeTo(base.yawDeg, 1e-9));
    expect(panned.pitchDeg, closeTo(base.pitchDeg, 1e-9));
  });

  test('舞台目标全景取景居中', () {
    final solution = solver.solve(
      target: const CameraTarget(type: CameraTargetType.stage),
      actors: const [],
      framing: CameraFraming.wide,
      angle: CameraAngle.eyeLevel,
    );

    expect(solution.lookAt.x, closeTo(0, 1e-9));
    expect(solution.lookAt.z, closeTo(0, 1e-9));
    expect(solution.distanceM, greaterThan(0));
  });
}

double _radians(double degrees) => degrees * math.pi / 180;
