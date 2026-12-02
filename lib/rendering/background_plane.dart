import 'dart:ui';

import '../domain/project.dart';
import '../domain/stage_geometry.dart';

/// 背景面限高：4 个长度格，当前为 16m。
const double backgroundLimitHeightM = 4 * stageCellWidthM;

/// 背景面在舞台后方的世界高度与实际取用的图片区域。
class BackgroundPlane {
  const BackgroundPlane({required this.heightM, required this.sourceRect});

  final double heightM;
  final Rect sourceRect;
}

/// 按适配方式计算背景面高度与图片取用区域；图片尺寸单位与 [imageSize] 一致。
BackgroundPlane fitBackgroundPlane({
  required Size imageSize,
  required double stageWidthM,
  required BackgroundFit fit,
}) {
  if (imageSize.width <= 0 || imageSize.height <= 0 || stageWidthM <= 0) {
    throw ArgumentError('背景面尺寸必须大于 0');
  }
  final imageAspect = imageSize.width / imageSize.height;
  if (fit == BackgroundFit.stretch) {
    return BackgroundPlane(
      heightM: backgroundLimitHeightM,
      sourceRect: Offset.zero & imageSize,
    );
  }
  final naturalHeight = stageWidthM / imageAspect;
  if (naturalHeight <= backgroundLimitHeightM) {
    return BackgroundPlane(
      heightM: naturalHeight,
      sourceRect: Offset.zero & imageSize,
    );
  }
  final visibleFraction = backgroundLimitHeightM / naturalHeight;
  return BackgroundPlane(
    heightM: backgroundLimitHeightM,
    sourceRect: Rect.fromLTWH(
      0,
      imageSize.height * (1 - visibleFraction),
      imageSize.width,
      imageSize.height * visibleFraction,
    ),
  );
}
