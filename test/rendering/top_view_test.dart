import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stage_design/domain/actor.dart';
import 'package:stage_design/domain/camera_state.dart';
import 'package:stage_design/domain/position2d.dart';
import 'package:stage_design/domain/stage_state.dart';
import 'package:stage_design/rendering/top_view.dart';

void main() {
  group('顶视图坐标映射', () {
    test('舞台中心映射到画布中心并保留边距', () {
      final projection = TopViewProjection.fit(
        size: const Size(800, 600),
        stageWidthM: 12,
        stageDepthM: 9,
        padding: 24,
      );

      expect(
        projection.project(const Position2D(x: 0, z: 0)),
        const Offset(400, 300),
      );
      expect(projection.stageRect.left, greaterThanOrEqualTo(24));
      expect(projection.stageRect.top, greaterThanOrEqualTo(24));
      expect(projection.stageRect.right, lessThanOrEqualTo(776));
      expect(projection.stageRect.bottom, lessThanOrEqualTo(576));

      final stageRightBack = projection.project(const Position2D(x: 4, z: -3));
      expect(stageRightBack.dx, greaterThan(400));
      expect(stageRightBack.dy, lessThan(300));
    });

    test('视锥包含舞台外的机位时自动缩小舞台范围', () {
      final projection = TopViewProjection.fit(
        size: const Size(800, 600),
        stageWidthM: 12,
        stageDepthM: 9,
        padding: 24,
        extraPoints: const [Position2D(x: 0, z: 15)],
      );

      final camera = projection.project(const Position2D(x: 0, z: 15));
      expect(camera.dx, inInclusiveRange(0, 800));
      expect(camera.dy, inInclusiveRange(0, 600));
      expect(projection.stageRect.width, lessThan(736));
    });

    test('朝向向量以面向观众为 0 度', () {
      expect(actorFacingVector(0).dx, closeTo(0, 1e-9));
      expect(actorFacingVector(0).dy, closeTo(1, 1e-9));
      expect(actorFacingVector(90).dx, closeTo(1, 1e-9));
      expect(actorFacingVector(90).dy, closeTo(0, 1e-9));
      expect(actorFacingVector(180).dy, closeTo(-1, 1e-9));
    });
  });

  group('顶视图行列号', () {
    test('8×4 舞台：列号在最前排、行号在最左列、角落格两个标签不重叠', () {
      const stage = Rect.fromLTWH(24, 24, 800, 400);
      final labels = topViewCellLabels(
        stageRect: stage,
        lengthCells: 8,
        widthCells: 4,
        padding: 6,
      );

      final columns = labels.where((label) => label.isColumn).toList();
      final rows = labels.where((label) => !label.isColumn).toList();
      expect(columns.length, 8);
      expect(rows.length, 4);
      expect(columns.map((label) => label.text), ['1', '2', '3', '4', '5', '6', '7', '8']);
      expect(rows.map((label) => label.text), ['1', '2', '3', '4']);

      // 列号从左到右递增，且都在最前一排（画布下方）的格内。
      for (var index = 0; index < columns.length - 1; index++) {
        expect(columns[index].position.dx, lessThan(columns[index + 1].position.dx));
      }
      for (final label in columns) {
        expect(label.position.dy, inInclusiveRange(stage.bottom - 100, stage.bottom));
      }

      // 行号从前往后（画布下方到上方）排列，且都在最左列。
      for (var index = 0; index < rows.length - 1; index++) {
        expect(rows[index].position.dy, greaterThan(rows[index + 1].position.dy));
      }
      for (final label in rows) {
        expect(label.position.dx, inInclusiveRange(stage.left, stage.left + 100));
      }

      // 角落格（第 1 列第 1 行）的列号与行号锚点不同，避免重叠。
      final cornerColumn = columns.first;
      final cornerRow = rows.first;
      expect(cornerColumn.position.dx, greaterThan(cornerRow.position.dx));
      expect(cornerColumn.position.dy, greaterThan(cornerRow.position.dy));
    });

    test('showCellLabels 关闭时不生成标签', () {
      expect(
        topViewCellLabels(
          stageRect: const Rect.fromLTWH(0, 0, 800, 400),
          lengthCells: 8,
          widthCells: 4,
          padding: 6,
          visible: false,
        ),
        isEmpty,
      );
    });
  });

  group('顶视图组件', () {
    testWidgets('显示演员标签与机位标签', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TopView(state: _buildStageState()),
            ),
          ),
        ),
      );

      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      expect(find.text('机位'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('空舞台仍显示机位，不显示演员标签', (WidgetTester tester) async {
      final state = _buildStageState(actors: const []);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TopView(state: state),
            ),
          ),
        ),
      );

      expect(find.text('A'), findsNothing);
      expect(find.text('机位'), findsOneWidget);
    });
  });
}

StageState _buildStageState({List<Actor>? actors}) {
  return StageState(
    viewMode: ViewMode.top,
    actors:
        actors ??
        const [
          Actor(
            id: 'actor_a',
            label: 'A',
            color: '#E4572E',
            position: Position2D(x: -1.2, z: 0),
            facingDeg: 0,
          ),
          Actor(
            id: 'actor_b',
            label: 'B',
            color: '#17BEBB',
            position: Position2D(x: 1.2, z: 0),
            facingDeg: 0,
          ),
        ],
    camera: const CameraState(
      target: CameraTarget(type: CameraTargetType.actor, actorIds: ['actor_a']),
      framing: CameraFraming.closeUp,
      angle: CameraAngle.eyeLevel,
      pitchDeg: 5,
      yawDeg: 0,
      distanceM: 1.24,
      fovDeg: 40,
      heightM: 1.6,
      follow: false,
    ),
  );
}
