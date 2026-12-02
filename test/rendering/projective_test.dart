import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/rendering/projective.dart';

void main() {
  test('四边形投影矩阵把源矩形四角映射到目标四角', () {
    const source = Rect.fromLTWH(0, 0, 100, 50);
    const destination = [
      Offset(20, 30),
      Offset(300, 40),
      Offset(280, 200),
      Offset(40, 180),
    ];
    final matrix = projectiveTransform(source: source, destination: destination);
    expect(matrix, isNotNull);
    final matrix4 = Matrix4.fromFloat64List(matrix!);
    final corners = [
      source.topLeft,
      source.topRight,
      source.bottomRight,
      source.bottomLeft,
    ];
    for (var index = 0; index < corners.length; index++) {
      final projected = MatrixUtils.transformPoint(matrix4, corners[index]);
      expect(projected.dx, closeTo(destination[index].dx, 1e-6));
      expect(projected.dy, closeTo(destination[index].dy, 1e-6));
    }
  });

  test('退化四边形返回 null', () {
    final matrix = projectiveTransform(
      source: const Rect.fromLTWH(0, 0, 100, 100),
      destination: const [
        Offset(10, 10),
        Offset(10, 10),
        Offset(10, 10),
        Offset(10, 10),
      ],
    );
    expect(matrix, isNull);
  });

  test('返回的矩阵是 16 个元素的列主序数组', () {
    final matrix = projectiveTransform(
      source: const Rect.fromLTWH(0, 0, 1, 1),
      destination: const [
        Offset(0, 0),
        Offset(2, 0),
        Offset(2, 2),
        Offset(0, 2),
      ],
    );
    expect(matrix, isA<Float64List>());
    expect(matrix, hasLength(16));
  });
}
