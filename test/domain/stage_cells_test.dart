import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/stage_geometry.dart';

void main() {
  group('预计人数换算舞台格数', () {
    test('6 人保持默认 3×3', () {
      final cells = stageCellsForPeople(6);

      expect(cells.length, 3);
      expect(cells.width, 3);
    });

    test('12 人为长 6 × 宽 4', () {
      final cells = stageCellsForPeople(12);

      expect(cells.length, 6);
      expect(cells.width, 4);
    });

    test('人数较少时不小于 3 格', () {
      expect(stageCellsForPeople(1), (length: 3, width: 3));
      expect(stageCellsForPeople(4), (length: 3, width: 3));
    });

    test('24 人达到长格数上限', () {
      final cells = stageCellsForPeople(24);

      expect(cells.length, 12);
      expect(cells.width, 5);
    });

    test('人数超出 1–24 时拒绝换算', () {
      expect(() => stageCellsForPeople(0), throwsArgumentError);
      expect(() => stageCellsForPeople(25), throwsArgumentError);
    });
  });
}
