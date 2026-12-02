import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/actor_pose.dart';
import 'package:stage_design/domain/camera_solver.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/rendering/perspective_view.dart';

void main() {
  group('透视投影', () {
    test('注视点映射到画布中心，左右方向正确且剔除镜头后方点', () {
      final solution = _manualSolution();
      final projection = PerspectiveProjection(
        size: const Size(800, 450),
        solution: solution,
      );

      expect(projection.project(solution.lookAt), const Offset(400, 225));
      final right = projection.project(const Vector3(x: 1, y: 1, z: 0));
      expect(right, isNotNull);
      expect(right!.dx, greaterThan(400));
      expect(projection.project(const Vector3(x: 0, y: 1, z: 5)), isNull);
    });

    test('镜头进入舞台时裁剪后仍保留可见舞台多边形', () {
      final solution = _manualSolution(
        position: const Vector3(x: 0, y: 1.5, z: 2),
        lookAt: const Vector3(x: 0, y: 0.9, z: 0),
      );
      final projection = PerspectiveProjection(
        size: const Size(800, 450),
        solution: solution,
      );
      final corners = [
        const Vector3(x: -6, y: 0, z: -4.5),
        const Vector3(x: 6, y: 0, z: -4.5),
        const Vector3(x: 6, y: 0, z: 4.5),
        const Vector3(x: -6, y: 0, z: 4.5),
      ];

      // 靠近舞台时前排角落在镜头后方，直接投影会被剔除。
      expect(projection.project(corners[2]), isNull);
      final visible = projection.projectClippedPolygon(corners);
      expect(visible.length, greaterThanOrEqualTo(3));
    });

    test('姿态降低角色投影高度', () {
      final projection = PerspectiveProjection(
        size: const Size(800, 450),
        solution: _manualSolution(),
      );
      final standing = projection.projectActor(_actorA);
      final sitting = projection.projectActor(
        _actorA.copyWith(pose: ActorPose.sittingCrossLegged),
      );
      expect(standing, isNotNull);
      expect(sitting, isNotNull);
      expect(sitting!.bounds.height, lessThan(standing!.bounds.height));
    });

    test('圆柱躯干不会同时绘制上下两个端面', () {
      final projection = PerspectiveProjection(
        size: const Size(800, 450),
        solution: _manualSolution(),
      );
      final projected = projection.projectActor(_actorA);
      final torso = projected!.bones.firstWhere((bone) => bone.isCylinder);
      expect(torso.drawStartCap && torso.drawEndCap, isFalse);
    });

    test('同一演员距离相机越近，投影高度越大', () {
      final projection = PerspectiveProjection(
        size: const Size(800, 450),
        solution: _manualSolution(),
      );

      final near = projection.projectActor(
        const Actor(
          id: 'near',
          label: '近',
          color: '#E4572E',
          position: Position2D(x: 0, z: 0),
          facingDeg: 0,
        ),
      );
      final far = projection.projectActor(
        const Actor(
          id: 'far',
          label: '远',
          color: '#E4572E',
          position: Position2D(x: 0, z: -2),
          facingDeg: 0,
        ),
      );

      expect(near, isNotNull);
      expect(far, isNotNull);
      expect(near!.bounds.height, greaterThan(far!.bounds.height));
    });

    test('低画质不改变求解机位、投影位置与演员覆盖范围', () {
      const solver = CameraSolver();
      final solution = solver.solve(
        target: const CameraTarget(
          type: CameraTargetType.actor,
          actorIds: ['actor_a'],
        ),
        actors: const [_actorA],
        framing: CameraFraming.closeUp,
        angle: CameraAngle.eyeLevel,
      );
      final high = PerspectiveScene(
        size: const Size(800, 450),
        solution: solution,
        actors: const [_actorA],
      );
      final low = PerspectiveScene(
        size: const Size(800, 450),
        solution: solution,
        actors: const [_actorA],
        quality: PerspectiveQuality.low,
      );

      expect(low.solution, same(high.solution));
      expect(low.solution.distanceM, high.solution.distanceM);
      expect(low.solution.position.x, high.solution.position.x);
      expect(low.solution.position.y, high.solution.position.y);
      expect(low.solution.position.z, high.solution.position.z);
      expect(low.projectedActors, hasLength(1));
      expect(high.projectedActors, hasLength(1));
      expect(
        low.projectedActors.single.bounds,
        high.projectedActors.single.bounds,
      );
      expect(
        low.projectedActors.single.bodyRect,
        high.projectedActors.single.bodyRect,
      );
      expect(
        low.projectedActors.single.headCenter,
        high.projectedActors.single.headCenter,
      );
      expect(low.showGrid, isFalse);
      expect(low.showShadows, isFalse);
      expect(high.showGrid, isTrue);
      expect(high.showShadows, isTrue);
    });
  });

  group('透视视图组件', () {
    testWidgets('显示演员标签，切换低画质后标签位置不变', (WidgetTester tester) async {
      final state = _buildStageState();
      final solution = _manualSolution(
        position: const Vector3(x: 0, y: 2, z: 6),
        lookAt: const Vector3(x: 0, y: 0.9, z: 0),
      );

      await tester.pumpWidget(
        _TestApp(
          child: PerspectiveView(state: state, solution: solution),
        ),
      );

      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      final highQualityRects = _actorLabelRects(tester);

      await tester.pumpWidget(
        _TestApp(
          child: PerspectiveView(
            state: state,
            solution: solution,
            quality: PerspectiveQuality.low,
          ),
        ),
      );

      expect(_actorLabelRects(tester), highQualityRects);
    });

    testWidgets('镜头后方的演员不显示标签', (WidgetTester tester) async {
      const state = StageState(
        viewMode: ViewMode.camera,
        actors: [
          Actor(
            id: 'actor_a',
            label: 'A',
            color: '#E4572E',
            position: Position2D(x: 0, z: 7),
            facingDeg: 0,
          ),
        ],
        camera: _cameraState,
      );

      await tester.pumpWidget(
        _TestApp(
          child: PerspectiveView(state: state, solution: _manualSolution()),
        ),
      );

      expect(find.text('A'), findsNothing);
      expect(find.byType(CustomPaint), findsWidgets);
    });
  });
}

const Actor _actorA = Actor(
  id: 'actor_a',
  label: 'A',
  color: '#E4572E',
  position: Position2D(x: 0, z: 0),
  facingDeg: 0,
);

const CameraState _cameraState = CameraState(
  target: CameraTarget(type: CameraTargetType.actor, actorIds: ['actor_a']),
  framing: CameraFraming.fullBody,
  angle: CameraAngle.eyeLevel,
  pitchDeg: 5,
  yawDeg: 0,
  distanceM: 4,
  fovDeg: 40,
  heightM: 1.5,
  follow: false,
);

StageState _buildStageState() {
  return const StageState(
    viewMode: ViewMode.camera,
    actors: [
      _actorA,
      Actor(
        id: 'actor_b',
        label: 'B',
        color: '#17BEBB',
        position: Position2D(x: 1.2, z: 0),
        facingDeg: 0,
      ),
    ],
    camera: _cameraState,
  );
}

CameraSolution _manualSolution({
  Vector3 position = const Vector3(x: 0, y: 1.5, z: 4),
  Vector3 lookAt = const Vector3(x: 0, y: 1, z: 0),
}) {
  return CameraSolution(
    position: position,
    lookAt: lookAt,
    pitchDeg: 5,
    yawDeg: 0,
    distanceM: 4,
    heightM: position.y,
    fovDeg: 40,
    framing: CameraFraming.fullBody,
    angle: CameraAngle.eyeLevel,
  );
}

Map<String, Rect> _actorLabelRects(WidgetTester tester) {
  return {
    for (final id in const ['actor_a', 'actor_b'])
      id: tester.getRect(find.byKey(ValueKey('perspective-label-$id'))),
  };
}

class _TestApp extends StatelessWidget {
  const _TestApp({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(body: SizedBox(width: 800, height: 450, child: child)),
    );
  }
}
