import 'dart:math' as math;
import 'dart:ui';

import 'actor.dart';
import 'position2d.dart';

/// 平台顶面形状。
enum PlatformShape { rectangle, circle }

/// 一块平台的可渲染几何；高度为顶面世界 y。
class PlatformPart {
  const PlatformPart.rect({
    required this.center,
    required this.width,
    required this.depth,
    required this.heightM,
    required this.actorIds,
    this.showLabel = true,
  })  : shape = PlatformShape.rectangle,
        radius = 0;

  const PlatformPart.circle({
    required this.center,
    required this.radius,
    required this.heightM,
    required this.actorIds,
    this.showLabel = true,
  })  : shape = PlatformShape.circle,
        width = 0,
        depth = 0;

  final PlatformShape shape;
  final Position2D center;
  final double width;
  final double depth;
  final double radius;
  final double heightM;
  final List<String> actorIds;
  final bool showLabel;

  Rect get bounds {
    if (shape == PlatformShape.circle) {
      return Rect.fromCircle(
        center: Offset(center.x, center.z),
        radius: radius,
      );
    }
    return Rect.fromCenter(
      center: Offset(center.x, center.z),
      width: width,
      height: depth,
    );
  }

  /// 与格子的 xz 矩形是否有正面积交集。
  bool coversCell(Rect cell) {
    if (shape == PlatformShape.circle) {
      final dx = _distanceToRange(center.x, cell.left, cell.right);
      final dz = _distanceToRange(center.z, cell.top, cell.bottom);
      return dx * dx + dz * dz < radius * radius;
    }
    return bounds.overlaps(cell);
  }
}

/// 一次平台布局；parts 为需要绘制的顶面，warnings 为连接失败等提示。
class PlatformLayout {
  const PlatformLayout({required this.parts, this.warnings = const []});

  final List<PlatformPart> parts;
  final List<String> warnings;
}

/// 计算平台几何：单人/多人近距整合、同高度连接与直线/圆弧路径。
PlatformLayout layoutPlatforms(List<Actor> actors) {
  final parts = <PlatformPart>[];
  final warnings = <String>[];
  final grouped = <String, List<Actor>>{};
  for (final actor in actors) {
    if (!actor.hasPlatform) {
      continue;
    }
    final key = actor.platformGroupId ?? actor.id;
    grouped.putIfAbsent(key, () => []).add(actor);
  }
  for (final group in grouped.values) {
    if (group.length == 1) {
      parts.add(_singlePart(group.single));
      continue;
    }
    final heights = group.map((actor) => actor.platformHeightM).toSet();
    if (heights.length > 1) {
      parts.addAll(group.map(_singlePart));
      continue;
    }
    if (!group.any((actor) => actor.platformConnected)) {
      parts.addAll(group.map(_singlePart));
      continue;
    }

    final components = _closeComponents(group);
    final integrated = <PlatformPart>[];
    var allIntegrated = true;
    for (final component in components) {
      final part = _integratedPart(component, actors);
      if (part == null) {
        allIntegrated = false;
        break;
      }
      integrated.add(part);
    }

    if (allIntegrated && integrated.length == 1) {
      parts.add(integrated.single);
      continue;
    }

    if (allIntegrated) {
      final paths = _connectParts(
        integrated,
        actors,
        group.map((actor) => actor.id).toSet(),
      );
      if (paths != null) {
        parts
          ..addAll(integrated)
          ..addAll(paths);
      } else {
        warnings.add('无法连接');
        parts.addAll(group.map(_singlePart));
      }
      continue;
    }

    // 近距整合失败：退化为独立平台，再尝试连接。
    final individual = group.map(_singlePart).toList(growable: false);
    final paths = _connectParts(
      individual,
      actors,
      group.map((actor) => actor.id).toSet(),
    );
    if (paths != null) {
      parts
        ..addAll(individual)
        ..addAll(paths);
    } else {
      warnings.add('无法连接');
      parts.addAll(individual);
    }
  }
  return PlatformLayout(parts: parts, warnings: warnings);
}

PlatformPart _singlePart(Actor actor) {
  final width = actor.footprintWidthM + 0.3;
  final depth = actor.footprintDepthM + 0.3;
  if (actor.platformSmooth) {
    return PlatformPart.circle(
      center: actor.position,
      radius: math.max(width, depth) / 2,
      heightM: actor.platformHeightM,
      actorIds: [actor.id],
    );
  }
  return PlatformPart.rect(
    center: actor.position,
    width: width,
    depth: depth,
    heightM: actor.platformHeightM,
    actorIds: [actor.id],
  );
}

List<List<Actor>> _closeComponents(List<Actor> group) {
  final parent = List<int>.generate(group.length, (index) => index);
  int find(int index) {
    var current = index;
    while (parent[current] != current) {
      parent[current] = parent[parent[current]];
      current = parent[current];
    }
    return current;
  }

  void union(int a, int b) {
    final rootA = find(a);
    final rootB = find(b);
    if (rootA != rootB) {
      parent[rootB] = rootA;
    }
  }

  final bounds = group.map((actor) => _singlePart(actor).bounds).toList();
  for (var i = 0; i < group.length; i++) {
    for (var j = i + 1; j < group.length; j++) {
      if (_rectGap(bounds[i], bounds[j]) <= 0.3) {
        union(i, j);
      }
    }
  }
  final components = <int, List<Actor>>{};
  for (var i = 0; i < group.length; i++) {
    components.putIfAbsent(find(i), () => []).add(group[i]);
  }
  return components.values.toList(growable: false);
}

double _rectGap(Rect a, Rect b) {
  final dx = math.max(0.0, math.max(a.left - b.right, b.left - a.right));
  final dz = math.max(0.0, math.max(a.top - b.bottom, b.top - a.bottom));
  return math.sqrt(dx * dx + dz * dz);
}

PlatformPart? _integratedPart(List<Actor> component, List<Actor> actors) {
  final union = component
      .map((actor) => _singlePart(actor).bounds)
      .reduce((a, b) => a.expandToInclude(b));
  final smooth = component.first.platformSmooth;
  final center = Position2D(x: union.center.dx, z: union.center.dy);
  final radius = math.max(union.width, union.height) / 2;
  final part = smooth
      ? PlatformPart.circle(
          center: center,
          radius: radius,
          heightM: component.first.platformHeightM,
          actorIds: component.map((actor) => actor.id).toList(growable: false),
        )
      : PlatformPart.rect(
          center: center,
          width: union.width,
          depth: union.height,
          heightM: component.first.platformHeightM,
          actorIds: component.map((actor) => actor.id).toList(growable: false),
        );

  final componentIds = component.map((actor) => actor.id).toSet();
  for (final actor in actors) {
    if (componentIds.contains(actor.id)) {
      continue;
    }
    if (_footprintIntersectsPart(actor, part)) {
      return null;
    }
  }
  return part;
}

bool _footprintIntersectsPart(Actor actor, PlatformPart part) {
  final footprint = _actorFootprintBounds(actor);
  if (part.shape == PlatformShape.circle) {
    final center = Offset(part.center.x, part.center.z);
    final nearestX = footprint.left > center.dx
        ? footprint.left
        : (footprint.right < center.dx ? footprint.right : center.dx);
    final nearestZ = footprint.top > center.dy
        ? footprint.top
        : (footprint.bottom < center.dy ? footprint.bottom : center.dy);
    final dx = nearestX - center.dx;
    final dz = nearestZ - center.dy;
    return dx * dx + dz * dz < part.radius * part.radius;
  }
  return part.bounds.overlaps(footprint);
}

Rect _actorFootprintBounds(Actor actor) {
  return Rect.fromCenter(
    center: Offset(actor.position.x, actor.position.z),
    width: actor.footprintWidthM,
    height: actor.footprintDepthM,
  );
}

/// 按平台中心最小生成树连接；返回路径采样平台，失败返回 null。
List<PlatformPart>? _connectParts(
  List<PlatformPart> nodes,
  List<Actor> allActors,
  Set<String> groupIds,
) {
  if (nodes.length <= 1) {
    return const [];
  }
  final obstacles = [
    for (final actor in allActors)
      if (!groupIds.contains(actor.id)) actor,
  ];
  final width = nodes
      .map((part) =>
          part.shape == PlatformShape.circle ? part.radius * 2 : part.width)
      .reduce((a, b) => math.max(a, b));
  final edges = <({int a, int b, double distance})>[];
  for (var i = 0; i < nodes.length; i++) {
    for (var j = i + 1; j < nodes.length; j++) {
      final dx = nodes[i].center.x - nodes[j].center.x;
      final dz = nodes[i].center.z - nodes[j].center.z;
      edges.add((a: i, b: j, distance: math.sqrt(dx * dx + dz * dz)));
    }
  }
  edges.sort((a, b) => a.distance.compareTo(b.distance));
  final parent = List<int>.generate(nodes.length, (index) => index);
  int find(int index) {
    var current = index;
    while (parent[current] != current) {
      parent[current] = parent[parent[current]];
      current = parent[current];
    }
    return current;
  }

  final pathParts = <PlatformPart>[];
  var connected = 1;
  for (final edge in edges) {
    final rootA = find(edge.a);
    final rootB = find(edge.b);
    if (rootA == rootB) {
      continue;
    }
    final points = _pathPoints(
      nodes[edge.a].center,
      nodes[edge.b].center,
      width,
      obstacles,
    );
    if (points == null) {
      continue;
    }
    parent[rootB] = rootA;
    connected++;
    final height = nodes[edge.a].heightM;
    final ids = groupIds.toList(growable: false);
    for (final point in points) {
      pathParts.add(
        PlatformPart.circle(
          center: point,
          radius: width / 2,
          heightM: height,
          actorIds: ids,
          showLabel: false,
        ),
      );
    }
  }
  return connected == nodes.length ? pathParts : null;
}

List<Position2D>? _pathPoints(
  Position2D start,
  Position2D end,
  double width,
  List<Actor> obstacles,
) {
  final clearance = width / 2 + 0.3;
  bool clear(double x, double z) {
    for (final actor in obstacles) {
      final radius =
          math.max(actor.footprintWidthM, actor.footprintDepthM) / 2;
      final dx = x - actor.position.x;
      final dz = z - actor.position.z;
      if (dx * dx + dz * dz <
          (clearance + radius) * (clearance + radius)) {
        return false;
      }
    }
    return true;
  }

  bool segmentClear() {
    const steps = 48;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      if (!clear(
        start.x + (end.x - start.x) * t,
        start.z + (end.z - start.z) * t,
      )) {
        return false;
      }
    }
    return true;
  }

  if (segmentClear()) {
    return [start, end];
  }

  final dx = end.x - start.x;
  final dz = end.z - start.z;
  final distance = math.sqrt(dx * dx + dz * dz);
  if (distance < 1e-6) {
    return const [];
  }
  final minRadius = distance / 2 + 0.01;
  final maxRadius = math.max(80.0, distance * 6);
  final mid = Position2D(x: (start.x + end.x) / 2, z: (start.z + end.z) / 2);
  final nx = -dz / distance;
  final nz = dx / distance;
  for (var radius = minRadius; radius <= maxRadius; radius += 0.5) {
    final h = math.sqrt(
      math.max(0.0, radius * radius - distance * distance / 4),
    );
    for (final side in const [-1.0, 1.0]) {
      final center = Position2D(
        x: mid.x + nx * h * side,
        z: mid.z + nz * h * side,
      );
      final startAngle = math.atan2(start.z - center.z, start.x - center.x);
      final endAngle = math.atan2(end.z - center.z, end.x - center.x);
      var delta = endAngle - startAngle;
      while (delta > math.pi) {
        delta -= math.pi * 2;
      }
      while (delta < -math.pi) {
        delta += math.pi * 2;
      }
      final arcLength = radius * delta.abs();
      final steps = math.max(8, (arcLength / 0.2).ceil());
      final points = <Position2D>[];
      var valid = true;
      for (var i = 0; i <= steps; i++) {
        final angle = startAngle + delta * i / steps;
        final point = Position2D(
          x: center.x + math.cos(angle) * radius,
          z: center.z + math.sin(angle) * radius,
        );
        if (!clear(point.x, point.z)) {
          valid = false;
          break;
        }
        points.add(point);
      }
      if (valid) {
        return points;
      }
    }
  }
  return null;
}

double _distanceToRange(double value, double min, double max) {
  if (value < min) {
    return min - value;
  }
  if (value > max) {
    return value - max;
  }
  return 0;
}

/// 找出被平台覆盖的格子索引；索引键为 `row * lengthCells + column`。
Set<int> platformCoveredCellIndexes(
  List<Actor> actors, {
  required double stageWidthM,
  required double stageDepthM,
  required int lengthCells,
  required int widthCells,
}) {
  final layout = layoutPlatforms(actors);
  final covered = <int>{};
  final cellWidth = stageWidthM / lengthCells;
  final cellDepth = stageDepthM / widthCells;
  for (var row = 0; row < widthCells; row++) {
    for (var column = 0; column < lengthCells; column++) {
      final cell = Rect.fromLTWH(
        -stageWidthM / 2 + column * cellWidth,
        -stageDepthM / 2 + row * cellDepth,
        cellWidth,
        cellDepth,
      );
      if (layout.parts.any((part) => part.coversCell(cell))) {
        covered.add(row * lengthCells + column);
      }
    }
  }
  return covered;
}
