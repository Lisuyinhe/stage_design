/// 角色身高档位：固定身高与头/肩/上下身比例。
///
/// 头高、头宽、肩宽为米；upperBodyRatio 为头顶到胯线占身高的比例。
enum HeightTier {
  girl155('GIRL_155', '小少女', 1.55, 0.345, 0.240, 0.375, 0.56),
  boy165('BOY_165', '少年', 1.65, 0.355, 0.245, 0.405, 0.555),
  woman175('WOMAN_175', '成女', 1.75, 0.360, 0.250, 0.420, 0.55),
  man180('MAN_180', '成男', 1.80, 0.355, 0.260, 0.475, 0.54);

  const HeightTier(
    this.wireValue,
    this.label,
    this.totalHeightM,
    this.headHeightM,
    this.headWidthM,
    this.shoulderWidthM,
    this.upperBodyRatio,
  );

  final String wireValue;
  final String label;
  final double totalHeightM;
  final double headHeightM;
  final double headWidthM;
  final double shoulderWidthM;

  /// 头顶到胯线的比例；下身比例为 `1 - upperBodyRatio`。
  final double upperBodyRatio;

  double get lowerBodyRatio => 1 - upperBodyRatio;
  double get upperBodyM => totalHeightM * upperBodyRatio;
  double get lowerBodyM => totalHeightM * lowerBodyRatio;
  double get totalHeightCm => totalHeightM * 100;

  static const HeightTier defaultTier = HeightTier.woman175;

  static HeightTier fromWire(Object? value) {
    for (final tier in values) {
      if (tier.wireValue == value) {
        return tier;
      }
    }
    return defaultTier;
  }

  static HeightTier? tryParse(String value) {
    for (final tier in values) {
      if (tier.wireValue == value || tier.label == value) {
        return tier;
      }
    }
    return null;
  }
}
