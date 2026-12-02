import 'actor_pose.dart';
import 'height_tier.dart';

/// 可编辑的角色关节。左右侧分开，工具中可分别调整。
enum PoseJoint {
  neck('脖子'),
  hip('胯'),
  leftShoulder('左肩'),
  rightShoulder('右肩'),
  leftElbow('左肘'),
  rightElbow('右肘'),
  leftWrist('左腕'),
  rightWrist('右腕'),
  leftThigh('左大腿根'),
  rightThigh('右大腿根'),
  leftKnee('左膝'),
  rightKnee('右膝'),
  leftAnkle('左踝'),
  rightAnkle('右踝');

  const PoseJoint(this.label);

  final String label;

  bool get isLeft => name.startsWith('left');

  PoseJoint? get mirror {
    if (name.startsWith('left')) {
      return values.firstWhere(
        (joint) => joint.name == name.replaceFirst('left', 'right'),
      );
    }
    if (name.startsWith('right')) {
      return values.firstWhere(
        (joint) => joint.name == name.replaceFirst('right', 'left'),
      );
    }
    return null;
  }
}

/// 单个关节的旋转（度）与位移（米）。
class JointPose {
  const JointPose({
    this.rx = 0,
    this.ry = 0,
    this.rz = 0,
    this.x = 0,
    this.y = 0,
    this.z = 0,
  });

  final double rx;
  final double ry;
  final double rz;
  final double x;
  final double y;
  final double z;

  static const zero = JointPose();

  bool get isZero =>
      rx == 0 && ry == 0 && rz == 0 && x == 0 && y == 0 && z == 0;

  JointPose copyWith({
    double? rx,
    double? ry,
    double? rz,
    double? x,
    double? y,
    double? z,
  }) {
    return JointPose(
      rx: rx ?? this.rx,
      ry: ry ?? this.ry,
      rz: rz ?? this.rz,
      x: x ?? this.x,
      y: y ?? this.y,
      z: z ?? this.z,
    );
  }

  /// 左右镜像到另一侧时的角度符号规则。
  ///
  /// X 为前后弯曲，两侧保持同号；Y/Z 的扭转与侧摆需要反号。
  JointPose mirroredFor(PoseJoint joint) {
    final flipY = switch (joint) {
      PoseJoint.leftShoulder ||
      PoseJoint.rightShoulder ||
      PoseJoint.leftElbow ||
      PoseJoint.rightElbow ||
      PoseJoint.leftWrist ||
      PoseJoint.rightWrist ||
      PoseJoint.leftThigh ||
      PoseJoint.rightThigh ||
      PoseJoint.leftKnee ||
      PoseJoint.rightKnee ||
      PoseJoint.leftAnkle ||
      PoseJoint.rightAnkle =>
        true,
      PoseJoint.neck || PoseJoint.hip => false,
    };
    final flipZ = switch (joint) {
      PoseJoint.leftShoulder ||
      PoseJoint.rightShoulder ||
      PoseJoint.leftWrist ||
      PoseJoint.rightWrist ||
      PoseJoint.leftThigh ||
      PoseJoint.rightThigh ||
      PoseJoint.leftAnkle ||
      PoseJoint.rightAnkle =>
        true,
      PoseJoint.neck ||
      PoseJoint.hip ||
      PoseJoint.leftElbow ||
      PoseJoint.rightElbow ||
      PoseJoint.leftKnee ||
      PoseJoint.rightKnee =>
        false,
    };
    return copyWith(
      ry: flipY ? -ry : ry,
      rz: flipZ ? -rz : rz,
    );
  }

  Map<String, dynamic> toJson() {
    return {'rx': rx, 'ry': ry, 'rz': rz, 'x': x, 'y': y, 'z': z};
  }

  factory JointPose.fromJson(Map<String, dynamic> json) {
    double read(String key) {
      final value = json[key];
      return value is num ? value.toDouble() : 0;
    }

    return JointPose(
      rx: read('rx'),
      ry: read('ry'),
      rz: read('rz'),
      x: read('x'),
      y: read('y'),
      z: read('z'),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is JointPose &&
        other.rx == rx &&
        other.ry == ry &&
        other.rz == rz &&
        other.x == x &&
        other.y == y &&
        other.z == z;
  }

  @override
  int get hashCode => Object.hash(rx, ry, rz, x, y, z);
}

/// 一个姿态在某一身高档下的全部关节参数。
class PoseParameters {
  PoseParameters(Map<PoseJoint, JointPose> joints)
      : _joints = Map.unmodifiable(joints);

  final Map<PoseJoint, JointPose> _joints;

  Map<PoseJoint, JointPose> get joints => _joints;

  JointPose joint(PoseJoint joint) => _joints[joint] ?? JointPose.zero;

  PoseParameters withJoint(PoseJoint joint, JointPose value) {
    return PoseParameters({..._joints, joint: value});
  }

  static final PoseParameters zero = PoseParameters({});

  Map<String, dynamic> toJson() {
    return {
      for (final joint in PoseJoint.values)
        if (!(_joints[joint] ?? JointPose.zero).isZero)
          joint.name: (_joints[joint] ?? JointPose.zero).toJson(),
    };
  }

  factory PoseParameters.fromJson(Map<String, dynamic> json) {
    final joints = <PoseJoint, JointPose>{};
    for (final joint in PoseJoint.values) {
      final raw = json[joint.name];
      if (raw is Map) {
        joints[joint] = JointPose.fromJson(
          Map<String, dynamic>.from(raw),
        );
      }
    }
    return PoseParameters(joints);
  }

  @override
  bool operator ==(Object other) {
    if (other is! PoseParameters || other._joints.length != _joints.length) {
      return false;
    }
    for (final entry in _joints.entries) {
      if (other._joints[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([
        for (final joint in PoseJoint.values)
          _joints[joint] ?? JointPose.zero,
      ]);
}

/// 姿态预设表：每个姿态在四档体型下各一份参数，并保留目录顺序。
class PosePresetTable {
  PosePresetTable(
    Map<ActorPose, Map<HeightTier, PoseParameters>> presets, {
    List<ActorPose>? order,
  })  : _order = List.unmodifiable(
          (order ?? ActorPose.values)
              .where((pose) => presets.containsKey(pose) || presets.isEmpty)
              .toList(growable: false),
        ),
        _presets = {
          for (final pose in (order ?? ActorPose.values))
            pose: Map<HeightTier, PoseParameters>.unmodifiable({
              for (final tier in HeightTier.values)
                tier: presets[pose]?[tier] ?? PoseParameters.zero,
            }),
        };

  final Map<ActorPose, Map<HeightTier, PoseParameters>> _presets;
  final List<ActorPose> _order;

  List<ActorPose> get poseOrder => _order;

  PoseParameters forPose(ActorPose pose, HeightTier tier) {
    return _presets[pose]?[tier] ?? PoseParameters.zero;
  }

  PosePresetTable withPose(
    ActorPose pose,
    HeightTier tier,
    PoseParameters parameters,
  ) {
    return PosePresetTable(
      {
        for (final item in _order)
          item: {
            for (final height in HeightTier.values)
              height: item == pose && height == tier
                  ? parameters
                  : forPose(item, height),
          },
      },
      order: _order,
    );
  }

  PosePresetTable withAllTiers(
    ActorPose pose,
    PoseParameters parameters,
  ) {
    return PosePresetTable(
      {
        for (final item in _order)
          item: {
            for (final height in HeightTier.values)
              height: item == pose ? parameters : forPose(item, height),
          },
      },
      order: _order,
    );
  }

  PosePresetTable addPose(ActorPose pose) {
    if (_order.contains(pose)) {
      return this;
    }
    return PosePresetTable(
      {
        for (final item in _order)
          item: {
            for (final height in HeightTier.values) height: forPose(item, height),
          },
        pose: {
          for (final tier in HeightTier.values) tier: PoseParameters.zero,
        },
      },
      order: [..._order, pose],
    );
  }

  PosePresetTable removePoses(Set<ActorPose> poses) {
    final next = _order.where((pose) => !poses.contains(pose)).toList();
    return PosePresetTable(
      {
        for (final item in next)
          item: {
            for (final height in HeightTier.values) height: forPose(item, height),
          },
      },
      order: next,
    );
  }

  PosePresetTable reorder(List<ActorPose> order) {
    return PosePresetTable(
      {
        for (final item in order)
          item: {
            for (final height in HeightTier.values) height: forPose(item, height),
          },
      },
      order: order,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'version': 2,
      'poseOrder': [for (final pose in _order) pose.wireValue],
      'poseLabels': {
        for (final pose in _order) pose.wireValue: pose.label,
      },
      'poses': {
        for (final pose in _order)
          pose.wireValue: {
            for (final tier in HeightTier.values)
              tier.wireValue: forPose(pose, tier).toJson(),
          },
      },
    };
  }

  factory PosePresetTable.fromJson(Map<String, dynamic> json) {
    final rawPoses = json['poses'];
    final labels = json['poseLabels'];
    final rawOrder = json['poseOrder'];
    ActorPose.resetCustom();
    final loaded = <ActorPose, Map<HeightTier, PoseParameters>>{};
    final order = <ActorPose>[];
    if (rawPoses is Map) {
      final ids = <String>[
        if (rawOrder is List) ...rawOrder.whereType<String>(),
        for (final key in rawPoses.keys)
          if (key is String && !(rawOrder is List && rawOrder.contains(key)))
            key,
      ];
      for (final id in ids) {
        final rawPose = rawPoses[id];
        if (rawPose is! Map) {
          continue;
        }
        final builtIn = ActorPose.find(id);
        final label = labels is Map && labels[id] is String
            ? labels[id] as String
            : id;
        final pose = builtIn ??
            ActorPose.registerCustom(
              id: id,
              label: label,
            );
        final tiers = <HeightTier, PoseParameters>{};
        for (final tier in HeightTier.values) {
          final rawTier = rawPose[tier.wireValue];
          if (rawTier is Map) {
            tiers[tier] = PoseParameters.fromJson(
              Map<String, dynamic>.from(rawTier),
            );
          }
        }
        loaded[pose] = tiers;
        order.add(pose);
      }
    }
    ActorPose.reorder(order);
    return PosePresetTable(loaded, order: order);
  }
}
