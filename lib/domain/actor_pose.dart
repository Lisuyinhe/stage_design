import 'dart:math' as math;

/// 姿态定义。内置三姿态 + 开发者工具创建的自定义姿态。
class ActorPose {
  const ActorPose._(
    this.wireValue,
    this.label,
    this.heightFactor,
    this.footprintWidthFactor,
    this.footprintDepthFactor, {
    this.builtIn = false,
  });

  final String wireValue;
  final String label;

  /// 姿态总高度相对档案身高的比例。
  final double heightFactor;

  /// 姿态足迹宽 / 肩宽。
  final double footprintWidthFactor;

  /// 姿态足迹深 / 肩宽。
  final double footprintDepthFactor;
  final bool builtIn;

  static const standing = ActorPose._(
    'STANDING',
    '站立',
    1.0,
    1.0,
    0.6,
    builtIn: true,
  );
  static const sittingCrossLegged = ActorPose._(
    'SITTING_CROSS_LEGGED',
    '盘腿坐',
    0.46,
    1.2,
    1.0,
    builtIn: true,
  );
  static const kneelingOneKnee = ActorPose._(
    'KNEELING_ONE_KNEE',
    '单膝跪地',
    0.66,
    0.9,
    1.3,
    builtIn: true,
  );

  static const List<ActorPose> _builtIn = [
    standing,
    sittingCrossLegged,
    kneelingOneKnee,
  ];
  static final List<ActorPose> _custom = [];
  static final List<ActorPose> _catalog = [..._builtIn];

  /// 当前目录顺序：内置三姿态在前，自定义姿态可重新排序。
  static List<ActorPose> get values => List.unmodifiable(_catalog);

  static void resetCustom() {
    _custom.clear();
    _catalog
      ..clear()
      ..addAll(_builtIn);
  }

  static ActorPose registerCustom({
    required String id,
    required String label,
    double heightFactor = 1.0,
    double footprintWidthFactor = 1.0,
    double footprintDepthFactor = 0.6,
  }) {
    final existing = find(id);
    if (existing != null) {
      return existing;
    }
    final pose = ActorPose._(
      id,
      label,
      heightFactor,
      footprintWidthFactor,
      footprintDepthFactor,
    );
    _custom.add(pose);
    _catalog.add(pose);
    return pose;
  }

  static ActorPose? find(Object? value) {
    for (final pose in values) {
      if (pose.wireValue == value) {
        return pose;
      }
    }
    return null;
  }

  static ActorPose fromWire(Object? value) {
    return find(value) ?? standing;
  }

  static ActorPose? tryParse(String value) {
    for (final pose in values) {
      if (pose.wireValue == value || pose.label == value) {
        return pose;
      }
    }
    return null;
  }

  /// 重新排列目录；内置姿态和自定义姿态都按传入顺序显示。
  static void reorder(List<ActorPose> order) {
    setCatalog(order);
  }

  /// 用给定目录替换当前目录，供删除姿态后清理已移除的自定义姿态。
  static void setCatalog(List<ActorPose> order) {
    _catalog
      ..clear()
      ..addAll(order);
    _custom
      ..clear()
      ..addAll(_catalog.where((pose) => !pose.builtIn));
  }

  /// 创建自定义姿态的默认参数高度因子，按内置站姿初始化。
  double get normalizedHeight => math.max(0.05, heightFactor);
}
