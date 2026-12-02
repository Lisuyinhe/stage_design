import 'actor_pose.dart';
import 'height_tier.dart';
import 'json_contract.dart';
import 'position2d.dart';

/// 舞台上的演员。
class Actor {
  const Actor({
    required this.id,
    required this.label,
    required this.color,
    required this.position,
    required this.facingDeg,
    this.heightTier = HeightTier.defaultTier,
    this.pose = ActorPose.standing,
    this.platformHeightM = 0,
    this.platformSmooth = false,
    this.platformConnected = false,
    this.platformGroupId,
  });

  final String id;
  final String label;
  final String color;
  final Position2D position;
  final double facingDeg;
  final HeightTier heightTier;
  final ActorPose pose;

  /// 脚下平台顶面高度；0 表示无平台。
  final double platformHeightM;
  final bool platformSmooth;
  final bool platformConnected;

  /// 平台组 ID；同一组角色共享高度/形状/连接请求。
  final String? platformGroupId;

  bool get hasPlatform => platformHeightM > 0;

  double get poseHeightM => heightTier.totalHeightM * pose.heightFactor;
  double get footprintWidthM =>
      heightTier.shoulderWidthM * pose.footprintWidthFactor;
  double get footprintDepthM =>
      heightTier.shoulderWidthM * pose.footprintDepthFactor;

  /// 仅用于修改传入字段，其余字段保持原值。
  Actor copyWith({
    String? id,
    String? label,
    String? color,
    Position2D? position,
    double? facingDeg,
    HeightTier? heightTier,
    ActorPose? pose,
    double? platformHeightM,
    bool? platformSmooth,
    bool? platformConnected,
    String? platformGroupId,
    bool clearPlatformGroup = false,
  }) {
    return Actor(
      id: id ?? this.id,
      label: label ?? this.label,
      color: color ?? this.color,
      position: position ?? this.position,
      facingDeg: facingDeg ?? this.facingDeg,
      heightTier: heightTier ?? this.heightTier,
      pose: pose ?? this.pose,
      platformHeightM: platformHeightM ?? this.platformHeightM,
      platformSmooth: platformSmooth ?? this.platformSmooth,
      platformConnected: platformConnected ?? this.platformConnected,
      platformGroupId: clearPlatformGroup
          ? null
          : platformGroupId ?? this.platformGroupId,
    );
  }

  factory Actor.fromJson(Map<String, dynamic> json) {
    final color = readString(json, 'color');
    if (!RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(color)) {
      throw FormatException('字段 color 应为 #RRGGBB：$color');
    }
    return Actor(
      id: readString(json, 'id'),
      label: readString(json, 'label'),
      color: color,
      position: Position2D.fromJson(readObject(json, 'position')),
      facingDeg: readDouble(json, 'facingDeg'),
      heightTier: HeightTier.fromWire(json['heightTier']),
      pose: ActorPose.fromWire(json['pose']),
      platformHeightM: _readPlatformHeight(json['platformHeightM']),
      platformSmooth: json['platformSmooth'] is bool
          ? json['platformSmooth'] as bool
          : false,
      platformConnected: json['platformConnected'] is bool
          ? json['platformConnected'] as bool
          : false,
      platformGroupId: json['platformGroupId'] is String
          ? json['platformGroupId'] as String
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      'color': color,
      'position': position.toJson(),
      'facingDeg': facingDeg,
      'heightTier': heightTier.wireValue,
      'pose': pose.wireValue,
      'platformHeightM': platformHeightM,
      'platformSmooth': platformSmooth,
      'platformConnected': platformConnected,
      'platformGroupId': platformGroupId,
    };
  }

  static double _readPlatformHeight(Object? value) {
    if (value is! num || !value.isFinite) {
      return 0;
    }
    return (value.toDouble() * 10).round() / 10;
  }
}
