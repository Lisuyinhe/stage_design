import 'dart:typed_data';
import 'dart:ui';

/// 求把源矩形四角映射到目标四角的透视矩阵（列主序，供 Canvas.transform 使用）。
/// 退化四边形或无法求解时返回 null。
Float64List? projectiveTransform({
  required Rect source,
  required List<Offset> destination,
}) {
  if (destination.length != 4) {
    throw ArgumentError('目标四边形必须提供 4 个点');
  }
  final corners = [
    source.topLeft,
    source.topRight,
    source.bottomRight,
    source.bottomLeft,
  ];
  final matrix = List<List<double>>.generate(
    8,
    (_) => List<double>.filled(9, 0),
  );
  for (var index = 0; index < 4; index++) {
    final x = corners[index].dx;
    final y = corners[index].dy;
    final u = destination[index].dx;
    final v = destination[index].dy;
    matrix[index * 2] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u];
    matrix[index * 2 + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v];
  }

  for (var column = 0; column < 8; column++) {
    var pivot = column;
    for (var row = column + 1; row < 8; row++) {
      if (matrix[row][column].abs() > matrix[pivot][column].abs()) {
        pivot = row;
      }
    }
    if (matrix[pivot][column].abs() < 1e-12) {
      return null;
    }
    if (pivot != column) {
      final temp = matrix[pivot];
      matrix[pivot] = matrix[column];
      matrix[column] = temp;
    }
    final divisor = matrix[column][column];
    for (var item = column; item < 9; item++) {
      matrix[column][item] /= divisor;
    }
    for (var row = 0; row < 8; row++) {
      if (row == column) {
        continue;
      }
      final factor = matrix[row][column];
      if (factor == 0) {
        continue;
      }
      for (var item = column; item < 9; item++) {
        matrix[row][item] -= factor * matrix[column][item];
      }
    }
  }

  final h11 = matrix[0][8];
  final h12 = matrix[1][8];
  final h13 = matrix[2][8];
  final h21 = matrix[3][8];
  final h22 = matrix[4][8];
  final h23 = matrix[5][8];
  final h31 = matrix[6][8];
  final h32 = matrix[7][8];
  return Float64List.fromList([
    h11, h21, 0, h31,
    h12, h22, 0, h32,
    0, 0, 1, 0,
    h13, h23, 0, 1,
  ]);
}
