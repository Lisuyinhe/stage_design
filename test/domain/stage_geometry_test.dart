import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/stage_geometry.dart';

void main() {
  const geometry = StageGeometry();

  group('九宫格', () {
    test('默认舞台按宽深三等分', () {
      expect(geometry.stageRect.minX, -6);
      expect(geometry.stageRect.maxX, 6);
      expect(geometry.stageRect.minZ, -4.5);
      expect(geometry.stageRect.maxZ, 4.5);

      final cs = geometry.rectFor(StageArea.center);
      expect(cs.minX, -2);
      expect(cs.maxX, 2);
      expect(cs.minZ, -1.5);
      expect(cs.maxZ, 1.5);

      final usr = geometry.rectFor(StageArea.upstageRight);
      expect(usr.minX, 2);
      expect(usr.maxX, 6);
      expect(usr.minZ, -4.5);
      expect(usr.maxZ, -1.5);

      final dsl = geometry.rectFor(StageArea.downstageLeft);
      expect(dsl.minX, -6);
      expect(dsl.maxX, -2);
      expect(dsl.minZ, 1.5);
      expect(dsl.maxZ, 4.5);
    });

    test('区域标签使用标准缩写', () {
      expect(StageArea.fromWire('CS'), StageArea.center);
      expect(StageArea.fromWire('USL'), StageArea.upstageLeft);
      expect(() => StageArea.fromWire('CENTER'), throwsFormatException);
    });
  });

  group('按格数划分舞台', () {
    test('6×4 格换算为 24m×12m', () {
      final grid = StageGeometry.fromCells(lengthCells: 6, widthCells: 4);

      expect(grid.widthM, 24);
      expect(grid.depthM, 12);
      expect(grid.stageRect.minX, -12);
      expect(grid.stageRect.maxZ, 6);
    });

    test('参考线按格数等分且不含边界', () {
      expect(stageGridFractions(3), [1 / 3, 2 / 3]);
      expect(stageGridFractions(6), [1 / 6, 2 / 6, 3 / 6, 4 / 6, 5 / 6]);
      expect(stageGridFractions(1), isEmpty);
    });

    test('格数超出 3–12 时拒绝构造', () {
      expect(
        () => StageGeometry.fromCells(lengthCells: 2, widthCells: 3),
        throwsArgumentError,
      );
      expect(
        () => StageGeometry.fromCells(lengthCells: 3, widthCells: 13),
        throwsArgumentError,
      );
    });

    test('自定义格数不改变九宫格走位划分', () {
      final grid = StageGeometry.fromCells(lengthCells: 6, widthCells: 4);
      final center = grid.rectFor(StageArea.center);

      expect(center.widthM, 8);
      expect(center.depthM, 4);
    });
  });

  group('队形生成', () {
    test('3 人横排在 CS 等距且居中', () {
      final positions = geometry.formationPositions(
        formation: Formation.horizontalLine,
        count: 3,
        anchor: StageArea.center,
      );

      expect(positions.length, 3);
      expect(positions.map((position) => position.x), [-1.2, 0.0, 1.2]);
      expect(positions.map((position) => position.z), [0.0, 0.0, 0.0]);
      for (var i = 1; i < positions.length; i++) {
        expect(positions[i].x - positions[i - 1].x, closeTo(1.2, 1e-9));
      }
    });

    test('3 人竖排在 CS 沿 Z 轴等距', () {
      final positions = geometry.formationPositions(
        formation: Formation.verticalLine,
        count: 3,
        anchor: StageArea.center,
      );

      expect(positions.map((position) => position.x), [0.0, 0.0, 0.0]);
      expect(positions.map((position) => position.z), [-1.2, 0.0, 1.2]);
    });

    test('斜线队形保持等距且位于锚点区域内', () {
      final positions = geometry.formationPositions(
        formation: Formation.diagonalLine,
        count: 3,
        anchor: StageArea.center,
        spacingM: 1.2,
      );

      final rect = geometry.rectFor(StageArea.center);
      for (final position in positions) {
        expect(rect.contains(position), isTrue);
      }
      final distance = math.sqrt(
        math.pow(positions[2].x - positions[1].x, 2) +
            math.pow(positions[2].z - positions[1].z, 2),
      );
      expect(distance, closeTo(1.2, 1e-9));
    });

    test('人数超出锚点区域时拒绝生成', () {
      expect(
        () => geometry.formationPositions(
          formation: Formation.horizontalLine,
          count: 6,
          anchor: StageArea.center,
        ),
        throwsA(isA<StageGeometryException>()),
      );
    });

    test('非法人数与间距被拒绝', () {
      expect(
        () => geometry.formationPositions(
          formation: Formation.horizontalLine,
          count: 0,
          anchor: StageArea.center,
        ),
        throwsA(isA<StageGeometryException>()),
      );
      expect(
        () => geometry.formationPositions(
          formation: Formation.horizontalLine,
          count: 3,
          anchor: StageArea.center,
          spacingM: 0,
        ),
        throwsA(isA<StageGeometryException>()),
      );
    });
  });

  group('边界校验', () {
    test('演员中心与肩宽都必须在舞台内', () {
      expect(geometry.isInsideStage(const Position2D(x: 0, z: 0)), isTrue);
      expect(geometry.isInsideStage(const Position2D(x: 5.7, z: 0)), isTrue);
      expect(geometry.isInsideStage(const Position2D(x: 5.8, z: 0)), isFalse);
      expect(geometry.isInsideStage(const Position2D(x: 0, z: 6)), isFalse);
    });

    test('演员尺寸使用规格默认值', () {
      expect(actorTotalHeightM, 1.75);
      expect(actorHeadHeightM, 0.35);
      expect(actorShoulderRadiusM, 0.30);
      expect(defaultSpacingM, 1.2);
    });
  });
}
