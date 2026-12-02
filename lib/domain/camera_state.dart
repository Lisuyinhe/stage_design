import 'json_contract.dart';

enum CameraTargetType {
  actor('ACTOR'),
  stage('STAGE');

  const CameraTargetType(this.wireValue);

  final String wireValue;

  static CameraTargetType fromWire(String value) {
    for (final type in values) {
      if (type.wireValue == value) {
        return type;
      }
    }
    throw FormatException('未知的取景目标类型：$value');
  }
}

enum CameraFraming {
  closeUp('CLOSE_UP'),
  medium('MEDIUM'),
  fullBody('FULL_BODY'),
  group('GROUP'),
  wide('WIDE'),
  custom('CUSTOM');

  const CameraFraming(this.wireValue);

  final String wireValue;

  static CameraFraming fromWire(String value) {
    for (final framing in values) {
      if (framing.wireValue == value) {
        return framing;
      }
    }
    throw FormatException('未知的取景范围：$value');
  }
}

enum CameraAngle {
  eyeLevel('EYE_LEVEL'),
  high('HIGH'),
  low('LOW'),
  topDown('TOP_DOWN');

  const CameraAngle(this.wireValue);

  final String wireValue;

  static CameraAngle fromWire(String value) {
    for (final angle in values) {
      if (angle.wireValue == value) {
        return angle;
      }
    }
    throw FormatException('未知的机位角度：$value');
  }
}

/// 相机的取景目标。舞台中心使用 STAGE，演员使用 ACTOR。
class CameraTarget {
  const CameraTarget({required this.type, this.actorIds = const []});

  final CameraTargetType type;
  final List<String> actorIds;

  factory CameraTarget.fromJson(Map<String, dynamic> json) {
    return CameraTarget(
      type: CameraTargetType.fromWire(readString(json, 'type')),
      actorIds: json.containsKey('actorIds')
          ? readStringList(json, 'actorIds')
          : const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {'type': type.wireValue, 'actorIds': actorIds};
  }
}

/// 单个分镜使用的机位状态。
class CameraState {
  const CameraState({
    required this.target,
    required this.framing,
    required this.angle,
    required this.pitchDeg,
    required this.yawDeg,
    required this.distanceM,
    required this.fovDeg,
    required this.heightM,
    required this.follow,
    this.panRightM = 0,
    this.panUpM = 0,
  });

  final CameraTarget target;
  final CameraFraming framing;
  final CameraAngle angle;
  final double pitchDeg;
  final double yawDeg;
  final double distanceM;
  final double fovDeg;
  final double heightM;
  final bool follow;

  /// 鼠标中键平移：沿机位右方向 / 上方向的偏移量（米）。
  final double panRightM;
  final double panUpM;

  factory CameraState.fromJson(Map<String, dynamic> json) {
    return CameraState(
      target: CameraTarget.fromJson(readObject(json, 'target')),
      framing: CameraFraming.fromWire(readString(json, 'framing')),
      angle: CameraAngle.fromWire(readString(json, 'angle')),
      pitchDeg: readDouble(json, 'pitchDeg'),
      yawDeg: readDouble(json, 'yawDeg'),
      distanceM: readDouble(json, 'distanceM'),
      fovDeg: readDouble(json, 'fovDeg'),
      heightM: readDouble(json, 'heightM'),
      follow: readBool(json, 'follow'),
      panRightM: _readOptionalDouble(json, 'panRightM'),
      panUpM: _readOptionalDouble(json, 'panUpM'),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'target': target.toJson(),
      'framing': framing.wireValue,
      'angle': angle.wireValue,
      'pitchDeg': pitchDeg,
      'yawDeg': yawDeg,
      'distanceM': distanceM,
      'fovDeg': fovDeg,
      'heightM': heightM,
      'follow': follow,
      'panRightM': panRightM,
      'panUpM': panUpM,
    };
  }

  static double _readOptionalDouble(Map<String, dynamic> json, String key) {
    final value = json[key];
    return value is num && value.isFinite ? value.toDouble() : 0;
  }
}
