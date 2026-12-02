import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/domain/project.dart';
import 'package:stage_design/rendering/background_plane.dart';

void main() {
  test('拉伸铺满：高度取限高 16m，使用整张图片', () {
    final plane = fitBackgroundPlane(
      imageSize: const Size(1600, 900),
      stageWidthM: 12,
      fit: BackgroundFit.stretch,
    );
    expect(plane.heightM, 16);
    expect(plane.sourceRect, const Rect.fromLTWH(0, 0, 1600, 900));
  });

  test('保持比例：宽图按宽度贴合舞台长，高度不足限高', () {
    final plane = fitBackgroundPlane(
      imageSize: const Size(1600, 400),
      stageWidthM: 12,
      fit: BackgroundFit.keepRatio,
    );
    expect(plane.heightM, closeTo(3, 1e-9));
    expect(plane.sourceRect, const Rect.fromLTWH(0, 0, 1600, 400));
  });

  test('保持比例：高图超过限高时裁掉顶部、保留底边', () {
    final plane = fitBackgroundPlane(
      imageSize: const Size(400, 1600),
      stageWidthM: 12,
      fit: BackgroundFit.keepRatio,
    );
    expect(plane.heightM, 16);
    // 原图高度 48m，限高 16m，保留底部 1/3。
    expect(plane.sourceRect.top, closeTo(1600 * 2 / 3, 1e-9));
    expect(plane.sourceRect.height, closeTo(1600 / 3, 1e-9));
  });

  test('舞台长变化后保持比例重新适配', () {
    final plane = fitBackgroundPlane(
      imageSize: const Size(1600, 900),
      stageWidthM: 32,
      fit: BackgroundFit.keepRatio,
    );
    // 32 / (16/9) = 18m，超过 16m，裁顶。
    expect(plane.heightM, 16);
    expect(plane.sourceRect.height, lessThan(900));
    expect(plane.sourceRect.top, greaterThan(0));
  });
}
