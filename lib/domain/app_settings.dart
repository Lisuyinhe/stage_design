/// 应用级设置：方向定义与舞台显示默认值。
class AppSettings {
  const AppSettings({
    this.reverseLeftRight = false,
    this.reverseFrontBack = false,
    this.showAxisAndCellLabels = true,
    this.favoriteColors = const [],
  });

  static const AppSettings defaults = AppSettings();

  /// 左右反转：用户说「左」时映射到物理右方。
  final bool reverseLeftRight;

  /// 前后反转：用户说「前」时映射到物理后方。
  final bool reverseFrontBack;

  /// 进入会话时默认显示坐标轴与行列号。
  final bool showAxisAndCellLabels;

  /// 全局保存的常用颜色（#RRGGBB），去重。
  final List<String> favoriteColors;

  DirectionPreference get direction => DirectionPreference(
    leftRightReversed: reverseLeftRight,
    frontBackReversed: reverseFrontBack,
  );

  AppSettings copyWith({
    bool? reverseLeftRight,
    bool? reverseFrontBack,
    bool? showAxisAndCellLabels,
    List<String>? favoriteColors,
  }) {
    return AppSettings(
      reverseLeftRight: reverseLeftRight ?? this.reverseLeftRight,
      reverseFrontBack: reverseFrontBack ?? this.reverseFrontBack,
      showAxisAndCellLabels:
          showAxisAndCellLabels ?? this.showAxisAndCellLabels,
      favoriteColors: favoriteColors ?? this.favoriteColors,
    );
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      reverseLeftRight: _readBool(json['reverseLeftRight']) ?? false,
      reverseFrontBack: _readBool(json['reverseFrontBack']) ?? false,
      showAxisAndCellLabels: _readBool(json['showAxisAndCellLabels']) ?? true,
      favoriteColors: _readColors(json['favoriteColors']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': 1,
      'reverseLeftRight': reverseLeftRight,
      'reverseFrontBack': reverseFrontBack,
      'showAxisAndCellLabels': showAxisAndCellLabels,
      'favoriteColors': favoriteColors,
    };
  }

  static bool? _readBool(Object? value) => value is bool ? value : null;

  static List<String> _readColors(Object? value) {
    if (value is! List) {
      return const [];
    }
    final colors = <String>[];
    for (final item in value) {
      if (item is String &&
          RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(item) &&
          !colors.contains(item.toUpperCase())) {
        colors.add(item.toUpperCase());
      }
    }
    return colors;
  }

  @override
  bool operator ==(Object other) {
    return other is AppSettings &&
        other.reverseLeftRight == reverseLeftRight &&
        other.reverseFrontBack == reverseFrontBack &&
        other.showAxisAndCellLabels == showAxisAndCellLabels &&
        _listEquals(other.favoriteColors, favoriteColors);
  }

  @override
  int get hashCode => Object.hash(
    reverseLeftRight,
    reverseFrontBack,
    showAxisAndCellLabels,
    Object.hashAll(favoriteColors),
  );

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

/// 工具层与 Agent 使用的方向偏好，不包含显示设置。
class DirectionPreference {
  const DirectionPreference({
    this.leftRightReversed = false,
    this.frontBackReversed = false,
  });

  static const DirectionPreference defaults = DirectionPreference();

  final bool leftRightReversed;
  final bool frontBackReversed;

  @override
  bool operator ==(Object other) {
    return other is DirectionPreference &&
        other.leftRightReversed == leftRightReversed &&
        other.frontBackReversed == frontBackReversed;
  }

  @override
  int get hashCode => Object.hash(leftRightReversed, frontBackReversed);
}
