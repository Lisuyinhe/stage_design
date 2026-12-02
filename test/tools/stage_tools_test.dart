import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/app_settings.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/session.dart';
import 'package:stage_design/domain/shot.dart';
import 'package:stage_design/domain/stage_geometry.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/tools/stage_tools.dart';

const Actor _actorA = Actor(
  id: 'actor_a',
  label: 'A',
  color: '#E4572E',
  position: Position2D(x: 0, z: 0),
  facingDeg: 0,
);
const Actor _actorB = Actor(
  id: 'actor_b',
  label: 'B',
  color: '#17BEBB',
  position: Position2D(x: -1.5, z: 0),
  facingDeg: 0,
);
const Actor _actorC = Actor(
  id: 'actor_c',
  label: 'C',
  color: '#2E86AB',
  position: Position2D(x: 1.5, z: 0),
  facingDeg: 0,
);

StageState _state({
  List<Actor> actors = const [_actorA, _actorB, _actorC],
  ViewMode viewMode = ViewMode.camera,
  CameraState? camera,
}) {
  return StageState(
    viewMode: viewMode,
    actors: actors,
    camera: camera ?? StageState.empty.camera,
  );
}

Actor _actorOf(StageState state, String label) {
  return state.actors.firstWhere((actor) => actor.label == label);
}

void main() {
  const geometry = StageGeometry();
  late StageToolService service;

  setUp(() {
    service = StageToolService();
  });

  group('查询工具', () {
    test('读取完整舞台状态、演员、机位与分镜列表', () {
      final state = _state();
      final stageResult = service.getStageState(state);
      expect(stageResult.ok, isTrue);
      expect(stageResult.data['viewMode'], 'CAMERA');
      expect((stageResult.data['actors'] as List).length, 3);

      final actorResult = service.getActorList(state);
      expect(actorResult.ok, isTrue);
      final actors = actorResult.data['actors'] as List;
      expect(actors.map((value) => (value as Map)['label']), ['A', 'B', 'C']);

      final cameraResult = service.getCameraState(state);
      expect(cameraResult.ok, isTrue);
      expect((cameraResult.data['camera'] as Map)['framing'], 'WIDE');

      const session = Session(
        id: 'session_1',
        projectId: 'project_1',
        title: 'S1',
        activeShotId: 'shot_2',
        shots: [
          Shot(
            id: 'shot_1',
            orderIndex: 1,
            title: '分镜 1',
            note: '',
            topThumbnailPath: null,
            cameraThumbnailPath: null,
            thumbnailView: ThumbnailView.camera,
            stageState: StageState.empty,
          ),
          Shot(
            id: 'shot_2',
            orderIndex: 2,
            title: '开场',
            note: '',
            topThumbnailPath: null,
            cameraThumbnailPath: null,
            thumbnailView: ThumbnailView.camera,
            stageState: StageState.empty,
          ),
        ],
        messages: [],
      );
      final shotResult = service.getShotList(session);
      expect(shotResult.ok, isTrue);
      final shots = shotResult.data['shots'] as List;
      expect(shots.length, 2);
      expect((shots[0] as Map)['active'], isFalse);
      expect((shots[1] as Map)['active'], isTrue);
      expect((shots[1] as Map)['orderIndex'], 2);
    });
  });

  group('放置演员', () {
    test('3 人横排放在 CS 等距、面向观众并返回 created', () {
      final outcome = service.placeActors(
        _state(actors: const []),
        actors: const ['A', 'B', 'C'],
        formation: Formation.horizontalLine,
        anchor: StageArea.center,
        spacingM: 1.2,
      );

      expect(outcome.result.ok, isTrue);
      expect(outcome.result.data['created'], ['A', 'B', 'C']);
      expect(outcome.state.actors.length, 3);
      expect(outcome.state.actors.map((actor) => actor.position.x).toList(), [
        -1.2,
        0.0,
        1.2,
      ]);
      for (final actor in outcome.state.actors) {
        expect(actor.position.z, closeTo(0, 1e-9));
        expect(actor.facingDeg, 0);
      }
      final rect = geometry.rectFor(StageArea.center);
      for (final actor in outcome.state.actors) {
        expect(rect.contains(actor.position), isTrue);
      }
    });

    test('标签冲突与队形越界被拒绝且状态不变', () {
      final state = _state();
      final conflict = service.placeActors(state, actors: const ['A', 'D']);
      expect(conflict.result.ok, isFalse);
      expect(conflict.result.error!.code, StageToolCodes.actorLabelConflict);
      expect(conflict.state.actors.length, 3);

      final outside = service.placeActors(
        _state(actors: const []),
        actors: const ['A', 'B', 'C', 'D', 'E', 'F'],
        anchor: StageArea.center,
      );
      expect(outside.result.ok, isFalse);
      expect(outside.result.error!.code, StageToolCodes.formationOutsideArea);
      expect(outside.state.actors, isEmpty);
    });
  });

  group('移动与朝向', () {
    test('移动 B 到 USR 中心并返回 from/to，其他演员不变', () {
      final state = _state();
      final outcome = service.moveActor(
        state,
        actor: 'B',
        target: const MoveTarget.area(StageArea.upstageRight),
      );

      expect(outcome.result.ok, isTrue);
      final movedB = _actorOf(outcome.state, 'B');
      expect(movedB.position.x, closeTo(4, 1e-9));
      expect(movedB.position.z, closeTo(-3, 1e-9));
      expect(
        geometry.rectFor(StageArea.upstageRight).contains(movedB.position),
        isTrue,
      );
      expect(outcome.result.data['from'], {
        'x': _actorB.position.x,
        'z': _actorB.position.z,
      });
      expect(outcome.result.data['to'], {'x': 4.0, 'z': -3.0});

      expect(_actorOf(outcome.state, 'A').position.x, _actorA.position.x);
      expect(_actorOf(outcome.state, 'C').position.x, _actorC.position.x);
    });

    test('相对位移与绝对朝向', () {
      final moved = service.moveActor(
        _state(),
        actor: 'A',
        target: const MoveTarget.delta(dx: 0.5, dz: -0.5),
        facingDeg: 90,
      );
      expect(moved.result.ok, isTrue);
      final actorA = _actorOf(moved.state, 'A');
      expect(actorA.position.x, closeTo(0.5, 1e-9));
      expect(actorA.position.z, closeTo(-0.5, 1e-9));
      expect(actorA.facingDeg, 90);
    });

    test('朝向指定演员按方位计算角度', () {
      final outcome = service.faceActor(_state(), actor: 'B', towardActor: 'A');
      expect(outcome.result.ok, isTrue);
      final movedB = _actorOf(outcome.state, 'B');
      final expected =
          math.atan2(0 - _actorB.position.x, 0 - _actorB.position.z) *
          180 /
          math.pi;
      expect(movedB.facingDeg, closeTo(expected, 1e-6));
      expect(_actorOf(outcome.state, 'A').facingDeg, 0);
    });

    test('越界移动、演员不存在与朝向目标不存在被拒绝', () {
      final state = _state();
      final outside = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.point(Position2D(x: 6, z: 0)),
      );
      expect(outside.result.ok, isFalse);
      expect(outside.result.error!.code, StageToolCodes.positionOutOfStage);
      expect(_actorOf(outside.state, 'A').position.x, 0);

      final missing = service.moveActor(
        state,
        actor: 'Z',
        target: const MoveTarget.area(StageArea.center),
      );
      expect(missing.result.error!.code, StageToolCodes.actorNotFound);

      final faceMissing = service.faceActor(
        state,
        actor: 'A',
        towardActor: 'Z',
      );
      expect(faceMissing.result.error!.code, StageToolCodes.actorNotFound);

      final noFacing = service.faceActor(state, actor: 'A');
      expect(noFacing.result.error!.code, StageToolCodes.invalidArgument);
    });

    test('批量移动返回成功与失败两个列表，已成功项不回滚', () {
      final state = _state();
      final outcome = service.moveActors(
        state,
        actors: const ['A', 'B', 'Z'],
        target: const MoveTarget.delta(dx: 0, dz: -1),
      );

      expect(outcome.result.ok, isTrue);
      expect(outcome.result.data['moved'], ['A', 'B']);
      final failed = outcome.result.data['failed'] as List;
      expect(failed, hasLength(1));
      expect((failed.single as Map)['actor'], 'Z');
      expect(outcome.result.warnings, hasLength(1));

      expect(_actorOf(outcome.state, 'A').position.z, closeTo(-1, 1e-9));
      expect(_actorOf(outcome.state, 'B').position.z, closeTo(-1, 1e-9));
      expect(_actorOf(outcome.state, 'C').position.z, _actorC.position.z);
    });

    test('批量移动全部失败时返回错误且状态不变', () {
      final state = _state();
      final outcome = service.moveActors(
        state,
        actors: const ['Z', 'Y'],
        target: const MoveTarget.delta(dx: 0, dz: -1),
      );

      expect(outcome.result.ok, isFalse);
      expect(outcome.result.error!.code, StageToolCodes.actorNotFound);
      expect(identical(outcome.state, state), isTrue);
    });
  });

  group('清空舞台', () {
    test('清空演员但保持机位与视图模式', () {
      final state = _state(viewMode: ViewMode.top);
      final outcome = service.clearStage(state);

      expect(outcome.result.ok, isTrue);
      expect(outcome.state.actors, isEmpty);
      expect(outcome.state.viewMode, ViewMode.top);
      expect(outcome.state.camera, same(state.camera));
      expect(outcome.result.warnings, isEmpty);
      expect(outcome.result.data['removed'], 3);
    });

    test('取景目标是演员时回退舞台中心并给出提示', () {
      final withTarget = service.setCamera(
        _state(),
        actorLabels: const ['A'],
        framing: CameraFraming.closeUp,
        angle: CameraAngle.eyeLevel,
      );
      final outcome = service.clearStage(withTarget.state);

      expect(outcome.result.ok, isTrue);
      expect(outcome.state.actors, isEmpty);
      expect(outcome.state.camera.target.type, CameraTargetType.stage);
      expect(outcome.state.camera.framing, CameraFraming.wide);
      expect(outcome.state.camera.follow, isFalse);
      expect(outcome.result.warnings, isNotEmpty);
    });
  });

  group('视图切换', () {
    test('TOP 与 CAMERA 切换不改变机位参数', () {
      final oriented = service.setCamera(
        _state(),
        actorLabels: const ['A'],
        framing: CameraFraming.medium,
        angle: CameraAngle.high,
        follow: true,
      );
      final camera = oriented.state.camera;

      final top = service.setView(oriented.state, view: ViewMode.top);
      expect(top.result.ok, isTrue);
      expect(top.state.viewMode, ViewMode.top);
      expect(top.state.camera.distanceM, camera.distanceM);
      expect(top.state.camera.pitchDeg, camera.pitchDeg);
      expect(top.state.camera.target.actorIds, camera.target.actorIds);

      final back = service.setView(top.state, view: ViewMode.camera);
      expect(back.state.viewMode, ViewMode.camera);
      expect(back.state.camera.distanceM, camera.distanceM);
      expect(back.state.camera.pitchDeg, camera.pitchDeg);
      expect(back.state.camera.framing, CameraFraming.medium);
      expect(back.state.camera.follow, isTrue);
    });
  });

  group('机位设置', () {
    test('俯视角度保持 CAMERA 且俯仰角在 25 到 45 之间', () {
      final outcome = service.setCamera(_state(), angle: CameraAngle.high);

      expect(outcome.result.ok, isTrue);
      expect(outcome.state.viewMode, ViewMode.camera);
      expect(outcome.state.camera.angle, CameraAngle.high);
      expect(outcome.state.camera.pitchDeg, inInclusiveRange(25, 45));
    });

    test('单目标特写距离与高度符合求解器结果', () {
      final outcome = service.setCamera(
        _state(),
        actorLabels: const ['A'],
        framing: CameraFraming.closeUp,
        angle: CameraAngle.eyeLevel,
      );

      expect(outcome.result.ok, isTrue);
      final camera = outcome.state.camera;
      final expectedDistance = (0.9 / 2) / math.tan(40 * math.pi / 360);
      expect(camera.distanceM, closeTo(expectedDistance, 1e-6));
      expect(camera.heightM, greaterThanOrEqualTo(0.3));
      expect(camera.pitchDeg, inInclusiveRange(3, 8));
      expect(camera.framing, CameraFraming.closeUp);
      expect(camera.target.actorIds, ['actor_a']);
      expect(camera.follow, isFalse);
    });

    test('双人俯视取景距离同时满足垂直与水平范围', () {
      final outcome = service.setCamera(
        _state(),
        actorLabels: const ['B', 'C'],
        framing: CameraFraming.group,
        angle: CameraAngle.high,
      );

      expect(outcome.result.ok, isTrue);
      final camera = outcome.state.camera;
      const aspect = 16 / 9;
      const verticalFov = 40 * math.pi / 180;
      final horizontalFov = 2 * math.atan(math.tan(verticalFov / 2) * aspect);
      const height = 1.75 + 0.4;
      const width = 3.0 + 0.6;
      final requiredVertical = (height / 2) / math.tan(verticalFov / 2);
      final requiredHorizontal =
          (width / 2 + 0.2) / math.tan(horizontalFov / 2);

      expect(camera.distanceM, greaterThanOrEqualTo(requiredVertical - 1e-9));
      expect(camera.distanceM, greaterThanOrEqualTo(requiredHorizontal - 1e-9));
      expect(
        camera.distanceM * math.tan(verticalFov / 2),
        greaterThanOrEqualTo(height / 2),
      );
      expect(
        camera.distanceM * math.tan(horizontalFov / 2),
        greaterThanOrEqualTo(width / 2 + 0.2 - 1e-9),
      );
      expect(camera.pitchDeg, inInclusiveRange(25, 45));
    });

    test('全员取景包含所有演员，空舞台返回专用错误', () {
      final all = service.setCamera(_state(), allActors: true);
      expect(all.result.ok, isTrue);
      expect(
        all.state.camera.target.actorIds,
        unorderedEquals(['actor_a', 'actor_b', 'actor_c']),
      );
      expect(all.state.camera.framing, CameraFraming.wide);

      final emptyState = _state(actors: const []);
      final empty = service.setCamera(emptyState, allActors: true);
      expect(empty.result.ok, isFalse);
      expect(empty.result.error!.code, StageToolCodes.emptyStageForWide);
      expect(empty.state.camera, same(emptyState.camera));
    });

    test('移动后取景使用演员新位置', () {
      final moved = service.moveActor(
        _state(),
        actor: 'A',
        target: const MoveTarget.area(StageArea.centerRight),
      );
      final outcome = service.setCamera(
        moved.state,
        actorLabels: const ['A'],
        framing: CameraFraming.closeUp,
        angle: CameraAngle.eyeLevel,
      );

      expect(outcome.result.ok, isTrue);
      final lookAt = outcome.result.data['lookAt'] as Map;
      expect(lookAt['x'], closeTo(4, 1e-9));
      expect(lookAt['z'], closeTo(0, 1e-9));
    });

    test('显式距离优先并记为自定义取景', () {
      final outcome = service.setCamera(
        _state(),
        actorLabels: const ['A'],
        distanceM: 2.5,
      );

      expect(outcome.result.ok, isTrue);
      expect(outcome.state.camera.distanceM, closeTo(2.5, 1e-9));
      expect(outcome.state.camera.framing, CameraFraming.custom);
    });

    test('多人特写与不存在的演员被拒绝且机位不变', () {
      final state = _state();
      final multi = service.setCamera(
        state,
        actorLabels: const ['B', 'C'],
        framing: CameraFraming.closeUp,
      );
      expect(multi.result.ok, isFalse);
      expect(multi.result.error!.code, StageToolCodes.multiTargetCloseUp);
      expect(multi.state.camera, same(state.camera));

      final missing = service.setCamera(state, actorLabels: const ['Z']);
      expect(missing.result.error!.code, StageToolCodes.actorNotFound);
      expect(missing.state.camera, same(state.camera));
    });

    test('跟随演员后移动会重新求解且保持取景范围', () {
      final followed = service.setCamera(
        _state(),
        actorLabels: const ['A'],
        framing: CameraFraming.medium,
        angle: CameraAngle.eyeLevel,
        follow: true,
      );
      expect(followed.state.camera.follow, isTrue);

      final moved = service.moveActor(
        followed.state,
        actor: 'A',
        target: const MoveTarget.delta(dx: 1, dz: 0.5),
      );
      expect(moved.result.ok, isTrue);
      expect(moved.state.camera.follow, isTrue);
      expect(moved.state.camera.framing, CameraFraming.medium);
      final camera = moved.result.data['camera'] as Map;
      expect(camera['follow'], isTrue);
    });
  });

  group('渲染控制', () {
    test('状态变更与刷新视图都递增修订号，画面始终实时渲染', () {
      final initialRevision = service.render.revision;

      final moved = service.moveActor(
        _state(),
        actor: 'A',
        target: const MoveTarget.delta(dx: 0.3, dz: 0),
      );
      expect(moved.result.ok, isTrue);
      expect(_actorOf(moved.state, 'A').position.x, closeTo(0.3, 1e-9));
      // 状态变更立即递增修订号驱动重绘，不存在暂停后延迟刷新。
      expect(service.render.revision, initialRevision + 1);

      final refreshed = service.refreshView(moved.state);
      expect(refreshed.ok, isTrue);
      expect(service.render.revision, initialRevision + 2);
      expect(refreshed.data['viewMode'], 'CAMERA');

      final again = service.refreshView(moved.state);
      expect(again.ok, isTrue);
      expect(service.render.revision, initialRevision + 3);
    });
  });

  group('删除演员', () {
    test('批量删除按整批判定机位：全删回退、部分重取景、无交集不变', () {
      // 取景目标只有 A：删除 A 回退舞台中心，角度、视场与高度保持，取景改为全景。
      final focused = service.setCamera(
        _state(),
        actorLabels: const ['A'],
        framing: CameraFraming.medium,
        angle: CameraAngle.low,
      );
      expect(focused.result.ok, isTrue);

      final full = service.removeActors(focused.state, actors: const ['A']);
      expect(full.result.ok, isTrue);
      expect(full.state.actors.map((actor) => actor.label), ['B', 'C']);
      expect(full.state.camera.target.type, CameraTargetType.stage);
      expect(full.state.camera.framing, CameraFraming.wide);
      expect(full.state.camera.angle, focused.state.camera.angle);
      expect(full.state.camera.fovDeg, focused.state.camera.fovDeg);
      expect(full.state.camera.yawDeg, focused.state.camera.yawDeg);
      expect(full.result.warnings, contains('取景目标已回退到舞台中心'));

      // 取景目标为 A+B：删除 A 后按 B 重新取景，取景范围与角度保持。
      final paired = service.setCamera(
        _state(),
        actorLabels: const ['A', 'B'],
        framing: CameraFraming.medium,
        angle: CameraAngle.low,
      );
      expect(paired.result.ok, isTrue);

      final partial = service.removeActors(paired.state, actors: const ['A']);
      expect(partial.result.ok, isTrue);
      expect(partial.state.camera.target.actorIds, ['actor_b']);
      expect(partial.state.camera.framing, CameraFraming.medium);
      expect(partial.state.camera.angle, paired.state.camera.angle);
      expect(partial.result.warnings, isEmpty);

      // 取景目标不含被删角色：机位完全不变。
      final untouched = service.removeActors(
        focused.state,
        actors: const ['C'],
      );
      expect(untouched.result.ok, isTrue);
      expect(untouched.state.camera.toJson(), focused.state.camera.toJson());
    });

    test('一次删除多个角色、允许删到空，未知角色不产生修改', () {
      final batch = service.removeActors(_state(), actors: const ['B', 'C']);
      expect(batch.result.ok, isTrue);
      expect(batch.state.actors.map((actor) => actor.label), ['A']);

      final empty = service.removeActors(batch.state, actors: const ['A']);
      expect(empty.result.ok, isTrue);
      expect(empty.state.actors, isEmpty);

      final missing = service.removeActors(_state(), actors: const ['X']);
      expect(missing.result.ok, isFalse);
      expect(missing.result.error!.code, StageToolCodes.actorNotFound);
      expect(missing.state.actors, hasLength(3));
    });
  });

  group('格子移动与分布', () {
    Actor actorAt(String label, double x, double z) => Actor(
      id: 'actor_$label',
      label: label,
      color: '#E4572E',
      position: Position2D(x: x, z: z),
      facingDeg: 0,
    );

    test('cell 移动到格中心，越界分别在列/行上钳制并提示', () {
      final state = _state(actors: [actorAt('A', 0, 0)]);
      final moved = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.cell(column: 3, row: 1),
      );
      expect(moved.result.ok, isTrue);
      final position = _actorOf(moved.state, 'A').position;
      expect(position.x, closeTo(4, 1e-9));
      expect(position.z, closeTo(3, 1e-9));
      expect(moved.result.warnings, isEmpty);

      final clamped = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.cell(column: 9, row: 0),
      );
      expect(clamped.result.ok, isTrue);
      expect(
        _actorOf(clamped.state, 'A').position.x,
        closeTo(4, 1e-9),
      );
      expect(
        _actorOf(clamped.state, 'A').position.z,
        closeTo(3, 1e-9),
      );
      expect(clamped.result.warnings, contains('列号超出范围，已钳制到第 3 列'));
      expect(clamped.result.warnings, contains('行号超出范围，已钳制到第 1 行'));
    });

    test('step 按整格平移：前 3m、左 4m，反转后方向交换', () {
      final state = _state(actors: [actorAt('A', 0, 0)]);
      final front = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.step(direction: StepDirection.front),
      );
      expect(front.result.ok, isTrue);
      expect(_actorOf(front.state, 'A').position.x, 0);
      expect(_actorOf(front.state, 'A').position.z, closeTo(3, 1e-9));

      final left = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.step(direction: StepDirection.left),
      );
      expect(_actorOf(left.state, 'A').position.x, closeTo(-4, 1e-9));
      expect(_actorOf(left.state, 'A').position.z, 0);

      final reversed = StageToolService(
        direction: const DirectionPreference(
          leftRightReversed: true,
          frontBackReversed: true,
        ),
      );
      final reversedLeft = reversed.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.step(direction: StepDirection.left),
      );
      expect(_actorOf(reversedLeft.state, 'A').position.x, closeTo(4, 1e-9));
      final reversedFront = reversed.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.step(direction: StepDirection.front),
      );
      expect(_actorOf(reversedFront.state, 'A').position.z, closeTo(-3, 1e-9));
    });

    test('step 移出舞台时钳制到边界并提示，位置相同时也返回成功', () {
      final state = _state(actors: [actorAt('A', 0, 3)]);
      final moved = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.step(direction: StepDirection.front),
      );
      expect(moved.result.ok, isTrue);
      expect(_actorOf(moved.state, 'A').position.z, closeTo(4.2, 1e-9));
      expect(moved.result.warnings, contains('已移动到舞台边界'));

      final atEdge = _state(actors: [actorAt('A', 0, 4.2)]);
      final again = service.moveActor(
        atEdge,
        actor: 'A',
        target: const MoveTarget.step(direction: StepDirection.front),
      );
      expect(again.result.ok, isTrue);
      expect(_actorOf(again.state, 'A').position.z, closeTo(4.2, 1e-9));
      expect(again.result.warnings, contains('已移动到舞台边界'));
    });

    test('step 的 count 必须是正整数', () {
      final state = _state(actors: [actorAt('A', 0, 0)]);
      final outcome = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.step(
          direction: StepDirection.front,
          count: 0,
        ),
      );
      expect(outcome.result.ok, isFalse);
      expect(outcome.result.error!.code, StageToolCodes.invalidArgument);
      expect(outcome.state.actors, state.actors);
    });

    test('自由 point/delta 越界仍返回 POSITION_OUT_OF_STAGE', () {
      final state = _state(actors: [actorAt('A', 0, 0)]);
      final point = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.point(Position2D(x: 99, z: 0)),
      );
      expect(point.result.error!.code, StageToolCodes.positionOutOfStage);
      final delta = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.delta(dx: 99, dz: 0),
      );
      expect(delta.result.error!.code, StageToolCodes.positionOutOfStage);
    });

    test('同格重叠时只移动本次角色，已有角色不重排', () {
      final state = _state(
        actors: [actorAt('A', -4, 3), actorAt('B', 0, 0.2)],
      );
      final moved = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.cell(column: 2, row: 2),
      );
      expect(moved.result.ok, isTrue);
      expect(_actorOf(moved.state, 'B').position.x, 0);
      expect(_actorOf(moved.state, 'B').position.z, 0.2);
      final a = _actorOf(moved.state, 'A').position;
      expect(a.x, closeTo(0, 1e-9));
      expect(a.z, closeTo(1.2, 1e-9));
    });

    test('目标格已有 4 人时第五人溢出到人数最少的相邻格', () {
      final state = _state(
        actors: [
          actorAt('A', -4, 3),
          actorAt('B', -1.7, 1.2),
          actorAt('C', 1.7, 1.2),
          actorAt('D', -1.7, -1.2),
          actorAt('E', 1.7, -1.2),
        ],
      );
      final moved = service.moveActor(
        state,
        actor: 'A',
        target: const MoveTarget.cell(column: 2, row: 2),
      );
      expect(moved.result.ok, isTrue);
      final a = _actorOf(moved.state, 'A').position;
      expect(a.x, closeTo(0, 1e-9));
      expect(a.z, closeTo(3, 1e-9));
      expect(
        moved.result.warnings.any((warning) => warning.contains('目标格已满')),
        isTrue,
      );
    });

    test('move_actors 按数组顺序逐个落位，同格不重叠', () {
      final state = _state(
        actors: [actorAt('A', -4, 3), actorAt('B', 4, -3)],
      );
      final moved = service.moveActors(
        state,
        actors: const ['A', 'B'],
        target: const MoveTarget.cell(column: 2, row: 2),
      );
      expect(moved.result.ok, isTrue);
      final a = _actorOf(moved.state, 'A').position;
      final b = _actorOf(moved.state, 'B').position;
      expect(a.x, 0);
      expect(a.z, 0);
      expect(b.x, 0);
      expect(b.z, 1.2);
    });
  });
}
