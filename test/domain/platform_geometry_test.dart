import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/height_tier.dart';
import 'package:stage_design/domain/platform_geometry.dart';
import 'package:stage_design/domain/position2d.dart';

Actor _actor({
  String id = 'a',
  double platformHeight = 0.8,
  bool smooth = false,
  ActorPose pose = ActorPose.standing,
  Position2D position = const Position2D(x: 0, z: 0),
}) {
  return Actor(
    id: id,
    label: id,
    color: '#E4572E',
    position: position,
    facingDeg: 0,
    heightTier: HeightTier.woman175,
    pose: pose,
    platformHeightM: platformHeight,
    platformSmooth: smooth,
    platformGroupId: 'g-$id',
  );
}

void main() {
  test('单人平台为足迹外扩 0.15m 的矩形/圆形', () {
    final rect = layoutPlatforms([_actor()]).parts.single;
    expect(rect.shape, PlatformShape.rectangle);
    expect(rect.width, closeTo(0.42 + 0.3, 1e-9));
    expect(rect.depth, closeTo(0.252 + 0.3, 1e-9));
    expect(rect.heightM, 0.8);

    final circle = layoutPlatforms([_actor(smooth: true)]).parts.single;
    expect(circle.shape, PlatformShape.circle);
    expect(circle.radius, closeTo((0.42 + 0.3) / 2, 1e-9));
  });

  test('姿态改变平台足迹', () {
    final standing = layoutPlatforms([_actor()]).parts.single;
    final sitting = layoutPlatforms([
      _actor(pose: ActorPose.sittingCrossLegged),
    ]).parts.single;
    expect(sitting.width, greaterThan(standing.width));
    expect(sitting.depth, greaterThan(standing.depth));
  });

  test('平台覆盖整格计算与高度为 0 时无平台', () {
    final covered = platformCoveredCellIndexes(
      [_actor(position: const Position2D(x: 0, z: 0))],
      stageWidthM: 12,
      stageDepthM: 9,
      lengthCells: 3,
      widthCells: 3,
    );
    expect(covered, {4});

    final none = platformCoveredCellIndexes(
      [_actor(platformHeight: 0)],
      stageWidthM: 12,
      stageDepthM: 9,
      lengthCells: 3,
      widthCells: 3,
    );
    expect(none, isEmpty);
  });

  test('平台覆盖跨格时包含多个格子', () {
    final covered = platformCoveredCellIndexes(
      [
        _actor(
          position: const Position2D(x: 4, z: 3),
          smooth: true,
        ),
      ],
      stageWidthM: 12,
      stageDepthM: 9,
      lengthCells: 3,
      widthCells: 3,
    );
    expect(covered, isNotEmpty);
  });

  test('近距同高度平台整合为一个矩形，含其他角色时不整合', () {
    final close = [
      _actor(id: 'a', position: const Position2D(x: -0.2, z: 0)),
      _actor(id: 'b', position: const Position2D(x: 0.2, z: 0)),
    ];
    for (var i = 0; i < close.length; i++) {
      close[i] = close[i].copyWith(
        platformGroupId: 'g',
        platformConnected: true,
      );
    }
    final layout = layoutPlatforms(close);
    expect(layout.parts, hasLength(1));
    expect(layout.parts.single.actorIds, containsAll(['a', 'b']));

    final blocked = [
      ...close,
      _actor(id: 'c', position: const Position2D(x: 0, z: 0)),
    ];
    final blockedLayout = layoutPlatforms(blocked);
    expect(blockedLayout.parts, isNotEmpty);
    expect(
      blockedLayout.parts.any((part) => part.actorIds.length == 2),
      isFalse,
    );
  });

  test('远距同高度平台直线连接并生成路径采样', () {
    final actors = [
      _actor(id: 'a', position: const Position2D(x: -3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(id: 'b', position: const Position2D(x: 3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
    ];
    final layout = layoutPlatforms(actors);
    expect(layout.warnings, isEmpty);
    expect(layout.parts.length, greaterThan(2));
  });

  test('中间有角色时使用圆弧连接', () {
    final actors = [
      _actor(id: 'a', position: const Position2D(x: -3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(id: 'b', position: const Position2D(x: 3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(
        id: 'c',
        position: const Position2D(x: 0, z: 0),
        platformHeight: 0,
      ),
    ];
    final layout = layoutPlatforms(actors);
    expect(layout.warnings, isEmpty);
    expect(layout.parts.length, greaterThan(2));
  });

  test('高度不同时不连接', () {
    final actors = [
      _actor(id: 'a', position: const Position2D(x: -3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(
        id: 'b',
        position: const Position2D(x: 3, z: 0),
        platformHeight: 1.2,
      ).copyWith(platformGroupId: 'g', platformConnected: true),
    ];
    final layout = layoutPlatforms(actors);
    expect(layout.parts, hasLength(2));
  });

  test('连接路径边缘与其他角色保持净距', () {
    final actors = [
      _actor(id: 'a', position: const Position2D(x: -3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(id: 'b', position: const Position2D(x: 3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(
        id: 'c',
        position: const Position2D(x: 0, z: 0),
        platformHeight: 0,
      ),
    ];
    final layout = layoutPlatforms(actors);
    final path = layout.parts.where((part) => !part.showLabel).toList();
    expect(path, isNotEmpty);
    final obstacleRadius = 0.42 / 2;
    final minDistance = 0.72 / 2 + 0.3 + obstacleRadius;
    for (final part in path) {
      final dx = part.center.x;
      final dz = part.center.z;
      expect(dx * dx + dz * dz, greaterThanOrEqualTo(minDistance * minDistance));
    }
  });

  test('连接组移动后平台几何重新计算，移回可恢复连接', () {
    final base = [
      _actor(id: 'a', position: const Position2D(x: -3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(id: 'b', position: const Position2D(x: 3, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
    ];
    final far = layoutPlatforms(base);
    expect(far.parts.where((part) => !part.showLabel), isNotEmpty);

    final close = layoutPlatforms([
      base[0],
      base[1].copyWith(position: const Position2D(x: -2.5, z: 0)),
    ]);
    expect(close.parts, hasLength(1));
    expect(close.parts.single.actorIds, containsAll(['a', 'b']));

    final restored = layoutPlatforms([
      base[0],
      base[1],
    ]);
    expect(restored.parts.where((part) => !part.showLabel), isNotEmpty);
  });

  test('被障碍完全围住时提示无法连接并保持独立平台', () {
    final group = [
      _actor(id: 'a', position: const Position2D(x: -1, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
      _actor(id: 'b', position: const Position2D(x: 1, z: 0))
          .copyWith(platformGroupId: 'g', platformConnected: true),
    ];
    final obstacles = <Actor>[];
    for (var i = 0; i < 30; i++) {
      final angle = i * 2 * 3.141592653589793 / 30;
      obstacles.add(
        _actor(
          id: 'ring_$i',
          platformHeight: 0,
          position: Position2D(
            x: 2.5 * math.cos(angle),
            z: 2.5 * math.sin(angle),
          ),
        ),
      );
    }
    for (var i = 0; i < 9; i++) {
      obstacles.add(
        _actor(
          id: 'wall_$i',
          platformHeight: 0,
          position: Position2D(x: 0, z: -2 + i * 0.5),
        ),
      );
    }

    final layout = layoutPlatforms([...group, ...obstacles]);
    expect(layout.warnings, contains('无法连接'));
    expect(layout.parts.where((part) => part.showLabel), hasLength(2));
  });
}
