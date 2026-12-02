import 'package:material_ui/material_ui.dart';

import '../domain/height_tier.dart';

/// 身高档位说明与姿态工具共用的模型颜色。
Color tierPreviewColor(HeightTier tier) {
  return switch (tier) {
    HeightTier.girl155 => const Color(0xFFE4572E),
    HeightTier.boy165 => const Color(0xFFE8A0BF),
    HeightTier.woman175 => const Color(0xFFD4AF37),
    HeightTier.man180 => const Color(0xFF2E86AB),
  };
}

String tierColorHex(HeightTier tier) {
  final value = tierPreviewColor(tier).toARGB32() & 0xFFFFFF;
  return '#${value.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
