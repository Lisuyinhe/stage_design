import 'dart:math' as math;

import 'actor.dart';
import 'position2d.dart';
import 'stage_geometry.dart';

/// 单格最多人数。
const int maxActorsPerCell = 4;

/// 重叠判定距离：两个肩宽。
const double actorOverlapDistanceM = 2 * actorShoulderRadiusM;

/// 舞台格坐标，列从 1 开始、行从 1 开始。
class StageCellCoordinate {
  const StageCellCoordinate(this.column, this.row);

  final int column;
  final int row;

  @override
  bool operator ==(Object other) {
    return other is StageCellCoordinate &&
        other.column == column &&
        other.row == row;
  }

  @override
  int get hashCode => Object.hash(column, row);

  @override
  String toString() => '第 $column 列第 $row 行';
}

/// 舞台格网：格中心换算与格归属。
class StageCellGrid {
  const StageCellGrid({
    required this.stageWidthM,
    required this.stageDepthM,
    required this.lengthCells,
    required this.widthCells,
  });

  final double stageWidthM;
  final double stageDepthM;
  final int lengthCells;
  final int widthCells;

  double get cellWidthM => stageWidthM / lengthCells;
  double get cellDepthM => stageDepthM / widthCells;

  StageCellCoordinate cellAt(Position2D position) {
    final column = ((position.x + stageWidthM / 2) / cellWidthM).floor() + 1;
    final row = ((stageDepthM / 2 - position.z) / cellDepthM).floor() + 1;
    return StageCellCoordinate(
      column.clamp(1, lengthCells),
      row.clamp(1, widthCells),
    );
  }

  Position2D centerOf(StageCellCoordinate cell) {
    return Position2D(
      x: -stageWidthM / 2 + (cell.column - 0.5) * cellWidthM,
      z: stageDepthM / 2 - (cell.row - 0.5) * cellDepthM,
    );
  }

  StageRect rectOf(StageCellCoordinate cell) {
    final minX = -stageWidthM / 2 + (cell.column - 1) * cellWidthM;
    final maxX = minX + cellWidthM;
    final maxZ = stageDepthM / 2 - (cell.row - 1) * cellDepthM;
    final minZ = maxZ - cellDepthM;
    return StageRect(minX: minX, maxX: maxX, minZ: minZ, maxZ: maxZ);
  }

  StageRect innerRectOf(StageCellCoordinate cell) {
    final rect = rectOf(cell);
    return StageRect(
      minX: rect.minX + actorShoulderRadiusM,
      maxX: rect.maxX - actorShoulderRadiusM,
      minZ: rect.minZ + actorShoulderRadiusM,
      maxZ: rect.maxZ - actorShoulderRadiusM,
    );
  }

  List<StageCellCoordinate> neighbors(StageCellCoordinate cell) {
    return [
      if (cell.row > 1) StageCellCoordinate(cell.column, cell.row - 1),
      if (cell.row < widthCells) StageCellCoordinate(cell.column, cell.row + 1),
      if (cell.column > 1) StageCellCoordinate(cell.column - 1, cell.row),
      if (cell.column < lengthCells)
        StageCellCoordinate(cell.column + 1, cell.row),
    ];
  }

  List<Actor> actorsInCell(List<Actor> actors, StageCellCoordinate cell) {
    return [
      for (final actor in actors)
        if (cellAt(actor.position) == cell) actor,
    ];
  }
}

/// 同格分布结果。
class DistributionPlacement {
  const DistributionPlacement({
    required this.position,
    this.warning,
    this.overflowed = false,
  });

  final Position2D position;
  final String? warning;
  final bool overflowed;
}

/// 计算移动目标后的容量与同格分布；纯函数，便于单元测试。
DistributionPlacement placeWithDistribution({
  required StageCellGrid grid,
  required List<Actor> actors,
  required Position2D moverPosition,
  required Position2D target,
}) {
  final moverCell = grid.cellAt(moverPosition);
  final targetCell = grid.cellAt(target);
  final othersInTarget = grid.actorsInCell(actors, targetCell);
  final count = othersInTarget.length + 1;
  final moverAlreadyInCell = moverCell == targetCell;

  if (count > maxActorsPerCell && !moverAlreadyInCell) {
    final neighbors = grid.neighbors(targetCell);
    if (neighbors.isEmpty) {
      return DistributionPlacement(
        position: target,
        warning: '目标格已满，且没有可用的相邻格',
        overflowed: true,
      );
    }
    StageCellCoordinate? best;
    var bestCount = -1;
    for (final neighbor in neighbors) {
      final neighborCount = grid.actorsInCell(actors, neighbor).length;
      if (best == null || neighborCount < bestCount) {
        best = neighbor;
        bestCount = neighborCount;
      }
    }
    final selected = best!;
    final cellCenter = grid.centerOf(selected);
    final placement = _distributeWithinCell(
      grid: grid,
      actors: actors,
      cell: selected,
      target: cellCenter,
    );
    return DistributionPlacement(
      position: placement.position,
      warning:
          '目标格已满，已移动到第 ${selected.column} 列第 ${selected.row} 行',
      overflowed: true,
    );
  }

  return _distributeWithinCell(
    grid: grid,
    actors: actors,
    cell: targetCell,
    target: target,
  );
}

DistributionPlacement _distributeWithinCell({
  required StageCellGrid grid,
  required List<Actor> actors,
  required StageCellCoordinate cell,
  required Position2D target,
}) {
  final existing = grid.actorsInCell(actors, cell);
  if (existing.isEmpty) {
    return DistributionPlacement(position: target);
  }
  final overlaps = existing.any(
    (actor) => _distance(actor.position, target) < actorOverlapDistanceM,
  );
  if (!overlaps) {
    return DistributionPlacement(position: target);
  }

  final rect = grid.innerRectOf(cell);
  final candidates = distributionCandidates(
    cellCenter: grid.centerOf(cell),
    innerRect: rect,
    existing: existing,
  );
  DistributionPlacement? best;
  var bestDistance = double.infinity;
  for (final candidate in candidates) {
    if (!_isFree(candidate, existing)) {
      continue;
    }
    final distance = _distance(candidate, target);
    if (distance < bestDistance) {
      best = DistributionPlacement(position: candidate);
      bestDistance = distance;
    }
  }
  if (best == null) {
    return DistributionPlacement(
      position: target,
      warning: '格内已无空闲站位',
    );
  }
  return best;
}

/// 固定 9 个候选点，再追加每个已有角色的内接等边三角形候选点。
List<Position2D> distributionCandidates({
  required Position2D cellCenter,
  required StageRect innerRect,
  required List<Actor> existing,
}) {
  final candidates = <Position2D>[
    Position2D(x: innerRect.minX, z: innerRect.maxZ),
    Position2D(x: innerRect.maxX, z: innerRect.maxZ),
    Position2D(x: innerRect.minX, z: innerRect.minZ),
    Position2D(x: innerRect.maxX, z: innerRect.minZ),
    Position2D(x: innerRect.center.x, z: innerRect.maxZ),
    Position2D(x: innerRect.center.x, z: innerRect.minZ),
    Position2D(x: innerRect.minX, z: innerRect.center.z),
    Position2D(x: innerRect.maxX, z: innerRect.center.z),
    innerRect.center,
  ];
  for (final actor in existing) {
    if (_distance(actor.position, cellCenter) < 1e-9) {
      continue;
    }
    final u = _normalize(Position2D(
      x: cellCenter.x - actor.position.x,
      z: cellCenter.z - actor.position.z,
    ));
    final p = Position2D(x: -u.z, z: u.x);
    _TriangleCandidate? best;
    for (final sign in const [1.0, -1.0]) {
      final bDirection = u;
      final aDirection = Position2D(
        x: 0.5 * u.x + sign * math.sqrt(3) / 2 * p.x,
        z: 0.5 * u.z + sign * math.sqrt(3) / 2 * p.z,
      );
      final maxA = _maxInside(
        start: actor.position,
        bDirection: bDirection,
        aDirection: aDirection,
        rect: innerRect,
      );
      if (maxA == null) {
        continue;
      }
      final b = Position2D(
        x: actor.position.x + maxA * bDirection.x,
        z: actor.position.z + maxA * bDirection.z,
      );
      final a = Position2D(
        x: actor.position.x + maxA * aDirection.x,
        z: actor.position.z + maxA * aDirection.z,
      );
      final g = Position2D(
        x: (actor.position.x + b.x + a.x) / 3,
        z: (actor.position.z + b.z + a.z) / 3,
      );
      final candidate = _TriangleCandidate(
        b: b,
        a: a,
        center: g,
        distanceToCenter: _distance(g, cellCenter),
        sign: sign,
      );
      if (best == null ||
          candidate.distanceToCenter < best.distanceToCenter - 1e-9 ||
          ((candidate.distanceToCenter - best.distanceToCenter).abs() < 1e-9 &&
              candidate.sign > best.sign)) {
        best = candidate;
      }
    }
    if (best != null) {
      candidates
        ..add(best.b)
        ..add(best.a);
    }
  }
  return candidates;
}

/// 求使 B、A 同时落在矩形内的最大 a；无可行值时返回 null。
double? _maxInside({
  required Position2D start,
  required Position2D bDirection,
  required Position2D aDirection,
  required StageRect rect,
}) {
  var lower = 0.0;
  var upper = double.infinity;
  for (final direction in [bDirection, aDirection]) {
    for (final axis in const [0, 1]) {
      final origin = axis == 0 ? start.x : start.z;
      final step = axis == 0 ? direction.x : direction.z;
      final min = axis == 0 ? rect.minX : rect.minZ;
      final max = axis == 0 ? rect.maxX : rect.maxZ;
      if (step.abs() < 1e-12) {
        if (origin < min || origin > max) {
          return null;
        }
        continue;
      }
      final first = (min - origin) / step;
      final second = (max - origin) / step;
      lower = math.max(lower, math.min(first, second));
      upper = math.min(upper, math.max(first, second));
    }
  }
  if (upper < lower || upper < 0) {
    return null;
  }
  return upper;
}

class _TriangleCandidate {
  const _TriangleCandidate({
    required this.b,
    required this.a,
    required this.center,
    required this.distanceToCenter,
    required this.sign,
  });

  final Position2D b;
  final Position2D a;
  final Position2D center;
  final double distanceToCenter;
  final double sign;
}

bool _isFree(Position2D candidate, List<Actor> existing) {
  return existing.every(
    (actor) => _distance(candidate, actor.position) >= actorOverlapDistanceM,
  );
}

double _distance(Position2D a, Position2D b) {
  final dx = a.x - b.x;
  final dz = a.z - b.z;
  return math.sqrt(dx * dx + dz * dz);
}

Position2D _normalize(Position2D value) {
  final length = math.sqrt(value.x * value.x + value.z * value.z);
  return Position2D(x: value.x / length, z: value.z / length);
}
