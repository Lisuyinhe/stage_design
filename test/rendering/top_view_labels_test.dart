import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/rendering/top_view.dart';

void main() {
  test('平台覆盖整格时过滤对应行列号', () {
    const stage = Rect.fromLTWH(0, 0, 300, 300);
    final labels = topViewVisibleCellLabels(
      stageRect: stage,
      lengthCells: 3,
      widthCells: 3,
      visible: true,
      coveredCells: const {4},
    );
    expect(labels.where((label) => label.isColumn), hasLength(2));
    expect(labels.where((label) => !label.isColumn), hasLength(2));
  });

  test('未被平台覆盖时保留全部行列号；隐藏开关优先', () {
    const stage = Rect.fromLTWH(0, 0, 300, 300);
    final all = topViewVisibleCellLabels(
      stageRect: stage,
      lengthCells: 3,
      widthCells: 3,
      visible: true,
      coveredCells: const {},
    );
    expect(all.where((label) => label.isColumn), hasLength(3));
    expect(all.where((label) => !label.isColumn), hasLength(3));

    final hidden = topViewVisibleCellLabels(
      stageRect: stage,
      lengthCells: 3,
      widthCells: 3,
      visible: false,
      coveredCells: const {4},
    );
    expect(hidden, isEmpty);
  });
}
