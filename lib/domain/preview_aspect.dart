/// 预览画幅比例。
///
/// free 表示不限制比例，画布随窗口大小变化。
/// 常见比例直接给出宽高比，供画布约束与取景求解共用。
enum PreviewAspect {
  free('FREE', '自由', null),
  ratio16x9('RATIO_16_9', '16:9', 16 / 9),
  ratio4x3('RATIO_4_3', '4:3', 4 / 3),
  ratio1x1('RATIO_1_1', '1:1', 1),
  ratio9x16('RATIO_9_16', '9:16', 9 / 16),
  ratio2_35x1('RATIO_2_35_1', '2.35:1', 2.35);

  const PreviewAspect(this.wireValue, this.label, this.ratio);

  /// 写入 JSON 的取值。
  final String wireValue;

  /// 界面显示文本。
  final String label;

  /// 宽高比；自由模式为 null。
  final double? ratio;

  static PreviewAspect fromWire(String value) {
    for (final aspect in values) {
      if (aspect.wireValue == value) {
        return aspect;
      }
    }
    throw FormatException('未知画幅：$value');
  }
}
