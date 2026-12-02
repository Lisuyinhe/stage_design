import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/actor_distribution.dart';
import 'package:stage_design/domain/position2d.dart';

StageCellGrid _grid() => const StageCellGrid(
  stageWidthM: 12,
  stageDepthM: 9,
  lengthCells: 3,
  widthCells: 3,
);

Actor _actor(String id, double x, double z) => Actor(
  id: id,
  label: id,
  color: '#E4572E',
  position: Position2D(x: x, z: z),
  facingDeg: 0,
);

void main() {
  test('格归属与格中心换算符合 B-88', () {
    final grid = _grid();
    expect(grid.cellAt(const Position2D(x: 0, z: 0)), const StageCellCoordinate(2, 2));
    expect(grid.cellAt(const Position2D(x: -4, z: 3)), const StageCellCoordinate(1, 1));
    expect(grid.cellAt(const Position2D(x: 4, z: -3)), const StageCellCoordinate(3, 3));
    final first = grid.centerOf(const StageCellCoordinate(1, 1));
    expect(first.x, closeTo(-4, 1e-9));
    expect(first.z, closeTo(3, 1e-9));
    final last = grid.centerOf(const StageCellCoordinate(3, 3));
    expect(last.x, closeTo(4, 1e-9));
    expect(last.z, closeTo(-3, 1e-9));
  });

  test('格线上的点归入列号/行号较大的一侧', () {
    final grid = _grid();
    // x = -2 是第 1/2 列分界，z = 1.5 是第 1/2 行分界。
    expect(grid.cellAt(const Position2D(x: -2, z: 1.5)), const StageCellCoordinate(2, 2));
  });

  test('同格重叠时移动到最近的空闲固定候选点，已有角色不动', () {
    final grid = _grid();
    final existing = [_actor('A', 0, 0)];
    final placement = placeWithDistribution(
      grid: grid,
      actors: existing,
      moverPosition: const Position2D(x: -4, z: 3),
      target: const Position2D(x: 0, z: 0),
    );
    expect(placement.overflowed, isFalse);
    // 中心被占，前后边中点距离 1.2，按顺序取中前。
    expect(placement.position.x, closeTo(0, 1e-9));
    expect(placement.position.z, closeTo(1.2, 1e-9));
    expect(placement.warning, isNull);
  });

  test('目标点与已有角色不重叠时保持精确目标位置', () {
    final grid = _grid();
    final existing = [_actor('A', -1.6, -1.1)];
    final placement = placeWithDistribution(
      grid: grid,
      actors: existing,
      moverPosition: const Position2D(x: -4, z: 3),
      target: const Position2D(x: 1.2, z: 1.0),
    );
    expect(placement.position.x, 1.2);
    expect(placement.position.z, 1.0);
  });

  test('目标格已有 4 人时即使目标点不重叠也溢出到人数最少的邻格', () {
    final grid = _grid();
    final existing = [
      _actor('A', -1.7, 1.2),
      _actor('B', 1.7, 1.2),
      _actor('C', -1.7, -1.2),
      _actor('D', 1.7, -1.2),
    ];
    final placement = placeWithDistribution(
      grid: grid,
      actors: existing,
      moverPosition: const Position2D(x: -4, z: 3),
      target: const Position2D(x: 0, z: 0),
    );
    expect(placement.overflowed, isTrue);
    // 四邻格都为空，按前、后、左、右优先取前邻格（第 2 列第 1 行）。
    expect(placement.position.x, closeTo(0, 1e-9));
    expect(placement.position.z, closeTo(3, 1e-9));
    expect(placement.warning, contains('第 2 列第 1 行'));
  });

  test('相邻格人数相同时按前、后、左、右优先', () {
    final grid = _grid();
    final existing = [
      _actor('A', -1.7, 1.2),
      _actor('B', 1.7, 1.2),
      _actor('C', -1.7, -1.2),
      _actor('D', 1.7, -1.2),
      // 后邻格已有 1 人，前邻格为空，仍应选前。
      _actor('E', 0, -3),
    ];
    final placement = placeWithDistribution(
      grid: grid,
      actors: existing,
      moverPosition: const Position2D(x: -4, z: 3),
      target: const Position2D(x: 0, z: 0),
    );
    expect(placement.position.x, closeTo(0, 1e-9));
    expect(placement.position.z, closeTo(3, 1e-9));
  });

  test('三角形候选点作为第 10、11 个候选追加', () {
    final grid = _grid();
    final cell = const StageCellCoordinate(2, 2);
    final existing = [_actor('A', 0, 1.2)];
    final candidates = distributionCandidates(
      cellCenter: grid.centerOf(cell),
      innerRect: grid.innerRectOf(cell),
      existing: existing,
    );
    expect(candidates.length, 11);
    // 选中的三角形：B=(0,-0.763)，A=(1.7,0.218)。
    expect(candidates[9].x, closeTo(0, 1e-6));
    expect(candidates[9].z, closeTo(-0.7631, 1e-3));
    expect(candidates[10].x, closeTo(1.7, 1e-6));
    expect(candidates[10].z, closeTo(0.2185, 1e-3));
  });
}
