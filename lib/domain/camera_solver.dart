import 'dart:math' as math;

import 'actor.dart';
import 'actor_pose.dart';
import 'camera_state.dart';
import 'pose_presets.dart';
import 'pose_rig.dart';
import 'stage_geometry.dart';
import 'vector3.dart';

export 'vector3.dart' show Vector3;

const double defaultCameraFovDeg = 40;
const double defaultAspectRatio = 16 / 9;
const double minCameraHeightM = 0.3;
const double minCameraDistanceM = 0.8;
const double backWallMarginM = 0.05;
const double multiTargetMarginM = 0.2;

const double closeUpFrameHeightM = 0.9;
const double mediumFrameHeightM = 1.4;
const double fullBodyFrameHeightM = 2.05;

const double closeUpFocusRatio = 0.85;
const double mediumFocusRatio = 0.65;
const double fullBodyFocusRatio = 0.5;

enum CameraSolveError {
  actorNotFound,
  emptyStageForWide,
  multiTargetCloseUp,
  invalidFov,
  invalidAspect,
  invalidDistance,
  stageRequiresWide,
}

class CameraSolveException implements Exception {
  CameraSolveException(this.code, this.message);

  final CameraSolveError code;
  final String message;

  @override
  String toString() => message;
}

/// 取景求解结果。position 与 lookAt 为渲染使用的世界坐标。
class CameraSolution {
  const CameraSolution({
    required this.position,
    required this.lookAt,
    required this.pitchDeg,
    required this.yawDeg,
    required this.distanceM,
    required this.heightM,
    required this.fovDeg,
    required this.framing,
    required this.angle,
  });

  final Vector3 position;
  final Vector3 lookAt;
  final double pitchDeg;
  final double yawDeg;
  final double distanceM;
  final double heightM;
  final double fovDeg;
  final CameraFraming framing;
  final CameraAngle angle;
}

/// 根据演员位置与取景参数计算机位，确保机位在地面以上且不穿后墙。
class CameraSolver {
  const CameraSolver({
    this.stageWidthM = defaultStageWidthM,
    this.stageDepthM = defaultStageDepthM,
  });

  final double stageWidthM;
  final double stageDepthM;

  CameraSolution solve({
    required CameraTarget target,
    required List<Actor> actors,
    required CameraFraming framing,
    required CameraAngle angle,
    double? explicitDistanceM,
    double? pitchDegOverride,
    double yawDeg = 0,
    double fovDeg = defaultCameraFovDeg,
    double aspectRatio = defaultAspectRatio,
    double panRightM = 0,
    double panUpM = 0,
  }) {
    if (!fovDeg.isFinite || fovDeg <= 0 || fovDeg >= 180) {
      throw CameraSolveException(
        CameraSolveError.invalidFov,
        '视场角必须在 0 到 180 度之间',
      );
    }
    if (!aspectRatio.isFinite || aspectRatio <= 0) {
      throw CameraSolveException(CameraSolveError.invalidAspect, '画幅比例必须大于 0');
    }
    if (explicitDistanceM != null &&
        (!explicitDistanceM.isFinite ||
            explicitDistanceM < minCameraDistanceM)) {
      throw CameraSolveException(
        CameraSolveError.invalidDistance,
        '机位距离不得小于 ${minCameraDistanceM}m',
      );
    }
    if (framing == CameraFraming.custom && explicitDistanceM == null) {
      throw CameraSolveException(
        CameraSolveError.invalidDistance,
        '自定义取景必须提供距离',
      );
    }

    final pitchDeg = pitchDegOverride ?? _defaultPitch(angle);
    if (!pitchDeg.isFinite || !yawDeg.isFinite) {
      throw CameraSolveException(
        CameraSolveError.invalidDistance,
        '机位角度必须是有限数值',
      );
    }

    final effectiveFraming = explicitDistanceM == null
        ? framing
        : CameraFraming.custom;

    if (target.type == CameraTargetType.stage) {
      if (framing != CameraFraming.wide && framing != CameraFraming.custom) {
        throw CameraSolveException(
          CameraSolveError.stageRequiresWide,
          '舞台目标只支持全景取景',
        );
      }
      return _solveMulti(
        actors: const [],
        includeStage: true,
        effectiveFraming: framing,
        angle: angle,
        pitchDeg: pitchDeg,
        yawDeg: yawDeg,
        fovDeg: fovDeg,
        aspectRatio: aspectRatio,
        explicitDistanceM: explicitDistanceM,
        panRightM: panRightM,
        panUpM: panUpM,
      );
    }

    final targetActors = <Actor>[];
    for (final actorId in target.actorIds) {
      Actor? matched;
      for (final actor in actors) {
        if (actor.id == actorId) {
          matched = actor;
          break;
        }
      }
      if (matched == null) {
        throw CameraSolveException(
          CameraSolveError.actorNotFound,
          '未找到演员：$actorId',
        );
      }
      targetActors.add(matched);
    }

    if (targetActors.isEmpty) {
      if (framing == CameraFraming.wide) {
        throw CameraSolveException(
          CameraSolveError.emptyStageForWide,
          '舞台为空，无法执行全员取景',
        );
      }
      throw CameraSolveException(CameraSolveError.actorNotFound, '没有可用的目标演员');
    }

    if (framing == CameraFraming.closeUp && targetActors.length > 1) {
      throw CameraSolveException(
        CameraSolveError.multiTargetCloseUp,
        '特写只能以单个演员为取景目标',
      );
    }

    final multiTarget =
        targetActors.length > 1 ||
        framing == CameraFraming.group ||
        framing == CameraFraming.wide;

    if (multiTarget) {
      return _solveMulti(
        actors: targetActors,
        includeStage: framing == CameraFraming.wide,
        effectiveFraming: effectiveFraming,
        angle: angle,
        pitchDeg: pitchDeg,
        yawDeg: yawDeg,
        fovDeg: fovDeg,
        aspectRatio: aspectRatio,
        explicitDistanceM: explicitDistanceM,
        panRightM: panRightM,
        panUpM: panUpM,
      );
    }

    return _solveSingle(
      actor: targetActors.single,
      requestedFraming: framing,
      effectiveFraming: effectiveFraming,
      angle: angle,
      pitchDeg: pitchDeg,
      yawDeg: yawDeg,
      fovDeg: fovDeg,
      explicitDistanceM: explicitDistanceM,
      panRightM: panRightM,
      panUpM: panUpM,
    );
  }

  CameraSolution _solveSingle({
    required Actor actor,
    required CameraFraming requestedFraming,
    required CameraFraming effectiveFraming,
    required CameraAngle angle,
    required double pitchDeg,
    required double yawDeg,
    required double fovDeg,
    required double? explicitDistanceM,
    double panRightM = 0,
    double panUpM = 0,
  }) {
    final focusRatio = _focusRatio(requestedFraming);
    final visualHeight = _visualHeight(actor);
    final lookAt = Vector3(
      x: actor.position.x,
      y: actor.platformHeightM + visualHeight * focusRatio,
      z: actor.position.z,
    );

    final double distance;
    if (explicitDistanceM != null) {
      distance = explicitDistanceM;
    } else {
      final frameHeight = requestedFraming == CameraFraming.fullBody
          ? (actor.pose == ActorPose.standing
                ? _frameHeight(requestedFraming)
                : math.max(visualHeight * 1.1, 0.6))
          : _frameHeight(requestedFraming);
      final computed = (frameHeight / 2) / math.tan(_radians(fovDeg) / 2);
      distance = math.max(computed, minCameraDistanceM);
    }

    return _buildSolution(
      lookAt: lookAt,
      distanceM: distance,
      pitchDeg: pitchDeg,
      yawDeg: yawDeg,
      fovDeg: fovDeg,
      framing: effectiveFraming,
      angle: angle,
      panRightM: panRightM,
      panUpM: panUpM,
    );
  }

  CameraSolution _solveMulti({
    required List<Actor> actors,
    required bool includeStage,
    required CameraFraming effectiveFraming,
    required CameraAngle angle,
    required double pitchDeg,
    required double yawDeg,
    required double fovDeg,
    required double aspectRatio,
    required double? explicitDistanceM,
    double panRightM = 0,
    double panUpM = 0,
  }) {
    final bounds = includeStage
        ? _Bounds.stage(stageWidthM, stageDepthM)
        : _Bounds.actors(actors);
    final lookAt = Vector3(
      x: bounds.centerX,
      y: (bounds.minY + bounds.maxY) / 2,
      z: bounds.centerZ,
    );

    final frameHeight = includeStage
        ? math.max(stageDepthM, actorTotalHeightM) + 1
        : bounds.heightM + 0.4;
    final verticalFov = _radians(fovDeg);
    final horizontalFov =
        2 * math.atan(math.tan(verticalFov / 2) * aspectRatio);
    final requiredVertical = (frameHeight / 2) / math.tan(verticalFov / 2);
    final requiredHorizontal =
        (math.max(bounds.widthM, bounds.depthM) / 2 + multiTargetMarginM) /
        math.tan(horizontalFov / 2);
    final distance =
        explicitDistanceM ??
        math.max(
          math.max(requiredVertical, requiredHorizontal),
          minCameraDistanceM,
        );

    return _buildSolution(
      lookAt: lookAt,
      distanceM: distance,
      pitchDeg: pitchDeg,
      yawDeg: yawDeg,
      fovDeg: fovDeg,
      framing: effectiveFraming,
      angle: angle,
      panRightM: panRightM,
      panUpM: panUpM,
    );
  }

  CameraSolution _buildSolution({
    required Vector3 lookAt,
    required double distanceM,
    required double pitchDeg,
    required double yawDeg,
    required double fovDeg,
    required CameraFraming framing,
    required CameraAngle angle,
    double panRightM = 0,
    double panUpM = 0,
  }) {
    final pitch = _radians(pitchDeg);
    final yaw = _radians(yawDeg);
    final horizontal = distanceM * math.cos(pitch);
    var position = Vector3(
      x: lookAt.x + horizontal * math.sin(yaw),
      y: lookAt.y + distanceM * math.sin(pitch),
      z: lookAt.z + horizontal * math.cos(yaw),
    );

    if (position.y < minCameraHeightM) {
      position = Vector3(x: position.x, y: minCameraHeightM, z: position.z);
    }
    final backWallZ = -stageDepthM / 2 + backWallMarginM;
    if (position.z < backWallZ) {
      position = Vector3(x: position.x, y: position.y, z: backWallZ);
    }

    var target = lookAt;
    if (panRightM != 0 || panUpM != 0) {
      final fx = target.x - position.x;
      final fy = target.y - position.y;
      final fz = target.z - position.z;
      final length = math.sqrt(fx * fx + fy * fy + fz * fz);
      if (length > 1e-9) {
        final nx = fx / length;
        final ny = fy / length;
        final nz = fz / length;
        // forward × 世界上方，得到机位右方向；再叉乘得到上方向。
        final rightX = -nz;
        final rightZ = nx;
        final rightLength = math.sqrt(rightX * rightX + rightZ * rightZ);
        if (rightLength > 1e-9) {
          final rx = rightX / rightLength;
          final rz = rightZ / rightLength;
          final ux = -rz * ny;
          final uy = rz * nx - rx * nz;
          final uz = rx * ny;
          final offsetX = rx * panRightM + ux * panUpM;
          final offsetY = uy * panUpM;
          final offsetZ = rz * panRightM + uz * panUpM;
          position = Vector3(
            x: position.x + offsetX,
            y: position.y + offsetY,
            z: position.z + offsetZ,
          );
          target = Vector3(
            x: target.x + offsetX,
            y: target.y + offsetY,
            z: target.z + offsetZ,
          );
        }
      }
    }

    final dx = position.x - target.x;
    final dy = position.y - target.y;
    final dz = position.z - target.z;
    final actualDistance = math.sqrt(dx * dx + dy * dy + dz * dz);
    final actualPitch = actualDistance == 0
        ? 0.0
        : math.asin((dy / actualDistance).clamp(-1.0, 1.0)) * _degreesPerRadian;

    return CameraSolution(
      position: position,
      lookAt: target,
      pitchDeg: actualPitch,
      yawDeg: math.atan2(dx, dz) * _degreesPerRadian,
      distanceM: actualDistance,
      heightM: position.y,
      fovDeg: fovDeg,
      framing: framing,
      angle: angle,
    );
  }

  double _frameHeight(CameraFraming framing) {
    switch (framing) {
      case CameraFraming.closeUp:
        return closeUpFrameHeightM;
      case CameraFraming.medium:
        return mediumFrameHeightM;
      case CameraFraming.fullBody:
        return fullBodyFrameHeightM;
      case CameraFraming.group:
      case CameraFraming.wide:
      case CameraFraming.custom:
        throw CameraSolveException(
          CameraSolveError.invalidDistance,
          '取景类型 $framing 需要走多人取景或显式距离',
        );
    }
  }

  double _focusRatio(CameraFraming framing) {
    switch (framing) {
      case CameraFraming.closeUp:
        return closeUpFocusRatio;
      case CameraFraming.medium:
        return mediumFocusRatio;
      case CameraFraming.fullBody:
      case CameraFraming.custom:
        return fullBodyFocusRatio;
      case CameraFraming.group:
      case CameraFraming.wide:
        return fullBodyFocusRatio;
    }
  }

  double _defaultPitch(CameraAngle angle) {
    switch (angle) {
      case CameraAngle.eyeLevel:
        return 5;
      case CameraAngle.high:
        return 30;
      case CameraAngle.low:
        return -15;
      case CameraAngle.topDown:
        return 85;
    }
  }
}

double _visualHeight(Actor actor) {
  return buildPoseRig(
    actor,
    PosePresets.parametersFor(actor.pose, actor.heightTier),
  ).actualHeightM;
}

class _Bounds {  const _Bounds({
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.minZ,
    required this.maxZ,
  });

  factory _Bounds.actors(List<Actor> actors) {
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minZ = double.infinity;
    var maxZ = double.negativeInfinity;
    for (final actor in actors) {
      minX = math.min(minX, actor.position.x - actorShoulderRadiusM);
      maxX = math.max(maxX, actor.position.x + actorShoulderRadiusM);
      minZ = math.min(minZ, actor.position.z - actorShoulderRadiusM);
      maxZ = math.max(maxZ, actor.position.z + actorShoulderRadiusM);
    }
    return _Bounds(
      minX: minX,
      maxX: maxX,
      minY: actors.fold(
        double.infinity,
        (value, actor) => math.min(value, actor.platformHeightM),
      ),
      maxY: actors.fold(
        0.0,
        (value, actor) =>
            math.max(value, actor.platformHeightM + _visualHeight(actor)),
      ),
      minZ: minZ,
      maxZ: maxZ,
    );
  }

  factory _Bounds.stage(double widthM, double depthM) {
    return _Bounds(
      minX: -widthM / 2,
      maxX: widthM / 2,
      minY: 0,
      maxY: actorTotalHeightM,
      minZ: -depthM / 2,
      maxZ: depthM / 2,
    );
  }

  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
  final double minZ;
  final double maxZ;

  double get widthM => maxX - minX;
  double get depthM => maxZ - minZ;
  double get heightM => maxY - minY;
  double get centerX => (minX + maxX) / 2;
  double get centerZ => (minZ + maxZ) / 2;
}

const double _degreesPerRadian = 180 / math.pi;

double _radians(double degrees) => degrees * math.pi / 180;
